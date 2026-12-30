import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';

import '../../data/models/gasto_model.dart';
import 'budget_bottom_sheet.dart';

class CategoryChart extends StatefulWidget {
  final Map<String, double> categoryTotals;
  final Map<String, double> categoryBudgets;
  final double presupuestoGeneral;
  final double totalGastadoMes;
  final List<GastoModel> gastosMes;
  final void Function(String categoria, double budget)? onSetBudget;
  final String monedaPrincipal;
  final bool showBudgetBars;
  final VoidCallback? onNavigateToAnalysis;
  final double tasaCambio;
  final double tasaEur;
  final double tasaUsdt;
  final bool separateCards;
  final bool hideAmounts;
  final void Function(String categoria)? onCategoryTap;

  const CategoryChart({
    Key? key,
    required this.categoryTotals,
    this.categoryBudgets = const {},
    this.presupuestoGeneral = 0.0,
    this.totalGastadoMes = 0.0,
    this.gastosMes = const [],
    this.onSetBudget,
    this.monedaPrincipal = 'USD',
    this.showBudgetBars = true,
    this.onNavigateToAnalysis,
    this.tasaCambio = 1.0,
    this.tasaEur = 0.0,
    this.tasaUsdt = 0.0,
    this.separateCards = false,
    this.hideAmounts = false,
    this.onCategoryTap,
  }) : super(key: key);

  static IconData getCategoryIcon(String cat) => AppConstants.getCategoryIcon(cat);

  @override
  State<CategoryChart> createState() => _CategoryChartState();
}

class _CategoryChartState extends State<CategoryChart> {
  bool _showInactiveCategories = false;

  String _fmt(double amount) {
    return CurrencyFormatter.formatAmountMaybeMasked(
      amount,
      widget.monedaPrincipal,
      hideAmounts: widget.hideAmounts,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Si no hay totales ni presupuestos configurados, no renderizar nada
    if (widget.categoryTotals.isEmpty && widget.categoryBudgets.isEmpty && widget.presupuestoGeneral <= 0) {
      return const SizedBox.shrink();
    }

    final double totalSuma =
        widget.categoryTotals.values.fold(0.0, (prev, elem) => prev + elem);

    // Obtener lista consolidada y ordenada de TODAS las categorías estándar
    final Set<String> allCategoryKeys = {
      ...AppConstants.categorias,
      ...widget.categoryTotals.keys,
      ...widget.categoryBudgets.keys,
    };
    final List<String> sortedCategories = allCategoryKeys.toList()
      ..sort((a, b) {
        final spentA = _getSpent(a);
        final spentB = _getSpent(b);
        if (spentB != spentA) {
          return spentB.compareTo(spentA);
        }
        return a.compareTo(b);
      });

    final IconData Function(String) getCategoryIcon = CategoryChart.getCategoryIcon;

    // Filtrar y ordenar categorías con consumo
    final entriesWithSpend = widget.categoryTotals.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Si estamos en la vista de Dashboard (!showBudgetBars), mostrar top 4 y consolidar '+X categorías'
    final List<MapEntry<String, double>> displayedEntries = [];
    if (!widget.showBudgetBars && entriesWithSpend.length > 5) {
      final nonOtherEntries = entriesWithSpend.where((e) => e.key != 'Otros').toList();
      final otherOriginal = entriesWithSpend.firstWhere(
        (e) => e.key == 'Otros',
        orElse: () => const MapEntry('Otros', 0.0),
      );

      final top4NonOther = nonOtherEntries.take(4).toList();
      displayedEntries.addAll(top4NonOther);

      final remainderSum = nonOtherEntries.skip(4).fold(0.0, (sum, e) => sum + e.value);
      final totalOtros = otherOriginal.value + remainderSum;

      final extraCount = entriesWithSpend.length - top4NonOther.length;
      if (totalOtros > 0) {
        final label = extraCount == 1 ? '+1 categoría' : '+$extraCount categorías';
        displayedEntries.add(MapEntry(label, totalOtros));
      }
    } else {
      displayedEntries.addAll(entriesWithSpend);
    }

    // Preparar secciones del gráfico circular (alineadas con la leyenda)
    final List<PieChartSectionData> sections = [];
    if (totalSuma > 0) {
      final entriesForChart = (!widget.showBudgetBars && entriesWithSpend.length > 5)
          ? displayedEntries
          : entriesWithSpend;

      for (final entry in entriesForChart) {
        if (entry.value <= 0) continue;
        final color = AppColors.categoryColors[entry.key] ?? AppColors.textSecondary;
        final porcentaje = (entry.value / totalSuma) * 100;

        sections.add(
          PieChartSectionData(
            color: color,
            value: entry.value,
            title: porcentaje >= 10 ? '${porcentaje.toStringAsFixed(0)}%' : '',
            radius: 24,
            titleStyle: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: color.computeLuminance() > 0.45 ? Colors.black : Colors.white,
            ),
          ),
        );
      }
    }

    final totalDisplayMonto = widget.totalGastadoMes > 0 ? widget.totalGastadoMes : totalSuma;

    Widget buildDonutHeader() {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              widget.showBudgetBars ? 'Distribución por Categorías' : 'Distribución de Gastos',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!widget.showBudgetBars && widget.onNavigateToAnalysis != null) ...[
            const SizedBox(width: 8),
            InkWell(
              key: const Key('btn_ver_analisis_completo'),
              onTap: widget.onNavigateToAnalysis,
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
                      'Ver detalle',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(width: 4),
                    Icon(Icons.arrow_forward, size: 11, color: AppColors.textPrimary),
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }

    Widget buildDonutBody() {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Dona con Total al Centro
          SizedBox(
            width: 130,
            height: 130,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    sections: sections,
                    centerSpaceRadius: 41,
                    sectionsSpace: 2,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _fmt(totalDisplayMonto),
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Text(
                      'Total',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          // Lista de Categorías con icono circular, columna de % y monto alineados
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: displayedEntries.map((entry) {
                final color = AppColors.categoryColors[entry.key] ?? AppColors.textSecondary;
                final total = totalDisplayMonto > 0 ? totalDisplayMonto : 1.0;
                final pct = ((entry.value / total) * 100).round();
                final icon = getCategoryIcon(entry.key);

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, size: 12, color: color),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          entry.key,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$pct%',
                          textAlign: TextAlign.left,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 58,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            _fmt(entry.value),
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      );
    }

    if (widget.separateCards) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            key: const Key('card_category_distribution'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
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
                buildDonutHeader(),
                if (sections.isNotEmpty && totalSuma > 0) ...[
                  const SizedBox(height: 16),
                  buildDonutBody(),
                ],
              ],
            ),
          ),
          if (widget.showBudgetBars && sortedCategories.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              key: const Key('card_category_budget_control'),
              width: double.infinity,
              padding: const EdgeInsets.all(16),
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
                  const Row(
                    children: [
                      Icon(
                        Icons.label_outline,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Control de Presupuestos por Categoría',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ..._buildCategoryBudgetSectionChildren(context, sortedCategories),
                ],
              ),
            ),
          ],
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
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
          buildDonutHeader(),
          if (sections.isNotEmpty && totalSuma > 0) ...[
            const SizedBox(height: 16),
            buildDonutBody(),
          ],

          if (widget.showBudgetBars && sortedCategories.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Divider(color: AppColors.border, height: 1),
            const SizedBox(height: 12),
            const Row(
              children: [
                Icon(
                  Icons.label_outline,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Control de Presupuestos por Categoría',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._buildCategoryBudgetSectionChildren(context, sortedCategories),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildCategoryBudgetSectionChildren(
    BuildContext context,
    List<String> sortedCategories,
  ) {
    final activeCategories = <String>[];
    final inactiveCategories = <String>[];

    for (final cat in sortedCategories) {
      if (_getSpent(cat) > 0 || _getBudget(cat) > 0) {
        activeCategories.add(cat);
      } else {
        inactiveCategories.add(cat);
      }
    }

    // Si el usuario aún no tiene gastos ni topes por categoría, mostrar todas
    // para que la tarjeta no quede vacía.
    if (activeCategories.isEmpty || inactiveCategories.isEmpty) {
      return sortedCategories
          .map((cat) => _buildCategoryBudgetItem(context, cat))
          .toList();
    }

    final visibleCategories = _showInactiveCategories
        ? <String>[...activeCategories, ...inactiveCategories]
        : activeCategories;

    return [
      ...visibleCategories.map((cat) => _buildCategoryBudgetItem(context, cat)),
      const SizedBox(height: 6),
      Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('category_budget_toggle_inactive'),
          onTap: () {
            setState(() {
              _showInactiveCategories = !_showInactiveCategories;
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    _showInactiveCategories
                        ? 'Ocultar categorías sin movimiento'
                        : 'Ver categorías sin movimiento (+${inactiveCategories.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  _showInactiveCategories
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  double _getSpent(String category) {
    if (widget.categoryTotals.containsKey(category)) {
      return widget.categoryTotals[category]!;
    }
    for (final entry in widget.categoryTotals.entries) {
      if (entry.key.toLowerCase().trim() == category.toLowerCase().trim()) {
        return entry.value;
      }
    }
    return 0.0;
  }

  double _getBudget(String category) {
    double rawBudget = 0.0;
    if (widget.categoryBudgets.containsKey(category)) {
      rawBudget = widget.categoryBudgets[category]!;
    } else {
      for (final entry in widget.categoryBudgets.entries) {
        if (entry.key.toLowerCase().trim() == category.toLowerCase().trim()) {
          rawBudget = entry.value;
          break;
        }
      }
    }
    if (rawBudget <= 0) return 0.0;
    return rawBudget;
  }

  Widget _buildCategoryBudgetItem(BuildContext context, String cat) {
    final double spent = _getSpent(cat);
    final double budget = _getBudget(cat);
    final bool hasBudget = budget > 0;
    final bool isExceeded = hasBudget && spent > budget;
    final bool isExhaustedOrExceeded = hasBudget && spent >= budget;
    final double usedRatio = hasBudget ? (spent / budget) : 0.0;
    final double remainingRatio = hasBudget ? ((budget - spent) / budget).clamp(0.0, 1.0) : 0.0;
    final bool isCaution = hasBudget && !isExhaustedOrExceeded && usedRatio >= 0.85;

    final Color barColor;
    if (isExhaustedOrExceeded) {
      barColor = AppColors.error;
    } else if (isCaution) {
      barColor = AppColors.caution;
    } else {
      barColor = AppColors.categoryColors[cat] ?? AppColors.balancePositive;
    }

    final Color categoryColor = isExceeded
        ? AppColors.error
        : (AppColors.categoryColors[cat] ?? AppColors.primary);

    return Container(
      key: Key('category_budget_item_$cat'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: isExceeded
            ? AppColors.error.withValues(alpha: 0.06)
            : AppColors.cardLighter,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isExceeded
              ? AppColors.error.withValues(alpha: 0.4)
              : AppColors.border,
          width: isExceeded ? 1.5 : 1.0,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onCategoryTap != null
              ? () => widget.onCategoryTap!(cat)
              : () => _showBudgetDialog(
                    context,
                    initialCategory: cat,
                    currentBudget: budget,
                  ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: categoryColor.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        CategoryChart.getCategoryIcon(cat),
                        size: 13,
                        color: categoryColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cat,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 165),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          hasBudget
                              ? '${_fmt(spent)} / ${_fmt(budget)}'
                              : _fmt(spent),
                          style: TextStyle(
                            color: isExceeded ? AppColors.error : AppColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    if (widget.onCategoryTap != null) ...[
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ],
                ),
                if (hasBudget) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      key: Key('category_progress_$cat'),
                      value: isExhaustedOrExceeded ? 0.0 : remainingRatio,
                      color: barColor,
                      backgroundColor: isExhaustedOrExceeded
                          ? AppColors.error.withValues(alpha: 0.2)
                          : AppColors.border,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (isExceeded)
                        Expanded(
                          child: Container(
                            key: Key('excess_alert_$cat'),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.error.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: AppColors.error),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  color: AppColors.error,
                                  size: 12,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Presupuesto superado por ${_fmt(spent - budget)}',
                                    style: const TextStyle(
                                      color: AppColors.error,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 10.5,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Disponible: ${_fmt((budget - spent).clamp(0.0, double.infinity))}',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      InkWell(
                        key: Key('edit_budget_$cat'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _showBudgetDialog(
                          context,
                          initialCategory: cat,
                          currentBudget: budget,
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.edit_outlined,
                                size: 12,
                                color: AppColors.textSecondary,
                              ),
                              SizedBox(width: 3),
                              Text(
                                'Editar',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      key: Key('assign_budget_prompt_$cat'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _showBudgetDialog(
                        context,
                        initialCategory: cat,
                        currentBudget: 0.0,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 13,
                              color: AppColors.textSecondary,
                            ),
                            SizedBox(width: 3),
                            Text(
                              'Asignar presupuesto',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showBudgetDialog(
    BuildContext context, {
    String? initialCategory,
    double? currentBudget,
  }) {
    BudgetBottomSheet.show(context, initialCategory: initialCategory);
  }
}
