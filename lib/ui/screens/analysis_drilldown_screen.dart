import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/gasto_model.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/settings_provider.dart';
import '../widgets/commitment_template_sheet.dart';
import '../widgets/currency_radiography_card.dart';
import '../widgets/expense_card.dart';
import '../widgets/purchase_radiography_card.dart';
import 'chat_screen.dart';
import 'review_expense_screen.dart';

/// Modo de filtrado para la pantalla de desglose desde Análisis.
enum AnalysisDrilldownMode {
  purchaseSize,
  category,
  currency,
}

/// Ordenamiento disponible en el desglose de compras.
enum AnalysisDrilldownSort {
  amountDesc,
  dateDesc,
}

class _DrilldownExpenseEntry {
  final GastoModel gasto;
  final double fullAmountInLens;
  final double effectiveAmountInLens;
  final bool isPartialCategoryContribution;

  const _DrilldownExpenseEntry({
    required this.gasto,
    required this.fullAmountInLens,
    required this.effectiveAmountInLens,
    required this.isPartialCategoryContribution,
  });
}

/// Pantalla reutilizable de desglose de gastos abierta mediante `Navigator.push`
/// desde las tarjetas de `AnalysisScreen` (Radiografía de Compras, Control por
/// Categoría y Moneda de origen). Al pulsar Atrás regresa exactamente al punto
/// de scroll previo en Análisis.
class AnalysisDrilldownScreen extends StatefulWidget {
  final AnalysisDrilldownMode mode;
  final PurchaseSizeBucket? initialSizeBucket;
  final String? initialFilterValue;
  final Widget Function(BuildContext context, String prompt)? chatScreenBuilder;

  const AnalysisDrilldownScreen({
    super.key,
    required this.mode,
    this.initialSizeBucket,
    this.initialFilterValue,
    this.chatScreenBuilder,
  });

  @override
  State<AnalysisDrilldownScreen> createState() => _AnalysisDrilldownScreenState();
}

class _AnalysisDrilldownScreenState extends State<AnalysisDrilldownScreen> {
  late PurchaseSizeBucket _selectedBucket;
  late String _selectedFilterValue;
  AnalysisDrilldownSort _sort = AnalysisDrilldownSort.amountDesc;

  @override
  void initState() {
    super.initState();
    _selectedBucket = widget.initialSizeBucket ?? PurchaseSizeBucket.hormiga;
    _selectedFilterValue = widget.initialFilterValue ?? '';
  }

  String get _screenTitle {
    switch (widget.mode) {
      case AnalysisDrilldownMode.purchaseSize:
        return 'Radiografía de compras';
      case AnalysisDrilldownMode.category:
        return 'Gastos por categoría';
      case AnalysisDrilldownMode.currency:
        return 'Por moneda registrada';
    }
  }

  double _convertGastoToActiveCurrency(
    GastoModel gasto,
    String activeMoneda,
    SettingsProvider settings,
  ) {
    final double usdRate =
        settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0;
    final double eurRate =
        settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : usdRate;

    if (activeMoneda == 'VES') {
      if (gasto.moneda == 'VES') {
        return gasto.totalOriginalDisplay;
      }
      final rate = gasto.tasaCambio > 0 ? gasto.tasaCambio : usdRate;
      return gasto.totalUsdDisplay * rate;
    } else if (activeMoneda == 'USDT') {
      return (gasto.totalUsdt != null && gasto.totalUsdt! > 0)
          ? (gasto.totalUsdtDisplay ??
              (gasto.moneda == 'USD' ? gasto.totalUsdDisplay : 0.0))
          : gasto.totalUsdDisplay;
    } else if (activeMoneda == 'EUR') {
      final rate = gasto.tasaCambio > 0 ? gasto.tasaCambio : usdRate;
      final ves = gasto.moneda == 'VES'
          ? gasto.totalOriginalDisplay
          : gasto.totalUsdDisplay * rate;
      return eurRate > 0 ? ves / eurRate : gasto.totalUsdDisplay;
    } else {
      return gasto.totalUsdDisplay;
    }
  }

  String _normalizeCurrencyCode(String raw) {
    final code = raw.trim().toUpperCase();
    if (code == 'BS' || code == 'VES') return 'VES';
    if (code == 'USD' || code == 'USDT' || code == 'EUR') return code;
    return 'USD';
  }

  /// Calcula el aporte de un gasto a una categoría específica en la lente activa,
  /// respetando el prorrateo por ítems cuando la factura es mixta.
  double _categoryShareInLens(
    GastoModel gasto,
    String targetCategory,
    double fullAmountInLens,
  ) {
    final targetNorm = targetCategory.trim().toLowerCase();
    if (gasto.items.isEmpty) {
      return gasto.categoria.trim().toLowerCase() == targetNorm
          ? fullAmountInLens
          : 0.0;
    }

    int totalItemsCents = 0;
    int matchingItemsCents = 0;
    bool hasMatchingItem = false;

    for (final item in gasto.items) {
      final itemTotal = item.total > 0 ? item.total : 0;
      totalItemsCents += itemTotal;
      if (item.categoria.trim().toLowerCase() == targetNorm) {
        hasMatchingItem = true;
        matchingItemsCents += itemTotal;
      }
    }

    if (!hasMatchingItem) {
      return 0.0;
    }
    if (totalItemsCents <= 0) {
      return gasto.categoria.trim().toLowerCase() == targetNorm
          ? fullAmountInLens
          : 0.0;
    }
    return fullAmountInLens * (matchingItemsCents / totalItemsCents);
  }

  List<_DrilldownExpenseEntry> _buildFilteredEntries(
    List<GastoModel> gastosMes,
    String activeMoneda,
    SettingsProvider settings,
  ) {
    final entries = <_DrilldownExpenseEntry>[];

    for (final gasto in gastosMes) {
      final fullAmount = _convertGastoToActiveCurrency(
        gasto,
        activeMoneda,
        settings,
      );

      switch (widget.mode) {
        case AnalysisDrilldownMode.purchaseSize:
          if (PurchaseRadiographyCard.classifyUsd(gasto.totalUsdDisplay) ==
              _selectedBucket) {
            entries.add(
              _DrilldownExpenseEntry(
                gasto: gasto,
                fullAmountInLens: fullAmount,
                effectiveAmountInLens: fullAmount,
                isPartialCategoryContribution: false,
              ),
            );
          }
          break;

        case AnalysisDrilldownMode.category:
          final share = _categoryShareInLens(
            gasto,
            _selectedFilterValue,
            fullAmount,
          );
          if (share > 0.0001) {
            final isPartial = (fullAmount - share).abs() > 0.01;
            entries.add(
              _DrilldownExpenseEntry(
                gasto: gasto,
                fullAmountInLens: fullAmount,
                effectiveAmountInLens: share,
                isPartialCategoryContribution: isPartial,
              ),
            );
          }
          break;

        case AnalysisDrilldownMode.currency:
          if (_normalizeCurrencyCode(gasto.moneda) == _selectedFilterValue) {
            entries.add(
              _DrilldownExpenseEntry(
                gasto: gasto,
                fullAmountInLens: fullAmount,
                effectiveAmountInLens: fullAmount,
                isPartialCategoryContribution: false,
              ),
            );
          }
          break;
      }
    }

    entries.sort((a, b) {
      if (_sort == AnalysisDrilldownSort.amountDesc) {
        final byAmount =
            b.effectiveAmountInLens.compareTo(a.effectiveAmountInLens);
        if (byAmount != 0) return byAmount;
      }
      final byDate = b.gasto.fecha.compareTo(a.gasto.fecha);
      if (byDate != 0) return byDate;
      return b.gasto.creadoEn.compareTo(a.gasto.creadoEn);
    });

    return entries;
  }

  String _activeSubtitle(String monthName) {
    switch (widget.mode) {
      case AnalysisDrilldownMode.purchaseSize:
        switch (_selectedBucket) {
          case PurchaseSizeBucket.hormiga:
            return '🐜 Gastos hormiga (menores a \$ ${PurchaseRadiographyCard.antExpenseMaxUsd.toInt()}) · $monthName';
          case PurchaseSizeBucket.medias:
            return '🛒 Compras medias (\$ ${PurchaseRadiographyCard.antExpenseMaxUsd.toInt()} a \$ ${PurchaseRadiographyCard.mediumExpenseMaxUsd.toInt()}) · $monthName';
          case PurchaseSizeBucket.fuertes:
            return '🐘 Gastos fuertes (mayores a \$ ${PurchaseRadiographyCard.mediumExpenseMaxUsd.toInt()}) · $monthName';
        }
      case AnalysisDrilldownMode.category:
        return '$_selectedFilterValue · $monthName';
      case AnalysisDrilldownMode.currency:
        final label = CurrencyRadiographyCard.currencyLabels[_selectedFilterValue] ??
            'Pagado en $_selectedFilterValue';
        return '$label · $monthName';
    }
  }

  String _buildAiPrompt({
    required String monthName,
    required int count,
    required String formattedGroupTotal,
  }) {
    final compraTxt = count == 1 ? 'compra' : 'compras';
    switch (widget.mode) {
      case AnalysisDrilldownMode.purchaseSize:
        switch (_selectedBucket) {
          case PurchaseSizeBucket.hormiga:
            return 'Analiza mis gastos hormiga (menores a \$ ${PurchaseRadiographyCard.antExpenseMaxUsd.toInt()}) en $monthName ($count $compraTxt por $formattedGroupTotal). ¿Qué compras pequeñas se repiten más y cómo puedo reducirlas sin afectar lo esencial?';
          case PurchaseSizeBucket.medias:
            return 'Analiza mis compras medias (\$ ${PurchaseRadiographyCard.antExpenseMaxUsd.toInt()} a \$ ${PurchaseRadiographyCard.mediumExpenseMaxUsd.toInt()}) en $monthName ($count $compraTxt por $formattedGroupTotal). ¿Dónde se concentra más el gasto y qué puedo optimizar?';
          case PurchaseSizeBucket.fuertes:
            return 'Analiza mis gastos fuertes (mayores a \$ ${PurchaseRadiographyCard.mediumExpenseMaxUsd.toInt()}) en $monthName ($count $compraTxt por $formattedGroupTotal). ¿Cuáles pesaron más en mi presupuesto y qué recomendaciones me das?';
        }
      case AnalysisDrilldownMode.category:
        return 'Analiza mis gastos de la categoría "$_selectedFilterValue" en $monthName ($count $compraTxt por $formattedGroupTotal). ¿Qué comercios o productos impulsaron más ese gasto y cómo puedo optimizarlo?';
      case AnalysisDrilldownMode.currency:
        final label = CurrencyRadiographyCard.currencyLabels[_selectedFilterValue] ??
            'Pagado en $_selectedFilterValue';
        return 'Analiza mis compras registradas como "$label" en $monthName ($count $compraTxt por $formattedGroupTotal). ¿Qué patrón ves en esos pagos?';
    }
  }

  void _openAiAnalysis({
    required String monthName,
    required int count,
    required String formattedGroupTotal,
  }) {
    final prompt = _buildAiPrompt(
      monthName: monthName,
      count: count,
      formattedGroupTotal: formattedGroupTotal,
    );
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (ctx) => widget.chatScreenBuilder != null
            ? widget.chatScreenBuilder!(ctx, prompt)
            : ChatScreen(
                showBackButton: true,
                initialPrompt: prompt,
              ),
      ),
    );
  }

  Widget _buildFilterChipsBar(
    List<GastoModel> gastosMes,
    String activeMoneda,
    SettingsProvider settings,
  ) {
    final chips = <Widget>[];

    switch (widget.mode) {
      case AnalysisDrilldownMode.purchaseSize:
        final int ant = PurchaseRadiographyCard.antExpenseMaxUsd.toInt();
        final int med = PurchaseRadiographyCard.mediumExpenseMaxUsd.toInt();
        final options = <(PurchaseSizeBucket, String)>[
          (PurchaseSizeBucket.hormiga, '🐜 Hormiga (< \$ $ant)'),
          (PurchaseSizeBucket.medias, '🛒 Medias (\$ $ant–\$ $med)'),
          (PurchaseSizeBucket.fuertes, '🐘 Fuertes (> \$ $med)'),
        ];
        for (final (bucket, label) in options) {
          chips.add(
            _buildFilterChip(
              key: Key('drilldown_chip_size_${bucket.name}'),
              label: label,
              isSelected: _selectedBucket == bucket,
              onTap: () => setState(() => _selectedBucket = bucket),
            ),
          );
          chips.add(const SizedBox(width: 8));
        }
        break;

      case AnalysisDrilldownMode.category:
        final Map<String, double> totalsByCat = {};
        for (final g in gastosMes) {
          final full = _convertGastoToActiveCurrency(g, activeMoneda, settings);
          if (g.items.isEmpty) {
            totalsByCat[g.categoria] = (totalsByCat[g.categoria] ?? 0.0) + full;
          } else {
            int sumCents = 0;
            for (final it in g.items) {
              if (it.total > 0) sumCents += it.total;
            }
            if (sumCents <= 0) {
              totalsByCat[g.categoria] =
                  (totalsByCat[g.categoria] ?? 0.0) + full;
            } else {
              for (final it in g.items) {
                if (it.total <= 0) continue;
                totalsByCat[it.categoria] = (totalsByCat[it.categoria] ?? 0.0) +
                    full * (it.total / sumCents);
              }
            }
          }
        }
        final cats = totalsByCat.keys.toList()
          ..sort((a, b) => (totalsByCat[b] ?? 0).compareTo(totalsByCat[a] ?? 0));
        if (_selectedFilterValue.isNotEmpty && !cats.contains(_selectedFilterValue)) {
          cats.insert(0, _selectedFilterValue);
        }
        for (final cat in cats) {
          chips.add(
            _buildFilterChip(
              key: Key('drilldown_chip_cat_$cat'),
              label: cat,
              icon: AppConstants.getCategoryIcon(cat),
              isSelected: _selectedFilterValue == cat,
              onTap: () => setState(() => _selectedFilterValue = cat),
            ),
          );
          chips.add(const SizedBox(width: 8));
        }
        break;

      case AnalysisDrilldownMode.currency:
        final Map<String, double> totalsByCurr = {};
        for (final g in gastosMes) {
          final code = _normalizeCurrencyCode(g.moneda);
          totalsByCurr[code] = (totalsByCurr[code] ?? 0.0) +
              _convertGastoToActiveCurrency(g, activeMoneda, settings);
        }
        final codes = totalsByCurr.keys.toList()
          ..sort(
            (a, b) => (totalsByCurr[b] ?? 0).compareTo(totalsByCurr[a] ?? 0),
          );
        if (_selectedFilterValue.isNotEmpty && !codes.contains(_selectedFilterValue)) {
          codes.insert(0, _selectedFilterValue);
        }
        for (final code in codes) {
          final shortLabel = code == 'VES' ? 'Bs.' : code;
          chips.add(
            _buildFilterChip(
              key: Key('drilldown_chip_currency_$code'),
              label: 'Pagado en $shortLabel',
              isSelected: _selectedFilterValue == code,
              onTap: () => setState(() => _selectedFilterValue = code),
            ),
          );
          chips.add(const SizedBox(width: 8));
        }
        break;
    }

    if (chips.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      child: SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          children: chips,
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required Key key,
    required String label,
    IconData? icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected ? AppColors.primary : AppColors.cardLighter,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isSelected ? AppColors.primaryDark : AppColors.border,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: AppColors.textPrimary),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSortToggle() {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppColors.cardLighter,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSortOption(
            key: const Key('drilldown_sort_amount'),
            label: 'Mayor',
            selected: _sort == AnalysisDrilldownSort.amountDesc,
            onTap: () => setState(() => _sort = AnalysisDrilldownSort.amountDesc),
          ),
          _buildSortOption(
            key: const Key('drilldown_sort_date'),
            label: 'Fecha',
            selected: _sort == AnalysisDrilldownSort.dateDesc,
            onTap: () => setState(() => _sort = AnalysisDrilldownSort.dateDesc),
          ),
        ],
      ),
    );
  }

  Widget _buildSortOption({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppColors.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gastoProvider = Provider.of<GastoProvider>(context);
    final settings = Provider.of<SettingsProvider>(context);
    CommitmentsProvider? commitmentsProvider;
    try {
      commitmentsProvider = Provider.of<CommitmentsProvider>(context);
    } on ProviderNotFoundException {
      commitmentsProvider = null;
    }

    final activeMoneda = settings.monedaPrincipal;
    final hideAmounts = settings.modoPrivacidad;
    final gastosMes = gastoProvider.gastos;
    final monthName = DateFormatter.obtenerNombreMes(gastoProvider.selectedMonth);
    final fixedUuids = commitmentsProvider?.fixedExpenseUuids ?? const <String>{};

    final totalMesLens = gastosMes.fold<double>(
      0.0,
      (sum, g) => sum + _convertGastoToActiveCurrency(g, activeMoneda, settings),
    );

    final entries = _buildFilteredEntries(gastosMes, activeMoneda, settings);
    final groupSumLens = entries.fold<double>(
      0.0,
      (sum, e) => sum + e.effectiveAmountInLens,
    );
    final pctOfMonth = totalMesLens > 0
        ? ((groupSumLens / totalMesLens) * 100).round().clamp(0, 100)
        : 0;

    final formattedGroupSum = CurrencyFormatter.formatAmountMaybeMasked(
      groupSumLens,
      activeMoneda,
      hideAmounts: hideAmounts,
    );
    final unmaskedGroupSum = CurrencyFormatter.formatAmount(
      groupSumLens,
      activeMoneda,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_screenTitle),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _buildFilterChipsBar(gastosMes, activeMoneda, settings),
            Expanded(
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
                children: [
                  // Tarjeta resumen del segmento + orden + botón Analizar con IA
                  Container(
                    key: const Key('drilldown_summary_card'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.02),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _activeSubtitle(monthName),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      formattedGroupSum,
                                      key: const Key('drilldown_total_amount'),
                                      style: const TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${entries.length} ${entries.length == 1 ? 'compra' : 'compras'} · $pctOfMonth% del total de $monthName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildSortToggle(),
                          ],
                        ),
                        if (entries.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              key: const Key('drilldown_analyze_ai_button'),
                              onPressed: () => _openAiAnalysis(
                                monthName: monthName,
                                count: entries.length,
                                formattedGroupTotal: unmaskedGroupSum,
                              ),
                              icon: const Icon(
                                Icons.auto_awesome,
                                size: 16,
                                color: AppColors.textPrimary,
                              ),
                              label: const Text(
                                'Analizar este grupo con IA',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: AppColors.textPrimary,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(
                                    color: AppColors.primaryDark,
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (entries.isEmpty)
                    Container(
                      key: const Key('drilldown_empty_state'),
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: const Column(
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 40,
                            color: AppColors.textMuted,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Sin compras en este filtro',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Puedes elegir otro filtro arriba para revisar tus compras del mes.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ...entries.map((entry) {
                      final gasto = entry.gasto;
                      final isFixed = fixedUuids.contains(gasto.uuid);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (entry.isPartialCategoryContribution)
                            Padding(
                              padding: const EdgeInsets.only(left: 4, bottom: 4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppColors.primaryDark,
                                    width: 0.8,
                                  ),
                                ),
                                child: Text(
                                  'Aporte en $_selectedFilterValue: '
                                  '${CurrencyFormatter.formatAmountMaybeMasked(entry.effectiveAmountInLens, activeMoneda, hideAmounts: hideAmounts)} '
                                  'de ${CurrencyFormatter.formatAmountMaybeMasked(entry.fullAmountInLens, activeMoneda, hideAmounts: hideAmounts)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ExpenseCard(
                            key: ValueKey(
                              'drilldown_${gasto.id ?? gasto.comercio}_${gasto.uuid}',
                            ),
                            gasto: gasto,
                            monedaPrincipal: activeMoneda,
                            tasaCambio: settings.tasaCambioVesUsd,
                            tasaEur: settings.tasaCambioVesEur,
                            tasaUsdt: settings.tasaCambioVesUsdt,
                            showDirectItemBreakdown: true,
                            hideAmounts: hideAmounts,
                            isFixedExpense: isFixed,
                            onEdit: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => ReviewExpenseScreen(
                                    existingGasto: gasto,
                                    hideItemsSection:
                                        isFixed && gasto.items.isEmpty,
                                  ),
                                ),
                              );
                            },
                            onDuplicate: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => ReviewExpenseScreen(
                                    templateGasto: gasto,
                                    hideItemsSection:
                                        isFixed && gasto.items.isEmpty,
                                  ),
                                ),
                              );
                            },
                            onMakeFixed: () async {
                              final created = await CommitmentTemplateSheet.show(
                                context,
                                fromExpense: gasto,
                              );
                              if (created != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppColors.primaryDark,
                                    duration: const Duration(seconds: 2),
                                    content: Text(
                                      'Gasto fijo "${created.comercio}" guardado',
                                      style: const TextStyle(
                                        color: Colors.black,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                );
                              }
                            },
                            onDelete: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  backgroundColor: AppColors.card,
                                  title: const Text(
                                    'Eliminar Factura',
                                    style:
                                        TextStyle(color: AppColors.textPrimary),
                                  ),
                                  content: Text(
                                    '¿Deseas eliminar el gasto de "${gasto.comercio}"?',
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
                                      child: const Text(
                                        'Cancelar',
                                        style: TextStyle(
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text(
                                        'Eliminar',
                                        style: TextStyle(color: AppColors.error),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true && gasto.id != null) {
                                await gastoProvider.eliminarGasto(gasto.id!);
                              }
                            },
                          ),
                        ],
                      );
                    }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
