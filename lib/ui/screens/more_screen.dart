import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../providers/settings_provider.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/chat_provider.dart';
import '../../providers/scan_queue_provider.dart';
import '../../providers/shopping_list_provider.dart';
import '../../services/connectivity_service.dart';
import '../../services/profile_avatar_service.dart';
import '../../services/sync_coordinator.dart';
import '../../services/update_service.dart';
import '../widgets/update_dialog.dart';
import '../widgets/global_scan_queue_banner.dart';
import '../widgets/app_bar_month_selector.dart';
import '../widgets/auth_modal_sheet.dart';
import 'shopping_list_screen.dart';
import 'chat_screen.dart';
import 'receipt_gallery_screen.dart';
import 'currency_calculator_screen.dart';
import 'backup_restore_screen.dart';
import 'commitments_screen.dart';
import 'price_radar_screen.dart';
import '../widgets/more/more_rates_card.dart';
import '../widgets/more/more_tools_grid.dart';
import '../widgets/currency_lens_dropdown.dart';
import '../widgets/bcv_legal_disclaimer_card.dart';

enum MoreSubView { hub, shoppingList, chat, receiptGallery, calculator, priceRadar, commitments }

class MoreScreen extends StatefulWidget {
  final VoidCallback? onNavigateToHome;
  final VoidCallback? onNavigateToChat;
  final VoidCallback? onNavigateToSearch;
  final User? customUser;
  final Stream<User?>? customUserStream;
  final ProfileAvatarService? profileAvatarService;
  final ConnectivityService? connectivityService;
  final UpdateService? updateService;
  final Duration avatarReconnectDebounce;
  final Future<bool> Function(Uri uri)? urlLauncher;
  final Future<void> Function(String text, {String? subject})? nativeSharer;

  const MoreScreen({
    Key? key,
    this.onNavigateToHome,
    this.onNavigateToChat,
    this.onNavigateToSearch,
    this.customUser,
    this.customUserStream,
    this.profileAvatarService,
    this.connectivityService,
    this.updateService,
    this.avatarReconnectDebounce = const Duration(seconds: 2),
    this.urlLauncher,
    this.nativeSharer,
  }) : super(key: key);

  @override
  State<MoreScreen> createState() => MoreScreenState();
}

class MoreScreenState extends State<MoreScreen> {
  MoreSubView _currentSubView = MoreSubView.hub;
  VoidCallback? _customSubViewBack;
  final GlobalKey<PriceRadarScreenState> _priceRadarKey =
      GlobalKey<PriceRadarScreenState>();
  bool get isSubViewOpen => _currentSubView != MoreSubView.hub;
  bool _isLinkingGoogle = false;
  bool _isSharingApp = false;
  String _currentAppVersion = '1.0.1';

  late final ProfileAvatarService _avatarService;
  late final ConnectivityService _connectivityService;
  late final UpdateService _updateService;
  UpdateInfo? _cachedUpdateInfo;
  bool _checkingUpdate = false;
  StreamSubscription<bool>? _connectivitySub;
  Timer? _avatarReconnectTimer;
  File? _cachedAvatarFile;
  String? _avatarRequestKey;
  String? _lastAuthUid;
  String? _lastAuthPhotoUrl;
  bool _avatarImageFailed = false;
  bool _avatarNeedsRetryWhenOnline = false;

  @override
  void initState() {
    super.initState();
    _avatarService = widget.profileAvatarService ?? ProfileAvatarService.instance;
    _connectivityService = widget.connectivityService ?? ConnectivityService.instance;
    _updateService = widget.updateService ?? UpdateService();
    _initAvatarConnectivityListener();
    _cargarVersionActual();
    _cargarEstadoActualizacionCache();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cargarComprasPendientes();
    });
  }

  void _initAvatarConnectivityListener() {
    _connectivitySub = _connectivityService.onConnectivityChanged.listen((hasConnection) {
      if (!mounted) return;
      _avatarReconnectTimer?.cancel();
      if (!hasConnection) return;

      final uid = _lastAuthUid;
      final photoUrl = _lastAuthPhotoUrl;
      final reqKey = _avatarRequestKey;
      if (uid == null || photoUrl == null || photoUrl.isEmpty || reqKey == null) return;
      if (!_avatarNeedsRetryWhenOnline && _cachedAvatarFile != null && !_avatarImageFailed) return;

      _avatarReconnectTimer = Timer(widget.avatarReconnectDebounce, () {
        if (!mounted || _avatarRequestKey != reqKey) return;
        _syncAvatarForUser(uid, photoUrl, requestKey: reqKey);
      });
    });
  }

  /// Invocado por `MainScreen` al entrar a la pestaña Más para reintentar
  /// silenciosamente la descarga del avatar si antes falló sin conexión.
  void onTabVisible() {
    if (!mounted) return;
    final uid = _lastAuthUid;
    final photoUrl = _lastAuthPhotoUrl;
    final reqKey = _avatarRequestKey;
    if (uid == null || photoUrl == null || photoUrl.isEmpty || reqKey == null) return;
    if (_cachedAvatarFile != null && !_avatarImageFailed && !_avatarNeedsRetryWhenOnline) return;
    _syncAvatarForUser(uid, photoUrl, requestKey: reqKey);
  }

  Future<void> _syncAvatarForUser(
    String uid,
    String photoUrl, {
    required String requestKey,
  }) async {
    // 1. Lectura inmediata desde disco (<2 ms, funciona 100% offline)
    final localFile = await _avatarService.getCachedAvatarFile(uid: uid, photoUrl: photoUrl);
    if (!mounted || _avatarRequestKey != requestKey) return;

    if (localFile != null && (_cachedAvatarFile?.path != localFile.path || _avatarImageFailed)) {
      setState(() {
        _cachedAvatarFile = localFile;
        _avatarImageFailed = false;
      });
    }

    // 2. Si ya tenemos el archivo exacto para esta URL y no falló el render, terminamos
    final hasExact = await _avatarService.hasExactCachedAvatar(uid: uid, photoUrl: photoUrl);
    if (!mounted || _avatarRequestKey != requestKey) return;
    if (hasExact && !_avatarImageFailed) {
      _avatarNeedsRetryWhenOnline = false;
      return;
    }

    // 3. Descargar y persistir en disco si hay red disponible
    final downloaded = await _avatarService.ensureAvatarCached(uid: uid, photoUrl: photoUrl);
    if (!mounted || _avatarRequestKey != requestKey) return;

    if (downloaded != null) {
      setState(() {
        _cachedAvatarFile = downloaded;
        _avatarImageFailed = false;
        _avatarNeedsRetryWhenOnline = false;
      });
    } else {
      _avatarNeedsRetryWhenOnline = true;
    }
  }

  @override
  void dispose() {
    _avatarReconnectTimer?.cancel();
    _connectivitySub?.cancel();
    if (widget.updateService == null) {
      _updateService.dispose();
    }
    super.dispose();
  }

  ShoppingListProvider? _maybeShoppingListProvider(
    BuildContext context, {
    bool listen = false,
  }) {
    try {
      return Provider.of<ShoppingListProvider>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _cargarComprasPendientes() async {
    final shoppingProvider = _maybeShoppingListProvider(context);
    if (shoppingProvider == null) return;
    await shoppingProvider.loadItems();
  }

  Future<void> _cargarVersionActual() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _currentAppVersion = '${info.version} (Build ${info.buildNumber})';
        });
      }
    } catch (e) {
      debugPrint('Error cargando versión de la app: $e');
    }
  }

  Future<void> _cargarEstadoActualizacionCache() async {
    final cached = await _updateService.getCachedUpdateInfo();
    if (mounted) {
      setState(() {
        _cachedUpdateInfo = cached;
      });
    }
  }

  Future<void> _comprobarActualizacionesManual() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final result = await _updateService.checkForUpdate(force: true);
      if (!mounted) return;
      if (result == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo verificar actualizaciones. Revisa tu conexión.'),
          ),
        );
        return;
      }
      setState(() {
        _cachedUpdateInfo = result;
      });
      if (result.hasUpdate) {
        await UpdateDialog.show(context, result);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Ya tienes la versión más reciente (v$_currentAppVersion).',
              style: const TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  Future<void> _sincronizarManualDesdeCuenta(GastoProvider gastoProvider) async {
    await gastoProvider.sincronizarConFirestore();
    if (!mounted) return;
    final state = gastoProvider.syncState;
    if (state.status == SyncStatus.error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.errorMessage ?? 'No se pudo sincronizar con la nube.',
          ),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
    } else if (state.status == SyncStatus.completada) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Respaldo al día con la nube',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  String _formatSyncHour(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Future<void> _abrirGooglePlay() async {
    final launched = await UpdateService.openDownloadUrl();
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir Google Play Store.'),
        ),
      );
    }
  }

  Future<void> _compartirAppPorWhatsApp() async {
    if (_isSharingApp) return;
    _isSharingApp = true;
    try {
      final waUri = AppConstants.shareAppWhatsAppUri;
      bool launched = false;
      try {
        if (widget.urlLauncher != null) {
          launched = await widget.urlLauncher!(waUri);
        } else {
          launched = await launchUrl(waUri, mode: LaunchMode.externalApplication);
        }
      } catch (e) {
        debugPrint('MoreScreen: Error abriendo WhatsApp para compartir: $e');
        launched = false;
      }

      if (launched) return;

      if (widget.nativeSharer != null) {
        await widget.nativeSharer!(
          AppConstants.shareAppMessage,
          subject: 'Te recomiendo ${AppConstants.appName}',
        );
      } else {
        await SharePlus.instance.share(
          ShareParams(
            text: AppConstants.shareAppMessage,
            subject: 'Te recomiendo ${AppConstants.appName}',
          ),
        );
      }
    } catch (e) {
      debugPrint('MoreScreen: Error compartiendo Rinde Más: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir WhatsApp ni el menú para compartir.'),
        ),
      );
    } finally {
      _isSharingApp = false;
    }
  }

  void openChat({bool fromHome = false}) {
    if (widget.onNavigateToChat != null) {
      widget.onNavigateToChat!();
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => const ChatScreen(showBackButton: true),
        ),
      );
    }
  }

  void openShoppingList() {
    setState(() {
      _currentSubView = MoreSubView.shoppingList;
    });
  }

  void openCurrencyCalculator() {
    setState(() {
      _currentSubView = MoreSubView.calculator;
    });
  }

  void openPriceRadar() {
    setState(() {
      _customSubViewBack = null;
      _currentSubView = MoreSubView.priceRadar;
    });
  }

  void openCommitments({VoidCallback? onBackOverride}) {
    setState(() {
      _customSubViewBack = onBackOverride;
      _currentSubView = MoreSubView.commitments;
    });
  }

  void handleSubViewBack() {
    if (_currentSubView == MoreSubView.priceRadar &&
        (_priceRadarKey.currentState?.handleBackPress() ?? false)) {
      return;
    }
    final override = _customSubViewBack;
    _customSubViewBack = null;
    if (override != null) {
      setState(() {
        _currentSubView = MoreSubView.hub;
      });
      override();
      return;
    }
    returnToHub();
  }

  void returnToHub() {
    _customSubViewBack = null;
    setState(() {
      _currentSubView = MoreSubView.hub;
    });
    _cargarComprasPendientes();
  }

  bool get _isFirebaseInitialized {
    try {
      return Firebase.apps.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Stream<User?>? get _userStream {
    if (widget.customUserStream != null) return widget.customUserStream;
    if (widget.customUser != null) return Stream.value(widget.customUser);
    if (!_isFirebaseInitialized) return null;
    try {
      return FirebaseAuth.instance.userChanges();
    } catch (_) {
      return null;
    }
  }

  User? get _currentUser {
    if (widget.customUser != null) return widget.customUser;
    if (!_isFirebaseInitialized) return null;
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<void> _abrirUrl(String url, String mensajeError) async {
    final uri = Uri.parse(url);
    try {
      bool launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(mensajeError)),
        );
      }
    } catch (e) {
      debugPrint('Fallo al abrir URL en app externa ($url): $e');
      try {
        final launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
        if (!launched && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mensajeError)),
          );
        }
      } catch (e2) {
        debugPrint('Fallo al abrir URL en fallback ($url): $e2');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mensajeError)),
          );
        }
      }
    }
  }

  Future<void> _contactarSoporteWhatsApp() async {
    await _abrirUrl(
      AppConstants.soporteWhatsAppUrl,
      'No se pudo abrir WhatsApp. Escribe al: ${AppConstants.soporteWhatsAppNumero}',
    );
  }

  Future<void> _abrirSitioWeb() async {
    await _abrirUrl(
      AppConstants.websiteUrl,
      'No se pudo abrir el sitio web.',
    );
  }

  Future<void> _abrirDonaciones() async {
    await _abrirUrl(
      AppConstants.donarUrl,
      'No se pudo abrir la página de donaciones.',
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget currentWidget;

    if (_currentSubView == MoreSubView.shoppingList) {
      currentWidget = PopScope(
        key: const ValueKey('more_subview_shopping_list'),
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
          setState(() => _currentSubView = MoreSubView.hub);
        },
        child: ShoppingListScreen(
          showBackButton: true,
          onBack: () {
            ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
            setState(() => _currentSubView = MoreSubView.hub);
            _cargarComprasPendientes();
          },
        ),
      );
    } else if (_currentSubView == MoreSubView.receiptGallery) {
      currentWidget = PopScope(
        key: const ValueKey('more_subview_receipt_gallery'),
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          setState(() => _currentSubView = MoreSubView.hub);
        },
        child: ReceiptGalleryScreen(
          showBackButton: true,
          onBack: () => setState(() => _currentSubView = MoreSubView.hub),
        ),
      );
    } else if (_currentSubView == MoreSubView.calculator) {
      currentWidget = PopScope(
        key: const ValueKey('more_subview_calculator'),
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          setState(() => _currentSubView = MoreSubView.hub);
        },
        child: CurrencyCalculatorScreen(
          showBackButton: true,
          onBack: () => setState(() => _currentSubView = MoreSubView.hub),
        ),
      );
    } else if (_currentSubView == MoreSubView.priceRadar) {
      currentWidget = KeyedSubtree(
        key: const ValueKey('more_subview_price_radar'),
        child: PriceRadarScreen(
          key: _priceRadarKey,
          showBackButton: true,
          onBack: () => setState(() => _currentSubView = MoreSubView.hub),
        ),
      );
    } else if (_currentSubView == MoreSubView.commitments) {
      currentWidget = PopScope(
        key: const ValueKey('more_subview_commitments'),
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          handleSubViewBack();
        },
        child: CommitmentsScreen(
          showBackButton: true,
          onBack: handleSubViewBack,
        ),
      );
    } else {
      currentWidget = KeyedSubtree(
        key: const ValueKey('more_subview_hub'),
        child: _buildHub(context),
      );
    }

    return AnimatedSwitcher(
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
      child: currentWidget,
    );
  }

  Widget _buildHub(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final gastoProvider = Provider.of<GastoProvider>(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Más'),
        automaticallyImplyLeading: false,
        actions: [
          const AppBarMonthSelector(keyPrefix: 'more_'),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('more_search_button'),
            icon: const Icon(
              Icons.search,
              size: 19,
              color: AppColors.textPrimary,
            ),
            tooltip: 'Buscar',
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.border, width: 1),
              shape: const CircleBorder(),
              minimumSize: const Size(34, 34),
              maximumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: widget.onNavigateToSearch,
          ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('more_ai_chat_button'),
            icon: const Icon(
              Icons.auto_awesome,
              size: 19,
              color: AppColors.textPrimary,
            ),
            tooltip: 'Asistente IA',
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.border, width: 1),
              shape: const CircleBorder(),
              minimumSize: const Size(34, 34),
              maximumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => openChat(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          const GlobalScanQueueBanner(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(left: 16, right: 16, top: 12, bottom: 80),
              children: [
                _buildAccountSection(context),
                const SizedBox(height: 14),
                MoreRatesCard(
                  settings: settings,
                  onRefresh: () async {
                    await settings.actualizarTasaAutomatica();
                  },
                ),
                const SizedBox(height: 16),
                MoreToolsGrid(
                  shoppingListPendingCount:
                      _maybeShoppingListProvider(context, listen: true)?.pendingCount ?? 0,
                  receiptCountMonth: gastoProvider.gastos
                      .where((g) => g.rutaFotoLocal != null && g.rutaFotoLocal!.isNotEmpty)
                      .length,
                  monthName: DateFormatter.getMonthName(gastoProvider.selectedMonth),
                  onOpenShoppingList: openShoppingList,
                  onOpenCalculator: openCurrencyCalculator,
                  onOpenReceipts: () {
                    setState(() {
                      _currentSubView = MoreSubView.receiptGallery;
                    });
                  },
                  onOpenChat: () => openChat(fromHome: false),
                  onOpenPriceRadar: openPriceRadar,
                  onOpenCommitments: () => openCommitments(),
                  commitmentsSubtitle: () {
                    CommitmentsProvider? cp;
                    try {
                      cp = Provider.of<CommitmentsProvider>(context);
                    } on ProviderNotFoundException {
                      cp = null;
                    }
                    if (cp == null || !cp.resumen.tienePendientes) {
                      return 'Al día este mes';
                    }
                    final lente = settings.monedaPrincipal;
                    final totalText = CurrencyFormatter.formatAmountMaybeMasked(
                      cp.resumen.totalEnLente(lente),
                      lente,
                      hideAmounts: settings.modoPrivacidad,
                    );
                    return '${cp.resumen.cantidadPendientes} pend. · $totalText';
                  }(),
                ),
                const SizedBox(height: 16),
                _buildMasterSettingsCard(context, settings),
                const SizedBox(height: 16),
                _buildDiscreetLegalFooter(),
              ],
            ),
          ),
        ],
      ),
);
  }

  Widget _buildAccountSection(BuildContext context) {
    final stream = _userStream;
    if (stream != null) {
      return StreamBuilder<User?>(
        stream: stream,
        initialData: _currentUser,
        builder: (context, snapshot) {
          final user = snapshot.data ?? _currentUser;
          return _buildAccountCard(context, user);
        },
      );
    }
    return _buildAccountCard(context, _currentUser);
  }

  Widget _buildAccountCard(BuildContext context, User? user) {
    String? photoUrl = user?.photoURL;
    String? email = user?.email;
    String? displayName = user?.displayName;

    if (user != null && user.providerData.isNotEmpty) {
      for (var p in user.providerData) {
        photoUrl ??= p.photoURL;
        email ??= p.email;
        displayName ??= p.displayName;
      }
    }

    if (user != null && !user.isAnonymous) {
      final String? trimmedPhotoUrl =
          (photoUrl != null && photoUrl.trim().isNotEmpty) ? photoUrl.trim() : null;
      final String requestKey = '${user.uid}|${trimmedPhotoUrl ?? ''}';

      if (trimmedPhotoUrl == null) {
        // Cuenta autenticada sin foto (ej. correo/contraseña): mostrar inicial en 0 ms
        _avatarReconnectTimer?.cancel();
        _avatarRequestKey = requestKey;
        _lastAuthUid = user.uid;
        _lastAuthPhotoUrl = null;
        _cachedAvatarFile = null;
        _avatarImageFailed = false;
        _avatarNeedsRetryWhenOnline = false;
      } else if (_avatarRequestKey != requestKey) {
        _avatarReconnectTimer?.cancel();
        _avatarRequestKey = requestKey;
        _lastAuthUid = user.uid;
        _lastAuthPhotoUrl = trimmedPhotoUrl;
        _cachedAvatarFile = null;
        _avatarImageFailed = false;
        _avatarNeedsRetryWhenOnline = false;
        scheduleMicrotask(() {
          if (!mounted || _avatarRequestKey != requestKey) return;
          _syncAvatarForUser(user.uid, trimmedPhotoUrl, requestKey: requestKey);
        });
      }

      final File? activeAvatarFile =
          (_avatarRequestKey == requestKey && !_avatarImageFailed) ? _cachedAvatarFile : null;
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);

      return ValueListenableBuilder<SyncState>(
        valueListenable: gastoProvider.syncStateListenable,
        builder: (context, syncState, _) {
          final isSyncing = syncState.status == SyncStatus.enCurso ||
              syncState.status == SyncStatus.programada;
          final isError = syncState.status == SyncStatus.error;
          final isPermissionDenied = syncState.isPermissionDenied;

          final Color statusColor;
          final IconData statusIcon;
          final String statusLabel;
          if (isSyncing) {
            statusColor = AppColors.textSecondary;
            statusIcon = Icons.sync;
            statusLabel = 'Sincronizando con la nube…';
          } else if (isError && isPermissionDenied) {
            statusColor = AppColors.errorStrong;
            statusIcon = Icons.error_outline_rounded;
            statusLabel = 'Actualización requerida';
          } else if (isError) {
            statusColor = AppColors.caution;
            statusIcon = Icons.warning_amber_rounded;
            statusLabel = syncState.isOfflineError
                ? 'Sin conexión a internet'
                : 'No se pudo sincronizar';
          } else {
            statusColor = Colors.green;
            statusIcon = Icons.check_circle;
            statusLabel = syncState.lastSyncTime != null
                ? 'Sincronización activa · ${_formatSyncHour(syncState.lastSyncTime!)}'
                : 'Sincronización activa';
          }

          final Color syncBtnBg;
          final Color syncBtnBorder;
          final Color syncBtnIconColor;
          if (isSyncing) {
            syncBtnBg = AppColors.primaryLight;
            syncBtnBorder = AppColors.primaryDark;
            syncBtnIconColor = AppColors.textPrimary;
          } else if (isError && isPermissionDenied) {
            syncBtnBg = AppColors.errorTint;
            syncBtnBorder = AppColors.errorBorder;
            syncBtnIconColor = AppColors.errorStrong;
          } else if (isError) {
            syncBtnBg = const Color(0xFFFEF3C7);
            syncBtnBorder = AppColors.warning;
            syncBtnIconColor = AppColors.caution;
          } else {
            syncBtnBg = AppColors.background;
            syncBtnBorder = AppColors.border;
            syncBtnIconColor = AppColors.textPrimary;
          }

          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      key: const Key('more_account_avatar'),
                      radius: 20,
                      backgroundColor: AppColors.primaryLight,
                      backgroundImage: activeAvatarFile != null ? FileImage(activeAvatarFile) : null,
                      onBackgroundImageError: activeAvatarFile != null
                          ? (error, stackTrace) {
                              debugPrint('MoreScreen: Error renderizando avatar local: $error');
                              if (mounted) {
                                setState(() {
                                  _avatarImageFailed = true;
                                  _avatarNeedsRetryWhenOnline = true;
                                });
                              }
                            }
                          : null,
                      child: activeAvatarFile == null
                          ? Text(
                              (displayName?.isNotEmpty == true
                                      ? displayName![0]
                                      : (email?.isNotEmpty == true ? email![0] : 'U'))
                                  .toUpperCase(),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                                fontSize: 15,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (displayName != null && displayName.isNotEmpty)
                            Text(
                              displayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: AppColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          Text(
                            email ?? 'Cuenta vinculada',
                            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(statusIcon, size: 12, color: statusColor),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  statusLabel,
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      key: const Key('btn_sincronizar_cuenta'),
                      icon: isSyncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.textPrimary,
                              ),
                            )
                          : Icon(Icons.sync, color: syncBtnIconColor, size: 18),
                      tooltip: 'Sincronizar ahora',
                      style: IconButton.styleFrom(
                        backgroundColor: syncBtnBg,
                        side: BorderSide(color: syncBtnBorder, width: 1),
                        shape: const CircleBorder(),
                        minimumSize: const Size(34, 34),
                        maximumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: isSyncing
                          ? null
                          : () => _sincronizarManualDesdeCuenta(gastoProvider),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      key: const Key('btn_ajustes_cuenta'),
                      icon: const Icon(Icons.settings_outlined, color: AppColors.textSecondary, size: 18),
                      tooltip: 'Ajustes de cuenta',
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.background,
                        side: const BorderSide(color: AppColors.border, width: 1),
                        shape: const CircleBorder(),
                        minimumSize: const Size(34, 34),
                        maximumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _mostrarHojaCuenta(context, false),
                    ),
                  ],
                ),
                if (isError && !syncState.isOfflineError && syncState.errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const Key('more_sync_error_box'),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: isPermissionDenied ? AppColors.errorTint : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isPermissionDenied ? AppColors.errorBorder : AppColors.warning,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            syncState.errorMessage!,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: isPermissionDenied
                              ? _abrirGooglePlay
                              : () => _sincronizarManualDesdeCuenta(gastoProvider),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryDark,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: Text(
                            isPermissionDenied ? 'Google Play' : 'Reintentar',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
    }

    // Usuario anónimo / invitado
    _avatarReconnectTimer?.cancel();
    _avatarRequestKey = null;
    _lastAuthUid = null;
    _lastAuthPhotoUrl = null;
    _cachedAvatarFile = null;
    _avatarImageFailed = false;
    _avatarNeedsRetryWhenOnline = false;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.cloud_off, color: AppColors.primaryDark, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Tus datos solo están en este teléfono',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Solo usamos tu cuenta para respaldar tus facturas en tu propio espacio privado. Sin accesos bancarios ni contraseñas.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.3),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: const Key('btn_vincular_google'),
                  icon: _isLinkingGoogle
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                        )
                      : const Icon(Icons.login, size: 16),
                  label: Text(
                    _isLinkingGoogle ? 'Conectando...' : 'Google',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _isLinkingGoogle ? null : _vincularGoogleHandler,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('btn_vincular_email'),
                  icon: const Icon(Icons.alternate_email, color: AppColors.primaryDark, size: 16),
                  label: const Text(
                    'Correo',
                    style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _isLinkingGoogle ? null : () => mostrarModalAutenticacionEmail(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('btn_borrar_datos_local'),
              onPressed: () => _confirmarCerrarSesion(context),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Borrar datos de este teléfono',
                style: TextStyle(color: AppColors.error, fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _vincularGoogleHandler() async {
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    bool descartarLocales = false;

    if (gastoProvider.gastos.isNotEmpty) {
      final decision = await mostrarDialogoFusionarOReemplazar(context);
      if (decision == null || !mounted) return;
      descartarLocales = decision;
    }

    setState(() {
      _isLinkingGoogle = true;
    });

    try {
      final error = await gastoProvider
          .vincularCuentaGoogle(descartarDatosLocales: descartarLocales);
      if (!mounted) return;
      await gastoProvider.checkPendingReplaceBlock();
      if (!mounted) return;
      if (error != null && error != 'CANCELLED') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error, style: const TextStyle(color: Colors.white)),
            backgroundColor: AppColors.error,
          ),
        );
      } else if (error == null) {
        if (descartarLocales) {
          try {
            Provider.of<ChatProvider>(context, listen: false).clearConversation();
          } catch (e) {
            debugPrint('No se pudo limpiar ChatProvider al vincular: $e');
          }
        }
        await Provider.of<SettingsProvider>(context, listen: false).loadSettings();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cuenta vinculada con éxito',
                style: TextStyle(color: Colors.black)),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLinkingGoogle = false;
        });
      }
    }
  }

  Widget _buildBrandIconBox(
    IconData icon, {
    double size = 34,
    double iconSize = 18,
    double radius = 10,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.primaryLight.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.primaryDark),
      ),
      child: Icon(
        icon,
        color: AppColors.textPrimary,
        size: iconSize,
      ),
    );
  }

  Widget _buildMasterSettingsCard(BuildContext context, SettingsProvider settings) {
    return Column(
      children: [
        Material(
          key: const Key('more_card_share'),
          color: AppColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: const Key('more_group_share'),
            leading: _buildBrandIconBox(
              Icons.share_outlined,
              size: 28,
              iconSize: 16,
              radius: 8,
            ),
            title: const Text(
              'Recomienda Rinde Más',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.textPrimary),
            ),
            subtitle: const Text(
              'Envíala por WhatsApp a tu familia o amigos',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            trailing: const Icon(Icons.chevron_right, color: AppColors.textSecondary, size: 20),
            onTap: _compartirAppPorWhatsApp,
          ),
        ),
        const SizedBox(height: 12),
        Material(
          key: const Key('more_card_settings_group'),
          color: AppColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                key: const Key('more_group_preferences'),
                leading: _buildBrandIconBox(
                  Icons.tune_outlined,
                  size: 28,
                  iconSize: 16,
                  radius: 8,
                ),
                title: const Text(
                  'Preferencias y datos',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Moneda, fotos, exportar, avisos',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textSecondary, size: 20),
                onTap: () => _mostrarHojaPreferencias(context, settings),
              ),
              const Divider(height: 1, color: AppColors.border),
              ListTile(
                key: const Key('more_group_support'),
                leading: _buildBrandIconBox(
                  Icons.favorite_border,
                  size: 28,
                  iconSize: 16,
                  radius: 8,
                ),
                title: const Text(
                  'Soporte y comunidad',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'WhatsApp, sitio web, apoyar',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textSecondary, size: 20),
                onTap: () => _mostrarHojaSoporte(context),
              ),
              const Divider(height: 1, color: AppColors.border),
              ListTile(
                key: const Key('more_group_about'),
                leading: _buildBrandIconBox(
                  Icons.info_outline,
                  size: 28,
                  iconSize: 16,
                  radius: 8,
                ),
                title: Row(
                  children: [
                    const Flexible(
                      child: Text(
                        'Sobre Rinde Más',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_cachedUpdateInfo?.hasUpdate == true) ...[
                      const SizedBox(width: 8),
                      Container(
                        key: const Key('more_update_available_pill'),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppColors.primaryDark),
                        ),
                        child: Text(
                          'Nueva v${_cachedUpdateInfo!.version}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: const Text(
                  'Google Play, privacidad, términos',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textSecondary, size: 20),
                onTap: () => _mostrarHojaSobreApp(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _mostrarHojaPreferencias(BuildContext context, SettingsProvider settings) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Material(
            key: const Key('sheet_surface_preferences'),
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Preferencias y datos',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 8),
                      AnimatedBuilder(
                        animation: settings,
                        builder: (animCtx, _) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 76),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: Row(
                                    children: [
                                      _buildBrandIconBox(Icons.payments_outlined),
                                      const SizedBox(width: 16),
                                      const Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Moneda de reportes',
                                              style: TextStyle(
                                                color: AppColors.textPrimary,
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            SizedBox(height: 2),
                                            Text(
                                              'Moneda predeterminada en Inicio, Gastos y Análisis.',
                                              style: TextStyle(
                                                color: AppColors.textSecondary,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      CurrencyLensDropdown(
                                        dropdownKey: const Key('more_currency_lens_dropdown'),
                                        monedaSeleccionada: settings.monedaPrincipal,
                                        onMonedaChanged: (newMoneda) {
                                          settings.setMonedaPrincipal(newMoneda);
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Divider(height: 1, color: AppColors.border),
                              ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 76),
                                child: Center(
                                  child: SwitchListTile(
                                    key: const Key('switch_guardar_fotos_galeria'),
                                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                                    secondary: _buildBrandIconBox(Icons.photo_outlined),
                                    activeThumbColor: AppColors.primaryDark,
                                    title: const Text(
                                      'Guardar copia en la galería',
                                      style: TextStyle(
                                        color: AppColors.textPrimary,
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    subtitle: const Text(
                                      'Solo en tu teléfono y galería (no se sincronizan en la nube).',
                                      style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
                                    ),
                                    value: settings.guardarFotos,
                                    onChanged: (val) => settings.setGuardarFotos(val),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_backup_restore'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.archive_outlined),
                            title: const Text(
                              'Respaldo y restauración (.zip)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            subtitle: const Text(
                              'Guarda o recupera todo con tus comprobantes',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.chevron_right, size: 18, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const BackupRestoreScreen(),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_notifications'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.notifications_outlined),
                            title: const Text(
                              'Notificaciones y avisos',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            subtitle: const Text(
                              'Tasa diaria, recordatorios de compras y avisos',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.chevron_right, size: 18, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _showNotificationSettingsModal(context, settings);
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _mostrarHojaSoporte(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Material(
            key: const Key('sheet_surface_support'),
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Soporte y comunidad',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_support_whatsapp'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.chat_outlined),
                            title: const Text(
                              'Escribir a soporte',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'Contáctanos directamente por WhatsApp',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _contactarSoporteWhatsApp();
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_rate_play'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.star_outline_rounded),
                            title: const Text(
                              'Calificar en Google Play',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'Cuéntanos cómo te va con Rinde Más',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirGooglePlay();
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_website'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.language_outlined),
                            title: const Text(
                              'Visitar sitio web',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'rindemas.cesarluis.com',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirSitioWeb();
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_donate'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.coffee_outlined),
                            title: const Text(
                              'Apoyar el proyecto ☕',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'Haz una donación para mantener Rinde Más gratuito',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirDonaciones();
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _mostrarHojaSobreApp(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.78,
            ),
            child: Material(
              key: const Key('sheet_surface_about'),
              color: AppColors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              clipBehavior: Clip.antiAlias,
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Sobre Rinde Más',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('btn_ver_google_play'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.shop_outlined),
                            title: Row(
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Ver en Google Play',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (_cachedUpdateInfo?.hasUpdate == true) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Text(
                                      'Actualizar',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Text(
                              'Actualizaciones, reseñas · v$_currentAppVersion',
                              style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirGooglePlay();
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('btn_comprobar_actualizaciones'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.system_update_outlined),
                            title: const Text(
                              'Comprobar actualizaciones',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: Text(
                              _cachedUpdateInfo?.hasUpdate == true
                                  ? 'Versión v${_cachedUpdateInfo!.version} disponible en Google Play'
                                  : 'Verifica si hay una nueva versión disponible',
                              style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.refresh, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _comprobarActualizacionesManual();
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_privacy_policy'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.privacy_tip_outlined),
                            title: const Text(
                              'Política de privacidad',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'Cómo protegemos tus datos y facturas',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirUrl(AppConstants.privacidadUrl, 'No se pudo abrir la política de privacidad');
                            },
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 76),
                        child: Center(
                          child: ListTile(
                            key: const Key('more_menu_terms'),
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: _buildBrandIconBox(Icons.description_outlined),
                            title: const Text(
                              'Términos y condiciones',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textPrimary),
                            ),
                            subtitle: const Text(
                              'Condiciones de uso de Rinde Más',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: AppColors.textSecondary),
                            onTap: () {
                              Navigator.pop(ctx);
                              _abrirUrl(AppConstants.terminosUrl, 'No se pudo abrir los términos');
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          ),
        );
      },
    );
  }

  void _mostrarHojaCuenta(BuildContext context, bool isAnon) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Material(
            key: const Key('sheet_surface_account'),
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Cuenta y seguridad',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const Key('btn_cerrar_sesion'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: const BorderSide(color: AppColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: const Icon(Icons.logout, size: 16, color: AppColors.textSecondary),
                        label: const Text('Cerrar sesión', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _confirmarCerrarSesion(context);
                        },
                      ),
                      if (!isAnon) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.error.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.error),
                                  SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Zona de Peligro',
                                      style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Elimina tu usuario en la nube, presupuestos y gastos sincronizados.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  key: const Key('btn_eliminar_cuenta'),
                                  icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.error),
                                  label: const Text('Eliminar cuenta y datos', style: TextStyle(color: AppColors.error, fontSize: 12, fontWeight: FontWeight.bold)),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(color: AppColors.error),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _confirmarEliminarCuenta(context);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDiscreetLegalFooter() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BcvLegalDisclaimerCard(
          cardKey: const Key('more_rates_bcv_disclaimer'),
          linkKey: const Key('more_rates_bcv_source_link'),
          onOpenBcv: () => _abrirUrl(
            'https://www.bcv.org.ve/',
            'No se pudo abrir la página del BCV',
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            'Rinde Más v$_currentAppVersion',
            key: const Key('more_app_version_footer'),
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmarCerrarSesion(BuildContext context) async {
    final user = _currentUser;
    final esVinculado = user != null && !user.isAnonymous;
    final copyMensaje = esVinculado
        ? 'Tus gastos numéricos están respaldados en la nube. Las fotos de facturas quedarán guardadas en este teléfono pero no se sincronizan con la nube ni se volverán a vincular a tus gastos.'
        : 'Al cerrar sesión sin vincular una cuenta, tus datos se perderán de forma permanente. Las fotos guardadas permanecerán en este teléfono pero no podrás volver a verlas desde la app.';

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('¿Cerrar sesión?'),
        content: Text(
          copyMensaje,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: esVinculado ? AppColors.primary : AppColors.error,
              foregroundColor: esVinculado ? Colors.black : Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Cerrar sesión'),
          ),
        ],
      ),
    );

    if (confirmar != true || !mounted) return;

    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);

    await gastoProvider.cerrarSesion();
    try {
      Provider.of<ChatProvider>(context, listen: false).clearConversation();
    } catch (e) {
      debugPrint('No se pudo limpiar ChatProvider al cerrar sesión: $e');
    }
    await scanQueue.loadQueue();
    await settingsProvider.loadSettings();

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sesión cerrada. Dispositivo listo para una nueva cuenta.',
              style: TextStyle(color: Colors.black)),
          backgroundColor: AppColors.primary,
        ),
      );
    }
  }

  Future<void> _confirmarEliminarCuenta(BuildContext context) async {
    bool eliminarFotos = false;
    String deleteConfirmText = '';
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogBodyCtx, setDialogState) => AlertDialog(
          title: const Text('¿Eliminar cuenta y datos?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Esta acción es definitiva e irreversible. Se eliminará permanentemente tu usuario en la nube, tus gastos y tus presupuestos sincronizados. Los registros en este dispositivo también se borrarán.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Para confirmar, escribe "ELIMINAR" abajo:',
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 13, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('delete_account_confirm_input'),
                  decoration: const InputDecoration(
                    hintText: 'ELIMINAR',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  onChanged: (val) {
                    setDialogState(() {
                      deleteConfirmText = val.trim();
                    });
                  },
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: eliminarFotos,
                  activeColor: AppColors.error,
                  title: const Text(
                    'Eliminar también los archivos de fotos de comprobantes de este teléfono',
                    style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
                  ),
                  onChanged: (val) {
                    setDialogState(() {
                      eliminarFotos = val ?? false;
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: deleteConfirmText.toUpperCase() == 'ELIMINAR'
                  ? () => Navigator.pop(dialogCtx, true)
                  : null,
              child: const Text('Eliminar definitivamente'),
            ),
          ],
        ),
      ),
    );

    if (confirmar != true || !mounted) return;

    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final scanQueue = Provider.of<ScanQueueProvider>(context, listen: false);
    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);

    String? error = await gastoProvider.eliminarCuentaYDatos(eliminarFotos: eliminarFotos);

    if (!mounted) return;

    if (error == 'REQUIRES_PASSWORD_REAUTH') {
      String enteredPassword = '';
      final reauthConfirm = await showDialog<bool>(
        context: context,
        builder: (reauthCtx) => AlertDialog(
          title: const Text('Confirma tu contraseña'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Por seguridad, ingresa tu contraseña actual para autorizar la eliminación de tu cuenta.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Contraseña',
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                  onChanged: (val) {
                    enteredPassword = val.trim();
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(reauthCtx, false),
              child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(reauthCtx, true),
              child: const Text('Confirmar y eliminar'),
            ),
          ],
        ),
      );

      if (reauthConfirm == true && enteredPassword.isNotEmpty && mounted) {
        error = await gastoProvider.eliminarCuentaYDatos(
          reauthPassword: enteredPassword,
          eliminarFotos: eliminarFotos,
        );
      } else {
        return;
      }
    }

    if (!mounted) return;

    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error, style: const TextStyle(color: Colors.white)),
          backgroundColor: AppColors.error,
        ),
      );
    } else {
      try {
        Provider.of<ChatProvider>(context, listen: false).clearConversation();
      } catch (e) {
        debugPrint('No se pudo limpiar ChatProvider al eliminar cuenta: $e');
      }
      await scanQueue.loadQueue();
      await settingsProvider.loadSettings();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cuenta y datos eliminados. Sesión cerrada.',
                style: TextStyle(color: Colors.black)),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    }
  }

  void _showNotificationSettingsModal(BuildContext context, SettingsProvider settings) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.78,
                ),
                child: Material(
                  key: const Key('sheet_surface_notifications'),
                  color: AppColors.surface,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  clipBehavior: Clip.antiAlias,
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade300,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                const Icon(Icons.notifications_active_outlined, color: AppColors.primaryDark, size: 22),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'Notificaciones',
                                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 20, color: AppColors.textSecondary),
                                  onPressed: () => Navigator.pop(modalCtx),
                                ),
                              ],
                            ),
                            const Text(
                              'Personaliza cómo y cuándo Rinde Más se comunica contigo.',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            SwitchListTile(
                              key: const Key('switch_notif_tasa_diaria'),
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primaryDark,
                              title: const Text(
                                'Tasa de cambio diaria',
                                style: TextStyle(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Aviso de lunes a viernes a las 8:30 a. m. con USD BCV y USDT P2P.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                              value: settings.tasaDiariaActiva,
                              onChanged: (val) {
                                unawaited(settings.setTasaDiariaActiva(val));
                                setModalState(() {});
                              },
                            ),
                            const Divider(height: 16, color: AppColors.border),
                            SwitchListTile(
                              key: const Key('switch_notif_recordatorios_pagos'),
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primaryDark,
                              title: const Text(
                                'Recordatorios de pagos',
                                style: TextStyle(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Avisos a las 9:00 a. m. para gastos fijos mensuales y semanales.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                              value: settings.recordatoriosPagosActivos,
                              onChanged: (val) {
                                unawaited(settings.setRecordatoriosPagosActivos(val));
                                setModalState(() {});
                              },
                            ),
                            const Divider(height: 16, color: AppColors.border),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primaryDark,
                              title: const Text(
                                'Recordatorio quincenal de compras',
                                style: TextStyle(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Avisos los sábados cada dos semanas para fotografiar facturas y comprobantes.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                              value: settings.recordatorioFinDeSemana,
                              onChanged: (val) {
                                setModalState(() {});
                                settings.setRecordatorioFinDeSemana(val);
                              },
                            ),
                            const Divider(height: 16, color: AppColors.border),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primaryDark,
                              title: const Text(
                                'Recordatorio de inactividad',
                                style: TextStyle(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Aviso suave si pasa un mes sin registrar gastos para mantener tu presupuesto al día.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                              value: settings.recordatoriosActivos,
                              onChanged: (val) {
                                setModalState(() {});
                                settings.setRecordatoriosActivos(val);
                              },
                            ),
                            const Divider(height: 16, color: AppColors.border),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.primaryDark,
                              title: const Text(
                                'Avisos y novedades',
                                style: TextStyle(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Notificaciones sobre nuevas funciones y mejoras importantes de Rinde Más.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                              value: settings.anunciosActivos,
                              onChanged: (val) {
                                setModalState(() {});
                                settings.setAnunciosActivos(val);
                              },
                            ),
                            const SizedBox(height: 20),
                            ElevatedButton(
                              onPressed: () => Navigator.pop(modalCtx),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.black,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              child: const Text('Listo', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
