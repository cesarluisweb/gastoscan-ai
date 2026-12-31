import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../domain/radar/price_radar_models.dart';

/// Resultado tipado al cerrar [PriceRadarMeasureSheet].
class RadarMeasureSheetResult {
  final bool clearOverride;
  final RadarMeasureOverride? override;

  const RadarMeasureSheetResult.save(this.override) : clearOverride = false;
  const RadarMeasureSheetResult.clear()
      : clearOverride = true,
        override = null;
}

class PriceRadarMeasureSheet extends StatefulWidget {
  final PriceRadarProductGroup group;
  final RadarMeasureOverride? currentOverride;

  const PriceRadarMeasureSheet({
    super.key,
    required this.group,
    this.currentOverride,
  });

  static Future<RadarMeasureSheetResult?> show(
    BuildContext context, {
    required PriceRadarProductGroup group,
    RadarMeasureOverride? currentOverride,
  }) {
    return showModalBottomSheet<RadarMeasureSheetResult>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => PriceRadarMeasureSheet(
        group: group,
        currentOverride: currentOverride,
      ),
    );
  }

  @override
  State<PriceRadarMeasureSheet> createState() => _PriceRadarMeasureSheetState();
}

enum _MeasureSheetChoice {
  unit,
  weighedKg,
  package,
}

class _PriceRadarMeasureSheetState extends State<PriceRadarMeasureSheet> {
  late _MeasureSheetChoice _choice;
  late final TextEditingController _qtyCtrl;
  String _unit = 'g';
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final current = widget.currentOverride;
    if (current != null) {
      if (current.mode == RadarMeasureOverrideMode.package) {
        _choice = _MeasureSheetChoice.package;
        final q = current.rawQuantity;
        _qtyCtrl = TextEditingController(
          text: q == q.roundToDouble() ? q.toInt().toString() : q.toString(),
        );
        _unit = current.rawUnit;
      } else {
        _choice = _MeasureSheetChoice.weighedKg;
        _qtyCtrl = TextEditingController();
      }
    } else {
      _choice = widget.group.hasFractionalQuantity
          ? _MeasureSheetChoice.weighedKg
          : _MeasureSheetChoice.unit;
      _qtyCtrl = TextEditingController();
    }
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  double? _parsedQty() {
    final cleaned = _qtyCtrl.text.trim().replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    final val = double.tryParse(cleaned);
    if (val == null || val <= 0) return null;
    return val;
  }

  String? _buildPreviewText() {
    final PriceRadarEntry? sample = widget.group.entries
        .cast<PriceRadarEntry?>()
        .firstWhere(
          (e) => e!.measure == null || e.measureFromOverride,
          orElse: () => widget.group.entries.isNotEmpty
              ? widget.group.entries.first
              : null,
        );
    if (sample == null) return null;

    if (_choice == _MeasureSheetChoice.unit) {
      return 'Ejemplo: \$${sample.unitPriceUsd.toStringAsFixed(2)}/ud (compara por unidad o paquete)';
    }
    if (_choice == _MeasureSheetChoice.weighedKg) {
      return 'Ejemplo: \$${sample.unitPriceUsd.toStringAsFixed(2)}/kg (mantiene el precio unitario por kilo)';
    }
    final qty = _parsedQty();
    if (qty == null) return null;
    final candidate = RadarMeasureOverride.package(
      rawQuantity: qty,
      rawUnit: _unit,
    ).toParsedMeasure();
    if (candidate == null || candidate.normalizedQuantity <= 0) return null;
    final normPrice = sample.unitPriceUsd / candidate.normalizedQuantity;
    return 'Ejemplo: \$${sample.unitPriceUsd.toStringAsFixed(2)} envase → \$${normPrice.toStringAsFixed(2)}${candidate.unitSuffix}';
  }

  void _onSave() {
    if (_choice == _MeasureSheetChoice.unit) {
      Navigator.pop(
        context,
        const RadarMeasureSheetResult.clear(),
      );
      return;
    }
    if (_choice == _MeasureSheetChoice.weighedKg) {
      Navigator.pop(
        context,
        const RadarMeasureSheetResult.save(RadarMeasureOverride.weighedKg()),
      );
      return;
    }

    final qty = _parsedQty();
    if (qty == null) {
      setState(() {
        _validationError = 'Ingresa una cantidad mayor a 0.';
      });
      return;
    }
    Navigator.pop(
      context,
      RadarMeasureSheetResult.save(
        RadarMeasureOverride.package(rawQuantity: qty, rawUnit: _unit),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final int totalCount = widget.group.entries.length;
    final int withoutExplicit = widget.group.entriesWithoutExplicitMeasure;
    final int explicitCount = totalCount - withoutExplicit;
    final String? previewLine = _buildPreviewText();

    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.78),
        child: Material(
          key: const Key('sheet_surface_radar_measure'),
          color: AppColors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Ajustar medida · ${widget.group.displayName}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.currentOverride == null
                        ? (explicitCount > 0
                            ? 'Sin medida guardada en $withoutExplicit de $totalCount registros. Las compras que ya indican tamaño se respetan.'
                            : 'Sin medida guardada (comparando por unidad). Define cómo se mide este producto para comparar su precio real.')
                        : (explicitCount > 0
                            ? 'Solo aplica a compras sin medida en el nombre ($withoutExplicit de $totalCount). Las que ya indican tamaño se respetan.'
                            : 'Define cómo se mide este producto para comparar su precio real en el Radar.'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (widget.group.hasFractionalQuantity) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const Key('radar_measure_fractional_hint'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFDF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.primaryLight),
                      ),
                      child: const Text(
                        'Detectamos cantidades decimales en tus compras. Si están en kilos, elige Pesado por kilo.',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // Opción 1: Por unidad (/ud)
                  _buildOptionCard(
                    key: const Key('radar_measure_option_unit'),
                    selected: _choice == _MeasureSheetChoice.unit,
                    title: 'Por unidad (/ud)',
                    subtitle:
                        'Para artículos por pieza, paquete o cartón sin peso fijo.',
                    onTap: () => setState(() {
                      _choice = _MeasureSheetChoice.unit;
                      _validationError = null;
                    }),
                  ),
                  const SizedBox(height: 10),

                  // Opción 2: Pesado (/kg)
                  _buildOptionCard(
                    key: const Key('radar_measure_option_weighed'),
                    selected: _choice == _MeasureSheetChoice.weighedKg,
                    title: 'Pesado por kilo (/kg)',
                    subtitle:
                        'Para carnes, quesos, frutas y verduras. Solo si la cantidad del gasto ya está en kilos.',
                    onTap: () => setState(() {
                      _choice = _MeasureSheetChoice.weighedKg;
                      _validationError = null;
                    }),
                  ),
                  const SizedBox(height: 10),

                  // Opción 3: Envase con contenido
                  _buildOptionCard(
                    key: const Key('radar_measure_option_package'),
                    selected: _choice == _MeasureSheetChoice.package,
                    title: 'Envase con contenido',
                    subtitle: 'Ej. paquete de 900 g, 1 kg o botella de 1 L.',
                    onTap: () => setState(() {
                      _choice = _MeasureSheetChoice.package;
                      _validationError = null;
                    }),
                    extraContent: _choice == _MeasureSheetChoice.package
                        ? Column(
                            key: const Key('radar_measure_package_inputs'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 92,
                                    child: TextField(
                                      key: const Key('radar_measure_qty_field'),
                                      controller: _qtyCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      cursorColor: AppColors.textPrimary,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                      onChanged: (_) => setState(() {
                                        _validationError = null;
                                      }),
                                      decoration: InputDecoration(
                                        hintText: 'Ej. 500',
                                        hintStyle: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.textMuted,
                                        ),
                                        isDense: true,
                                        filled: true,
                                        fillColor: AppColors.surface,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 10,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          borderSide: const BorderSide(
                                            color: AppColors.primaryDark,
                                            width: 1.5,
                                          ),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          borderSide: const BorderSide(
                                            color: AppColors.primaryDark,
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Row(
                                      children: ['g', 'kg', 'ml', 'L']
                                          .map((u) => Expanded(
                                                child: Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(horizontal: 2),
                                                  child: _buildUnitPill(u),
                                                ),
                                              ))
                                          .toList(),
                                    ),
                                  ),
                                ],
                              ),
                              if (_validationError != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _validationError!,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.error,
                                  ),
                                ),
                              ],
                            ],
                          )
                        : null,
                  ),

                  if (previewLine != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      previewLine,
                      key: const Key('radar_measure_preview_text'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('radar_measure_save_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _onSave,
                      child: const Text(
                        'Guardar medida',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                  if (widget.currentOverride != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        key: const Key('radar_measure_clear_btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: const BorderSide(color: AppColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () {
                          Navigator.pop(
                            context,
                            const RadarMeasureSheetResult.clear(),
                          );
                        },
                        child: const Text(
                          'Automático (quitar ajuste)',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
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
      ),
    );
  }

  Widget _buildOptionCard({
    required Key key,
    required bool selected,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Widget? extraContent,
  }) {
    return Material(
      color: selected ? const Color(0xFFFFFDF5) : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? AppColors.primaryDark : AppColors.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color:
                          selected ? AppColors.primaryDark : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected
                            ? AppColors.primaryDark
                            : AppColors.textMuted,
                        width: 1.5,
                      ),
                    ),
                    child: selected
                        ? const Icon(
                            Icons.check,
                            size: 12,
                            color: AppColors.textPrimary,
                          )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
              if (extraContent != null) extraContent,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUnitPill(String unit) {
    final bool selected = _unit == unit;
    return Material(
      color: selected ? AppColors.primaryLight : AppColors.cardLighter,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? AppColors.primaryDark : AppColors.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('radar_measure_unit_$unit'),
        onTap: () => setState(() => _unit = unit),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Center(
            child: Text(
              unit,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
