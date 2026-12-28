import 'dart:async';
import '../widgets/app_bar_month_selector.dart';
import '../widgets/app_bar_privacy_button.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/datasources/remote/gemini_service.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/habitos_provider.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/scan_queue_provider.dart';
import 'dart:io';
import '../../services/notification_service.dart';
import '../../services/ai_insight_service.dart';
import '../../services/feature_discovery_service.dart';
import 'shopping_list_screen.dart';
import '../../services/sync_coordinator.dart';
import '../../services/update_service.dart';
import '../widgets/summary_card.dart';
import '../widgets/commitment_urgent_banner.dart';
import '../widgets/habit_streak_card.dart';
import '../widgets/habits_detail_sheet.dart';
import '../widgets/budget_bottom_sheet.dart';
import '../widgets/category_chart.dart';
import '../widgets/expense_card.dart';
import '../widgets/pending_expense_card.dart';
import '../widgets/ai_insight_card.dart';
import '../widgets/global_scan_queue_banner.dart';
import 'review_expense_screen.dart';
import 'commitments_screen.dart';
import 'chat_screen.dart';
import '../../data/models/gasto_model.dart';
import '../../data/models/gemini_extraction_result.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback? onNavigateToGastos;
  final VoidCallback? onNavigateToAnalysis;
  final VoidCallback? onNavigateToChat;
  final VoidCallback? onNavigateToSearch;
  final VoidCallback? onNavigateToCommitments;
  final VoidCallback? onAddExpense;
  final VoidCallback? onQuickPhotoExpense;
  final VoidCallback? onQuickVoiceExpense;
  final VoidCallback? onQuickManualExpense;
  final GeminiService? geminiService;
  final DatabaseHelper? dbHelper;
  final DateTime? currentDate;
  final Duration insightDebounceDuration;

  const DashboardScreen({
    Key? key,
    this.onNavigateToGastos,
    this.onNavigateToAnalysis,
    this.onNavigateToChat,
    this.onNavigateToSearch,
    this.onNavigateToCommitments,
    this.onAddExpense,
    this.onQuickPhotoExpense,
    this.onQuickVoiceExpense,
    this.onQuickManualExpense,
    this.geminiService,
    this.dbHelper,
    this.currentDate,
    this.insightDebounceDuration = const Duration(seconds: 3),
  }) : super(key: key);

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  String? _cachedGeminiText;
  String? _cachedGeminiCandidateId;
  String? _cachedGeminiKey;
  AiHiddenSignals? _hiddenSignals;
  String? _hiddenSignalsKey;
  String? _lastEvaluatedInsightKey;
  int _insightRequestId = 0;
  Timer? _geminiDebounceTimer;
  String? _dismissedSyncKey;

  static double _convertBudgetToLens(
    double amount,
    String fromMoneda,
    String toMoneda,
    SettingsProvider settings,
  ) {
    if (amount <= 0) return 0.0;
    if (fromMoneda == toMoneda) return amount;

    final double usdRate = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0;
    final double eurRate = settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : usdRate;

    double inUsd = amount;
    if (fromMoneda == 'VES') {
      inUsd = amount / usdRate;
    } else if (fromMoneda == 'EUR') {
      inUsd = (amount * eurRate) / usdRate;
    } else if (fromMoneda == 'USDT') {
      inUsd = amount;
    }

    if (toMoneda == 'USD' || toMoneda == 'USDT') {
      return inUsd;
    } else if (toMoneda == 'VES') {
      return inUsd * usdRate;
    } else if (toMoneda == 'EUR') {
      return eurRate > 0 ? (inUsd * usdRate) / eurRate : inUsd;
    }
    return amount;
  }

  @override
  void initState() {
    super.initState();
    // Registrar actividad del usuario y reprogramar recordatorio de inactividad a 7 días
    NotificationService.instance.recordActivityAndReschedule();
  }

  @override
  void dispose() {
    _geminiDebounceTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchBackgroundGeminiInsight({
    required int requestId,
    required String insightKey,
    required List<GastoModel> gastosSnapshot,
    required int selectedYear,
    required int selectedMonth,
    required double totalMesUsd,
    required double budgetUsd,
    required double metaUsd,
    required String monedaLente,
    required AiHiddenSignals signals,
    required DateTime effectiveNow,
    List<String> unusedDiscoveryIds = const [],
    bool allowDiscovery = false,
    String featureMask = '',
  }) async {
    final geminiText = await AiInsightService.refreshBackgroundInsightIfNeeded(
      gastos: gastosSnapshot,
      selectedYear: selectedYear,
      selectedMonth: selectedMonth,
      totalMesUsd: totalMesUsd,
      presupuestoUsd: budgetUsd,
      metaAhorroUsd: metaUsd,
      monedaLente: monedaLente,
      hiddenSignals: signals,
      currentDate: effectiveNow,
      geminiService: widget.geminiService,
      unusedDiscoveryIds: unusedDiscoveryIds,
      allowDiscovery: allowDiscovery,
      featureMask: featureMask,
    );

    if (!mounted || requestId != _insightRequestId) return;
    final String? candidateId = geminiText != null
        ? await AiInsightService.getCachedGeminiCandidateId(
            year: selectedYear,
            month: selectedMonth,
            expectedSignature: AiInsightService.buildContextSignature(
              expenseSignature: AiInsightService.buildExpenseSignature(
                year: selectedYear,
                month: selectedMonth,
                gastos: gastosSnapshot,
                totalMesUsd: totalMesUsd,
              ),
              featureMask: featureMask,
            ),
            currentDate: effectiveNow,
          )
        : null;
    if (!mounted || requestId != _insightRequestId) return;
    final nextKey = geminiText != null ? insightKey : null;
    if (geminiText != _cachedGeminiText ||
        candidateId != _cachedGeminiCandidateId ||
        nextKey != _cachedGeminiKey) {
      setState(() {
        _cachedGeminiText = geminiText;
        _cachedGeminiCandidateId = candidateId;
        _cachedGeminiKey = nextKey;
      });
    }
  }

  Future<void> _syncDynamicAiInsight(
    GastoProvider gastoProvider,
    SettingsProvider settings, {
    required String expenseSignature,
    required String insightKey,
    required DateTime effectiveNow,
  }) async {
    if (_lastEvaluatedInsightKey == insightKey) return;
    final bool isColdStart = _lastEvaluatedInsightKey == null;
    _lastEvaluatedInsightKey = insightKey;
    final int requestId = ++_insightRequestId;

    _geminiDebounceTimer?.cancel();
    _geminiDebounceTimer = null;

    final List<GastoModel> gastosSnapshot =
        List<GastoModel>.from(gastoProvider.gastos);
    final int selectedYear = gastoProvider.selectedYear;
    final int selectedMonth = gastoProvider.selectedMonth;
    final double totalMesUsd = gastoProvider.totalMesUsd;
    final double totalMesUsdt = gastoProvider.totalMesUsdt;
    final String monedaLente = settings.monedaPrincipal;

    final budgetUsd = _convertBudgetToLens(
      gastoProvider.presupuestoGeneral,
      gastoProvider.monedaPresupuesto,
      'USD',
      settings,
    );
    final metaUsd = _convertBudgetToLens(
      gastoProvider.metaAhorro,
      gastoProvider.monedaPresupuesto,
      'USD',
      settings,
    );

    final signals = await AiInsightService.computeHiddenSignals(
      gastos: gastosSnapshot,
      selectedYear: selectedYear,
      selectedMonth: selectedMonth,
      totalMesUsd: totalMesUsd,
      totalMesUsdt: totalMesUsdt,
      currentDate: effectiveNow,
      dbHelper: widget.dbHelper,
      periodoObservadoMesAnterior: gastoProvider.periodoObservadoMesAnterior,
    );

    if (!mounted || requestId != _insightRequestId) return;
    setState(() {
      _hiddenSignals = signals;
      _hiddenSignalsKey = insightKey;
    });

    final bool isCurrentMonth =
        selectedYear == effectiveNow.year && selectedMonth == effectiveNow.month;

    await FeatureDiscoveryService.seedIfNeeded(
      gastos: gastosSnapshot,
      currentDate: effectiveNow,
    );
    final unusedDiscoveryIds = await FeatureDiscoveryService.getUnusedFeatureIds();
    final canShowDiscovery = await FeatureDiscoveryService.canShowDiscoveryToday(
      currentDate: effectiveNow,
    );
    final featureMask = await FeatureDiscoveryService.buildFeatureMask();
    if (!mounted || requestId != _insightRequestId) return;

    final bool hasCriticalAlert = budgetUsd > 0 &&
        totalMesUsd > (budgetUsd - metaUsd).clamp(0.0, double.infinity);
    final bool allowDiscovery = isCurrentMonth &&
        canShowDiscovery &&
        unusedDiscoveryIds.isNotEmpty &&
        !hasCriticalAlert;
    final String effectiveSignature = AiInsightService.buildContextSignature(
      expenseSignature: expenseSignature,
      featureMask: featureMask,
    );

    final bool meetsMinExpenses =
        gastosSnapshot.length >= AiInsightService.minExpensesForBackgroundGemini ||
            (gastosSnapshot.length >= AiInsightService.minExpensesForNewUserGemini &&
                allowDiscovery);

    if (!isCurrentMonth || !meetsMinExpenses) {
      await _fetchBackgroundGeminiInsight(
        requestId: requestId,
        insightKey: insightKey,
        gastosSnapshot: gastosSnapshot,
        selectedYear: selectedYear,
        selectedMonth: selectedMonth,
        totalMesUsd: totalMesUsd,
        budgetUsd: budgetUsd,
        metaUsd: metaUsd,
        monedaLente: monedaLente,
        signals: signals,
        effectiveNow: effectiveNow,
        unusedDiscoveryIds: unusedDiscoveryIds,
        allowDiscovery: allowDiscovery,
        featureMask: featureMask,
      );
      return;
    }

    // Validar y purgar caché obsoleta en disco de inmediato (antes del debounce)
    final cachedValid = await AiInsightService.getCachedGeminiInsight(
      year: selectedYear,
      month: selectedMonth,
      expectedSignature: effectiveSignature,
      currentDate: effectiveNow,
    );

    if (!mounted || requestId != _insightRequestId) return;
    if (cachedValid != null) {
      final cachedCandId = await AiInsightService.getCachedGeminiCandidateId(
        year: selectedYear,
        month: selectedMonth,
        expectedSignature: effectiveSignature,
        currentDate: effectiveNow,
      );
      if (!mounted || requestId != _insightRequestId) return;
      if (cachedValid != _cachedGeminiText ||
          cachedCandId != _cachedGeminiCandidateId ||
          _cachedGeminiKey != insightKey) {
        setState(() {
          _cachedGeminiText = cachedValid;
          _cachedGeminiCandidateId = cachedCandId;
          _cachedGeminiKey = insightKey;
        });
      }
      return;
    }

    if (_cachedGeminiText != null ||
        _cachedGeminiCandidateId != null ||
        _cachedGeminiKey != null) {
      setState(() {
        _cachedGeminiText = null;
        _cachedGeminiCandidateId = null;
        _cachedGeminiKey = null;
      });
    }

    if (isColdStart || widget.insightDebounceDuration <= Duration.zero) {
      await _fetchBackgroundGeminiInsight(
        requestId: requestId,
        insightKey: insightKey,
        gastosSnapshot: gastosSnapshot,
        selectedYear: selectedYear,
        selectedMonth: selectedMonth,
        totalMesUsd: totalMesUsd,
        budgetUsd: budgetUsd,
        metaUsd: metaUsd,
        monedaLente: monedaLente,
        signals: signals,
        effectiveNow: effectiveNow,
        unusedDiscoveryIds: unusedDiscoveryIds,
        allowDiscovery: allowDiscovery,
        featureMask: featureMask,
      );
    } else {
      _geminiDebounceTimer = Timer(widget.insightDebounceDuration, () {
        if (!mounted || requestId != _insightRequestId) return;
        unawaited(
          _fetchBackgroundGeminiInsight(
            requestId: requestId,
            insightKey: insightKey,
            gastosSnapshot: gastosSnapshot,
            selectedYear: selectedYear,
            selectedMonth: selectedMonth,
            totalMesUsd: totalMesUsd,
            budgetUsd: budgetUsd,
            metaUsd: metaUsd,
            monedaLente: monedaLente,
            signals: signals,
            effectiveNow: effectiveNow,
            unusedDiscoveryIds: unusedDiscoveryIds,
            allowDiscovery: allowDiscovery,
            featureMask: featureMask,
          ),
        );
      });
    }
  }

  HabitosProvider? _maybeHabitosProvider(BuildContext context) {
    try {
      return Provider.of<HabitosProvider>(context);
    } on ProviderNotFoundException {
      return null;
    }
  }

  CommitmentsProvider? _maybeCommitmentsProvider(BuildContext context) {
    try {
      return Provider.of<CommitmentsProvider>(context);
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _openCommitmentsScreen() {
    if (widget.onNavigateToCommitments != null) {
      widget.onNavigateToCommitments!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CommitmentsScreen(currentDate: widget.currentDate),
      ),
    );
  }

  void _openHabitsDetailSheet(HabitosProvider habitosProvider) {
    HabitsDetailSheet.show(
      context,
      habitosProvider: habitosProvider,
      onRecoverWithExpense: (dia) async {
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ReviewExpenseScreen(
              initialFecha: dia.fechaIso,
              onExpenseSaved: (savedGasto) async {
                final targetIso = savedGasto.fecha.trim();
                final ok = await habitosProvider.registrarRecuperacionConGasto(
                  fechaTarget: targetIso,
                  gastoUuid: savedGasto.uuid,
                );
                if (ok && mounted) {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  if (messenger != null) {
                    messenger.hideCurrentSnackBar();
                    messenger.showSnackBar(
                      const SnackBar(
                        backgroundColor: AppColors.primaryDark,
                        duration: Duration(seconds: 3),
                        content: Text(
                          'Día recuperado con puesta al día',
                          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
                        ),
                      ),
                    );
                  }
                }
              },
            ),
          ),
        );
      },
      onFeedbackMessage: (msg) {
        if (!mounted) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            backgroundColor: AppColors.primaryDark,
            duration: const Duration(seconds: 3),
            content: Text(
              msg,
              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final gastoProvider = Provider.of<GastoProvider>(context);
    final habitosProvider = _maybeHabitosProvider(context);
    final commitmentsProvider = _maybeCommitmentsProvider(context);
    final scanQueue = Provider.of<ScanQueueProvider>(context);
    final settings = Provider.of<SettingsProvider>(context);
    final mesNombre = DateFormatter.getMonthName(gastoProvider.selectedMonth);
    final anio = gastoProvider.selectedYear;
    final DateTime effectiveNow = widget.currentDate ?? DateTime.now();
    final bool isCurrentMonthView = effectiveNow.year == gastoProvider.selectedYear &&
        effectiveNow.month == gastoProvider.selectedMonth;
    final bool isDayZero = !gastoProvider.isLoading &&
        gastoProvider.gastos.isEmpty &&
        gastoProvider.ultimoMesConGastos == null &&
        scanQueue.readyItems.isEmpty &&
        scanQueue.pendingItems.isEmpty &&
        !scanQueue.isProcessing;
    final String todayIso = effectiveNow.toIso8601String().substring(0, 10);
    final String currentExpenseSignature = AiInsightService.buildExpenseSignature(
      year: gastoProvider.selectedYear,
      month: gastoProvider.selectedMonth,
      gastos: gastoProvider.gastos,
      totalMesUsd: gastoProvider.totalMesUsd,
    );
    final String currentInsightKey = '${todayIso}_$currentExpenseSignature';

    if (gastoProvider.isLoading) {
      _geminiDebounceTimer?.cancel();
      _geminiDebounceTimer = null;
    } else if (_lastEvaluatedInsightKey != currentInsightKey) {
      _syncDynamicAiInsight(
        gastoProvider,
        settings,
        expenseSignature: currentExpenseSignature,
        insightKey: currentInsightKey,
        effectiveNow: effectiveNow,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Rinde Más',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
        actions: [
          const AppBarMonthSelector(),
          const SizedBox(width: 4),
          const AppBarPrivacyButton(keyPrefix: 'dashboard_'),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('dashboard_search_button'),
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
            key: const Key('dashboard_ai_chat_button'),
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
            onPressed: () {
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
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          const GlobalScanQueueBanner(),
          Expanded(
            child: RefreshIndicator(
        onRefresh: () async {
          await gastoProvider.sincronizarConFirestore();
          await scanQueue.loadReadyItems();
          await scanQueue.loadPendingItems();
          await scanQueue.processPendingItems();
          if (mounted) {
            final syncState = gastoProvider.syncState;
            if (syncState.status == SyncStatus.error && syncState.errorMessage != null) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(syncState.errorMessage!),
                  backgroundColor: AppColors.error,
                  duration: const Duration(seconds: 3),
                ),
              );
            }
          }
        },
        color: AppColors.primary,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            if (gastoProvider.hasPendingReplaceBlock) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF59E0B), width: 1.5),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: const [
                        Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 22),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Sincronización pendiente interrumpida',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'La descarga de tus datos de la nube se detuvo. Para evitar pérdida de información, completa la descarga antes de registrar gastos.',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () async {
                            await gastoProvider.cerrarSesion();
                          },
                          child: const Text(
                            'Cerrar sesión',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: () async {
                            final err = await gastoProvider.retryPendingReplace();
                            if (err != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(err),
                                  backgroundColor: AppColors.error,
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.refresh, size: 16, color: Colors.black),
                          label: const Text(
                            'Reintentar',
                            style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            ValueListenableBuilder<SyncState>(
              valueListenable: gastoProvider.syncStateListenable,
              builder: (builderContext, syncState, _) {
                final syncKey =
                    '${syncState.errorCode ?? 'unknown'}:${syncState.errorMessage ?? ''}';
                final showBanner = !gastoProvider.hasPendingReplaceBlock &&
                    syncState.shouldShowBanner &&
                    syncKey != _dismissedSyncKey;
                if (!showBanner) return const SizedBox.shrink();

                final isPermissionDenied = syncState.isPermissionDenied;
                return Container(
                  key: const Key('dashboard_sync_error_banner'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isPermissionDenied ? AppColors.errorTint : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isPermissionDenied ? AppColors.errorBorder : AppColors.warning,
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isPermissionDenied
                                ? Icons.error_outline_rounded
                                : Icons.warning_amber_rounded,
                            color: isPermissionDenied ? AppColors.errorStrong : AppColors.caution,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isPermissionDenied
                                  ? 'Actualiza Rinde Más desde Google Play'
                                  : 'No se pudo sincronizar con la nube',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (syncState.errorMessage != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          syncState.errorMessage!,
                          style: const TextStyle(
                            color: AppColors.textSpent,
                            fontSize: 12,
                            height: 1.3,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          ElevatedButton(
                            key: const Key('dashboard_sync_error_action'),
                            onPressed: () async {
                              if (isPermissionDenied) {
                                await UpdateService.openDownloadUrl();
                              } else {
                                setState(() {
                                  _dismissedSyncKey = null;
                                });
                                await gastoProvider.sincronizarConFirestore();
                                if (!mounted) return;
                                final updated = gastoProvider.syncState;
                                if (updated.status == SyncStatus.completada) {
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
                                } else if (updated.status == SyncStatus.error &&
                                    updated.errorMessage != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(updated.errorMessage!),
                                      backgroundColor: AppColors.error,
                                      duration: const Duration(seconds: 3),
                                    ),
                                  );
                                }
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primaryDark,
                              foregroundColor: Colors.black,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: Text(
                              isPermissionDenied ? 'Ir a Google Play' : 'Reintentar',
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            key: const Key('dashboard_sync_error_dismiss'),
                            onPressed: () {
                              setState(() {
                                _dismissedSyncKey = syncKey;
                              });
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.textSpent,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Ocultar',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
            if (gastoProvider.presupuestoPropuesto != null) ...[
              Builder(
                builder: (bannerContext) {
                  final propuesta = gastoProvider.presupuestoPropuesto!;
                  final mesOrigenNombre =
                      DateFormatter.getMonthName(propuesta.mesOrigen).toLowerCase();
                  final String tituloBanner = propuesta.general > 0
                      ? '¿Mantienes tu presupuesto de $mesOrigenNombre (${CurrencyFormatter.formatAmountMaybeMasked(propuesta.general, propuesta.moneda, hideAmounts: settings.modoPrivacidad)})?'
                      : '¿Mantienes tus presupuestos de $mesOrigenNombre?';

                  return Container(
                    key: const Key('budget_proposal_banner'),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFDF5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.primaryLight, width: 1.2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  tituloBanner,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              key: const Key('budget_proposal_dismiss_btn'),
                              icon: const Icon(
                                Icons.close,
                                size: 18,
                                color: AppColors.textSecondary,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              tooltip: 'Descartar',
                              onPressed: () {
                                gastoProvider.descartarPresupuestoPropuesto();
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ElevatedButton(
                              key: const Key('budget_proposal_adjust_btn'),
                              onPressed: () {
                                BudgetBottomSheet.show(
                                  bannerContext,
                                  initialPropuesto: propuesta,
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primaryDark,
                                foregroundColor: Colors.black,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: const Text(
                                'Ajustar',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              key: const Key('budget_proposal_keep_btn'),
                              onPressed: () async {
                                final ok = await gastoProvider
                                    .confirmarPresupuestoPropuesto();
                                if (!mounted || !ok) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Presupuesto aplicado para $mesNombre',
                                      style: const TextStyle(
                                        color: Colors.black,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    backgroundColor: AppColors.primaryDark,
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.textPrimary,
                                backgroundColor: AppColors.surface,
                                side: const BorderSide(color: AppColors.border),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: const Text(
                                'Mantener',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            if (commitmentsProvider != null && commitmentsProvider.resumen.tieneUrgentes)
              CommitmentUrgentBanner(
                resumen: commitmentsProvider.resumen,
                monedaLente: settings.monedaPrincipal,
                hideAmounts: settings.modoPrivacidad,
                onTap: _openCommitmentsScreen,
              ),
            SummaryCard(
              totalUsd: gastoProvider.totalMesUsd,
              totalVes: gastoProvider.totalMesVes,
              totalUsdt: gastoProvider.totalMesUsdt,
              totalEur: gastoProvider.totalMesEur,
              periodo: '$mesNombre $anio',
              monedaPrincipal: settings.monedaPrincipal,
              tasaCambio: settings.tasaCambioVesUsd,
              tasaEur: settings.tasaCambioVesEur,
              tasaUsdt: settings.tasaCambioVesUsdt,
              presupuestoGeneral: gastoProvider.presupuestoGeneral,
              metaAhorro: gastoProvider.metaAhorro,
              monedaPresupuesto: gastoProvider.monedaPresupuesto,
              mes: gastoProvider.selectedMonth,
              anio: gastoProvider.selectedYear,
              onMonedaChanged: (moneda) => settings.setMonedaPrincipal(moneda),
              hideAmounts: settings.modoPrivacidad,
              isFirstTimeEmpty: isDayZero,
              compromisosPorPagar:
                  commitmentsProvider?.resumen.totalEnLente(settings.monedaPrincipal) ?? 0.0,
              compromisosPendientesCount:
                  commitmentsProvider?.resumen.cantidadPendientes ?? 0,
              onOpenCommitments:
                  commitmentsProvider != null ? _openCommitmentsScreen : null,
            ),
            if (habitosProvider != null &&
                habitosProvider.snapshot != null &&
                !(isDayZero && habitosProvider.snapshot!.rachaActual == 0)) ...[
              const SizedBox(height: 16),
              HabitStreakCard(
                snapshot: habitosProvider.snapshot!,
                onOpenDetails: () => _openHabitsDetailSheet(habitosProvider),
                onConfirmSinGastoHoy: () => habitosProvider.confirmarSinGastoHoy(),
                onRevocarSinGastoHoy: () => habitosProvider.revocarSinGastoHoy(),
              ),
            ],
            const SizedBox(height: 16),
            ...() {
              final String budgetMoneda = gastoProvider.monedaPresupuesto;
              final String activeMoneda = settings.monedaPrincipal;
              final double usdRate = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0;
              final double eurRate = settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : usdRate;

              final double budgetGeneral = _convertBudgetToLens(
                gastoProvider.presupuestoGeneral,
                budgetMoneda,
                activeMoneda,
                settings,
              );
              final double metaAhorroInLens = _convertBudgetToLens(
                gastoProvider.metaAhorro,
                budgetMoneda,
                activeMoneda,
                settings,
              );
              final Map<String, double> categoryBudgets = gastoProvider.presupuestosPorCategoria.map(
                (k, v) => MapEntry(k, _convertBudgetToLens(v, budgetMoneda, activeMoneda, settings)),
              );

              final Map<String, double> categoryTotals;
              final double totalMes;

              if (activeMoneda == 'VES') {
                categoryTotals = gastoProvider.totalesPorCategoriaVes;
                totalMes = gastoProvider.totalMesVes > 0
                    ? gastoProvider.totalMesVes
                    : (gastoProvider.totalMesUsd * usdRate);
              } else if (activeMoneda == 'USD') {
                categoryTotals = gastoProvider.totalesPorCategoria;
                totalMes = gastoProvider.totalMesUsd;
              } else if (activeMoneda == 'USDT') {
                categoryTotals = gastoProvider.totalesPorCategoriaUsdt.isNotEmpty
                    ? gastoProvider.totalesPorCategoriaUsdt
                    : gastoProvider.totalesPorCategoria;
                totalMes = gastoProvider.totalMesUsdt > 0
                    ? gastoProvider.totalMesUsdt
                    : gastoProvider.totalMesUsd;
              } else {
                // EUR: usar los totales congelados en EUR o fallback proporcional
                final double vesEquiv = gastoProvider.totalMesVes > 0
                    ? gastoProvider.totalMesVes
                    : (gastoProvider.totalMesUsd * usdRate);
                categoryTotals = gastoProvider.totalesPorCategoriaEur.isNotEmpty
                    ? gastoProvider.totalesPorCategoriaEur
                    : (gastoProvider.totalesPorCategoriaVes.isNotEmpty
                        ? gastoProvider.totalesPorCategoriaVes.map((k, v) => MapEntry(k, eurRate > 0 ? (v / eurRate) : 0.0))
                        : gastoProvider.totalesPorCategoria.map((k, v) => MapEntry(
                              k,
                              eurRate > 0 ? ((v * usdRate) / eurRate) : v,
                            )));
                totalMes = gastoProvider.totalMesEur > 0
                    ? gastoProvider.totalMesEur
                    : (eurRate > 0 ? (vesEquiv / eurRate) : gastoProvider.totalMesUsd);
              }

              return <Widget>[
                AiInsightCard(
                  gastos: gastoProvider.gastos,
                  presupuestoGeneral: budgetGeneral,
                  metaAhorro: metaAhorroInLens,
                  totalesPorCategoria: categoryTotals,
                  presupuestosPorCategoria: categoryBudgets,
                  totalGastadoMes: totalMes,
                  monedaPresupuesto: activeMoneda,
                  tasaCambio: settings.tasaCambioVesUsd,
                  mes: gastoProvider.selectedMonth,
                  anio: gastoProvider.selectedYear,
                  onChatTap: widget.onNavigateToChat,
                  currentDate: widget.currentDate,
                  cachedGeminiText: _cachedGeminiKey == currentInsightKey
                      ? _cachedGeminiText
                      : null,
                  discoveryActionId: _cachedGeminiKey == currentInsightKey
                      ? _cachedGeminiCandidateId
                      : null,
                  onDiscoveryActionTap: (actionId) {
                    FeatureDiscoveryService.markUsed(actionId);
                    if (actionId == FeatureDiscoveryService.idScanner) {
                      widget.onQuickPhotoExpense?.call();
                    } else if (actionId == FeatureDiscoveryService.idVoice) {
                      widget.onQuickVoiceExpense?.call();
                    } else if (actionId == FeatureDiscoveryService.idShoppingList) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ShoppingListScreen(showBackButton: true),
                        ),
                      );
                    }
                  },
                  hiddenSignals: _hiddenSignalsKey == currentInsightKey
                      ? _hiddenSignals
                      : null,
                  periodoObservado: gastoProvider.periodoObservado,
                  savingsSnapshot: gastoProvider.periodoObservado != null
                      ? gastoProvider.savingsSnapshot
                      : null,
                  hideAmounts: settings.modoPrivacidad,
                  isFirstTimeEmpty: isDayZero,
                ),
                const SizedBox(height: 16),
                if (gastoProvider.totalesPorCategoria.isNotEmpty ||
                    gastoProvider.totalesPorCategoriaVes.isNotEmpty ||
                    gastoProvider.presupuestosPorCategoria.isNotEmpty) ...[
                  CategoryChart(
                    categoryTotals: categoryTotals,
                    categoryBudgets: categoryBudgets,
                    presupuestoGeneral: budgetGeneral,
                    totalGastadoMes: totalMes,
                    gastosMes: gastoProvider.gastos,
                    onSetBudget: (categoria, budget) async {
                      await gastoProvider.setPresupuestoCategoria(
                        categoria,
                        budget,
                        moneda: activeMoneda,
                      );
                    },
                    monedaPrincipal: activeMoneda,
                    showBudgetBars: false,
                    onNavigateToAnalysis: widget.onNavigateToAnalysis,
                    tasaCambio: settings.tasaCambioVesUsd,
                    tasaEur: settings.tasaCambioVesEur,
                    tasaUsdt: settings.tasaCambioVesUsdt,
                    hideAmounts: settings.modoPrivacidad,
                  ),
                  const SizedBox(height: 16),
                ],
              ];
            }(),
            if (!(isDayZero && isCurrentMonthView))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Gastos recientes',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (gastoProvider.gastos.length > 5 && widget.onNavigateToGastos != null)
                      InkWell(
                        onTap: widget.onNavigateToGastos,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.cardLighter,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Ver todos',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                ),
                              ),
                              SizedBox(width: 4),
                              Icon(Icons.arrow_forward, size: 11, color: AppColors.textPrimary),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (gastoProvider.isLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
              )
            else if (gastoProvider.gastos.isEmpty && scanQueue.readyItems.isEmpty)
              _buildEmptyState(gastoProvider, isDayZero: isDayZero)
            else ...() {
              final List<Widget> cards = [];

              for (final item in scanQueue.readyItems) {
                final result = GeminiExtractionResult.fromQueueJson(item['extracted_data']);
                final file = File((item['image_path'] as String?) ?? '');
                
                final double totalOrig = result.totalOriginal;
                final double tasa = (result.moneda == 'VES' && result.tasaCambioDetectada != null && result.tasaCambioDetectada! > 0)
                    ? result.tasaCambioDetectada!
                    : (settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0);
                final double totalUsd = CurrencyFormatter.convertAmount(
                  totalOrig,
                  result.moneda,
                  'USD',
                  settings.tasaCambioVesUsd,
                  tasaEur: settings.tasaCambioVesEur,
                  tasaUsdt: settings.tasaCambioVesUsdt,
                );

                final dummyGasto = GastoModel(
                  uuid: 'pending_${item['id']}',
                  fecha: result.fecha,
                  comercio: result.comercio,
                  moneda: result.moneda,
                  totalOriginal: (totalOrig * 100).round(),
                  totalUsd: (totalUsd * 100).round(),
                  tasaCambio: tasa,
                  categoria: 'Pendiente',
                  creadoEn: DateTime.now().toIso8601String(),
                  items: result.items,
                );

                cards.add(
                  PendingExpenseCard(
                    key: ValueKey('pending_${item['id']}'),
                    gasto: dummyGasto,
                    monedaPrincipal: settings.monedaPrincipal,
                    tasaCambio: settings.tasaCambioVesUsd,
                    tasaEur: settings.tasaCambioVesEur,
                    tasaUsdt: settings.tasaCambioVesUsdt,
                    hideAmounts: settings.modoPrivacidad,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => ReviewExpenseScreen(
                            imageFile: file.existsSync() ? file : null,
                            extractedData: result,
                            queueItemId: item['id'],
                          ),
                        ),
                      ).then((_) {
                        scanQueue.loadReadyItems();
                      });
                    },
                  ),
                );
              }

              final displayedGastos = gastoProvider.gastos.take(5).toList();

              final fixedUuids = commitmentsProvider?.fixedExpenseUuids ?? const <String>{};
              cards.addAll(displayedGastos.map<Widget>((gasto) {
                final bool isFixed = fixedUuids.contains(gasto.uuid);
                return ExpenseCard(
                  key: ValueKey(gasto.id ?? gasto.comercio),
                  gasto: gasto,
                  monedaPrincipal: settings.monedaPrincipal,
                  tasaCambio: settings.tasaCambioVesUsd,
                  tasaEur: settings.tasaCambioVesEur,
                  tasaUsdt: settings.tasaCambioVesUsdt,
                  hideAmounts: settings.modoPrivacidad,
                  isFixedExpense: isFixed,
                  onEdit: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => ReviewExpenseScreen(
                          existingGasto: gasto,
                          hideItemsSection: isFixed && gasto.items.isEmpty,
                        ),
                      ),
                    );
                  },
                  onDuplicate: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => ReviewExpenseScreen(
                          templateGasto: gasto,
                          hideItemsSection: isFixed && gasto.items.isEmpty,
                        ),
                      ),
                    );
                  },
                  onDelete: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: AppColors.card,
                        title: const Text('Eliminar Factura', style: TextStyle(color: AppColors.textPrimary)),
                        content: Text(
                          '¿Deseas eliminar el gasto de "${gasto.comercio}"?',
                          style: const TextStyle(color: AppColors.textSecondary),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Eliminar', style: TextStyle(color: AppColors.error)),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true && gasto.id != null) {
                      gastoProvider.eliminarGasto(gasto.id!);
                    }
                  },
                );
              }));

              if (gastoProvider.gastos.length > 5 && widget.onNavigateToGastos != null) {
                cards.add(
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      key: const Key('btn_ver_todos_los_gastos'),
                      onPressed: widget.onNavigateToGastos,
                      icon: const Icon(Icons.receipt_long, size: 18),
                      label: Text(
                        'Ver todos los gastos (${gastoProvider.gastos.length})',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: const BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                );
              }

              return cards;
            }(),
            const SizedBox(height: 80),
          ],
        ),
      ),
    ),
  ],
),
);
  }

  Widget _buildDayZeroEmptyState() {
    return Container(
      key: const Key('dashboard_day_zero_empty_card'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          const Text(
            'Registra tu primera compra',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Elige cómo prefieres empezar o usa el botón "+" en cualquier momento:',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _buildDayZeroQuickAction(
                  key: const Key('day_zero_quick_photo_btn'),
                  icon: Icons.camera_alt_outlined,
                  label: 'Con foto',
                  onTap: widget.onQuickPhotoExpense ?? widget.onAddExpense,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildDayZeroQuickAction(
                  key: const Key('day_zero_quick_voice_btn'),
                  icon: Icons.mic_none_outlined,
                  label: 'Por voz',
                  onTap: widget.onQuickVoiceExpense ?? widget.onAddExpense,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildDayZeroQuickAction(
                  key: const Key('day_zero_quick_manual_btn'),
                  icon: Icons.edit_outlined,
                  label: 'Escribir',
                  onTap: widget.onQuickManualExpense ?? widget.onAddExpense,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayZeroQuickAction({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return Material(
      color: AppColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.primaryDark),
                ),
                child: Icon(icon, size: 17, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(GastoProvider gastoProvider, {bool isDayZero = false}) {
    final now = widget.currentDate ?? DateTime.now();
    final isCurrentMonth = (now.year == gastoProvider.selectedYear && now.month == gastoProvider.selectedMonth);

    if (isDayZero && isCurrentMonth) {
      return _buildDayZeroEmptyState();
    }

    final mesActualNombre = DateFormatter.getMonthName(now.month);
    final mesSeleccionadoNombre = DateFormatter.getMonthName(gastoProvider.selectedMonth);

    final ultimo = gastoProvider.ultimoMesConGastos;
    final int? ultimoAnio = ultimo?['year'];
    final int? ultimoMes = ultimo?['month'];

    final bool ultimoEsMesActual = ultimo != null &&
        ultimoAnio == now.year &&
        ultimoMes == now.month;

    final int selectedYm = gastoProvider.selectedYear * 12 + gastoProvider.selectedMonth;
    final int currentYm = now.year * 12 + now.month;
    final int? ultimoYm = (ultimoAnio != null && ultimoMes != null)
        ? (ultimoAnio * 12 + ultimoMes)
        : null;

    final bool tieneGastosEnOtroMes = !isCurrentMonth &&
        ultimo != null &&
        ultimoAnio != null &&
        ultimoMes != null &&
        (ultimoAnio != gastoProvider.selectedYear || ultimoMes != gastoProvider.selectedMonth);
    final String? ultimoMesNombre = tieneGastosEnOtroMes ? DateFormatter.getMonthName(ultimoMes) : null;

    final String titulo = isCurrentMonth
        ? 'Sin gastos este mes'
        : 'Sin gastos en $mesSeleccionadoNombre ${gastoProvider.selectedYear}';

    final String subtitulo = isCurrentMonth
        ? 'Registra tu primera compra del mes con el botón "+" o escanea un recibo para empezar.'
        : (tieneGastosEnOtroMes
            ? 'Tus compras registradas más recientes corresponden a $ultimoMesNombre $ultimoAnio.'
            : 'Estás consultando un período sin compras registradas.');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(
            tieneGastosEnOtroMes ? Icons.calendar_today_outlined : Icons.receipt_long_outlined,
            size: 36,
            color: tieneGastosEnOtroMes ? AppColors.primaryDark : AppColors.textMuted,
          ),
          const SizedBox(height: 8),
          Text(
            titulo,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitulo,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          if (!isCurrentMonth && ultimoEsMesActual) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('empty_state_return_to_current_month_btn'),
                onPressed: () => gastoProvider.resetearAMesActual(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: currentYm < selectedYm
                      ? [
                          const Icon(Icons.arrow_back, size: 16),
                          const SizedBox(width: 8),
                          Text(
                            'Volver al mes actual ($mesActualNombre ${now.year})',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ]
                      : [
                          Text(
                            'Volver al mes actual ($mesActualNombre ${now.year})',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward, size: 16),
                        ],
                ),
              ),
            ),
          ],
          if (tieneGastosEnOtroMes && !ultimoEsMesActual) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('empty_state_jump_to_latest_btn'),
                onPressed: () => gastoProvider.cambiarMes(ultimoAnio, ultimoMes),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: (ultimoYm != null && ultimoYm < selectedYm)
                      ? [
                          const Icon(Icons.arrow_back, size: 16),
                          const SizedBox(width: 8),
                          Text(
                            'Ver gastos de $ultimoMesNombre $ultimoAnio',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ]
                      : [
                          Text(
                            'Ver gastos de $ultimoMesNombre $ultimoAnio',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward, size: 16),
                        ],
                ),
              ),
            ),
          ],
          if (!isCurrentMonth && !ultimoEsMesActual) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('empty_state_return_to_current_month_btn'),
                onPressed: () => gastoProvider.resetearAMesActual(),
                icon: const Icon(Icons.today, size: 16, color: AppColors.textSecondary),
                label: Text(
                  'Volver a $mesActualNombre ${now.year} (Mes actual)',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFFD1D5DB), width: 1.2),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          if (isCurrentMonth && !tieneGastosEnOtroMes && widget.onAddExpense != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('empty_state_add_expense_btn'),
                onPressed: widget.onAddExpense,
                icon: const Icon(Icons.add, size: 18),
                label: const Text(
                  'Agregar gasto',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
