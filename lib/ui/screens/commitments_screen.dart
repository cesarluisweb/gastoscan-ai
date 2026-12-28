import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/gasto_model.dart';
import '../../domain/commitments/commitment_models.dart';
import '../../domain/commitments/recurrence_engine.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/settings_provider.dart';
import '../widgets/commitment_template_sheet.dart';
import '../widgets/expense_card.dart';
import 'review_expense_screen.dart';

/// Pantalla de Gastos Fijos y Compromisos (`FIN-16` / puente `FIN-15`).
class CommitmentsScreen extends StatefulWidget {
  final DateTime? currentDate;
  final bool showBackButton;
  final VoidCallback? onBack;

  const CommitmentsScreen({
    super.key,
    this.currentDate,
    this.showBackButton = true,
    this.onBack,
  });

  @override
  State<CommitmentsScreen> createState() => _CommitmentsScreenState();
}

class _CommitmentsScreenState extends State<CommitmentsScreen> {
  int _selectedSubTab = 0; // 0 = Este mes, 1 = Plantillas
  bool _showResolved = false;
  final Set<String> _expandedWeekly = {};

  DateTime get _today => widget.currentDate ?? DateTime.now();

  void _showSnack(String message, {VoidCallback? onUndo}) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.primaryDark,
        duration: Duration(seconds: onUndo != null ? 5 : 2),
        content: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
              ),
            ),
            if (onUndo != null) ...[
              const SizedBox(width: 8),
              InkWell(
                onTap: () {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  onUndo();
                },
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.undo_rounded, size: 15, color: Colors.black87),
                    SizedBox(width: 4),
                    Text(
                      'Deshacer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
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
  }

  Future<void> _registrarCompromiso(CompromisoPendiente item) async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final commitmentsProvider = Provider.of<CommitmentsProvider>(context, listen: false);
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);

    final hoyIso = RecurrenceEngine.formatIsoDate(_today);
    final templateGasto = item.toTemplateGasto(
      fechaPago: hoyIso,
      tasaUsd: settings.tasaCambioVesUsd,
      tasaEur: settings.tasaCambioVesEur,
      tasaUsdt: settings.tasaCambioVesUsdt,
    );

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReviewExpenseScreen(
          templateGasto: templateGasto,
          currentDate: widget.currentDate,
          customTitle: 'Registrar pago',
          hideItemsSection: true,
          onCustomSave: (gasto, items) async {
            final id = await commitmentsProvider.registrarPagoCompromiso(
              gasto: gasto,
              items: items,
              plantillaUuid: item.plantillaUuid,
              fechaProgramada: item.fechaProgramada,
            );
            await gastoProvider.cargarDatos();
            return id;
          },
        ),
      ),
    );
  }

  Future<void> _omitirCompromiso(CompromisoPendiente item) async {
    final provider = Provider.of<CommitmentsProvider>(context, listen: false);
    await provider.omitirOcurrencia(
      plantillaUuid: item.plantillaUuid,
      fechaProgramada: item.fechaProgramada,
    );
    if (!mounted) return;
    _showSnack(
      'Omitido: ${item.comercio}',
      onUndo: () => provider.reactivarOcurrencia(item.clave),
    );
  }

  Future<void> _confirmarEliminarPlantilla(GastoFijoModel tpl) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Eliminar gasto fijo',
          style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Se eliminará "${tpl.comercio}" de tus gastos fijos. Los pagos ya registrados en tu historial no se borran.',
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
    if (confirmed != true || !mounted) return;
    await Provider.of<CommitmentsProvider>(context, listen: false)
        .eliminarPlantilla(tpl.uuid);
    if (!mounted) return;
    _showSnack('Gasto fijo eliminado');
  }

  String _formatDueLabel(CompromisoPendiente item) {
    final dt = RecurrenceEngine.parseIsoDate(item.fechaProgramada);
    final shortDate = dt != null
        ? '${dt.day.toString().padLeft(2, '0')} ${DateFormatter.getMonthName(dt.month).substring(0, 3)}'
        : item.fechaProgramada;
    if (item.esVencido) return 'Vencido · $shortDate';
    if (item.diasRestantes == 0) return 'Hoy · $shortDate';
    if (item.diasRestantes == 1) return 'Mañana · $shortDate';
    return shortDate;
  }

  @override
  Widget build(BuildContext context) {
    final commitments = Provider.of<CommitmentsProvider>(context);
    final settings = Provider.of<SettingsProvider>(context);
    final resumen = commitments.resumen;
    final lente = settings.monedaPrincipal;
    final hideAmounts = settings.modoPrivacidad;
    final mesNombre = DateFormatter.getMonthName(resumen.mes);

    final porPagarText = CurrencyFormatter.formatAmountMaybeMasked(
      resumen.totalEnLente(lente),
      lente,
      hideAmounts: hideAmounts,
    );
    final pagadosCount =
        resumen.resueltosMes.where((o) => o.estado == EstadoOcurrencia.pagado).length;
    final omitidosCount =
        resumen.resueltosMes.where((o) => o.estado == EstadoOcurrencia.omitido).length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        automaticallyImplyLeading: widget.showBackButton,
        leading: widget.showBackButton
            ? IconButton(
                key: const Key('commitments_back_btn'),
                icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
                tooltip: 'Volver',
                onPressed: () {
                  if (widget.onBack != null) {
                    widget.onBack!();
                  } else {
                    Navigator.maybePop(context);
                  }
                },
              )
            : null,
        title: const Text(
          'Gastos fijos y compromisos',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
            fontSize: 17,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: ElevatedButton(
                key: const Key('commitments_new_btn'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: const Size(0, 34),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: AppColors.primaryDark),
                  ),
                ),
                onPressed: () async {
                  final created = await CommitmentTemplateSheet.show(
                    context,
                    currentDate: widget.currentDate,
                  );
                  if (created != null && mounted) {
                    _showSnack('Gasto fijo "${created.comercio}" guardado');
                  }
                },
                child: const Text(
                  '+ Nuevo',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Resumen superior
          Row(
            children: [
              Expanded(
                child: _buildKpiBox(
                  title: 'Por pagar en $mesNombre',
                  value: porPagarText,
                  subtitle:
                      '${resumen.cantidadPendientes} ${resumen.cantidadPendientes == 1 ? 'pendiente' : 'pendientes'}',
                  valueColor: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildKpiBox(
                  title: 'Gestionados',
                  value: '$pagadosCount',
                  subtitle: '$pagadosCount registrados · $omitidosCount omitidos',
                  valueColor: AppColors.balancePositive,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Segmento Este mes | Plantillas
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.cardLighter,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildSubTabBtn(
                    key: const Key('commitments_tab_mes'),
                    label: 'Este mes (${resumen.cantidadPendientes})',
                    selected: _selectedSubTab == 0,
                    onTap: () => setState(() => _selectedSubTab = 0),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _buildSubTabBtn(
                    key: const Key('commitments_tab_plantillas'),
                    label: 'Plantillas (${commitments.plantillas.length})',
                    selected: _selectedSubTab == 1,
                    onTap: () => setState(() => _selectedSubTab = 1),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_selectedSubTab == 0)
            ..._buildMonthSection(
              resumen: resumen,
              plantillas: commitments.plantillas,
              lente: lente,
              hideAmounts: hideAmounts,
              mesNombre: mesNombre,
            )
          else
            ..._buildTemplatesSection(
              plantillas: commitments.plantillas,
              lente: lente,
              hideAmounts: hideAmounts,
              settings: settings,
            ),
        ],
      ),
    );
  }

  Widget _buildKpiBox({
    required String title,
    required String value,
    required String subtitle,
    required Color valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: valueColor,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildSubTabBtn({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          color: selected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildMonthSection({
    required ResumenCompromisosMes resumen,
    required List<GastoFijoModel> plantillas,
    required String lente,
    required bool hideAmounts,
    required String mesNombre,
  }) {
    final List<Widget> widgets = [];

    if (resumen.pendientes.isEmpty) {
      widgets.add(
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              const Icon(Icons.check_circle_outline, size: 36, color: AppColors.balancePositive),
              const SizedBox(height: 8),
              Text(
                plantillas.isEmpty
                    ? 'Aún no tienes gastos fijos'
                    : 'Todo al día en $mesNombre',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                plantillas.isEmpty
                    ? 'Agrega alquiler, internet o servicios para apartarlos de tu presupuesto.'
                    : 'No tienes compromisos pendientes por registrar este mes.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      );
    } else {
      // Agrupar semanales de la misma plantilla en tarjeta expandible
      final Map<String, List<CompromisoPendiente>> weeklyGroups = {};
      final List<Object> orderedEntries = [];

      for (final item in resumen.pendientes) {
        if (item.frecuencia == FrecuenciaCompromiso.semanal) {
          if (!weeklyGroups.containsKey(item.plantillaUuid)) {
            weeklyGroups[item.plantillaUuid] = [];
            orderedEntries.add(item.plantillaUuid);
          }
          weeklyGroups[item.plantillaUuid]!.add(item);
        } else {
          orderedEntries.add(item);
        }
      }

      for (final entry in orderedEntries) {
        if (entry is String) {
          final items = weeklyGroups[entry]!;
          widgets.add(_buildWeeklyGroupCard(items, lente, hideAmounts));
          widgets.add(const SizedBox(height: 10));
        } else if (entry is CompromisoPendiente) {
          widgets.add(_buildSingleCommitmentCard(entry, lente, hideAmounts));
          widgets.add(const SizedBox(height: 10));
        }
      }
    }

    if (resumen.resueltosMes.isNotEmpty) {
      final byId = {for (final p in plantillas) p.uuid: p};
      widgets.add(const SizedBox(height: 6));
      widgets.add(
        Material(
          color: AppColors.cardLighter,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('commitments_toggle_resolved'),
            onTap: () => setState(() => _showResolved = !_showResolved),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Registrados y omitidos este mes (${resumen.resueltosMes.length})',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Icon(
                    _showResolved ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (_showResolved) {
        final gastoProvider = Provider.of<GastoProvider>(context);
        final settings = Provider.of<SettingsProvider>(context);
        final Map<String, GastoModel> gastosByUuid = {
          for (final g in gastoProvider.gastos) g.uuid: g,
        };
        widgets.add(const SizedBox(height: 8));
        for (final occ in resumen.resueltosMes) {
          final tpl = byId[occ.plantillaUuid];
          final isPaid = occ.estado == EstadoOcurrencia.pagado;
          final linkedGasto =
              (isPaid && occ.gastoUuid != null) ? gastosByUuid[occ.gastoUuid!] : null;

          if (linkedGasto != null) {
            widgets.add(
              ExpenseCard(
                key: ValueKey('commitment_resolved_${linkedGasto.uuid}'),
                gasto: linkedGasto,
                monedaPrincipal: settings.monedaPrincipal,
                tasaCambio: settings.tasaCambioVesUsd,
                tasaEur: settings.tasaCambioVesEur,
                tasaUsdt: settings.tasaCambioVesUsdt,
                hideAmounts: hideAmounts,
                isFixedExpense: true,
                onEdit: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ReviewExpenseScreen(
                        existingGasto: linkedGasto,
                        hideItemsSection: linkedGasto.items.isEmpty,
                      ),
                    ),
                  );
                },
                onDuplicate: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ReviewExpenseScreen(
                        templateGasto: linkedGasto,
                        hideItemsSection: linkedGasto.items.isEmpty,
                      ),
                    ),
                  );
                },
                onDelete: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: AppColors.card,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      title: const Text(
                        'Eliminar Factura',
                        style: TextStyle(color: AppColors.textPrimary),
                      ),
                      content: Text(
                        '¿Eliminar el gasto de "${linkedGasto.comercio}"? El compromiso volverá a quedar pendiente.',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text(
                            'Cancelar',
                            style: TextStyle(color: AppColors.textSecondary),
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
                  if (confirm == true && linkedGasto.id != null) {
                    final commitmentsProvider =
                        Provider.of<CommitmentsProvider>(context, listen: false);
                    await gastoProvider.eliminarGasto(linkedGasto.id!);
                    await commitmentsProvider.cargarCompromisos();
                  }
                },
              ),
            );
            continue;
          }

          widgets.add(
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tpl?.comercio ?? 'Gasto fijo',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${occ.fechaProgramada} · ${isPaid ? 'Registrado' : 'Omitido'}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isPaid ? AppColors.savingsReserve : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isPaid)
                    TextButton(
                      onPressed: () async {
                        await Provider.of<CommitmentsProvider>(context, listen: false)
                            .reactivarOcurrencia(occ.clave);
                        if (mounted) _showSnack('Compromiso reactivado');
                      },
                      child: const Text(
                        'Reactivar',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }
      }
    }

    return widgets;
  }

  Widget _buildWeeklyGroupCard(
    List<CompromisoPendiente> items,
    String lente,
    bool hideAmounts,
  ) {
    final first = items.first;
    final expanded = _expandedWeekly.contains(first.plantillaUuid);
    final totalGroup = items.fold<double>(0.0, (s, i) => s + i.montoEnLente(lente));
    final totalFormatted = CurrencyFormatter.formatAmountMaybeMasked(
      totalGroup,
      lente,
      hideAmounts: hideAmounts,
    );

    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            key: Key('weekly_group_${first.plantillaUuid}'),
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedWeekly.remove(first.plantillaUuid);
                } else {
                  _expandedWeekly.add(first.plantillaUuid);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          first.comercio,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${items.length} ${items.length == 1 ? 'fecha pendiente' : 'fechas pendientes'} · ${first.categoria}',
                          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 115),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        totalFormatted,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Container(
              color: AppColors.background,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Column(
                children: items.map((item) {
                  final amt = CurrencyFormatter.formatAmountMaybeMasked(
                    item.montoEnLente(lente),
                    lente,
                    hideAmounts: hideAmounts,
                  );
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _formatDueLabel(item),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: item.esVencido
                                      ? AppColors.errorStrong
                                      : AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                amt,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (item.permiteOmitir) ...[
                          TextButton(
                            key: Key('omit_btn_${item.clave}'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            onPressed: () => _omitirCompromiso(item),
                            child: const Text(
                              'Omitir',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        ElevatedButton(
                          key: Key('register_btn_${item.clave}'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: AppColors.primaryDark),
                            ),
                          ),
                          onPressed: () => _registrarCompromiso(item),
                          child: const Text(
                            'Registrar',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleCommitmentCard(
    CompromisoPendiente item,
    String lente,
    bool hideAmounts,
  ) {
    final amtFormatted = CurrencyFormatter.formatAmountMaybeMasked(
      item.montoEnLente(lente),
      lente,
      hideAmounts: hideAmounts,
    );
    final refSuffix = lente != item.moneda
        ? ' · Ref. ${CurrencyFormatter.formatAmountMaybeMasked(item.montoDisplay, item.moneda, hideAmounts: hideAmounts)}'
        : '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.comercio,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (item.esVencido)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.errorTint,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Vencido',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AppColors.errorStrong,
                          ),
                        ),
                      ),
                    Text(
                      '${_formatDueLabel(item)} · ${item.categoria}$refSuffix',
                      style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    amtFormatted,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.permiteOmitir) ...[
                    TextButton(
                      key: Key('omit_btn_${item.clave}'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => _omitirCompromiso(item),
                      child: const Text(
                        'Omitir',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  ElevatedButton(
                    key: Key('register_btn_${item.clave}'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: const BorderSide(color: AppColors.primaryDark),
                      ),
                    ),
                    onPressed: () => _registrarCompromiso(item),
                    child: const Text(
                      'Registrar',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTemplatesSection({
    required List<GastoFijoModel> plantillas,
    required String lente,
    required bool hideAmounts,
    required SettingsProvider settings,
  }) {
    if (plantillas.isEmpty) {
      return [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Column(
            children: [
              Icon(Icons.event_repeat_rounded, size: 36, color: AppColors.primaryDark),
              SizedBox(height: 8),
              Text(
                'Sin plantillas configuradas',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Toca "+ Nuevo" arriba para crear tu primer gasto fijo mensual o semanal.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ];
    }

    return plantillas.map((tpl) {
      final amountFormatted = CurrencyFormatter.formatAmountMaybeMasked(
        tpl.montoEstimadoDisplay,
        tpl.moneda,
        hideAmounts: hideAmounts,
      );
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Opacity(
          opacity: tpl.activo ? 1.0 : 0.6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tpl.comercio,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${tpl.subtituloFrecuencia} · ${tpl.categoria}',
                          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        amountFormatted,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        tpl.recordatorioActivo ? 'Aviso 9:00 AM' : 'Sin aviso',
                        style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () async {
                          await Provider.of<CommitmentsProvider>(context, listen: false)
                              .togglePausarPlantilla(tpl);
                          if (mounted) {
                            _showSnack(tpl.activo ? 'Plantilla pausada' : 'Plantilla reactivada');
                          }
                        },
                        child: Text(
                          tpl.activo ? 'Pausar' : 'Reactivar',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _confirmarEliminarPlantilla(tpl),
                        child: const Text(
                          'Eliminar',
                          style: TextStyle(
                            color: AppColors.error,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () async {
                      final updated = await CommitmentTemplateSheet.show(
                        context,
                        existing: tpl,
                        currentDate: widget.currentDate,
                      );
                      if (updated != null && mounted) {
                        _showSnack('Plantilla actualizada');
                      }
                    },
                    child: const Text(
                      'Editar',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }).toList();
  }
}
