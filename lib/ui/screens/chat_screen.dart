import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/settings_provider.dart';
import '../../data/models/gasto_model.dart';
import '../../data/models/item_gasto_model.dart';
import '../../data/datasources/remote/gemini_service.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/models/shopping_item_model.dart';
import '../../data/repositories/shopping_list_repository.dart';
import '../../data/models/gemini_extraction_result.dart';
import '../../providers/scan_queue_provider.dart';
import '../../providers/chat_provider.dart';
import '../../providers/shopping_list_provider.dart';
import '../../services/ai_insight_service.dart';
import '../../services/ai_report_service.dart';
import '../../services/chat_context_builder.dart';
import '../../services/chat_expense_action_service.dart';
import '../../services/chat_signal_selector.dart';
import '../widgets/chat_expense_action_card.dart';
import '../widgets/voice_expense_sheet.dart';
import 'review_expense_screen.dart';

class ChatSuggestion {
  final String label;
  final IconData icon;
  const ChatSuggestion({required this.label, required this.icon});
}

const List<ChatSuggestion> kDefaultChatSuggestions = [
  ChatSuggestion(
    label: '¿Qué gastos pequeños están sumando más de lo que parece?',
    icon: Icons.search_rounded,
  ),
  ChatSuggestion(
    label: '¿Qué gastos podría reducir sin afectar lo esencial?',
    icon: Icons.content_cut_rounded,
  ),
  ChatSuggestion(
    label: '¿Qué productos o gastos me han subido de precio?',
    icon: Icons.trending_up_rounded,
  ),
];

class ChatScreen extends StatefulWidget {
  final bool showBackButton;
  final VoidCallback? onBack;
  final GeminiService? geminiService;
  final DatabaseHelper? dbHelper;
  final stt.SpeechToText? speechToText;
  final ChatProvider? chatProvider;
  final AiReportService? aiReportService;
  final String? initialPrompt;

  const ChatScreen({
    Key? key,
    this.showBackButton = false,
    this.onBack,
    this.geminiService,
    this.dbHelper,
    this.speechToText,
    this.chatProvider,
    this.aiReportService,
    this.initialPrompt,
  }) : super(key: key);

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  ChatProvider? _localChatProvider;
  ChatProvider? _boundChatProvider;
  bool _draftRestored = false;
  bool _initialPromptDispatched = false;
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  late final GeminiService _geminiService;
  late final DatabaseHelper _dbHelper;
  late final stt.SpeechToText _speech;
  late final AiReportService _aiReportService;
  bool _isListening = false;
  bool _hasDraftText = false;
  bool _speechAvailable = false;
  String? _spanishLocaleId;
  double _previousBottomInset = 0.0;
  bool _wasNearBottomBeforeKeyboard = true;
  String _committedSpeechText = '';
  String _currentSpeechSegment = '';
  bool _speechSegmentFinalized = false;
  bool _manualStopRequested = false;
  DateTime? _lastSpeechResultAt;

  ChatProvider _getChatProvider(BuildContext context) {
    if (widget.chatProvider != null) return widget.chatProvider!;
    try {
      return Provider.of<ChatProvider>(context, listen: false);
    } catch (_) {
      return _localChatProvider ??= ChatProvider();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _geminiService = widget.geminiService ?? GeminiService();
    _dbHelper = widget.dbHelper ?? DatabaseHelper.instance;
    _speech = widget.speechToText ?? stt.SpeechToText();
    _aiReportService = widget.aiReportService ?? AiReportService();
    _focusNode.addListener(_onFocusChange);
    _textCtrl.addListener(_onDraftTextChanged);
    _initSpeech();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scrollToBottom();
        if (!_maybeTriggerPendingInsightDeepDive()) {
          _maybeTriggerInitialPrompt();
        }
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = _getChatProvider(context);
    _boundChatProvider = provider;
    if (!_draftRestored) {
      _draftRestored = true;
      final savedDraft = provider.draftText;
      if (savedDraft.isNotEmpty && _textCtrl.text.isEmpty) {
        _hasDraftText = savedDraft.trim().isNotEmpty;
        _textCtrl.value = TextEditingValue(
          text: savedDraft,
          selection: TextSelection.collapsed(offset: savedDraft.length),
        );
      }
    }
  }

  void _onDraftTextChanged() {
    _boundChatProvider?.setDraftText(_textCtrl.text);
    final hasText = _textCtrl.text.trim().isNotEmpty;
    if (hasText != _hasDraftText && mounted) {
      setState(() => _hasDraftText = hasText);
    }
  }

  bool _maybeTriggerPendingInsightDeepDive() {
    if (!mounted) return false;
    final chatProvider = _getChatProvider(context);
    if (chatProvider.isLoading) return false;
    final pendingInsight = chatProvider.consumePendingInsightDeepDive();
    if (pendingInsight != null && pendingInsight.isNotEmpty) {
      _runInsightDeepDive(chatProvider, pendingInsight);
      return true;
    }
    return false;
  }

  void _maybeTriggerInitialPrompt() {
    if (!mounted || _initialPromptDispatched) return;
    final prompt = widget.initialPrompt?.trim();
    if (prompt == null || prompt.isEmpty) return;
    final chatProvider = _getChatProvider(context);
    if (chatProvider.isLoading) return;
    _initialPromptDispatched = true;
    _sendMessage(prompt);
  }

  ShoppingListProvider? _maybeShoppingListProvider(BuildContext context) {
    if (widget.dbHelper != null) return null;
    try {
      return Provider.of<ShoppingListProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  ShoppingListRepository get _shoppingListRepository =>
      ShoppingListRepository(dbHelper: _dbHelper);

  Future<List<ShoppingItemModel>> _loadShoppingItemsForChat() async {
    final shoppingProvider = _maybeShoppingListProvider(context);
    if (shoppingProvider != null) {
      await shoppingProvider.loadItems();
      return shoppingProvider.items;
    }
    return _shoppingListRepository.getAll();
  }

  Future<T> _withShoppingListProvider<T>(
    Future<T> Function(ShoppingListProvider provider) action,
  ) async {
    final existing = _maybeShoppingListProvider(context);
    if (existing != null) {
      return action(existing);
    }
    final temp = ShoppingListProvider(
      repository: _shoppingListRepository,
      autoLoad: false,
    );
    try {
      return await action(temp);
    } finally {
      temp.dispose();
    }
  }

  Future<void> _runInsightDeepDive(
    ChatProvider chatProvider,
    String insightText,
  ) async {
    chatProvider.setLoading(true);
    _scrollToBottom();

    try {
      final gastoProvider = Provider.of<GastoProvider?>(context, listen: false);
      final settings = Provider.of<SettingsProvider?>(context, listen: false);

      List<ShoppingItemModel> shoppingItems = const [];
      try {
        shoppingItems = await _loadShoppingItemsForChat();
      } catch (e) {
        debugPrint('ChatScreen: Lista de compras omitida en profundización: $e');
      }

      AiHiddenSignals? hiddenSignals;
      if (gastoProvider != null) {
        hiddenSignals = await AiInsightService.computeHiddenSignals(
          gastos: gastoProvider.gastos,
          selectedYear: gastoProvider.selectedYear,
          selectedMonth: gastoProvider.selectedMonth,
          totalMesUsd: gastoProvider.totalMesUsd,
          totalMesUsdt: gastoProvider.totalMesUsdt,
          dbHelper: _dbHelper,
        );
      }

      if (!mounted) return;

      final Map<String, dynamic> contextData = (gastoProvider != null && settings != null)
          ? _buildSemanticChatContext(
              gastoProvider: gastoProvider,
              settings: settings,
              shoppingItems: shoppingItems,
              selection: ChatSignalSelector.select(
                currentMessage: insightText,
                forceAllSignals: true,
                referenceYear: gastoProvider.selectedYear,
                referenceMonth: gastoProvider.selectedMonth,
              ),
              hiddenSignals: hiddenSignals,
            )
          : <String, dynamic>{
              'fecha_hoy': ChatContextBuilder.formatIsoDate(
                ChatContextBuilder.resolveVenezuelaDate(),
              ),
            };
      contextData['origen_consulta'] = 'insight_deep_dive';

      // Historial acotado por cantidad y tamaño; deja un cupo para la instrucción de profundización.
      final apiMessages = <Map<String, String>>[
        ...ChatProvider.buildApiHistory(
          chatProvider.messages,
          maxMessages: ChatProvider.maxApiMessages - 1,
        ),
        {
          'role': 'user',
          'text':
              'Profundiza en este análisis que acabas de mostrarme en Inicio: "$insightText". '
              'Háblame SIEMPRE en segunda persona (tú, tus compras, tu presupuesto); NUNCA hables en primera persona como si fueras yo. '
              'Si el análisis cierra con una pregunta sobre mis planes o decisiones personales, NO respondas por mí: muéstrame las cifras relevantes para ayudarme a decidir. '
              'Si cierra con una pregunta de análisis que sí puedes responder con los datos, respóndela directamente al comienzo. '
              'Explica el detalle con mis cifras reales del contexto (comercios, productos, fechas o comparativas), '
              'dame 1 o 2 recomendaciones concretas y cierra con una pregunta abierta para seguir conversando. '
              'No repitas el texto anterior palabra por palabra ni menciones recortar el IVA. '
              'Usa **negrita** solo en montos, porcentajes, productos o comercios clave.',
        },
      ];

      final responseMap = await _geminiService.chatWithAnalyst(
        messages: apiMessages,
        contextData: contextData,
      );

      if (!mounted) return;

      final String textResponse = (responseMap['text'] ?? '').toString().trim();
      if (textResponse.isNotEmpty) {
        chatProvider.addMessage({'role': 'assistant', 'text': textResponse});
      }
    } catch (e) {
      debugPrint('ChatScreen: Error ampliando análisis en vivo: $e');
      if (!mounted) return;
      chatProvider.addMessage({
        'role': 'assistant',
        'text':
            'No pude ampliar el análisis en vivo en este momento. Cuando tengas conexión, pregúntame lo que quieras sobre este punto.',
      });
    } finally {
      chatProvider.setLoading(false);
      if (mounted) {
        _scrollToBottom();
      }
    }
  }

  double _effectiveBottomInset(BuildContext context) {
    final mqInset = MediaQuery.of(context).viewInsets.bottom;
    if (mqInset > 0) return mqInset;
    final view = View.maybeOf(context);
    if (view != null && view.devicePixelRatio > 0) {
      return view.viewInsets.bottom / view.devicePixelRatio;
    }
    return 0.0;
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) {
      if (_isListening) {
        _stopListening();
      }
      if (mounted && _effectiveBottomInset(context) == 0) {
        _wasNearBottomBeforeKeyboard = _isNearBottom();
      }
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bottomInset = _effectiveBottomInset(context);
      if (bottomInset > 0 && _focusNode.hasFocus && _wasNearBottomBeforeKeyboard) {
        _scrollToBottomAnimated(durationMs: 250);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _stopListening();
    }
  }

  @override
  void dispose() {
    _boundChatProvider?.setDraftText(_textCtrl.text);
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.removeListener(_onFocusChange);
    _textCtrl.removeListener(_onDraftTextChanged);
    _focusNode.dispose();
    try {
      _speech.stop();
    } catch (_) {}
    _textCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _clearDraftText() {
    _textCtrl.clear();
    _boundChatProvider?.setDraftText('');
    _committedSpeechText = '';
    _currentSpeechSegment = '';
    _speechSegmentFinalized = false;
    _lastSpeechResultAt = null;
  }

  Future<void> _stopListening({bool cancel = false}) async {
    _manualStopRequested = true;
    _isListening = false;
    if (cancel) {
      _committedSpeechText = '';
      _currentSpeechSegment = '';
      _speechSegmentFinalized = false;
      _lastSpeechResultAt = null;
    } else {
      _committedSpeechText = _textCtrl.text.trim();
      _currentSpeechSegment = '';
      _speechSegmentFinalized = false;
    }
    if (mounted) {
      setState(() {});
    }
    try {
      if (cancel) {
        await _speech.cancel();
      } else {
        await _speech.stop();
      }
    } catch (e) {
      debugPrint('ChatScreen: Error deteniendo reconocimiento de voz: $e');
    }
  }

  Future<void> _initSpeech() async {
    try {
      _speechAvailable = await _speech.initialize(
        onError: (val) {
          if (!mounted) return;
          if (_currentSpeechSegment.isNotEmpty) {
            _committedSpeechText = VoiceExpenseSheet.joinSpeechParts(
              _committedSpeechText,
              _currentSpeechSegment,
            );
            _currentSpeechSegment = '';
            _speechSegmentFinalized = false;
          }
          setState(() => _isListening = false);
        },
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'listening' && !_manualStopRequested) {
            setState(() => _isListening = true);
          } else if (status == 'done' || status == 'notListening') {
            if (_currentSpeechSegment.isNotEmpty) {
              _committedSpeechText = VoiceExpenseSheet.joinSpeechParts(
                _committedSpeechText,
                _currentSpeechSegment,
              );
              _currentSpeechSegment = '';
              _speechSegmentFinalized = false;
            }
            setState(() => _isListening = false);
          }
        },
      );
      if (_speechAvailable) {
        final locales = await _speech.locales();
        for (final loc in locales) {
          if (loc.localeId.toLowerCase().startsWith('es')) {
            _spanishLocaleId = loc.localeId;
            break;
          }
        }
        _spanishLocaleId ??= 'es_ES';
      }
    } catch (e) {
      _speechAvailable = false;
    }
  }

  Future<void> _toggleListening() async {
    if (!_speechAvailable) {
      await _initSpeech();
      if (!mounted) return;
    }

    if (_isListening) {
      await _stopListening();
      return;
    } else {
      if (_speechAvailable) {
        _focusNode.unfocus();
        _manualStopRequested = false;
        _committedSpeechText = _textCtrl.text.trim();
        _currentSpeechSegment = '';
        _speechSegmentFinalized = false;
        _lastSpeechResultAt = null;
        if (mounted) setState(() => _isListening = true);
        try {
          await _speech.listen(
            localeId: _spanishLocaleId,
            onResult: (val) {
              if (!mounted || !_isListening || _manualStopRequested) return;
              final incoming = val.recognizedWords.trim();
              final now = DateTime.now();

              if (incoming.isEmpty) {
                if (val.finalResult && _currentSpeechSegment.isNotEmpty) {
                  _speechSegmentFinalized = true;
                }
                return;
              }

              final gap = _lastSpeechResultAt != null ? now.difference(_lastSpeechResultAt!) : null;
              if (_currentSpeechSegment.isNotEmpty &&
                  VoiceExpenseSheet.shouldCommitPreviousSpeechSegment(
                    _currentSpeechSegment,
                    incoming,
                    wasFinalized: _speechSegmentFinalized,
                    gap: gap,
                  )) {
                _committedSpeechText = VoiceExpenseSheet.joinSpeechParts(
                  _committedSpeechText,
                  _currentSpeechSegment,
                );
                _currentSpeechSegment = incoming;
                _speechSegmentFinalized = val.finalResult;
              } else {
                _currentSpeechSegment = incoming;
                if (val.finalResult) {
                  _speechSegmentFinalized = true;
                }
              }

              _lastSpeechResultAt = now;
              final combined = VoiceExpenseSheet.joinSpeechParts(
                _committedSpeechText,
                _currentSpeechSegment,
              );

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
          debugPrint('ChatScreen: Error iniciando reconocimiento de voz: $e');
          if (mounted) setState(() => _isListening = false);
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Reconocimiento de voz no disponible o sin permiso.', style: TextStyle(color: Colors.black)),
              backgroundColor: AppColors.warning,
              duration: Duration(seconds: 3),
            ),
          );
        }
      }
    }
  }

  bool _isNearBottom([double threshold = 200.0]) {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return (pos.maxScrollExtent - pos.pixels) <= threshold;
  }

  void _scrollToBottomAnimated({int durationMs = 250}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: Duration(milliseconds: durationMs),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  GeminiExtractionResult _prepararExtractionResult({
    required Map gastoData,
    required String rawUserText,
    required double tasaChat,
  }) {
    final double totalUsd = (gastoData['total_usd'] as num?)?.toDouble() ?? 0.0;
    final double montoOriginalArg = (gastoData['monto_original'] as num?)?.toDouble() ?? 0.0;
    final String comercio = gastoData['comercio']?.toString().trim().isNotEmpty == true
        ? gastoData['comercio'].toString().trim()
        : 'General';
    final String fecha = GeminiService.resolveSpokenExpenseDate(
      rawUserText,
      gastoData['fecha'],
    );
    final String categoria = AppConstants.normalizarCategoria(gastoData['categoria']?.toString().trim() ?? 'Otros');
    final String monedaArg = gastoData['moneda']?.toString() ?? '';
    String monedaGasto = AppConstants.normalizarMoneda(
      monedaArg.isNotEmpty ? monedaArg : null,
      fallback: AppConstants.detectarMonedaDeTexto(rawUserText, fallback: 'USD'),
    );

    double totalOrigVal;
    if (monedaGasto == 'VES') {
      totalOrigVal = montoOriginalArg > 0 ? montoOriginalArg : (totalUsd > 0 && totalUsd != montoOriginalArg ? totalUsd : (totalUsd * tasaChat));
    } else {
      totalOrigVal = montoOriginalArg > 0 ? montoOriginalArg : totalUsd;
    }

    final List itemsList = gastoData['items'] as List? ?? [];
    final List<Map> validItems = itemsList.whereType<Map>().toList();
    final List<ItemGastoModel> itemsGasto = validItems.map((item) {
      final double cant = (item['cantidad'] as num?)?.toDouble() ?? 1.0;
      final String desc = item['descripcion']?.toString() ?? 'Artículo';
      final num? rawPrecio = item['precio_unitario'] as num?;
      final double precioUnit = rawPrecio != null
          ? rawPrecio.toDouble()
          : (validItems.length == 1 && !AppConstants.isOtrosArticulosMarker(desc)
              ? (cant > 0 ? totalOrigVal / cant : totalOrigVal)
              : 0.0);
      final String catItemRaw = item['categoria']?.toString().trim() ?? categoria;
      return ItemGastoModel(
        descripcion: desc,
        cantidad: cant,
        precioUnitario: (precioUnit * 100).round(),
        total: (precioUnit * cant * 100).round(),
        categoria: AppConstants.normalizarCategoria(catItemRaw),
      );
    }).toList();

    if (itemsGasto.isEmpty) {
      itemsGasto.add(ItemGastoModel(
        descripcion: 'Compra en $comercio',
        cantidad: 1.0,
        precioUnitario: (totalOrigVal * 100).round(),
        total: (totalOrigVal * 100).round(),
        categoria: categoria,
      ));
    }

    final textLower = rawUserText.toLowerCase();
    final bool isBinancePay = textLower.contains('binance pay');
    final bool hasExplicitDivisa = textLower.contains('efectivo') ||
        textLower.contains('billete') ||
        textLower.contains('cash') ||
        textLower.contains('zelle') ||
        textLower.contains('wally') ||
        textLower.contains('zinli') ||
        textLower.contains('paypal') ||
        textLower.contains('divisa');

    if (isBinancePay) {
      monedaGasto = 'USDT';
    }

    final String? metodoArg = gastoData['metodo_liquidacion']?.toString() ?? gastoData['metodoLiquidacion']?.toString();
    String? metodoLiquidacion = (metodoArg != null && ['BS_BCV', 'BS_USDT', 'DIVISA'].contains(metodoArg.toUpperCase()))
        ? metodoArg.toUpperCase()
        : null;

    if (monedaGasto == 'USDT' || monedaGasto == 'VES') {
      metodoLiquidacion = null;
    } else if (monedaGasto == 'USD' || monedaGasto == 'EUR') {
      if (metodoLiquidacion == 'DIVISA' && !hasExplicitDivisa) {
        metodoLiquidacion = 'BS_BCV';
      }
      if (metodoLiquidacion == null) {
        if (hasExplicitDivisa) {
          metodoLiquidacion = 'DIVISA';
        } else if (textLower.contains('bcv') ||
            textLower.contains('banco central') ||
            textLower.contains('oficial') ||
            textLower.contains('pago movil') ||
            textLower.contains('pago móvil') ||
            textLower.contains('punto') ||
            textLower.contains('debito') ||
            textLower.contains('débito') ||
            textLower.contains('biopago') ||
            textLower.contains('en bolivares') ||
            textLower.contains('en bolívares') ||
            textLower.contains('en bs')) {
          metodoLiquidacion = 'BS_BCV';
        } else if (textLower.contains('paralelo') ||
            textLower.contains('usdt') ||
            textLower.contains('binance') ||
            textLower.contains('p2p')) {
          metodoLiquidacion = 'BS_USDT';
        } else {
          metodoLiquidacion = 'BS_BCV';
        }
      }
    }

    if (monedaGasto == 'EUR' && metodoLiquidacion == 'BS_USDT') {
      metodoLiquidacion = 'BS_BCV';
    }

    return GeminiExtractionResult(
      comercio: comercio,
      fecha: fecha,
      moneda: monedaGasto,
      totalOriginal: totalOrigVal,
      tasaCambioDetectada: tasaChat > 0 ? tasaChat : null,
      impuestoIva: 0.0,
      items: itemsGasto,
      metodoLiquidacion: metodoLiquidacion,
    );
  }

  Map<String, dynamic> _buildSemanticChatContext({
    required GastoProvider gastoProvider,
    required SettingsProvider settings,
    required List<ShoppingItemModel> shoppingItems,
    required ChatSignalSelection selection,
    AiHiddenSignals? hiddenSignals,
    Map<String, dynamic>? referencedMonthSummary,
    Map<String, dynamic>? historicalRangeSummary,
    Map<String, dynamic>? prevMonthComparisonOverride,
    List<Map<String, dynamic>>? expenseCandidates,
  }) {
    CommitmentsProvider? commitmentsProvider;
    try {
      commitmentsProvider = Provider.of<CommitmentsProvider>(context, listen: false);
    } on ProviderNotFoundException {
      commitmentsProvider = null;
    }

    return ChatContextBuilder.buildSemanticChatContext(
      gastos: gastoProvider.gastos,
      selectedYear: gastoProvider.selectedYear,
      selectedMonth: gastoProvider.selectedMonth,
      totalMesUsd: gastoProvider.totalMesUsd,
      totalMesUsdt: gastoProvider.totalMesUsdt,
      totalMesVes: gastoProvider.totalMesVes,
      tasaCambioVesUsd: settings.tasaCambioVesUsd,
      tasaCambioVesEur: settings.tasaCambioVesEur,
      tasaCambioVesUsdt: settings.tasaCambioVesUsdt,
      presupuestoGeneral: gastoProvider.presupuestoGeneral,
      metaAhorro: gastoProvider.metaAhorro,
      monedaPresupuesto: gastoProvider.monedaPresupuesto,
      monedaPrincipal: settings.monedaPrincipal,
      presupuestosPorCategoria: gastoProvider.presupuestosPorCategoria,
      savingsSnapshot: gastoProvider.savingsSnapshot,
      shoppingItems: shoppingItems,
      selection: selection,
      hiddenSignalsJson:
          (hiddenSignals != null && hiddenSignals.hasAnySignal)
              ? hiddenSignals.toJson()
              : null,
      referencedMonthSummary: referencedMonthSummary,
      historicalRangeSummary: historicalRangeSummary,
      prevMonthComparisonOverride: prevMonthComparisonOverride,
      expenseCandidates: expenseCandidates,
      compromisosPorVenirMes: ChatContextBuilder.buildCommitmentsAiSummary(
        commitmentsProvider?.resumen,
        monedaLente: settings.monedaPrincipal,
      ),
    );
  }

  Future<List<GastoModel>> _loadMonthGastosForChat(
    GastoProvider gastoProvider,
    int year,
    int month,
  ) async {
    if (year == gastoProvider.selectedYear &&
        month == gastoProvider.selectedMonth) {
      return gastoProvider.gastos;
    }
    try {
      return await _dbHelper.getGastosByMonth(year, month);
    } catch (e) {
      debugPrint('ChatScreen: Error cargando historial $year-$month: $e');
      return const [];
    }
  }

  String? _findPreviousUserMessage(List<Map<String, dynamic>> messages) {
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i]['role'] == 'user') {
        final txt = messages[i]['text']?.toString().trim();
        if (txt != null && txt.isNotEmpty) return txt;
      }
    }
    return null;
  }

  Future<void> _sendMessage([String? textOverride]) async {
    final text = (textOverride ?? _textCtrl.text).trim();
    if (text.isEmpty) return;

    if (_isListening || _speech.isListening) {
      await _stopListening(cancel: true);
      if (!mounted) return;
    }

    final chatProvider = _getChatProvider(context);
    final previousUserMessage = _findPreviousUserMessage(chatProvider.messages);
    chatProvider.addMessage({'role': 'user', 'text': text});
    if (textOverride == null) {
      _textCtrl.clear();
      chatProvider.setDraftText('');
      _committedSpeechText = '';
      _currentSpeechSegment = '';
      _speechSegmentFinalized = false;
      _lastSpeechResultAt = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isListening && _textCtrl.text.isNotEmpty) {
          _textCtrl.clear();
          chatProvider.setDraftText('');
        }
      });
    }
    chatProvider.setLoading(true);
    _scrollToBottom();

    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      final settings = Provider.of<SettingsProvider>(context, listen: false);
      final shoppingItems = await _loadShoppingItemsForChat();
      if (!mounted) return;

      final knownProducts = <String>{};
      for (final g in gastoProvider.gastos) {
        for (final item in g.items) {
          final desc = item.descripcion.trim();
          if (desc.isNotEmpty && !DatabaseHelper.isTaxItem(desc)) {
            knownProducts.add(desc);
          }
        }
      }

      final selection = ChatSignalSelector.select(
        currentMessage: text,
        previousUserMessage: previousUserMessage,
        activeInsightContext: chatProvider.lastDeepDivedInsight,
        knownProductNames: knownProducts,
        referenceYear: gastoProvider.selectedYear,
        referenceMonth: gastoProvider.selectedMonth,
      );

      Map<String, dynamic>? referencedMonthSummary;
      Map<String, dynamic>? historicalRangeSummary;
      Map<String, dynamic>? prevMonthComparisonOverride;

      final historyReq = selection.historyRequest;
      if (historyReq != null && historyReq.targets.isNotEmpty) {
        if (historyReq.kind == 'single_month') {
          final target = historyReq.targets.first;
          final targetGastos = await _loadMonthGastosForChat(
            gastoProvider,
            target.year,
            target.month,
          );
          if (!mounted) return;
          referencedMonthSummary = ChatContextBuilder.buildSingleMonthSummary(
            year: target.year,
            month: target.month,
            gastos: targetGastos,
          );
          if (historyReq.includeComparisonToCurrent) {
            prevMonthComparisonOverride =
                ChatContextBuilder.buildAlwaysOnPrevMonthComparison(
              selectedYear: gastoProvider.selectedYear,
              selectedMonth: gastoProvider.selectedMonth,
              currentGastos: gastoProvider.gastos,
              prevMonthGastos: targetGastos,
            );
          }
        } else {
          final monthsData = <MapEntry<ChatHistoryTarget, List<GastoModel>>>[];
          for (final target in historyReq.targets) {
            final targetGastos = await _loadMonthGastosForChat(
              gastoProvider,
              target.year,
              target.month,
            );
            if (!mounted) return;
            monthsData.add(MapEntry(target, targetGastos));
          }
          historicalRangeSummary =
              ChatContextBuilder.buildMultiMonthRangeSummary(
            label: historyReq.label,
            monthsData: monthsData,
          );
        }
      } else if (selection.includePrevMonthComparison) {
        final prevYear = gastoProvider.selectedMonth == 1
            ? gastoProvider.selectedYear - 1
            : gastoProvider.selectedYear;
        final prevMonth = gastoProvider.selectedMonth == 1
            ? 12
            : gastoProvider.selectedMonth - 1;
        final prevGastos = await _loadMonthGastosForChat(
          gastoProvider,
          prevYear,
          prevMonth,
        );
        if (!mounted) return;
        referencedMonthSummary = ChatContextBuilder.buildSingleMonthSummary(
          year: prevYear,
          month: prevMonth,
          gastos: prevGastos,
        );
        prevMonthComparisonOverride =
            ChatContextBuilder.buildAlwaysOnPrevMonthComparison(
          selectedYear: gastoProvider.selectedYear,
          selectedMonth: gastoProvider.selectedMonth,
          currentGastos: gastoProvider.gastos,
          prevMonthGastos: prevGastos,
        );
      }

      AiHiddenSignals? hiddenSignals;
      final bool needHiddenPrev = selection.includePrevMonthComparison &&
          prevMonthComparisonOverride == null;
      if (selection.includeAntExpenses ||
          needHiddenPrev ||
          selection.includePriceFindings) {
        hiddenSignals = await AiInsightService.computeHiddenSignals(
          gastos: gastoProvider.gastos,
          selectedYear: gastoProvider.selectedYear,
          selectedMonth: gastoProvider.selectedMonth,
          totalMesUsd: gastoProvider.totalMesUsd,
          totalMesUsdt: gastoProvider.totalMesUsdt,
          dbHelper: _dbHelper,
          includeAntExpenses: selection.includeAntExpenses,
          includePrevMonthComparison: needHiddenPrev,
          includePriceFindings: selection.includePriceFindings,
        );
        if (!mounted) return;
      }

      List<GastoModel> expenseCandidatePool = const [];
      List<Map<String, dynamic>>? serializedExpenseCandidates;
      if (selection.includeExpenseCandidates) {
        final rawPool = <GastoModel>[...gastoProvider.gastos];
        final loadedMonths = <String>{
          '${gastoProvider.selectedYear}-${gastoProvider.selectedMonth}',
        };

        // Incluir meses mencionados explícitamente (ej. "en noviembre")
        if (historyReq != null) {
          for (final target in historyReq.targets.take(3)) {
            final key = '${target.year}-${target.month}';
            if (loadedMonths.add(key)) {
              final targetList = await _loadMonthGastosForChat(
                gastoProvider,
                target.year,
                target.month,
              );
              if (!mounted) return;
              rawPool.addAll(targetList);
            }
          }
        }

        // Incluir siempre el mes anterior al seleccionado (~60 días de cobertura)
        final prevY = gastoProvider.selectedMonth == 1
            ? gastoProvider.selectedYear - 1
            : gastoProvider.selectedYear;
        final prevM = gastoProvider.selectedMonth == 1
            ? 12
            : gastoProvider.selectedMonth - 1;
        if (loadedMonths.add('$prevY-$prevM')) {
          final prevList = await _loadMonthGastosForChat(
            gastoProvider,
            prevY,
            prevM,
          );
          if (!mounted) return;
          rawPool.addAll(prevList);
        }

        expenseCandidatePool = ChatExpenseActionService.selectCandidates(
          pool: rawPool,
          userMessage: text,
        );
        if (expenseCandidatePool.isNotEmpty) {
          serializedExpenseCandidates =
              ChatExpenseActionService.serializeCandidatesForPrompt(
            expenseCandidatePool,
          );
        }
      }

      final contextData = _buildSemanticChatContext(
        gastoProvider: gastoProvider,
        settings: settings,
        shoppingItems: shoppingItems,
        selection: selection,
        hiddenSignals: hiddenSignals,
        referencedMonthSummary: referencedMonthSummary,
        historicalRangeSummary: historicalRangeSummary,
        prevMonthComparisonOverride: prevMonthComparisonOverride,
        expenseCandidates: serializedExpenseCandidates,
      );

      // Historial acotado: hasta 20 mensajes o ~8.000 caracteres, para que la IA recuerde la conversación.
      final chatMessages = ChatProvider.buildApiHistory(chatProvider.messages);

      final responseMap = await _geminiService.chatWithAnalyst(
        messages: chatMessages,
        contextData: contextData,
      );

      if (!mounted) return;

      if (responseMap.containsKey('functionCall')) {
        final call = responseMap['functionCall'] as Map;
        final callName = call['name'];

        if (callName == 'registrar_gasto') {
          final args = call['args'] as Map;
          final List gastosList = args['gastos'] as List? ?? [];
          final settings = Provider.of<SettingsProvider>(context, listen: false);
          final double tasaChat = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0;

          final List<GeminiExtractionResult> extractions = [];
          if (gastosList.isNotEmpty) {
            for (final g in gastosList) {
              if (g is Map) {
                extractions.add(_prepararExtractionResult(
                  gastoData: g,
                  rawUserText: text,
                  tasaChat: tasaChat,
                ));
              }
            }
          } else {
            final double totalUsd = (args['total_usd'] as num?)?.toDouble() ?? 0.0;
            final userText = text.toLowerCase();
            final bool hasExplicitNumber = RegExp(r'\d+').hasMatch(userText);
            final bool hasExpenseKeyword = userText.contains('gast') || userText.contains('compr') || userText.contains('pagu') || userText.contains('cost');

            if (totalUsd <= 0 || (!hasExplicitNumber && !hasExpenseKeyword)) {
              if (!mounted) return;
              if (hasExpenseKeyword) {
                final String comercio = args['comercio']?.toString().trim() ?? '';
                final List items = args['items'] as List? ?? [];
                final String itemDesc = items.isNotEmpty && items.first is Map && items.first['descripcion'] != null
                    ? items.first['descripcion'].toString().trim()
                    : 'tu compra';
                final String comStr = (comercio.isNotEmpty && comercio != 'Varios' && comercio != 'Compra general')
                    ? ' en $comercio'
                    : '';
                chatProvider.addMessage({
                  'role': 'assistant',
                  'text': 'Entendido, antes de registrar $itemDesc$comStr, dime: ¿cuánto te costó en total?',
                });
              } else {
                chatProvider.addMessage({
                  'role': 'assistant',
                  'text': '¿Deseas agregarlo a tu lista de compras o registrarlo como un gasto realizado?',
                });
              }
              return;
            }

            extractions.add(_prepararExtractionResult(
              gastoData: args,
              rawUserText: text,
              tasaChat: tasaChat,
            ));
          }

          if (extractions.isEmpty) {
            if (!mounted) return;
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'No se pudieron extraer los datos del gasto. Intenta indicando monto y comercio.',
            });
            return;
          }

          int? firstQueueId;
          if (extractions.length > 1) {
            try {
              final queueProvider = Provider.of<ScanQueueProvider>(context, listen: false);
              final insertedIds = await queueProvider.enqueueReadyExtractionResults(extractions);
              if (insertedIds.isNotEmpty) {
                firstQueueId = insertedIds.first;
              }
            } catch (_) {}
          }

          final firstExtraction = extractions.first;
          final montoFormateado = CurrencyFormatter.formatAmount(firstExtraction.totalOriginal, firstExtraction.moneda);
          final count = extractions.length;
          final msgText = count > 1
              ? 'He preparado $count compras para tu revisión: ${extractions.map((e) => '"${e.comercio}" (${CurrencyFormatter.formatAmount(e.totalOriginal, e.moneda)})').join(', ')}. Confírmalas a continuación para guardarlas.'
              : 'He preparado tu compra en "${firstExtraction.comercio}" por $montoFormateado. Revísala y confírmala para guardarla.';

          if (!mounted) return;
          chatProvider.addMessage({
            'role': 'assistant',
            'text': msgText,
            'extractionResult': firstExtraction,
            'queueItemId': firstQueueId,
          });
          return;
        } else if (callName == 'agregar_items_lista_compras') {
          final args = call['args'] as Map;
          final List nombres = args['nombres'] ?? (args['nombre'] != null ? [args['nombre']] : []);
          final agregados = await _withShoppingListProvider(
            (provider) => provider.addItemsByNames(nombres),
          );
          if (!mounted) return;
          if (agregados.isNotEmpty) {
            final plural = agregados.length == 1 ? 'producto' : 'productos';
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'Anoté $plural en tu lista de compras: ${agregados.join(", ")}.',
            });
          } else {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'No se especificaron productos para agregar a la lista.',
            });
          }
        } else if (callName == 'modificar_item_lista_compras') {
          final args = call['args'] as Map;
          final String nombreActual = (args['nombre_actual'] ?? args['nombre'] ?? '').toString().trim().toLowerCase();
          final String nuevoNombre = (args['nuevo_nombre'] ?? '').toString().trim();
          final anteriorNombre = await _withShoppingListProvider(
            (provider) => provider.renameItemByMatch(nombreActual, nuevoNombre),
          );
          if (!mounted) return;
          if (anteriorNombre != null) {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'Cambié "$anteriorNombre" por "$nuevoNombre" en tu lista de compras.',
            });
          } else {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'No encontré ningún producto que coincida con "$nombreActual" en tu lista de compras.',
            });
          }
        } else if (callName == 'eliminar_items_lista_compras') {
          final args = call['args'] as Map;
          final List nombres = args['nombres'] ?? (args['nombre'] != null ? [args['nombre']] : []);
          final eliminados = await _withShoppingListProvider(
            (provider) => provider.deleteItemsByNames(nombres),
          );
          if (!mounted) return;
          if (eliminados.isNotEmpty) {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'Eliminé de tu lista de compras: ${eliminados.join(", ")}.',
            });
          } else {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'No encontré los productos solicitados en tu lista de compras.',
            });
          }
        } else if (callName == 'marcar_items_lista_compras') {
          final args = call['args'] as Map;
          final List nombres = args['nombres'] ?? (args['nombre'] != null ? [args['nombre']] : []);
          final bool comprado = args['comprado'] ?? true;
          final modificados = await _withShoppingListProvider(
            (provider) => provider.setItemsPurchasedByNames(nombres, comprado),
          );
          if (!mounted) return;
          final estado = comprado ? 'comprado(s)' : 'pendiente(s)';
          if (modificados.isNotEmpty) {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'Marqué como $estado: ${modificados.join(", ")}.',
            });
          } else {
            chatProvider.addMessage({
              'role': 'assistant',
              'text': 'No encontré los productos solicitados en tu lista de compras.',
            });
          }
        } else if (callName == 'proponer_edicion_gasto' ||
            callName == 'proponer_borrado_gasto') {
          final args = call['args'] as Map? ?? const {};
          final effectivePool = expenseCandidatePool.isNotEmpty
              ? expenseCandidatePool
              : gastoProvider.gastos;
          final proposal = ChatExpenseActionService.buildProposalFromFunctionCall(
            callName: callName.toString(),
            args: args,
            candidatesPool: effectivePool,
            rawUserText: text,
          );
          if (!mounted) return;
          if (proposal == null) {
            chatProvider.addMessage({
              'role': 'assistant',
              'text':
                  'No encontré ese gasto en el período revisado. Puedes buscarlo directamente en la pestaña "Gastos".',
            });
          } else {
            final String introText;
            if (proposal.status == ChatExpenseActionStatus.selecting) {
              final verb = proposal.kind == ChatExpenseActionKind.delete
                  ? 'eliminar'
                  : 'editar';
              introText =
                  'Encontré ${proposal.candidates.length} gastos que coinciden. Toca el que quieres $verb:';
            } else if (proposal.kind == ChatExpenseActionKind.delete) {
              introText = '¿Confirmas que deseas eliminar este gasto?';
            } else if (proposal.requiresFullReview) {
              introText =
                  'Encontré tu compra en **${proposal.targetGasto!.comercio}**. Este ajuste requiere abrir la ventana de edición:';
            } else {
              introText =
                  'Encontré tu compra en **${proposal.targetGasto!.comercio}**. Revisa el cambio antes de aplicarlo:';
            }
            chatProvider.addMessage({
              'role': 'assistant',
              'text': introText,
              'expenseActionProposal': proposal,
            });
          }
        }
      } else {
        final String textResponse = responseMap['text'] ?? '';
        if (!mounted) return;
        chatProvider.addMessage({'role': 'assistant', 'text': textResponse});
      }
    } catch (e) {
      if (!mounted) return;
      final cleanError = e.toString().replaceFirst('Exception: ', '').trim();
      chatProvider.addMessage({'role': 'assistant', 'text': cleanError});
    } finally {
      chatProvider.setLoading(false);
      if (mounted) {
        _scrollToBottom();
      }
    }
  }

  Widget _buildFormattedMessage(String text, Color textColor) {
    final List<TextSpan> spans = [];
    final RegExp regex = RegExp(r'\*\*(.+?)\*\*|\*(?!\s)(.+?)(?<!\s)\*', dotAll: true);
    int lastMatchEnd = 0;

    for (final Match match in regex.allMatches(text)) {
      if (match.start > lastMatchEnd) {
        final plain = text.substring(lastMatchEnd, match.start).replaceAll('**', '');
        if (plain.isNotEmpty) {
          spans.add(TextSpan(
            text: plain,
            style: TextStyle(color: textColor, fontSize: 14),
          ));
        }
      }
      final boldText = match.group(1);
      final italicText = match.group(2);
      if (boldText != null) {
        spans.add(TextSpan(
          text: boldText.replaceAll('**', ''),
          style: TextStyle(
            color: textColor,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ));
      } else if (italicText != null) {
        spans.add(TextSpan(
          text: italicText,
          style: TextStyle(
            color: textColor,
            fontStyle: FontStyle.italic,
            fontSize: 14,
          ),
        ));
      }
      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < text.length) {
      final tail = text.substring(lastMatchEnd).replaceAll('**', '');
      if (tail.isNotEmpty) {
        spans.add(TextSpan(
          text: tail,
          style: TextStyle(color: textColor, fontSize: 14),
        ));
      }
    }

    return Text.rich(
      TextSpan(children: spans),
    );
  }

  Future<GastoModel?> _fetchLatestGasto(GastoModel gasto) async {
    try {
      if (gasto.uuid.trim().isNotEmpty) {
        final byUuid = await _dbHelper.getGastoByUuid(gasto.uuid);
        if (byUuid != null) return byUuid;
      }
      if (gasto.id != null) {
        return await _dbHelper.getGastoById(gasto.id!);
      }
    } catch (e) {
      debugPrint('ChatScreen: Error leyendo gasto actualizado: $e');
    }
    return null;
  }

  void _showAi12SnackBar(String text, {VoidCallback? onUndo}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (onUndo != null) ...[
              const SizedBox(width: 8),
              InkWell(
                key: const Key('chat_ai12_undo_btn'),
                onTap: () {
                  messenger.hideCurrentSnackBar();
                  onUndo();
                },
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.undo_rounded, size: 15, color: Colors.black87),
                      SizedBox(width: 4),
                      Text(
                        'Deshacer',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        backgroundColor: AppColors.primary,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  void _handleSelectExpenseCandidate(
    ChatProvider chatProvider,
    int msgIndex,
    GastoModel picked,
  ) {
    if (msgIndex < 0 || msgIndex >= chatProvider.messages.length) return;
    final msg = Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
    final oldProposal = msg['expenseActionProposal'];
    if (oldProposal is! ChatExpenseActionProposal) return;

    final nextProposal = ChatExpenseActionService.buildProposalForTarget(
      kind: oldProposal.kind,
      target: picked,
      patch: oldProposal.patch,
    );
    msg['expenseActionProposal'] = nextProposal;
    if (nextProposal.kind == ChatExpenseActionKind.delete) {
      msg['text'] = '¿Confirmas que deseas eliminar este gasto?';
    } else if (nextProposal.requiresFullReview) {
      msg['text'] =
          'Encontré tu compra en **${picked.comercio}**. Este ajuste requiere abrir la ventana de edición:';
    } else {
      msg['text'] =
          'Encontré tu compra en **${picked.comercio}**. Revisa el cambio antes de aplicarlo:';
    }
    chatProvider.updateMessageAt(msgIndex, msg);
  }

  Future<void> _handleApplyExpenseEdit(
    ChatProvider chatProvider,
    int msgIndex,
  ) async {
    if (msgIndex < 0 || msgIndex >= chatProvider.messages.length) return;
    final msg = Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
    final proposal = msg['expenseActionProposal'];
    if (proposal is! ChatExpenseActionProposal ||
        proposal.status != ChatExpenseActionStatus.pending ||
        proposal.targetGasto == null ||
        proposal.updatedGastoPreview == null) {
      return;
    }

    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final current = await _fetchLatestGasto(proposal.targetGasto!);
    if (!mounted) return;

    if (!ChatExpenseActionService.isStillFresh(
      current,
      proposal.expectedVersionToken,
    )) {
      msg['expenseActionProposal'] = proposal.copyWith(
        status: ChatExpenseActionStatus.staleBlocked,
      );
      chatProvider.updateMessageAt(msgIndex, msg);
      return;
    }

    final beforeSnapshot = current!;
    final updated = ChatExpenseActionService.buildUpdatedGasto(
      beforeSnapshot,
      proposal.patch,
    );
    final ok = await gastoProvider.actualizarGasto(updated.gasto, updated.items);
    if (!mounted) return;

    if (!ok) {
      _showAi12SnackBar('No pude actualizar el gasto. Intenta de nuevo.');
      return;
    }

    msg['expenseActionProposal'] = proposal.copyWith(
      status: ChatExpenseActionStatus.applied,
      targetGasto: beforeSnapshot,
      updatedGastoPreview: updated.gasto,
      updatedItemsPreview: updated.items,
      undoBeforeGasto: beforeSnapshot,
    );
    chatProvider.updateMessageAt(msgIndex, msg);

    final amountStr = CurrencyFormatter.formatAmount(
      updated.gasto.totalOriginalDisplay,
      updated.gasto.moneda,
    );
    _showAi12SnackBar(
      'Gasto actualizado: ${updated.gasto.comercio} ($amountStr)',
      onUndo: () async {
        final reverted = await gastoProvider.actualizarGasto(
          beforeSnapshot,
          beforeSnapshot.items,
        );
        if (!mounted || !reverted) return;
        if (msgIndex < chatProvider.messages.length) {
          final currentMsg =
              Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
          final p = currentMsg['expenseActionProposal'];
          if (p is ChatExpenseActionProposal) {
            final latestAfterUndo = await _fetchLatestGasto(beforeSnapshot);
            currentMsg['expenseActionProposal'] = p.copyWith(
              status: ChatExpenseActionStatus.pending,
              targetGasto: latestAfterUndo ?? beforeSnapshot,
              expectedVersionToken: ChatExpenseActionService.versionTokenFor(
                latestAfterUndo ?? beforeSnapshot,
              ),
            );
            chatProvider.updateMessageAt(msgIndex, currentMsg);
          }
        }
        _showAi12SnackBar('Edición revertida.');
      },
    );
  }

  Future<void> _handleConfirmExpenseDelete(
    ChatProvider chatProvider,
    int msgIndex,
  ) async {
    if (msgIndex < 0 || msgIndex >= chatProvider.messages.length) return;
    final msg = Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
    final proposal = msg['expenseActionProposal'];
    if (proposal is! ChatExpenseActionProposal ||
        proposal.status != ChatExpenseActionStatus.pending ||
        proposal.targetGasto == null) {
      return;
    }

    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final current = await _fetchLatestGasto(proposal.targetGasto!);
    if (!mounted) return;

    if (!ChatExpenseActionService.isStillFresh(
          current,
          proposal.expectedVersionToken,
        ) ||
        current?.id == null) {
      msg['expenseActionProposal'] = proposal.copyWith(
        status: ChatExpenseActionStatus.staleBlocked,
      );
      chatProvider.updateMessageAt(msgIndex, msg);
      return;
    }

    final deletedId = current!.id!;
    final deletedComercio = current.comercio;
    final ok = await gastoProvider.eliminarGasto(deletedId);
    if (!mounted) return;

    if (!ok) {
      _showAi12SnackBar('No pude eliminar el gasto. Intenta de nuevo.');
      return;
    }

    msg['expenseActionProposal'] = proposal.copyWith(
      status: ChatExpenseActionStatus.deleted,
    );
    chatProvider.updateMessageAt(msgIndex, msg);

    _showAi12SnackBar(
      'Gasto eliminado: $deletedComercio',
      onUndo: () async {
        final restored = await gastoProvider.restaurarGasto(deletedId);
        if (!mounted || !restored) return;
        if (msgIndex < chatProvider.messages.length) {
          final currentMsg =
              Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
          final p = currentMsg['expenseActionProposal'];
          if (p is ChatExpenseActionProposal) {
            final latestAfterUndo = await _fetchLatestGasto(current);
            currentMsg['expenseActionProposal'] = p.copyWith(
              status: ChatExpenseActionStatus.pending,
              targetGasto: latestAfterUndo ?? current,
              expectedVersionToken: ChatExpenseActionService.versionTokenFor(
                latestAfterUndo ?? current,
              ),
            );
            chatProvider.updateMessageAt(msgIndex, currentMsg);
          }
        }
        _showAi12SnackBar('Gasto restaurado.');
      },
    );
  }

  void _handleCancelExpenseAction(ChatProvider chatProvider, int msgIndex) {
    if (msgIndex < 0 || msgIndex >= chatProvider.messages.length) return;
    final msg = Map<String, dynamic>.from(chatProvider.messages[msgIndex]);
    final proposal = msg['expenseActionProposal'];
    if (proposal is! ChatExpenseActionProposal) return;

    msg['expenseActionProposal'] = proposal.copyWith(
      status: ChatExpenseActionStatus.cancelled,
    );
    chatProvider.updateMessageAt(msgIndex, msg);
  }

  Future<void> _handleOpenExpenseFromChat(GastoModel fallbackGasto) async {
    _stopListening();
    final latest = await _fetchLatestGasto(fallbackGasto);
    if (!mounted) return;
    if (latest == null) {
      _showAi12SnackBar('Este gasto ya no existe en tu historial.');
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReviewExpenseScreen(existingGasto: latest),
      ),
    );
  }

  void _copiarMensajeChat(BuildContext context, String rawText) {
    final cleanText = AiInsightService.stripMarkdownForCopy(rawText);
    if (cleanText.isEmpty) return;
    Clipboard.setData(ClipboardData(text: cleanText));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text(
          'Mensaje copiado al portapapeles',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
        ),
        backgroundColor: AppColors.primary,
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _mostrarDialogoReporteIA(BuildContext context, String textoRespuesta) async {
    String motivo = AiReportService.motivos.first;
    final comentarioCtrl = TextEditingController();
    bool enviando = false;
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.flag_outlined, color: AppColors.textPrimary, size: 22),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Reportar respuesta',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '¿Qué tiene de malo esta respuesta? Tu reporte nos ayuda a mejorar el asistente.',
                    style: TextStyle(fontSize: 14, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AiReportService.motivos.map((opcion) {
                      final selected = motivo == opcion;
                      return ChoiceChip(
                        key: Key('chat_report_reason_$opcion'),
                        label: Text(
                          opcion,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        selected: selected,
                        showCheckmark: false,
                        backgroundColor: AppColors.surface,
                        selectedColor: AppColors.surface,
                        disabledColor: AppColors.cardLighter,
                        surfaceTintColor: Colors.transparent,
                        side: BorderSide(
                          color: selected ? AppColors.primaryDark : AppColors.border,
                          width: selected ? 2.0 : 1.0,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        onSelected: enviando
                            ? null
                            : (_) => setDialogState(() => motivo = opcion),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('chat_report_comment_field'),
                    controller: comentarioCtrl,
                    enabled: !enviando,
                    maxLength: 300,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Comentario (opcional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 14),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      error!,
                      key: const Key('chat_report_error_text'),
                      style: const TextStyle(fontSize: 13, color: AppColors.error),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: enviando ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
              ),
              ElevatedButton(
                key: const Key('chat_report_submit_button'),
                onPressed: enviando
                    ? null
                    : () async {
                        setDialogState(() {
                          enviando = true;
                          error = null;
                        });
                        try {
                          await _aiReportService.enviar(
                            textoRespuesta: textoRespuesta,
                            motivo: motivo,
                            comentario: comentarioCtrl.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Gracias por tu reporte. Lo revisaremos para mejorar el asistente.',
                                style: TextStyle(color: Colors.black),
                              ),
                              backgroundColor: AppColors.primary,
                              duration: Duration(seconds: 3),
                            ),
                          );
                        } on AiReportException catch (e) {
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            enviando = false;
                            error = e.message;
                          });
                        } catch (e) {
                          debugPrint('ChatScreen: error inesperado al reportar respuesta');
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            enviando = false;
                            error = 'No pudimos enviar tu reporte. Intenta de nuevo.';
                          });
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                  elevation: 0,
                ),
                child: enviando
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.textPrimary,
                        ),
                      )
                    : const Text('Enviar reporte'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _mostrarDialogoReiniciar(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.restart_alt, color: AppColors.textPrimary, size: 22),
            SizedBox(width: 8),
            Text('¿Reiniciar conversación?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Text(
          'Se borrará el historial actual del chat y no podrás recuperar la conversación anterior. ¿Deseas empezar de nuevo?',
          style: TextStyle(fontSize: 14, color: AppColors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          ElevatedButton(
            key: const Key('chat_confirm_reset_button'),
            onPressed: () {
              Navigator.pop(ctx);
              _textCtrl.clear();
              _getChatProvider(context).clearConversation();
              _scrollToBottom();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.textPrimary,
              elevation: 0,
            ),
            child: const Text('Reiniciar', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatProvider = widget.chatProvider ?? () {
      try {
        return Provider.of<ChatProvider>(context);
      } catch (_) {
        return _localChatProvider ??= ChatProvider();
      }
    }();

    return AnimatedBuilder(
      animation: chatProvider,
      builder: (context, _) {
        final messages = chatProvider.messages;
        final isLoading = chatProvider.isLoading;
        final bottomInset = _effectiveBottomInset(context);
        final isKeyboardOpen = bottomInset > 0;
        final showInitialSuggestions = !isLoading &&
            !isKeyboardOpen &&
            messages.length == 1 &&
            (messages.first['text'] ?? '') == ChatProvider.initialGreeting;

        if (bottomInset > _previousBottomInset && _wasNearBottomBeforeKeyboard && _focusNode.hasFocus) {
          _scrollToBottomAnimated(durationMs: 250);
        } else if (bottomInset == 0 && _previousBottomInset > 0) {
          _wasNearBottomBeforeKeyboard = _isNearBottom();
        }
        _previousBottomInset = bottomInset;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Asistente IA'),
            leading: widget.showBackButton
                ? IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () {
                      _stopListening();
                      if (widget.onBack != null) {
                        widget.onBack!();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                  )
                : null,
            actions: [
              IconButton(
                key: const Key('chat_reset_conversation_button'),
                icon: const Icon(Icons.restart_alt, size: 24),
                tooltip: 'Reiniciar conversación',
                onPressed: () => _mostrarDialogoReiniciar(context),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is ScrollStartNotification || notification is ScrollUpdateNotification) {
                      if (_isListening) {
                        _stopListening();
                      }
                    }
                    if (notification is ScrollEndNotification || notification is ScrollUpdateNotification) {
                      if (_effectiveBottomInset(context) == 0) {
                        _wasNearBottomBeforeKeyboard = _isNearBottom();
                      }
                    }
                    return false;
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _focusNode.unfocus();
                      if (_isListening) {
                        _stopListening();
                      }
                    },
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: messages.length + (showInitialSuggestions ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (showInitialSuggestions && index == messages.length) {
                          return _buildInitialSuggestionsBlock(isLoading);
                        }
                        final msg = messages[index];
                    final isUser = msg['role'] == 'user';
                    final esSaludoInicial = index == 0 &&
                        (msg['text'] ?? '') == ChatProvider.initialGreeting;
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.85,
                        ),
                        decoration: BoxDecoration(
                          color: isUser ? AppColors.primary : AppColors.card,
                          borderRadius: BorderRadius.circular(16),
                          border: isUser ? null : Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              onLongPress: () => _copiarMensajeChat(context, (msg['text'] ?? '').toString()),
                              child: _buildFormattedMessage(
                                msg['text'] ?? '',
                                AppColors.textPrimary,
                              ),
                            ),
                            if (msg['expenseActionProposal'] != null &&
                                msg['expenseActionProposal']
                                    is ChatExpenseActionProposal) ...[
                              ChatExpenseActionCard(
                                proposal: msg['expenseActionProposal']
                                    as ChatExpenseActionProposal,
                                onSelectCandidate: (picked) =>
                                    _handleSelectExpenseCandidate(
                                  chatProvider,
                                  index,
                                  picked,
                                ),
                                onApplyEdit: () => _handleApplyExpenseEdit(
                                  chatProvider,
                                  index,
                                ),
                                onConfirmDelete: () =>
                                    _handleConfirmExpenseDelete(
                                  chatProvider,
                                  index,
                                ),
                                onOpenExpense: () {
                                  final p = msg['expenseActionProposal']
                                      as ChatExpenseActionProposal;
                                  final g = p.targetGasto;
                                  if (g != null) {
                                    _handleOpenExpenseFromChat(g);
                                  }
                                },
                                onCancel: () => _handleCancelExpenseAction(
                                  chatProvider,
                                  index,
                                ),
                              ),
                            ] else if (msg['extractionResult'] != null && msg['extractionResult'] is GeminiExtractionResult) ...[
                              const SizedBox(height: 8),
                              ElevatedButton.icon(
                                key: const Key('chat_review_expense_button'),
                                onPressed: () {
                                  _stopListening();
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => ReviewExpenseScreen(
                                        extractedData: msg['extractionResult'] as GeminiExtractionResult,
                                        queueItemId: msg['queueItemId'] as int?,
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.rate_review_outlined, size: 18, color: Colors.black),
                                label: const Text(
                                  'Revisar y Guardar compra',
                                  style: TextStyle(
                                    color: Colors.black,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.black,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ] else if (msg['gasto'] != null && msg['gasto'] is GastoModel) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                key: const Key('chat_edit_expense_button'),
                                onPressed: () {
                                  _stopListening();
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => ReviewExpenseScreen(
                                        existingGasto: msg['gasto'] as GastoModel,
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.edit_note, size: 18, color: AppColors.textPrimary),
                                label: const Text(
                                  'Ver / Editar gasto',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  side: const BorderSide(color: AppColors.border),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ],
                            if (!isUser) ...[
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: Wrap(
                                  spacing: 12,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    InkWell(
                                      key: Key('chat_copy_message_btn_$index'),
                                      onTap: () => _copiarMensajeChat(context, (msg['text'] ?? '').toString()),
                                      borderRadius: BorderRadius.circular(8),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.copy_outlined, size: 12, color: AppColors.textSecondary),
                                            SizedBox(width: 4),
                                            Text(
                                              'Copiar',
                                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (!esSaludoInicial)
                                      InkWell(
                                        key: Key('chat_report_button_$index'),
                                        onTap: () => _mostrarDialogoReporteIA(
                                          context,
                                          (msg['text'] ?? '').toString(),
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.outlined_flag, size: 12, color: AppColors.textSecondary),
                                              SizedBox(width: 4),
                                              Text(
                                                'Reportar respuesta',
                                                style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          if (isLoading)
            const Padding(
              key: Key('chat_loading_indicator'),
              padding: EdgeInsets.all(8.0),
              child: CircularProgressIndicator(),
            ),
          _buildInputComposer(
            isLoading: isLoading,
            isKeyboardOpen: isKeyboardOpen,
          ),
        ],
      ),
    );
      },
    );
  }

  Widget _buildInitialSuggestionsBlock(bool isLoading) {
    return Container(
      key: const Key('chat_suggestions_container'),
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'Prueba preguntando:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          for (int i = 0; i < kDefaultChatSuggestions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Material(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: isLoading ? AppColors.divider : AppColors.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('chat_suggestion_chip_$i'),
                onTap: isLoading ? null : () => _sendMessage(kDefaultChatSuggestions[i].label),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: AppColors.primaryLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.primaryDark, width: 1),
                        ),
                        child: Icon(
                          kDefaultChatSuggestions[i].icon,
                          size: 16,
                          color: isLoading ? AppColors.textMuted : AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          kDefaultChatSuggestions[i].label,
                          style: TextStyle(
                            color: isLoading ? AppColors.textMuted : AppColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInputComposer({
    required bool isLoading,
    required bool isKeyboardOpen,
  }) {
    final bool hasText = _hasDraftText || _textCtrl.text.trim().isNotEmpty;
    final bool showDualActions = _isListening || hasText;
    final bool showInlineClear = hasText && !_isListening && !isLoading;

    final String primaryMode;
    final IconData primaryIcon;
    final String primaryTooltip;
    final Color primaryBg;
    final Color primaryFg;
    final VoidCallback? primaryOnTap;

    if (!showDualActions) {
      if (isLoading) {
        primaryMode = 'disabled_mic';
        primaryIcon = Icons.mic_none;
        primaryTooltip = 'Cargando...';
        primaryBg = AppColors.cardLighter;
        primaryFg = AppColors.textMuted;
        primaryOnTap = null;
      } else {
        primaryMode = 'mic';
        primaryIcon = Icons.mic_none;
        primaryTooltip = 'Hablar por micrófono';
        primaryBg = AppColors.primary;
        primaryFg = AppColors.textPrimary;
        primaryOnTap = _toggleListening;
      }
    } else if (isLoading) {
      primaryMode = 'disabled_send';
      primaryIcon = Icons.send;
      primaryTooltip = 'Cargando...';
      primaryBg = AppColors.cardLighter;
      primaryFg = AppColors.textMuted;
      primaryOnTap = null;
    } else if (hasText) {
      primaryMode = 'send';
      primaryIcon = Icons.send;
      primaryTooltip = 'Enviar mensaje';
      primaryBg = AppColors.primary;
      primaryFg = AppColors.textPrimary;
      primaryOnTap = _sendMessage;
    } else {
      primaryMode = 'send_disabled';
      primaryIcon = Icons.send;
      primaryTooltip = 'Enviar mensaje';
      primaryBg = AppColors.cardLighter;
      primaryFg = AppColors.textMuted;
      primaryOnTap = null;
    }

    final String voiceToggleMode = _isListening ? 'pause' : 'resume_mic';
    final IconData voiceToggleIcon = _isListening ? Icons.pause_rounded : Icons.mic_none;
    final String voiceToggleTooltip = _isListening ? 'Pausar micrófono' : 'Seguir dictando';
    const Color voiceToggleBg = AppColors.cardLighter;
    final Color voiceToggleBorder = _isListening ? AppColors.trackBorder : AppColors.border;
    final Color voiceToggleFg = isLoading ? AppColors.textMuted : AppColors.textPrimary;
    final VoidCallback? voiceToggleOnTap = isLoading ? null : _toggleListening;

    final double bottomPadding = isKeyboardOpen
        ? 10
        : (widget.onBack != null ? 22 : 12);

    return Container(
      key: const Key('chat_input_bar_container'),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: 12,
            right: 12,
            top: 12,
            bottom: bottomPadding,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
          Expanded(
            key: const Key('chat_input_textfield_expanded'),
            child: TextField(
              key: const Key('chat_input_textfield'),
              controller: _textCtrl,
              focusNode: _focusNode,
              minLines: 1,
              maxLines: 5,
              style: const TextStyle(
                fontSize: 14,
                height: 1.35,
                color: AppColors.textPrimary,
              ),
              textAlignVertical: TextAlignVertical.center,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              onTap: () {
                if (_isListening) {
                  _stopListening();
                }
                final currentInset = _effectiveBottomInset(context);
                if (currentInset == 0) {
                  _wasNearBottomBeforeKeyboard = _isNearBottom();
                } else if (_isNearBottom()) {
                  _scrollToBottomAnimated(durationMs: 250);
                }
              },
              onChanged: (_) {
                if (_isListening) {
                  _stopListening();
                }
              },
              decoration: InputDecoration(
                constraints: const BoxConstraints(minHeight: 44),
                hintText: _isListening ? 'Escuchando...' : 'Pregunta o pídeme algo...',
                hintStyle: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 14,
                  height: 1.35,
                ),
                filled: true,
                fillColor: AppColors.cardLighter,
                isDense: true,
                contentPadding: EdgeInsets.only(
                  left: _isListening ? 4 : 14,
                  right: showInlineClear ? 4 : 14,
                  top: 12,
                  bottom: 12,
                ),
                prefixIcon: _isListening
                    ? const Padding(
                        key: Key('chat_listening_indicator'),
                        padding: EdgeInsets.only(left: 12, right: 6),
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: _PulsingRecordingDot(),
                        ),
                      )
                    : null,
                prefixIconConstraints: const BoxConstraints(minWidth: 26, minHeight: 44),
                suffixIcon: showInlineClear
                    ? Tooltip(
                        message: 'Limpiar texto',
                        child: Material(
                          color: Colors.transparent,
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const Key('chat_clear_draft_button'),
                            onTap: _clearDraftText,
                            child: const SizedBox(
                              width: 32,
                              height: 32,
                              child: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      )
                    : null,
                suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 44),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide(
                    color: _isListening ? AppColors.primaryDark : AppColors.border,
                    width: _isListening ? 1.5 : 1.0,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide(
                    color: _isListening ? AppColors.primaryDark : AppColors.border,
                    width: _isListening ? 1.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: const BorderSide(
                    color: AppColors.primaryDark,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          if (showDualActions) ...[
            const SizedBox(key: Key('chat_voice_toggle_spacer'), width: 6),
            Tooltip(
              key: const Key('chat_voice_toggle_slot'),
              message: voiceToggleTooltip,
              child: Material(
                color: voiceToggleBg,
                shape: CircleBorder(
                  side: BorderSide(color: voiceToggleBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('chat_voice_toggle_button'),
                  onTap: voiceToggleOnTap,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale: anim,
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: Icon(
                        voiceToggleIcon,
                        key: ValueKey<String>(voiceToggleMode),
                        color: voiceToggleFg,
                        size: 21,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          SizedBox(
            key: const Key('chat_primary_action_spacer'),
            width: showDualActions ? 6 : 8,
          ),
          Tooltip(
            key: const Key('chat_primary_action_slot'),
            message: primaryTooltip,
            child: Material(
              color: primaryBg,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('chat_dynamic_action_button'),
                onTap: primaryOnTap,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (child, anim) => ScaleTransition(
                      scale: anim,
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: Icon(
                      primaryIcon,
                      key: ValueKey<String>(primaryMode),
                      color: primaryFg,
                      size: 21,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
        ),
      ),
    );
  }
}

class _PulsingRecordingDot extends StatefulWidget {
  const _PulsingRecordingDot();

  @override
  State<_PulsingRecordingDot> createState() => _PulsingRecordingDotState();
}

class _PulsingRecordingDotState extends State<_PulsingRecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    )..repeat(reverse: true);
    _scale = Tween<double>(begin: 0.78, end: 1.18).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      child: Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: AppColors.error,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

