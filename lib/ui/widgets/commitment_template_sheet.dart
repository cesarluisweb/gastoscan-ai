import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/amount_parser.dart';
import '../../data/models/gasto_model.dart';
import '../../domain/commitments/commitment_models.dart';
import '../../domain/commitments/recurrence_engine.dart';
import '../../domain/monetary/metodo_liquidacion.dart';
import '../../providers/commitments_provider.dart';

/// Hoja inferior shrink-wrapped (`DESIGN.md` §4.11) para crear o editar una
/// plantilla de gasto fijo mensual o semanal.
class CommitmentTemplateSheet extends StatefulWidget {
  final GastoFijoModel? existing;
  final GastoModel? fromExpense;
  final DateTime? currentDate;

  const CommitmentTemplateSheet({
    super.key,
    this.existing,
    this.fromExpense,
    this.currentDate,
  });

  static Future<GastoFijoModel?> show(
    BuildContext context, {
    GastoFijoModel? existing,
    GastoModel? fromExpense,
    DateTime? currentDate,
  }) {
    return showModalBottomSheet<GastoFijoModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => CommitmentTemplateSheet(
        existing: existing,
        fromExpense: fromExpense,
        currentDate: currentDate,
      ),
    );
  }

  /// Reconstruye moneda, método de liquidación y monto nominal en centavos a partir
  /// de un `GastoModel` existente, respetando el orden estricto `EUR -> USDT -> USD`
  /// para gastos en `VES` indexados (`.agents/rules/dinero-datos.md` §1).
  static ({String moneda, MetodoLiquidacion metodo, int montoCentavos})
      extractFromExpense(GastoModel gasto) {
    final String fuente = gasto.fuenteTasaCambio ?? '';
    final bool isVes = gasto.moneda == 'VES';
    final bool isIndexedEur = isVes &&
        (fuente.contains('indexado a EUR') || fuente == 'EUR_BCV_INDEXADO');
    final bool isIndexedUsdt = isVes &&
        !isIndexedEur &&
        (fuente.contains('indexado a USDT') ||
            fuente.contains('Binance P2P') ||
            fuente == 'USDT_INDEXADO');
    final bool isIndexedUsd = isVes &&
        !isIndexedEur &&
        !isIndexedUsdt &&
        (fuente.contains('indexado a USD') || fuente.contains('BCV (Pago en Bs.'));

    if (isIndexedEur) {
      final int cents = (gasto.tasaCambio > 0)
          ? ((gasto.totalOriginalDisplay / gasto.tasaCambio) * 100).round()
          : (gasto.totalEur ?? gasto.totalUsd);
      return (
        moneda: 'EUR',
        metodo: MetodoLiquidacion.bsBcv,
        montoCentavos: cents > 0 ? cents : gasto.totalUsd,
      );
    }
    if (isIndexedUsdt) {
      final int cents = (gasto.totalUsdt != null && gasto.totalUsdt! > 0)
          ? gasto.totalUsdt!
          : gasto.totalUsd;
      return (
        moneda: 'USD',
        metodo: MetodoLiquidacion.bsUsdt,
        montoCentavos: cents > 0 ? cents : gasto.totalOriginal,
      );
    }
    if (isIndexedUsd) {
      return (
        moneda: 'USD',
        metodo: MetodoLiquidacion.bsBcv,
        montoCentavos: gasto.totalUsd > 0 ? gasto.totalUsd : gasto.totalOriginal,
      );
    }

    final String monedaNorm = CommitmentValidation.normalizeMoneda(gasto.moneda);
    return (
      moneda: monedaNorm,
      metodo: MetodoLiquidacion.divisa,
      montoCentavos: gasto.totalOriginal > 0 ? gasto.totalOriginal : gasto.totalUsd,
    );
  }

  @override
  State<CommitmentTemplateSheet> createState() => _CommitmentTemplateSheetState();
}

class _CommitmentTemplateSheetState extends State<CommitmentTemplateSheet> {
  late final TextEditingController _comercioCtrl;
  late final TextEditingController _montoCtrl;
  late String _categoria;
  late String _moneda;
  late MetodoLiquidacion _metodo;
  late FrecuenciaCompromiso _frecuencia;
  late int _diaMes;
  late int _diaSemana;
  late bool _recordatorioActivo;
  bool _isSaving = false;
  String? _errorMsg;

  DateTime get _today => widget.currentDate ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final fromExpense = widget.fromExpense;

    if (existing != null) {
      _comercioCtrl = TextEditingController(text: existing.comercio);
      _montoCtrl = TextEditingController(text: existing.montoEstimadoDisplay.toStringAsFixed(2));
      _categoria = AppConstants.normalizarCategoria(existing.categoria);
      _moneda = existing.moneda;
      _metodo = CommitmentValidation.normalizeMetodoForCurrency(
        _moneda,
        existing.metodoLiquidacion,
      );
      _frecuencia = existing.frecuencia == FrecuenciaCompromiso.semanal
          ? FrecuenciaCompromiso.semanal
          : FrecuenciaCompromiso.mensual;
      _diaMes = (existing.diaMes ?? _today.day).clamp(1, 31);
      _diaSemana = (existing.diaSemana ?? _today.weekday).clamp(1, 7);
      _recordatorioActivo = existing.recordatorioActivo;
    } else if (fromExpense != null) {
      final extracted = CommitmentTemplateSheet.extractFromExpense(fromExpense);
      final parsedDate = RecurrenceEngine.parseIsoDate(fromExpense.fecha) ?? _today;
      _comercioCtrl = TextEditingController(text: fromExpense.comercio);
      _montoCtrl = TextEditingController(
        text: (extracted.montoCentavos / 100.0).toStringAsFixed(2),
      );
      _categoria = AppConstants.normalizarCategoria(fromExpense.categoria);
      _moneda = extracted.moneda;
      _metodo = extracted.metodo;
      _frecuencia = FrecuenciaCompromiso.mensual;
      _diaMes = parsedDate.day.clamp(1, 31);
      _diaSemana = parsedDate.weekday.clamp(1, 7);
      _recordatorioActivo = true;
    } else {
      _comercioCtrl = TextEditingController();
      _montoCtrl = TextEditingController();
      _categoria = 'Servicios';
      _moneda = 'USD';
      _metodo = MetodoLiquidacion.bsBcv;
      _frecuencia = FrecuenciaCompromiso.mensual;
      _diaMes = _today.day.clamp(1, 31);
      _diaSemana = _today.weekday.clamp(1, 7);
      _recordatorioActivo = true;
    }
  }

  @override
  void dispose() {
    _comercioCtrl.dispose();
    _montoCtrl.dispose();
    super.dispose();
  }

  String _methodLabel(MetodoLiquidacion m) {
    switch (m) {
      case MetodoLiquidacion.divisa:
        return 'En divisa';
      case MetodoLiquidacion.bsBcv:
        return 'En Bs. a tasa BCV';
      case MetodoLiquidacion.bsUsdt:
        return 'En Bs. a tasa USDT P2P';
    }
  }

  Future<void> _guardar() async {
    if (_isSaving) return;
    final comercio = _comercioCtrl.text.trim();
    final parsedMonto = tryParseAmount(_montoCtrl.text, isPrice: false);

    if (comercio.isEmpty) {
      setState(() => _errorMsg = 'Escribe un nombre o comercio.');
      return;
    }
    if (parsedMonto == null || parsedMonto <= 0) {
      setState(() => _errorMsg = 'Ingresa un monto estimado mayor a 0.');
      return;
    }

    setState(() {
      _errorMsg = null;
      _isSaving = true;
    });

    try {
      final now = _today;
      final hoyIso = RecurrenceEngine.formatIsoDate(
        DateTime(now.year, now.month, now.day),
      );
      final ts = now.toIso8601String();
      final montoCentavos = (parsedMonto * 100).round();

      final existing = widget.existing;
      final model = GastoFijoModel(
        uuid: existing?.uuid ?? '',
        comercio: comercio.length > 120 ? comercio.substring(0, 120) : comercio,
        categoria: AppConstants.normalizarCategoria(_categoria),
        moneda: _moneda,
        metodoLiquidacion: CommitmentValidation.normalizeMetodoForCurrency(_moneda, _metodo),
        montoEstimado: montoCentavos,
        frecuencia: _frecuencia,
        diaMes: _frecuencia == FrecuenciaCompromiso.mensual ? _diaMes : null,
        diaSemana: _frecuencia == FrecuenciaCompromiso.semanal ? _diaSemana : null,
        fechaInicio: existing?.fechaInicio ?? hoyIso,
        vigenteDesde: existing?.vigenteDesde ?? hoyIso,
        recordatorioActivo: _recordatorioActivo,
        activo: existing?.activo ?? true,
        creadoEn: existing?.creadoEn ?? ts,
        actualizadoEn: ts,
      );

      final provider = Provider.of<CommitmentsProvider>(context, listen: false);
      final saved = await provider.guardarPlantilla(model);
      if (!mounted) return;
      Navigator.pop(context, saved);
    } catch (e) {
      debugPrint('CommitmentTemplateSheet: Error guardando plantilla: $e');
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMsg = 'No se pudo guardar el gasto fijo. Intenta nuevamente.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final validMethods = CommitmentValidation.validMethodsForCurrency(_moneda);
    final isEdit = widget.existing != null;
    final maxHeight = MediaQuery.of(context).size.height * 0.85;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Material(
        key: const Key('sheet_surface_commitment_template'),
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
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
                  const SizedBox(height: 14),
                  Text(
                    isEdit ? 'Editar gasto fijo' : 'Nuevo gasto fijo',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (widget.fromExpense != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.primaryDark),
                      ),
                      child: Text(
                        'Prellenado desde tu gasto (${_moneda == 'VES' ? 'VES' : '$_moneda · ${_methodLabel(_metodo)}'})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    key: const Key('commitment_comercio_field'),
                    controller: _comercioCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Nombre o comercio',
                      hintText: 'Ej. Alquiler, Internet Fibex, Lavandería',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 44,
                        child: TextField(
                          key: const Key('commitment_monto_field'),
                          controller: _montoCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Monto estimado',
                            hintText: '0.00',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 56,
                        child: DropdownButtonFormField<String>(
                          key: const Key('commitment_categoria_dropdown'),
                          initialValue: AppConstants.categorias.contains(_categoria)
                              ? _categoria
                              : 'Otros',
                          isExpanded: true,
                          icon: const Icon(
                            Icons.arrow_drop_down,
                            size: 20,
                            color: Color(0xFF4B5563),
                          ),
                          dropdownColor: AppColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          decoration: InputDecoration(
                            labelText: 'Categoría',
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          items: AppConstants.categorias.map((c) {
                            final catColor =
                                AppColors.categoryColors[c] ?? AppColors.textSecondary;
                            final catIcon = AppConstants.getCategoryIcon(c);
                            return DropdownMenuItem<String>(
                              value: c,
                              child: Row(
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: catColor.withValues(alpha: 0.15),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(catIcon, size: 13, color: catColor),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      c,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _categoria = val);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Moneda',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: CommitmentValidation.canonicalCurrencies.map((c) {
                      final selected = _moneda == c;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: c == 'EUR' ? 0 : 6),
                          child: InkWell(
                            key: Key('commitment_currency_$c'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              if (selected) return;
                              setState(() {
                                _moneda = c;
                                _metodo = CommitmentValidation.normalizeMetodoForCurrency(
                                  _moneda,
                                  _metodo,
                                );
                              });
                            },
                            child: Container(
                              height: 38,
                              decoration: BoxDecoration(
                                color: selected ? AppColors.surface : AppColors.background,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected ? AppColors.primaryDark : AppColors.border,
                                  width: selected ? 1.5 : 1,
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: selected
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (_moneda != 'VES') ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Liquidación habitual',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: validMethods.map((m) {
                        final selected = _metodo == m;
                        return InkWell(
                          key: Key('commitment_method_${CommitmentValidation.metodoToCode(m)}'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => _metodo = m),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: selected ? AppColors.surface : AppColors.background,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected ? AppColors.primaryDark : AppColors.border,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (selected) ...[
                                  const Icon(Icons.check, size: 15, color: AppColors.textPrimary),
                                  const SizedBox(width: 4),
                                ],
                                Text(
                                  _methodLabel(m),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: selected
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Text(
                    'Frecuencia',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _buildFreqOption(
                          key: const Key('commitment_freq_mensual'),
                          label: 'Mensual',
                          selected: _frecuencia == FrecuenciaCompromiso.mensual,
                          onTap: () => setState(() => _frecuencia = FrecuenciaCompromiso.mensual),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildFreqOption(
                          key: const Key('commitment_freq_semanal'),
                          label: 'Semanal',
                          selected: _frecuencia == FrecuenciaCompromiso.semanal,
                          onTap: () => setState(() => _frecuencia = FrecuenciaCompromiso.semanal),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_frecuencia == FrecuenciaCompromiso.mensual) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Día del mes (1–31)',
                            style: TextStyle(fontSize: 13, color: AppColors.textPrimary),
                          ),
                        ),
                        SizedBox(
                          width: 112,
                          child: DropdownButtonFormField<int>(
                            key: const Key('commitment_dia_mes_dropdown'),
                            initialValue: _diaMes,
                            isExpanded: true,
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            selectedItemBuilder: (context) => List.generate(
                              31,
                              (i) => Align(
                                alignment: Alignment.centerLeft,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Día ${i + 1}',
                                    maxLines: 1,
                                  ),
                                ),
                              ),
                            ),
                            items: List.generate(
                              31,
                              (i) => DropdownMenuItem(
                                value: i + 1,
                                child: Text(
                                  'Día ${i + 1}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            onChanged: (v) {
                              if (v != null) setState(() => _diaMes = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    if (_diaMes >= 29)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'En meses cortos vencerá el último día del mes (ej. 28 feb).',
                          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                        ),
                      ),
                  ] else ...[
                    Row(
                      children: List.generate(7, (idx) {
                        final dow = idx + 1;
                        const labels = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
                        final selected = _diaSemana == dow;
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: idx == 6 ? 0 : 4),
                            child: InkWell(
                              key: Key('commitment_dow_$dow'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() => _diaSemana = dow),
                              child: Container(
                                height: 36,
                                decoration: BoxDecoration(
                                  color: selected ? AppColors.primaryLight : AppColors.background,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: selected ? AppColors.primaryDark : AppColors.border,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    labels[idx],
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: selected
                                          ? AppColors.textPrimary
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Divider(height: 16),
                  Material(
                    color: Colors.transparent,
                    child: SwitchListTile(
                      key: const Key('commitment_reminder_switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Recordarme a las 9:00 AM',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        _frecuencia == FrecuenciaCompromiso.mensual
                            ? '24 h antes y el mismo día'
                            : 'El mismo día de pago',
                        style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                      ),
                      value: _recordatorioActivo,
                      activeThumbColor: AppColors.textPrimary,
                      activeTrackColor: AppColors.primaryDark,
                      onChanged: (v) => setState(() => _recordatorioActivo = v),
                    ),
                  ),
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _errorMsg!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.errorStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('commitment_save_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppColors.primaryDark),
                        ),
                        elevation: 0,
                      ),
                      onPressed: _isSaving ? null : _guardar,
                      child: Text(
                        isEdit ? 'Guardar cambios' : 'Guardar gasto fijo',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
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
  }

  Widget _buildFreqOption({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: selected ? AppColors.surface : AppColors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.primaryDark : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
