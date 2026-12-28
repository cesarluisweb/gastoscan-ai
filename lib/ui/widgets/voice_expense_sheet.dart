import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../core/constants/app_colors.dart';
import '../../data/datasources/remote/gemini_service.dart';
import '../../data/models/gemini_extraction_result.dart';
import '../../data/models/item_gasto_model.dart';
import '../../providers/scan_queue_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/feature_discovery_service.dart';
import '../../services/connectivity_service.dart';
import '../screens/review_expense_screen.dart';

class VoiceExpenseSheet extends StatefulWidget {
  final GeminiService? geminiService;
  final stt.SpeechToText? speechToText;
  final ConnectivityService? connectivityService;
  final VoidCallback? onOpenManualExpense;

  const VoiceExpenseSheet({
    Key? key,
    this.geminiService,
    this.speechToText,
    this.connectivityService,
    this.onOpenManualExpense,
  }) : super(key: key);

  static Future<void> show(
    BuildContext context, {
    GeminiService? geminiService,
    stt.SpeechToText? speechToText,
    ConnectivityService? connectivityService,
    VoidCallback? onOpenManualExpense,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceExpenseSheet(
        geminiService: geminiService,
        speechToText: speechToText,
        connectivityService: connectivityService,
        onOpenManualExpense: onOpenManualExpense,
      ),
    );
  }

  static String joinSpeechParts(String committed, String current) {
    final c = committed.trim();
    final cur = current.trim();
    if (c.isEmpty) return cur;
    if (cur.isEmpty) return c;
    return '$c $cur';
  }

  static String _normalizeSpeechForComparison(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Determina si el motor nativo de voz inició un nuevo segmento (por pausa breve)
  /// en lugar de seguir expandiendo o corrigiendo la frase en curso.
  static bool shouldCommitPreviousSpeechSegment(
    String previousSegment,
    String incomingSegment, {
    required bool wasFinalized,
    Duration? gap,
  }) {
    final prevNorm = _normalizeSpeechForComparison(previousSegment);
    final incNorm = _normalizeSpeechForComparison(incomingSegment);
    if (prevNorm.isEmpty || incNorm.isEmpty) return false;
    if (incNorm == prevNorm || incNorm.startsWith(prevNorm)) return false;
    if (wasFinalized) return true;

    final prevWords = prevNorm.split(' ');
    final incWords = incNorm.split(' ');
    if (prevNorm.startsWith(incNorm) && prevWords.length >= 2 && incWords.length < prevWords.length) {
      return true;
    }

    if (prevWords.first != incWords.first) {
      if (prevWords.length >= 2) return true;
      if (gap != null && gap.inMilliseconds >= 500) return true;
      if (prevWords.first.length < 2 ||
          incWords.first.length < 2 ||
          prevWords.first.substring(0, 2) != incWords.first.substring(0, 2)) {
        return true;
      }
      return false;
    }

    if (prevWords.length >= 3 && incWords.length <= prevWords.length - 2) {
      return true;
    }
    if (gap != null &&
        gap.inMilliseconds >= 700 &&
        incWords.length <= 2 &&
        incWords.length < prevWords.length) {
      return true;
    }

    return false;
  }

  @override
  State<VoiceExpenseSheet> createState() => _VoiceExpenseSheetState();
}

class _VoiceExpenseSheetState extends State<VoiceExpenseSheet> with WidgetsBindingObserver {
  late final stt.SpeechToText _speech;
  late final GeminiService _geminiService;
  late final bool _ownsGeminiService;
  late final ConnectivityService _connectivity;
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  StreamSubscription<bool>? _connectivitySub;
  bool _isOffline = false;
  bool _hasInitializedSpeech = false;
  bool _speechInitCompleted = false;
  bool _isListening = false;
  bool _speechAvailable = false;
  bool _isProcessing = false;
  String? _serviceErrorMessage;
  String? _spanishLocaleId;
  String _committedText = '';
  String _currentSegmentText = '';
  bool _segmentFinalized = false;
  bool _manualStopRequested = false;
  DateTime? _lastResultAt;
  double _soundLevel = 0.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focusNode.addListener(_onFocusChanged);
    FeatureDiscoveryService.markUsed(FeatureDiscoveryService.idVoice);
    _speech = widget.speechToText ?? stt.SpeechToText();
    _ownsGeminiService = widget.geminiService == null;
    _geminiService = widget.geminiService ??
        GeminiService(
          enableLocalVoiceFallback: false,
          voiceRequestTimeout: const Duration(seconds: 15),
        );
    _connectivity = widget.connectivityService ?? ConnectivityService.instance;
    _initConnectivityListener();
    _checkConnectivityAndStart();
  }

  void _onFocusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (_isListening) {
        unawaited(_stopListening());
      }
    }
  }

  void _initConnectivityListener() {
    _connectivitySub = _connectivity.onConnectivityChanged.listen((hasConnection) {
      if (!mounted) return;
      if (!hasConnection) {
        if (_isProcessing) return;
        _manualStopRequested = true;
        final wasListening = _isListening;
        _isListening = false;
        if (wasListening || _speechAvailable) {
          unawaited(_speech.cancel());
        }
        setState(() {
          _isOffline = true;
          _serviceErrorMessage = null;
        });
      } else if (_isOffline) {
        setState(() {
          _isOffline = false;
          _serviceErrorMessage = null;
        });
        if (!_hasInitializedSpeech) {
          _initAndStartListening();
        } else if (_speechAvailable) {
          _startListening();
        }
      }
    });
  }

  Future<void> _checkConnectivityAndStart() async {
    final hasConnection = await _connectivity.isConnected();
    if (!mounted) return;
    if (!hasConnection) {
      setState(() {
        _isOffline = true;
        _isListening = false;
      });
      return;
    }
    await _initAndStartListening();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.removeListener(_onFocusChanged);
    _manualStopRequested = true;
    _isListening = false;
    _connectivitySub?.cancel();
    if (_speechAvailable) {
      unawaited(_speech.cancel());
    }
    if (_ownsGeminiService) {
      _geminiService.close();
    }
    _textCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _initAndStartListening() async {
    if (_isOffline) return;
    try {
      _speechAvailable = await _speech.initialize(
        onError: (val) {
          if (!mounted) return;
          final errMsg = val.errorMsg.toLowerCase();
          if (errMsg == 'error_network' || errMsg == 'error_network_timeout') {
            _manualStopRequested = true;
            _isListening = false;
            if (_speechAvailable) {
              unawaited(_speech.cancel());
            }
            setState(() {
              _isOffline = true;
              _serviceErrorMessage = null;
            });
            return;
          }
          setState(() {
            _isListening = false;
            _soundLevel = 0.0;
          });
        },
        onStatus: (status) {
          if (!mounted || _isOffline) return;
          if (status == 'listening' && !_manualStopRequested && !_isProcessing) {
            setState(() {
              _isListening = true;
            });
          } else if (status == 'done' || status == 'notListening') {
            if (_currentSegmentText.isNotEmpty) {
              _committedText = VoiceExpenseSheet.joinSpeechParts(_committedText, _currentSegmentText);
              _currentSegmentText = '';
              _segmentFinalized = false;
            }
            setState(() {
              _isListening = false;
              _soundLevel = 0.0;
            });
          }
        },
      );

      if (!mounted || _manualStopRequested || _isOffline) {
        _hasInitializedSpeech = false;
        return;
      }
      _hasInitializedSpeech = _speechAvailable;
      _speechInitCompleted = true;

      if (_speechAvailable) {
        final locales = await _speech.locales();
        if (!mounted || _manualStopRequested || _isOffline) return;
        for (final loc in locales) {
          if (loc.localeId.toLowerCase().startsWith('es')) {
            _spanishLocaleId = loc.localeId;
            break;
          }
        }
        _spanishLocaleId ??= 'es_ES';

        await _startListening();
      } else {
        if (mounted) {
          setState(() {});
        }
      }
    } catch (e) {
      _hasInitializedSpeech = false;
      _speechInitCompleted = true;
      debugPrint('VoiceExpenseSheet: Error al iniciar micrófono: $e');
      if (mounted) {
        setState(() {
          _isListening = false;
          _soundLevel = 0.0;
        });
      }
    }
  }

  Future<void> _startListening() async {
    if (!_speechAvailable || _isOffline) return;

    _focusNode.unfocus();
    _manualStopRequested = false;
    _committedText = _textCtrl.text.trim();
    _currentSegmentText = '';
    _segmentFinalized = false;
    _lastResultAt = null;
    _soundLevel = 0.0;

    setState(() {
      _isListening = true;
      _serviceErrorMessage = null;
    });

    try {
      await _speech.listen(
        localeId: _spanishLocaleId,
        onSoundLevelChange: (level) {
          if (!mounted || !_isListening || _manualStopRequested || _isProcessing || _isOffline) return;
          final normalized = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
          if ((normalized - _soundLevel).abs() >= 0.08) {
            setState(() {
              _soundLevel = normalized;
            });
          }
        },
        onResult: (val) {
          if (!mounted || _manualStopRequested || _isProcessing || !_isListening || _isOffline) return;

          final incoming = val.recognizedWords.trim();
          final now = DateTime.now();

          if (incoming.isEmpty) {
            if (val.finalResult && _currentSegmentText.isNotEmpty) {
              _segmentFinalized = true;
            }
            return;
          }

          final gap = _lastResultAt != null ? now.difference(_lastResultAt!) : null;
          if (_currentSegmentText.isNotEmpty &&
              VoiceExpenseSheet.shouldCommitPreviousSpeechSegment(
                _currentSegmentText,
                incoming,
                wasFinalized: _segmentFinalized,
                gap: gap,
              )) {
            _committedText = VoiceExpenseSheet.joinSpeechParts(_committedText, _currentSegmentText);
            _currentSegmentText = incoming;
            _segmentFinalized = val.finalResult;
          } else {
            _currentSegmentText = incoming;
            if (val.finalResult) {
              _segmentFinalized = true;
            }
          }

          _lastResultAt = now;
          final combined = VoiceExpenseSheet.joinSpeechParts(_committedText, _currentSegmentText);

          setState(() {
            _textCtrl.text = combined;
            _textCtrl.selection = TextSelection.fromPosition(
              TextPosition(offset: _textCtrl.text.length),
            );
          });
        },
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 10),
      );
    } catch (e) {
      debugPrint('VoiceExpenseSheet: Error al escuchar con micrófono: $e');
      if (mounted) {
        setState(() {
          _isListening = false;
          _soundLevel = 0.0;
        });
      }
    }
  }

  Future<void> _stopListening() async {
    _manualStopRequested = true;
    _isListening = false;
    _soundLevel = 0.0;
    _committedText = _textCtrl.text.trim();
    _currentSegmentText = '';
    _segmentFinalized = false;

    if (mounted) {
      setState(() {});
    }

    if (_speechAvailable) {
      await _speech.stop();
    }
  }

  void _clearText() {
    setState(() {
      _textCtrl.clear();
      _committedText = '';
      _currentSegmentText = '';
      _segmentFinalized = false;
    });
  }

  void _openManualExpense(BuildContext context) {
    final onOpenManual = widget.onOpenManualExpense;
    if (onOpenManual != null) {
      Navigator.pop(context);
      onOpenManual();
      return;
    }

    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(
      MaterialPageRoute(
        builder: (_) => ReviewExpenseScreen(
          extractedData: GeminiExtractionResult(
            comercio: '',
            fecha: DateTime.now().toIso8601String().substring(0, 10),
            moneda: settings.monedaPrincipal,
            totalOriginal: 0.0,
            tasaCambioDetectada: null,
            impuestoIva: 0.0,
            items: [
              ItemGastoModel(
                descripcion: '',
                cantidad: 1.0,
                precioUnitario: 0,
                total: 0,
                categoria: 'Otros',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _processExpense() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return;

    _manualStopRequested = true;
    _isListening = false;
    if (_speechAvailable) {
      await _speech.cancel();
    }
    if (!mounted) return;

    final hasConnection = await _connectivity.isConnected();
    if (!mounted) return;
    if (!hasConnection) {
      setState(() {
        _isProcessing = false;
        _isOffline = true;
        _serviceErrorMessage = null;
      });
      return;
    }

    _focusNode.unfocus();
    setState(() {
      _isListening = false;
      _soundLevel = 0.0;
      _isProcessing = true;
      _serviceErrorMessage = null;
    });

    try {
      final settings = Provider.of<SettingsProvider>(context, listen: false);
      final extractionResults = await _geminiService.parseVoiceExpense(
        text,
        monedaPrincipal: settings.monedaPrincipal,
      );

      if (!mounted) return;
      if (extractionResults.length > 1) {
        final queueProvider = Provider.of<ScanQueueProvider>(context, listen: false);
        final insertedIds = await queueProvider.enqueueReadyExtractionResults(extractionResults);
        if (!mounted) return;

        final navigator = Navigator.of(context);
        navigator.pop();
        navigator.push(
          MaterialPageRoute(
            builder: (context) => ReviewExpenseScreen(
              extractedData: extractionResults.first,
              queueItemId: insertedIds.first,
            ),
          ),
        );
      } else if (extractionResults.isNotEmpty) {
        final navigator = Navigator.of(context);
        navigator.pop();
        navigator.push(
          MaterialPageRoute(
            builder: (context) => ReviewExpenseScreen(
              extractedData: extractionResults.first,
            ),
          ),
        );
      }
    } on VoiceOfflineException catch (e) {
      debugPrint('VoiceExpenseSheet: Corte de red al procesar dictado: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _isOffline = true;
          _serviceErrorMessage = null;
        });
      }
    } on VoiceServiceException catch (e) {
      debugPrint('VoiceExpenseSheet: Error de servicio al procesar dictado: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _serviceErrorMessage = e.message;
        });
      }
    } catch (e) {
      debugPrint('VoiceExpenseSheet: Error inesperado al procesar dictado: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _serviceErrorMessage =
              'No pudimos procesar tu dictado en este momento. Intenta de nuevo o regístralo manualmente.';
        });
      }
    }
  }

  Widget _buildOfflineView(BuildContext context) {
    return Column(
      key: const ValueKey('voice_offline_column'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.cardLighter,
            border: Border.all(color: AppColors.border),
          ),
          child: const Icon(
            Icons.wifi_off_rounded,
            size: 26,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Dictar gasto necesita internet',
          key: Key('voice_offline_title'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Regístralo manualmente ahora o vuelve a intentar cuando tengas conexión.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('voice_offline_close_button'),
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  side: const BorderSide(color: AppColors.border),
                ),
                child: const Text(
                  'Cerrar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: ElevatedButton(
                key: const Key('voice_offline_manual_button'),
                onPressed: () => _openManualExpense(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.edit_outlined, size: 17, color: AppColors.textPrimary),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Escribir gasto',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMicStatusBar(bool hasText) {
    final bool isNoMic = _speechInitCompleted && !_speechAvailable;
    final bool isPreparing = !_speechInitCompleted && !_isListening && !_speechAvailable;

    late final Color badgeBg;
    Color? badgeBorder;
    late final IconData badgeIcon;
    late final Color badgeIconColor;
    late final String primaryLabel;
    late final String secondaryLabel;

    if (_isProcessing) {
      badgeBg = AppColors.primaryLight;
      badgeBorder = AppColors.primaryDark;
      badgeIcon = Icons.mic;
      badgeIconColor = AppColors.textPrimary;
      primaryLabel = 'Analizando tu gasto...';
      secondaryLabel = '';
    } else if (_isListening) {
      badgeBg = AppColors.primaryDark;
      badgeBorder = null;
      badgeIcon = Icons.mic;
      badgeIconColor = AppColors.textPrimary;
      primaryLabel = 'Escuchando...';
      secondaryLabel = ' · toca para pausar';
    } else if (isPreparing) {
      badgeBg = AppColors.surface;
      badgeBorder = AppColors.border;
      badgeIcon = Icons.mic_none_outlined;
      badgeIconColor = AppColors.textSecondary;
      primaryLabel = 'Preparando micrófono...';
      secondaryLabel = '';
    } else if (isNoMic) {
      badgeBg = AppColors.surface;
      badgeBorder = AppColors.border;
      badgeIcon = Icons.mic_off_outlined;
      badgeIconColor = AppColors.textSecondary;
      primaryLabel = 'Micrófono inactivo';
      secondaryLabel = ' · escribe abajo';
    } else {
      badgeBg = AppColors.surface;
      badgeBorder = AppColors.border;
      badgeIcon = Icons.mic_none_outlined;
      badgeIconColor = AppColors.textPrimary;
      primaryLabel = 'En pausa';
      secondaryLabel = hasText ? ' · edita o sigue dictando' : ' · toca para dictar';
    }

    final VoidCallback? onTapBar = _isProcessing
        ? null
        : (_isListening
            ? _stopListening
            : (_speechAvailable ? _startListening : null));

    const baseHeights = <double>[8, 15, 19, 13, 7];
    final List<double> barHeights;
    final Color barColor;
    if (_isListening) {
      final boost = _soundLevel * 6.0;
      barHeights = [
        (baseHeights[0] + boost * 0.6).clamp(5.0, 20.0),
        (baseHeights[1] + boost * 0.9).clamp(6.0, 22.0),
        (baseHeights[2] + boost).clamp(8.0, 22.0),
        (baseHeights[3] + boost * 0.85).clamp(6.0, 21.0),
        (baseHeights[4] + boost * 0.55).clamp(5.0, 19.0),
      ];
      barColor = AppColors.textPrimary;
    } else if (isNoMic) {
      barHeights = const [4, 4, 4, 4, 4];
      barColor = AppColors.trackBorder;
    } else {
      barHeights = const [5, 5, 5, 5, 5];
      barColor = AppColors.textMuted;
    }

    return Material(
      key: const Key('voice_mic_status_bar'),
      color: AppColors.cardLighter,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTapBar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: badgeBg,
                  border: badgeBorder != null ? Border.all(color: badgeBorder) : null,
                ),
                child: Icon(
                  badgeIcon,
                  size: 18,
                  color: badgeIconColor,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: primaryLabel,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (secondaryLabel.isNotEmpty)
                        TextSpan(
                          text: secondaryLabel,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.normal,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 22,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (int i = 0; i < barHeights.length; i++) ...[
                      if (i > 0) const SizedBox(width: 3),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 2.5,
                        height: barHeights[i],
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasText = _textCtrl.text.trim().isNotEmpty;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final serviceError = _serviceErrorMessage;
    final bool isNoMic = _speechInitCompleted && !_speechAvailable;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Material(
        key: const Key('sheet_surface_voice'),
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: _isOffline
                ? _buildOfflineView(context)
                : Column(
                    key: const ValueKey('voice_online_column'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Dictar gasto',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                                height: 1.2,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const Key('voice_close_button'),
                            onPressed: () => Navigator.pop(context),
                            tooltip: 'Cerrar',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 22,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Di el comercio, los productos, sus precios y cómo pagaste.',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                          height: 1.38,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildMicStatusBar(hasText),
                      if (serviceError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          key: const Key('voice_service_error_banner'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.errorTint,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.errorBorder),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 1),
                                child: Icon(
                                  Icons.error_outline_rounded,
                                  size: 18,
                                  color: AppColors.errorStrong,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  serviceError,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.errorStrong,
                                    fontWeight: FontWeight.w500,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: 'Tu gasto',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  TextSpan(
                                    text: ' · texto editable',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.normal,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (hasText && !_isProcessing)
                            InkWell(
                              key: const Key('voice_expense_clear_button'),
                              onTap: _clearText,
                              borderRadius: BorderRadius.circular(6),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                child: Text(
                                  'Limpiar',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        key: const Key('voice_expense_input_container'),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _focusNode.hasFocus ? AppColors.primaryDark : AppColors.border,
                            width: _focusNode.hasFocus ? 1.5 : 1.0,
                          ),
                        ),
                        child: TextField(
                          key: const Key('voice_expense_input_field'),
                          controller: _textCtrl,
                          focusNode: _focusNode,
                          readOnly: _isProcessing,
                          minLines: 3,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.done,
                          style: const TextStyle(
                            fontSize: 14.5,
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.normal,
                            height: 1.4,
                          ),
                          decoration: const InputDecoration(
                            hintText:
                                'Ej: "Compré en Newmarket medio kilo de cebolla a 2,31 dólares el kilo y un té a 1,85 dólares. Pagué en bolívares."',
                            hintStyle: TextStyle(
                              fontSize: 13.5,
                              color: AppColors.textMuted,
                              height: 1.4,
                            ),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.all(14),
                          ),
                          onChanged: (value) {
                            _committedText = value.trim();
                            _currentSegmentText = '';
                            _segmentFinalized = false;
                            setState(() {});
                          },
                          onTap: () {
                            if (_isListening) {
                              _stopListening();
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (serviceError != null)
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                key: const Key('voice_error_manual_button'),
                                onPressed: _isProcessing ? null : () => _openManualExpense(context),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 46),
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  side: const BorderSide(color: AppColors.border),
                                ),
                                child: const Text(
                                  'Escribir gasto',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ElevatedButton(
                                key: const Key('voice_expense_process_button'),
                                onPressed: (hasText && !_isProcessing) ? _processExpense : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: AppColors.textPrimary,
                                  disabledBackgroundColor:
                                      _isProcessing ? AppColors.primary : AppColors.cardLighter,
                                  disabledForegroundColor:
                                      _isProcessing ? AppColors.textPrimary : AppColors.textMuted,
                                  elevation: 0,
                                  minimumSize: const Size(0, 46),
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: _isProcessing
                                    ? const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Analizando...',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13.5,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : const Text(
                                        'Reintentar',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                key: const Key('voice_toggle_listening_button'),
                                onPressed: _isProcessing
                                    ? null
                                    : (_isListening
                                        ? _stopListening
                                        : (_speechAvailable
                                            ? _startListening
                                            : () => Navigator.pop(context))),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 46),
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  side: const BorderSide(color: AppColors.border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (_isListening) ...[
                                      const Icon(
                                        Icons.pause_rounded,
                                        size: 17,
                                        color: AppColors.textPrimary,
                                      ),
                                      const SizedBox(width: 6),
                                    ] else if (!isNoMic && _speechAvailable) ...[
                                      const Icon(
                                        Icons.mic_none_outlined,
                                        size: 17,
                                        color: AppColors.textPrimary,
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Flexible(
                                      child: Text(
                                        _isListening
                                            ? 'Pausar dictado'
                                            : (_speechAvailable ? 'Seguir dictando' : 'Cancelar'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: (_isListening || _speechAvailable)
                                              ? AppColors.textPrimary
                                              : AppColors.textSecondary,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ElevatedButton(
                                key: const Key('voice_expense_process_button'),
                                onPressed: (hasText && !_isProcessing) ? _processExpense : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: AppColors.textPrimary,
                                  disabledBackgroundColor:
                                      _isProcessing ? AppColors.primary : AppColors.cardLighter,
                                  disabledForegroundColor:
                                      _isProcessing ? AppColors.textPrimary : AppColors.textMuted,
                                  elevation: 0,
                                  minimumSize: const Size(0, 46),
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: _isProcessing
                                    ? const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Analizando...',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13.5,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              'Revisar gasto',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: 6),
                                          Icon(Icons.arrow_forward_rounded, size: 17),
                                        ],
                                      ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
