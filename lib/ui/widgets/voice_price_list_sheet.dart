import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../../core/constants/app_colors.dart';

/// Hoja inferior de dictado por voz (o texto pegado) para cargar precios al Radar (`RADAR-04 v2`).
/// Devuelve el texto listo para enviarse al Worker en modo `lista_precios`.
class VoicePriceListSheet extends StatefulWidget {
  const VoicePriceListSheet({super.key});

  static Future<String?> show(BuildContext context) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const VoicePriceListSheet(),
    );
  }

  @override
  State<VoicePriceListSheet> createState() => _VoicePriceListSheetState();
}

class _VoicePriceListSheetState extends State<VoicePriceListSheet>
    with WidgetsBindingObserver {
  final SpeechToText _speech = SpeechToText();
  final TextEditingController _textCtrl = TextEditingController();
  bool _speechAvailable = false;
  bool _isListening = false;
  String _committedText = '';
  String _currentSegmentText = '';
  String? _statusHint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAndStartListening();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _isListening) {
      _stopListeningSilently();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _speech.cancel();
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAndStartListening() async {
    try {
      final ok = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            _commitCurrentSegment();
            setState(() => _isListening = false);
          }
        },
        onError: (err) {
          debugPrint('VoicePriceListSheet speech error: ${err.errorMsg}');
          if (!mounted) return;
          _commitCurrentSegment();
          setState(() {
            _isListening = false;
            _statusHint = 'Micrófono en pausa · puedes seguir editando el texto';
          });
        },
      );
      if (!mounted) return;
      setState(() => _speechAvailable = ok);
      if (ok) {
        await _startListening();
      } else {
        setState(() {
          _statusHint = 'Escribe o pega una lista de precios para analizarla';
        });
      }
    } catch (e, stackTrace) {
      debugPrint('Error inicializando micrófono en VoicePriceListSheet: $e\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _speechAvailable = false;
        _statusHint = 'Escribe o pega una lista de precios para analizarla';
      });
    }
  }

  void _commitCurrentSegment() {
    final seg = _currentSegmentText.trim();
    if (seg.isEmpty) return;
    _committedText = _committedText.trim().isEmpty
        ? seg
        : '${_committedText.trim()} $seg';
    _currentSegmentText = '';
  }

  Future<void> _startListening() async {
    if (!_speechAvailable || _isListening) return;
    _committedText = _textCtrl.text.trim();
    _currentSegmentText = '';
    setState(() {
      _isListening = true;
      _statusHint = 'Escuchando... · texto editable';
    });
    try {
      await _speech.listen(
        localeId: 'es_VE',
        pauseFor: const Duration(seconds: 10),
        listenFor: const Duration(seconds: 60),
        onResult: (val) {
          if (!mounted || !_isListening) return;
          final words = val.recognizedWords.trim();
          if (words.isEmpty) return;
          _currentSegmentText = words;
          final combined = _committedText.isEmpty
              ? _currentSegmentText
              : '$_committedText $_currentSegmentText';
          _textCtrl.value = TextEditingValue(
            text: combined,
            selection: TextSelection.collapsed(offset: combined.length),
          );
          if (val.finalResult) {
            _commitCurrentSegment();
          }
          setState(() {});
        },
      );
    } catch (e, stackTrace) {
      debugPrint('Error iniciando dictado de precios: $e\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _statusHint = 'Micrófono en pausa · texto editable';
      });
    }
  }

  Future<void> _stopListeningSilently() async {
    _commitCurrentSegment();
    _isListening = false;
    try {
      await _speech.cancel();
    } catch (e) {
      debugPrint('Error deteniendo micrófono en VoicePriceListSheet: $e');
    }
    if (mounted) {
      setState(() {
        _statusHint = 'En pausa · texto editable';
      });
    }
  }

  Future<void> _submit() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return;
    await _stopListeningSilently();
    if (!mounted) return;
    Navigator.pop<String>(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final hasText = _textCtrl.text.trim().isNotEmpty;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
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
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.primaryDark),
                  ),
                  child: const Icon(
                    Icons.mic_none_outlined,
                    size: 18,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Dictar precios',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (_isListening)
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: const BoxDecoration(
                      color: AppColors.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                Expanded(
                  child: Text(
                    _statusHint ?? 'Ej. "En El Llano el pollo a 3.80 el kilo y el queso a 6 dólares"',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                if (hasText)
                  TextButton(
                    onPressed: () {
                      _committedText = '';
                      _currentSegmentText = '';
                      _textCtrl.clear();
                      setState(() {});
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Limpiar',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('voice_price_list_text_field'),
              controller: _textCtrl,
              cursorColor: AppColors.textPrimary,
              minLines: 3,
              maxLines: 5,
              onTap: () {
                if (_isListening) _stopListeningSilently();
              },
              onChanged: (v) {
                _committedText = v;
                setState(() {});
              },
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText:
                    'Dicta o pega precios (ej. "Carnicería El Llano: pollo 3.80/kg, huevos 4.20")...',
                hintStyle: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
                filled: true,
                fillColor: AppColors.surface,
                contentPadding: const EdgeInsets.all(12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: _isListening ? AppColors.primaryDark : AppColors.border,
                    width: _isListening ? 1.5 : 1,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: AppColors.primaryDark,
                    width: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (_speechAvailable) ...[
                  OutlinedButton.icon(
                    key: const Key('voice_price_list_mic_btn'),
                    onPressed: _isListening ? _stopListeningSilently : _startListening,
                    icon: Icon(
                      _isListening ? Icons.pause_rounded : Icons.mic_none_outlined,
                      size: 18,
                      color: AppColors.textPrimary,
                    ),
                    label: Text(
                      _isListening ? 'Pausar' : 'Dictar',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: ElevatedButton(
                    key: const Key('voice_price_list_submit_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor: AppColors.cardLighter,
                      disabledForegroundColor: AppColors.textMuted,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: hasText ? _submit : null,
                    child: const Text(
                      'Revisar precios →',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
