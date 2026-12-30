import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/habitos_provider.dart';
import '../../providers/scan_queue_provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../data/models/gemini_extraction_result.dart';
import '../../services/notification_service.dart';
import '../../services/quick_capture_intent_service.dart';
import '../../services/scan_review_gate.dart';
import '../../services/document_scanner_service.dart';
import '../../services/sync_coordinator.dart';
import '../../services/sync_service.dart';
import '../../services/update_service.dart';
import '../../services/review_prompt_service.dart';
import 'dashboard_screen.dart';
import 'expense_history_screen.dart';
import 'analysis_screen.dart';
import 'more_screen.dart';
import 'chat_screen.dart';
import 'review_expense_screen.dart'; // Para agregar manual
import '../../data/models/item_gasto_model.dart';
import '../../providers/settings_provider.dart';
import '../widgets/voice_expense_sheet.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({Key? key}) : super(key: key);

  static void showAddMenu(BuildContext context) => _MainScreenState.mostrarMenuAgregar(context);

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _CustomCenterDockedFabLocation extends FloatingActionButtonLocation {
  const _CustomCenterDockedFabLocation();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final double fabX = (scaffoldGeometry.scaffoldSize.width - scaffoldGeometry.floatingActionButtonSize.width) / 2.0;
    
    // El centerDocked normal centra el botón exactamente en el borde (50% arriba, 50% abajo).
    // Si bajamos el botón un 25% de su propio tamaño, quedará un 25% por encima del borde y 75% por debajo.
    final double defaultY = scaffoldGeometry.contentBottom - (scaffoldGeometry.floatingActionButtonSize.height / 2.0);
    final double fabY = defaultY + (scaffoldGeometry.floatingActionButtonSize.height * 0.25);
    
    return Offset(fabX, fabY);
  }
}

class _FadeIndexedStack extends StatefulWidget {
  final int index;
  final List<Widget> children;

  const _FadeIndexedStack({
    Key? key,
    required this.index,
    required this.children,
  }) : super(key: key);

  @override
  State<_FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<_FadeIndexedStack> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.index;
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 150));
    _animation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();
  }

  @override
  void didUpdateWidget(_FadeIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != _currentIndex) {
      _currentIndex = widget.index;
      _controller.reset();
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: IndexedStack(
        index: _currentIndex,
        children: widget.children,
      ),
    );
  }
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  int _currentIndex = 0;
  bool _showingChat = false;
  int _chatOriginIndex = 0;
  final GlobalKey<MoreScreenState> _moreScreenKey = GlobalKey<MoreScreenState>();
  final GlobalKey<ExpenseHistoryScreenState> _expenseHistoryKey = GlobalKey<ExpenseHistoryScreenState>();
  DateTime? _lastBackPressTime;
  Timer? _reviewPromptTimer;
  ScanQueueProvider? _scanQueueProvider;
  bool _isHandlingAutoOpen = false;

  void _cancelScanAutoOpen() {
    _scanQueueProvider?.cancelAutoOpen();
  }

  void _onScanQueueChanged() {
    if (!mounted || _isHandlingAutoOpen || _isHandlingAction || _isHandlingQuickCapture) return;
    final queue = _scanQueueProvider;
    if (queue == null || queue.pendingAutoOpenItem == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumePendingAutoOpen());
    });
  }

  Future<void> _consumePendingAutoOpen() async {
    if (!mounted || _isHandlingAutoOpen || _isHandlingAction || _isHandlingQuickCapture) return;
    final queue = _scanQueueProvider;
    if (queue == null || queue.pendingAutoOpenItem == null) return;

    final route = ModalRoute.of(context);
    final bool isRouteCurrent = route != null && route.isCurrent;
    final bool isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final bool isMoreSubViewOpen =
        _currentIndex == 3 && (_moreScreenKey.currentState?.isSubViewOpen ?? false);
    final bool isSearching =
        _currentIndex == 1 && (_expenseHistoryKey.currentState?.isSearching ?? false);

    final item = queue.takePendingAutoOpenItem();
    if (item == null) return;

    if (_showingChat || !isRouteCurrent || isKeyboardOpen || isMoreSubViewOpen || isSearching) {
      queue.notifyReadyWithoutAutoOpen();
      return;
    }

    _isHandlingAutoOpen = true;
    _cancelReviewPromptTimer();
    try {
      HapticFeedback.lightImpact();
      final opened = await openScanQueueItemForReview(
        context: context,
        scanQueue: queue,
        item: item,
        origin: ScanReviewOrigin.autoOpen,
      );
      if (!opened) {
        queue.notifyReadyWithoutAutoOpen();
      }
    } finally {
      _isHandlingAutoOpen = false;
    }
  }

  void _cancelReviewPromptTimer() {
    _reviewPromptTimer?.cancel();
    _reviewPromptTimer = null;
  }

  void _scheduleReviewPromptCheck() {
    _cancelReviewPromptTimer();
    if (!mounted || _currentIndex != 0 || _showingChat) return;
    _reviewPromptTimer = Timer(const Duration(seconds: 2), _ejecutarChequeoResena);
  }

  void _ejecutarChequeoResena() {
    if (!mounted || _currentIndex != 0 || _showingChat || _isHandlingAction || _isHandlingQuickCapture) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    if (MediaQuery.of(context).viewInsets.bottom > 0) return;

    try {
      final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
      if (scanQueue.lastError != null) {
        ReviewPromptService.instance.recordSessionFriction();
        return;
      }
      if (scanQueue.isProcessing || scanQueue.pendingCount > 0 || scanQueue.readyItems.isNotEmpty) {
        return;
      }
    } catch (e) {
      debugPrint('MainScreen: no se pudo leer ScanQueueProvider para chequeo de resena: $e');
      return;
    }

    unawaited(ReviewPromptService.instance.maybeRequestReview());
  }

  void _openChat({int fromIndex = 0}) {
    _cancelReviewPromptTimer();
    _cancelScanAutoOpen();
    setState(() {
      _chatOriginIndex = fromIndex;
      _showingChat = true;
    });
  }

  void _closeChat() {
    setState(() {
      _showingChat = false;
      _currentIndex = _chatOriginIndex;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.instance.pendingActionNotifier.addListener(_drainLaunchActions);
    NotificationService.instance.selectedPayloadNotifier.addListener(_drainLaunchActions);
    QuickCaptureIntentService.instance.pendingEventNotifier.addListener(_drainQuickCaptureEvents);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inicializarServiciosSegundoPlano();
      _drainLaunchActions();
      unawaited(_inicializarCapturaRapida());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final queue = Provider.of<ScanQueueProvider>(context, listen: false);
    if (!identical(_scanQueueProvider, queue)) {
      _scanQueueProvider?.removeListener(_onScanQueueChanged);
      _scanQueueProvider = queue;
      _scanQueueProvider!.setAppInForeground(true);
      _scanQueueProvider!.addListener(_onScanQueueChanged);
    }
  }

  /// Inicialización desacoplada en segundo plano tras el primer renderizado de UI.
  Future<void> _inicializarServiciosSegundoPlano() async {
    // 1. Captura de intenciones: inicializar sin solicitar permisos bloqueantes
    unawaited(ReviewPromptService.instance.recordAppSession());
    try {
      await NotificationService.instance.initialize(requestPermission: false);
    } catch (e) {
      debugPrint('MainScreen: Error inicializando notificaciones locales: $e');
    }

    // 2. Suscripciones diferidas y reprogramación de recordatorios
    try {
      await NotificationService.instance.initializeFirebaseMessaging();
      await NotificationService.instance.recordActivityAndReschedule();
    } catch (e) {
      debugPrint('MainScreen: Error configurando FCM o reprogramando recordatorio: $e');
    }

    // 3. Restauración silenciosa de sesión y autenticación en 2.º plano
    if (Firebase.apps.isNotEmpty) {
      try {
        if (FirebaseAuth.instance.currentUser == null) {
          final syncService = SyncService();
          final user = await syncService.intentarLoginSilencioso().timeout(
            const Duration(seconds: 10),
            onTimeout: () => null,
          );
          if (user == null && FirebaseAuth.instance.currentUser == null) {
            await FirebaseAuth.instance.signInAnonymously();
          }
        }
      } catch (e) {
        debugPrint('MainScreen: Error en autenticación de segundo plano: $e');
      }
    }

    // 4. Sincronización en segundo plano centralizada en SyncCoordinator
    try {
      SyncCoordinator.instance.request(SyncTrigger.arranque);
    } catch (e) {
      debugPrint('MainScreen: Error en arranque de SyncCoordinator: $e');
    }

    // 5. Verificación silenciosa de nueva versión disponible (REL-04, aviso único no bloqueante)
    final updateService = UpdateService();
    bool hasPendingUpdate = false;
    try {
      final updateInfo = await updateService.checkForUpdate() ?? await updateService.getCachedUpdateInfo();
      if (updateInfo != null && updateInfo.hasUpdate) {
        hasPendingUpdate = true;
        ReviewPromptService.instance.setHasPendingUpdate(true);
      } else {
        ReviewPromptService.instance.setHasPendingUpdate(false);
      }
      if (updateInfo != null &&
          updateInfo.hasUpdate &&
          mounted &&
          !(await updateService.isBannerDismissed(updateInfo.version, updateInfo.buildNumber))) {
        await updateService.dismissBanner(updateInfo.version, updateInfo.buildNumber);
        if (mounted) {
          final messenger = ScaffoldMessenger.of(context);
          bool updateTapped = false;
          messenger.showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nueva versión v${updateInfo.version} disponible en Google Play.',
                      style: const TextStyle(color: Colors.black),
                    ),
                  ),
                  InkWell(
                    key: const Key('snackbar_update_now'),
                    onTap: () {
                      if (updateTapped) return;
                      updateTapped = true;
                      messenger.hideCurrentSnackBar();
                      UpdateService.openDownloadUrl(updateInfo.apkUrl);
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        'Actualizar',
                        style: TextStyle(
                          color: Colors.black87,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              backgroundColor: AppColors.primary,
              duration: const Duration(seconds: 6),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('MainScreen: Error verificando actualización: $e');
    } finally {
      updateService.dispose();
    }

    if (!hasPendingUpdate && mounted) {
      _scheduleReviewPromptCheck();
    }
  }

  bool _isHandlingAction = false;
  bool _isHandlingQuickCapture = false;

  Future<void> _inicializarCapturaRapida() async {
    try {
      await QuickCaptureIntentService.instance.initialize();
    } catch (e) {
      debugPrint('MainScreen: Error inicializando captura rapida: $e');
    }
    if (mounted) {
      await _drainQuickCaptureEvents();
    }
  }

  Future<void> _drainQuickCaptureEvents() async {
    if (!mounted || _isHandlingQuickCapture) return;
    final event = QuickCaptureIntentService.instance.takeNextEvent();
    if (event == null) return;

    _isHandlingQuickCapture = true;
    _cancelReviewPromptTimer();
    _dismissFabHint();

    try {
      if (_bloquearSiHayReemplazoPendiente(context)) {
        return;
      }

      switch (event.kind) {
        case QuickCaptureActionKind.scanCamera:
          if (_showingChat && mounted) {
            setState(() => _showingChat = false);
          }
          await escanearFacturaConCamara(context);
          break;
        case QuickCaptureActionKind.voiceDictation:
          if (_showingChat && mounted) {
            setState(() => _showingChat = false);
          }
          abrirDictadoVoz(context);
          break;
        case QuickCaptureActionKind.sharedImages:
          await _encolarImagenesCompartidas(event.imagePaths);
          break;
      }
    } finally {
      _isHandlingQuickCapture = false;
      if (mounted && QuickCaptureIntentService.instance.hasPendingEvents) {
        unawaited(_drainQuickCaptureEvents());
      }
    }
  }

  Future<void> _encolarImagenesCompartidas(List<String> imagePaths) async {
    if (imagePaths.isEmpty || !mounted) return;
    final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
    try {
      await scanQueue.ready.timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('MainScreen: Tiempo de espera agotado esperando a ScanQueueProvider.ready (share): $e');
    }
    if (!mounted) return;

    scanQueue.setAppInForeground(true);
    int addedCount = 0;
    if (imagePaths.length == 1) {
      final ok = await scanQueue.enqueue(imagePaths.first);
      addedCount = ok ? 1 : 0;
    } else {
      addedCount = await scanQueue.enqueueMultiple(imagePaths);
    }
    if (!mounted) return;

    HapticFeedback.mediumImpact();
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    if (addedCount > 0) {
      unawaited(
        ScanReviewGateRegistry.instance.onScanEnqueued(
          context,
          batchCount: addedCount,
        ),
      );
      final message = addedCount == 1
          ? 'Comprobante agregado a la cola de escaneo.'
          : '$addedCount comprobantes agregados a la cola de escaneo.';
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
          ),
          backgroundColor: AppColors.primary,
          duration: const Duration(seconds: 4),
        ),
      );
    } else {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Este comprobante ya estaba en la cola de escaneo.'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  /// Consume intenciones de navegación pendientes asegurando que ScanQueueProvider.ready
  /// haya completado su carga desde SQLite antes de evaluar comprobantes disponibles.
  Future<void> _drainLaunchActions() async {
    if (!mounted || _isHandlingAction) return;

    final action = NotificationService.instance.pendingAction;
    final payload = action?.payload ??
        NotificationService.instance.selectedPayloadNotifier.value ??
        NotificationService.instance.initialPayload;

    if (payload == null) return;

    _isHandlingAction = true;
    try {
      if (payload == 'pending_reviews') {
        final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);

        // Esperar a que ScanQueueProvider termine su carga inicial desde SQLite (máximo 8 segundos)
        try {
          await scanQueue.ready.timeout(const Duration(seconds: 8));
        } catch (e) {
          debugPrint('MainScreen: Tiempo de espera agotado esperando a ScanQueueProvider.ready: $e');
        }

        if (!mounted) return;

        if (scanQueue.readyItems.isNotEmpty) {
          final item = scanQueue.readyItems.first;
          try {
            if (action != null) {
              NotificationService.instance.markActionHandled(action.id);
            } else {
              NotificationService.instance.clearPayload();
            }

            await openScanQueueItemForReview(
              context: context,
              scanQueue: scanQueue,
              item: item,
              origin: ScanReviewOrigin.notificationTap,
            );
          } catch (e) {
            debugPrint('Error al abrir factura desde notificación: $e');
            if (action != null) {
              NotificationService.instance.markActionHandled(action.id);
            } else {
              NotificationService.instance.clearPayload();
            }
          }
        } else {
          // No hay comprobantes listos en la cola
          if (action != null) {
            NotificationService.instance.markActionHandled(action.id);
          } else {
            NotificationService.instance.clearPayload();
          }

          _onTabTapped(1); // Navegar a pestaña Gastos
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No hay comprobantes pendientes por revisar.'),
              duration: Duration(seconds: 3),
            ),
          );
        }
      } else if (payload == AppConstants.payloadDailyRates) {
        if (action != null) {
          NotificationService.instance.markActionHandled(action.id);
        } else {
          NotificationService.instance.clearPayload();
        }
        _abrirCalculadoraDesdeNotificacion();
      } else if (payload == AppConstants.payloadCommitments) {
        if (action != null) {
          NotificationService.instance.markActionHandled(action.id);
        } else {
          NotificationService.instance.clearPayload();
        }
        _abrirCompromisos();
      } else {
        // Otros payloads (ej. broadcast_opened)
        if (action != null) {
          NotificationService.instance.markActionHandled(action.id);
        } else {
          NotificationService.instance.clearPayload();
        }
      }
    } finally {
      _isHandlingAction = false;
    }
  }

  void _abrirCalculadoraDesdeNotificacion() {
    if (!mounted) return;
    _cancelScanAutoOpen();
    setState(() {
      _showingChat = false;
      _currentIndex = 3;
    });
    final moreState = _moreScreenKey.currentState;
    if (moreState != null) {
      moreState.onTabVisible();
      moreState.openCurrencyCalculator();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _moreScreenKey.currentState?.onTabVisible();
        _moreScreenKey.currentState?.openCurrencyCalculator();
      });
    }
    unawaited(
      Provider.of<SettingsProvider>(context, listen: false)
          .refrescarTasasSiDesactualizadas(),
    );
  }

  void _abrirCompromisos({int? fromIndex}) {
    if (!mounted) return;
    _cancelScanAutoOpen();
    final VoidCallback? onBackOverride = (fromIndex != null && fromIndex != 3)
        ? () {
            if (!mounted) return;
            setState(() {
              _currentIndex = fromIndex;
            });
          }
        : null;
    setState(() {
      _showingChat = false;
      _currentIndex = 3;
    });
    final moreState = _moreScreenKey.currentState;
    if (moreState != null) {
      moreState.onTabVisible();
      moreState.openCommitments(onBackOverride: onBackOverride);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _moreScreenKey.currentState?.onTabVisible();
        _moreScreenKey.currentState?.openCommitments(onBackOverride: onBackOverride);
      });
    }
  }

  @override
  void dispose() {
    _cancelReviewPromptTimer();
    _scanQueueProvider?.removeListener(_onScanQueueChanged);
    NotificationService.instance.pendingActionNotifier.removeListener(_drainLaunchActions);
    NotificationService.instance.selectedPayloadNotifier.removeListener(_drainLaunchActions);
    QuickCaptureIntentService.instance.pendingEventNotifier.removeListener(_drainQuickCaptureEvents);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scanQueueProvider?.setAppInForeground(true);
      Provider.of<ScanQueueProvider>(context, listen: false).resumeQueueWhenOnline();
      Provider.of<GastoProvider>(context, listen: false).verificarReanudacionMesActual();
      try {
        Provider.of<HabitosProvider>(context, listen: false).verificarCambioDeDia();
      } on ProviderNotFoundException {
        // Entorno de prueba sin HabitosProvider registrado
      }
      unawaited(Provider.of<SettingsProvider>(context, listen: false).refrescarTasasSiDesactualizadas());
      SyncCoordinator.instance.request(SyncTrigger.reanudacion);
      unawaited(ReviewPromptService.instance.recordAppSession());
      _drainLaunchActions();
      unawaited(_drainQuickCaptureEvents());
      _scheduleReviewPromptCheck();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _scanQueueProvider?.setAppInForeground(false);
    }
  }

  void _openSearchFromAnywhere() {
    _cancelScanAutoOpen();
    if (_showingChat) {
      _showingChat = false;
    }
    _onTabTapped(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _expenseHistoryKey.currentState?.activateSearch();
    });
  }

  // 4 pantallas principales
  late final List<Widget> _pages = [
    DashboardScreen(
      onNavigateToGastos: () => _onTabTapped(1),
      onNavigateToAnalysis: () => _onTabTapped(2),
      onNavigateToChat: () => _openChat(fromIndex: 0),
      onNavigateToSearch: _openSearchFromAnywhere,
      onNavigateToCommitments: () => _abrirCompromisos(fromIndex: 0),
      onAddExpense: () => _showAddMenu(context),
      onQuickPhotoExpense: () => _onQuickPhotoExpense(context),
      onQuickVoiceExpense: () => _onQuickVoiceExpense(context),
      onQuickManualExpense: () => _onQuickManualExpense(context),
    ),
    ExpenseHistoryScreen(
      key: _expenseHistoryKey,
      onNavigateToChat: () => _openChat(fromIndex: 1),
      onNavigateToCommitments: () => _abrirCompromisos(fromIndex: 1),
    ),
    AnalysisScreen(
      onNavigateToSearch: _openSearchFromAnywhere,
      onNavigateToChat: () => _openChat(fromIndex: 2),
      onNavigateToCommitments: () => _abrirCompromisos(fromIndex: 2),
    ),
    MoreScreen(
      key: _moreScreenKey,
      onNavigateToHome: () => _onTabTapped(0),
      onNavigateToChat: () => _openChat(fromIndex: 3),
      onNavigateToSearch: _openSearchFromAnywhere,
    ),
  ];

  void _onTabTapped(int index) {
    final previousIndex = _currentIndex;
    if (index != previousIndex) {
      _cancelScanAutoOpen();
    }
    if (_showingChat) {
      _showingChat = false;
    }
    if (index != 3 && _currentIndex == 3) {
      _moreScreenKey.currentState?.returnToHub();
    } else if (index == 3 &&
        _currentIndex == 3 &&
        (_moreScreenKey.currentState?.isSubViewOpen ?? false)) {
      _moreScreenKey.currentState?.returnToHub();
    }
    setState(() {
      _currentIndex = index;
    });
    if (index == 0 && previousIndex != 0) {
      _scheduleReviewPromptCheck();
    } else if (index != 0) {
      _cancelReviewPromptTimer();
    }
    if (index == 3) {
      _moreScreenKey.currentState?.onTabVisible();
      unawaited(Provider.of<SettingsProvider>(context, listen: false).refrescarTasasSiDesactualizadas());
    }
  }

  static void _abrirFormularioManual(BuildContext rootContext) {
    if (!rootContext.mounted) return;
    final gastoProvider = Provider.of<GastoProvider>(rootContext, listen: false);
    if (gastoProvider.hasPendingReplaceBlock) {
      ScaffoldMessenger.of(rootContext).clearSnackBars();
      ScaffoldMessenger.of(rootContext).showSnackBar(
        const SnackBar(
          content: Text('Descarga pendiente en curso. Completa la sincronización antes de registrar gastos.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    final settings = Provider.of<SettingsProvider>(rootContext, listen: false);
    Navigator.of(rootContext).push(
      MaterialPageRoute(
        builder: (context) => ReviewExpenseScreen(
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

  bool _fabHintDismissed = false;

  void _dismissFabHint() {
    if (!_fabHintDismissed && mounted) {
      setState(() {
        _fabHintDismissed = true;
      });
    }
  }

  void _showAddMenu(BuildContext context) {
    _dismissFabHint();
    _cancelReviewPromptTimer();
    _cancelScanAutoOpen();
    MainScreen.showAddMenu(context);
  }

  void _onQuickPhotoExpense(BuildContext context) {
    _dismissFabHint();
    _cancelReviewPromptTimer();
    escanearFacturaConCamara(context);
  }

  void _onQuickVoiceExpense(BuildContext context) {
    _dismissFabHint();
    _cancelReviewPromptTimer();
    abrirDictadoVoz(context);
  }

  void _onQuickManualExpense(BuildContext context) {
    _dismissFabHint();
    _cancelReviewPromptTimer();
    abrirFormularioManual(context);
  }

  static bool _bloquearSiHayReemplazoPendiente(BuildContext context) {
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    if (gastoProvider.hasPendingReplaceBlock) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Descarga pendiente en curso. Completa la sincronización antes de registrar gastos.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return true;
    }
    return false;
  }

  static void abrirFormularioManual(BuildContext context) {
    if (_bloquearSiHayReemplazoPendiente(context)) return;
    _abrirFormularioManual(context);
  }

  static Future<void> escanearFacturaConCamara(BuildContext context) async {
    if (_bloquearSiHayReemplazoPendiente(context)) return;
    try {
      final scanner = DocumentScannerService();
      final scannedPaths = await scanner.scanDocuments();
      if (scannedPaths.isNotEmpty && context.mounted) {
        final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
        scanQueue.setAppInForeground(true);
        int enqueuedCount = 0;
        if (scannedPaths.length == 1) {
          final ok = await scanQueue.enqueue(scannedPaths.first);
          enqueuedCount = ok ? 1 : 0;
        } else {
          enqueuedCount = await scanQueue.enqueueMultiple(scannedPaths);
        }
        if (enqueuedCount > 0 && context.mounted) {
          unawaited(
            ScanReviewGateRegistry.instance.onScanEnqueued(
              context,
              batchCount: enqueuedCount,
            ),
          );
        }
        HapticFeedback.mediumImpact();
      }
    } catch (e) {
      debugPrint('Error al abrir cámara de facturas: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo abrir la cámara. Intenta de nuevo.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  static void abrirDictadoVoz(BuildContext context) {
    if (_bloquearSiHayReemplazoPendiente(context)) return;
    VoiceExpenseSheet.show(
      context,
      onOpenManualExpense: () => _abrirFormularioManual(context),
    );
  }

  static void mostrarMenuAgregar(BuildContext context) {
    if (_bloquearSiHayReemplazoPendiente(context)) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Material(
            key: const Key('sheet_surface_add_menu'),
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        key: const Key('add_menu_drag_handle'),
                        margin: const EdgeInsets.only(top: 10, bottom: 14),
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Text(
                        '¿Cómo quieres registrar el gasto?',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                          height: 1.25,
                        ),
                      ),
                    ),
                    _buildAddMenuOption(
                      key: const Key('add_menu_option_manual'),
                      icon: Icons.edit_outlined,
                      title: 'Escribir gasto',
                      subtitle: 'Ingresa los datos de tu compra',
                      onTap: () {
                        Navigator.pop(ctx);
                        _abrirFormularioManual(context);
                      },
                    ),
                    _buildAddMenuDivider(),
                    _buildAddMenuOption(
                      key: const Key('add_menu_option_camera'),
                      icon: Icons.camera_alt_outlined,
                      title: 'Tomar foto de factura',
                      subtitle: 'Extrae los productos y precios',
                      onTap: () async {
                        Navigator.pop(ctx);
                        await escanearFacturaConCamara(context);
                      },
                    ),
                    _buildAddMenuDivider(),
                    _buildAddMenuOption(
                      key: const Key('add_menu_option_gallery'),
                      icon: Icons.image_outlined,
                      title: 'Elegir imagen',
                      subtitle: 'Usa una foto o captura de tu galería',
                      onTap: () async {
                        Navigator.pop(ctx);
                        try {
                          final picker = ImagePicker();
                          final pickedFiles = await picker.pickMultiImage(imageQuality: 90);
                          if (pickedFiles.isNotEmpty && context.mounted) {
                            final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
                            scanQueue.setAppInForeground(true);
                            final paths = pickedFiles.map((f) => f.path).toList();
                            final enqueuedCount = await scanQueue.enqueueMultiple(paths);
                            if (enqueuedCount > 0 && context.mounted) {
                              unawaited(
                                ScanReviewGateRegistry.instance.onScanEnqueued(
                                  context,
                                  batchCount: enqueuedCount,
                                ),
                              );
                            }
                            HapticFeedback.mediumImpact();
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).clearSnackBars();
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('No se pudieron seleccionar las imágenes. Intenta de nuevo.'),
                                backgroundColor: AppColors.error,
                              ),
                            );
                          }
                        }
                      },
                    ),
                    _buildAddMenuDivider(),
                    _buildAddMenuOption(
                      key: const Key('add_menu_option_voice'),
                      icon: Icons.mic_none_outlined,
                      title: 'Dictar gasto',
                      subtitle: 'Describe tu compra con tu voz',
                      onTap: () {
                        Navigator.pop(ctx);
                        VoiceExpenseSheet.show(
                          context,
                          onOpenManualExpense: () => _abrirFormularioManual(context),
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _buildAddMenuDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 20,
      endIndent: 20,
      color: AppColors.border.withValues(alpha: 0.8),
    );
  }

  static Widget _buildAddMenuOption({
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.primaryDark,
                  width: 1,
                ),
              ),
              child: Icon(icon, color: AppColors.textPrimary, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDayZeroFabHint() {
    return Column(
      key: const Key('main_fab_day_zero_hint'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.textPrimary,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 7,
                height: 7,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.primaryDark,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              SizedBox(width: 7),
              Text(
                'Toca + para tu primer gasto',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const CustomPaint(
          size: Size(12, 6),
          painter: _DownTrianglePainter(color: AppColors.textPrimary),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scanQueue = Provider.of<ScanQueueProvider>(context);
    GastoProvider? gastoProvider;
    try {
      gastoProvider = Provider.of<GastoProvider>(context);
    } on ProviderNotFoundException {
      gastoProvider = null;
    }
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final bool isDayZero = gastoProvider != null &&
        !gastoProvider.isLoading &&
        gastoProvider.gastos.isEmpty &&
        gastoProvider.ultimoMesConGastos == null &&
        scanQueue.readyItems.isEmpty &&
        scanQueue.pendingItems.isEmpty &&
        !scanQueue.isProcessing;
    final bool showFabDayZeroHint =
        isDayZero &&
        !_fabHintDismissed &&
        !_showingChat &&
        _currentIndex == 0 &&
        !isKeyboardOpen;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_showingChat) {
          _closeChat();
          return;
        }
        if (_currentIndex == 1 && (_expenseHistoryKey.currentState?.isSearching ?? false)) {
          _expenseHistoryKey.currentState?.closeSearch();
          return;
        }
        if (_currentIndex == 3 && (_moreScreenKey.currentState?.isSubViewOpen ?? false)) {
          _moreScreenKey.currentState?.handleSubViewBack();
          return;
        }
        if (_currentIndex != 0) {
          setState(() {
            _currentIndex = 0;
          });
          return;
        }
        final now = DateTime.now();
        if (_lastBackPressTime == null || now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
          _lastBackPressTime = now;
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Presiona de nuevo para salir'),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        body: NotificationListener<ScrollStartNotification>(
          onNotification: (notification) {
            if (notification.dragDetails != null) {
              _cancelScanAutoOpen();
            }
            return false;
          },
          child: Stack(
            children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  reverseDuration: const Duration(milliseconds: 130),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    final slideAnimation = Tween<Offset>(
                      begin: const Offset(0.04, 0),
                      end: Offset.zero,
                    ).animate(animation);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: slideAnimation,
                        child: child,
                      ),
                    );
                  },
                  child: _showingChat
                      ? KeyedSubtree(
                          key: const ValueKey('main_chat_screen'),
                          child: ChatScreen(
                            showBackButton: true,
                            onBack: _closeChat,
                          ),
                        )
                      : KeyedSubtree(
                          key: const ValueKey('main_tab_pages'),
                          child: _FadeIndexedStack(
                            index: _currentIndex,
                            children: _pages,
                          ),
                        ),
                ),
              ),
            ),
            if (showFabDayZeroHint)
              Positioned(
                left: 0,
                right: 0,
                bottom: 22,
                child: IgnorePointer(
                  child: Center(child: _buildDayZeroFabHint()),
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: isKeyboardOpen
            ? null
            : FloatingActionButton(
                onPressed: () => _showAddMenu(context),
                backgroundColor: AppColors.primary,
                elevation: 3,
                shape: const CircleBorder(),
                child: const Icon(Icons.add, color: AppColors.textPrimary, size: 32),
              ),
        floatingActionButtonLocation: const _CustomCenterDockedFabLocation(),
        bottomNavigationBar: isKeyboardOpen
            ? null
            : BottomAppBar(
                color: AppColors.surface,
                shape: const CircularNotchedRectangle(),
                notchMargin: 6.0,
                padding: EdgeInsets.zero,
                height: 65, // Reducir altura
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                    _buildTabItem(
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home,
                      label: 'Inicio',
                      index: 0,
                      badgeCount: scanQueue.readyItems.length,
                    ),
                    _buildTabItem(
                      icon: Icons.receipt_long_outlined,
                      activeIcon: Icons.receipt_long,
                      label: 'Gastos',
                      index: 1,
                    ),
                    const SizedBox(width: 48), // Espacio para el FAB
                    _buildTabItem(
                      icon: Icons.analytics_outlined,
                      activeIcon: Icons.analytics,
                      label: 'Análisis',
                      index: 2,
                    ),
                    _buildTabItem(
                      icon: Icons.more_horiz,
                      activeIcon: Icons.more_horiz,
                      label: 'Más',
                      index: 3,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ),
    );
  }

  Widget _buildTabItem({
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required int index,
    int badgeCount = 0,
  }) {
    final isSelected = !_showingChat && _currentIndex == index;

    Widget iconWidget = Icon(
      isSelected ? activeIcon : icon,
      color: isSelected ? AppColors.textPrimary : AppColors.textSecondary,
      size: 24,
    );

    if (badgeCount > 0) {
      iconWidget = Badge.count(
        count: badgeCount,
        backgroundColor: AppColors.primaryDark,
        textColor: Colors.black,
        child: iconWidget,
      );
    }

    return InkWell(
      onTap: () => _onTabTapped(index),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 60, // Fixed width to ensure indicator is centered and tabs look even
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 3,
              width: isSelected ? 24 : 0,
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(
                color: AppColors.primaryDark,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
            iconWidget,
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownTrianglePainter extends CustomPainter {
  final Color color;

  const _DownTrianglePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _DownTrianglePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
