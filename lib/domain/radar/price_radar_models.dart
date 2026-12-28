import 'package:flutter/foundation.dart';

/// Magnitud física normalizada para comparar envases de distinto tamaño.
enum RadarUnitKind {
  mass,
  volume,
  unit,
}

/// Criterios de ordenamiento disponibles en la vista enfocada de un producto.
enum RadarSortMode {
  lowestPrice,
  perUnit,
  recent,
}

/// Tipo de ajuste manual de medida en RADAR-02.
enum RadarMeasureOverrideMode {
  weighedKg,
  package,
}

/// Ajuste manual guardado localmente por el usuario para un producto (`baseKey`).
/// Solo aplica a compras cuya descripción no tenga medida explícita (explícito gana).
@immutable
class RadarMeasureOverride {
  final RadarMeasureOverrideMode mode;

  /// Cantidad declarada del envase (ej. `900` para `900 g`), o `1.0` para [RadarMeasureOverrideMode.weighedKg].
  final double rawQuantity;

  /// Unidad declarada del envase (`'g'`, `'kg'`, `'ml'`, `'L'`).
  final String rawUnit;

  const RadarMeasureOverride.weighedKg()
      : mode = RadarMeasureOverrideMode.weighedKg,
        rawQuantity = 1.0,
        rawUnit = 'kg';

  const RadarMeasureOverride.package({
    required this.rawQuantity,
    required this.rawUnit,
  }) : mode = RadarMeasureOverrideMode.package;

  ParsedPackageMeasure? toParsedMeasure() {
    if (mode == RadarMeasureOverrideMode.weighedKg) {
      return const ParsedPackageMeasure(
        kind: RadarUnitKind.mass,
        normalizedQuantity: 1.0,
        displayLabel: 'Pesado (kg)',
        isWeighedPos: true,
      );
    }
    if (rawQuantity <= 0) return null;
    final unitLower = rawUnit.trim().toLowerCase();
    final String qtyLabel = _formatCompact(rawQuantity);
    switch (unitLower) {
      case 'g':
        return ParsedPackageMeasure(
          kind: RadarUnitKind.mass,
          normalizedQuantity: rawQuantity / 1000.0,
          displayLabel: '$qtyLabel g',
        );
      case 'kg':
        return ParsedPackageMeasure(
          kind: RadarUnitKind.mass,
          normalizedQuantity: rawQuantity,
          displayLabel: '$qtyLabel kg',
        );
      case 'ml':
        return ParsedPackageMeasure(
          kind: RadarUnitKind.volume,
          normalizedQuantity: rawQuantity / 1000.0,
          displayLabel: '$qtyLabel ml',
        );
      case 'l':
        return ParsedPackageMeasure(
          kind: RadarUnitKind.volume,
          normalizedQuantity: rawQuantity,
          displayLabel: '$qtyLabel L',
        );
      default:
        return null;
    }
  }

  String get shortChipLabel {
    if (mode == RadarMeasureOverrideMode.weighedKg) return 'kg';
    final unitLabel = rawUnit.trim().toLowerCase() == 'l' ? 'L' : rawUnit.trim().toLowerCase();
    return '${_formatCompact(rawQuantity)} $unitLabel';
  }

  Map<String, dynamic> toJson() {
    if (mode == RadarMeasureOverrideMode.weighedKg) {
      return {'mode': 'weighed_kg'};
    }
    return {
      'mode': 'package',
      'qty': rawQuantity,
      'unit': rawUnit,
    };
  }

  static RadarMeasureOverride? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final modeStr = raw['mode'] as String?;
    if (modeStr == 'weighed_kg') {
      return const RadarMeasureOverride.weighedKg();
    }
    if (modeStr == 'package') {
      final qty = (raw['qty'] as num?)?.toDouble();
      final unit = (raw['unit'] as String?)?.trim();
      if (qty == null || qty <= 0 || unit == null || unit.isEmpty) return null;
      final candidate = RadarMeasureOverride.package(rawQuantity: qty, rawUnit: unit);
      if (candidate.toParsedMeasure() == null) return null;
      return candidate;
    }
    return null;
  }

  static String _formatCompact(double v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toString().replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }
}

/// Medida extraída deterministamente de la descripción del ticket (kg/g/L/ml o prefijo POS).
@immutable
class ParsedPackageMeasure {
  final RadarUnitKind kind;

  /// Cantidad normalizada en unidad base (`kg` para [RadarUnitKind.mass], `L` para [RadarUnitKind.volume]).
  final double normalizedQuantity;

  /// Etiqueta legible para mostrar al usuario (ej. `'1 kg'`, `'500 g'`, `'6×355 ml'`, `'Pesado (kg)'`).
  final String displayLabel;

  /// Indica si la unidad se detectó por prefijo POS de balanza (`KG`/`GR`) o ajuste manual `Pesado (/kg)`.
  final bool isWeighedPos;

  const ParsedPackageMeasure({
    required this.kind,
    required this.normalizedQuantity,
    required this.displayLabel,
    this.isWeighedPos = false,
  });

  String get unitSuffix {
    switch (kind) {
      case RadarUnitKind.mass:
        return '/kg';
      case RadarUnitKind.volume:
        return '/L';
      case RadarUnitKind.unit:
        return '/ud';
    }
  }
}

/// Registro individual de compra de un artículo dentro de la ventana del Radar.
@immutable
class PriceRadarEntry {
  final int gastoId;
  final String descripcion;
  final String descripcionNorm;
  final String baseKey;
  final String comercio;
  final String comercioNorm;
  final String fecha;
  final int ageDays;
  final double cantidad;

  /// Precio unitario equivalente en USD (ya ajustado a precio de anaquel si aplica IVA histórico).
  final double unitPriceUsd;

  /// Medida física extraída por regex/POS o asignada mediante ajuste manual RADAR-02.
  final ParsedPackageMeasure? measure;

  /// Indica si [measure] proviene de un ajuste manual (`radar_measure_overrides_v1`).
  final bool measureFromOverride;

  const PriceRadarEntry({
    required this.gastoId,
    required this.descripcion,
    required this.descripcionNorm,
    required this.baseKey,
    required this.comercio,
    required this.comercioNorm,
    required this.fecha,
    required this.ageDays,
    required this.cantidad,
    required this.unitPriceUsd,
    this.measure,
    this.measureFromOverride = false,
  });

  PriceRadarEntry withMeasure(
    ParsedPackageMeasure nextMeasure, {
    bool fromOverride = false,
  }) {
    return PriceRadarEntry(
      gastoId: gastoId,
      descripcion: descripcion,
      descripcionNorm: descripcionNorm,
      baseKey: baseKey,
      comercio: comercio,
      comercioNorm: comercioNorm,
      fecha: fecha,
      ageDays: ageDays,
      cantidad: cantidad,
      unitPriceUsd: unitPriceUsd,
      measure: nextMeasure,
      measureFromOverride: fromOverride,
    );
  }

  bool get hasNormalizedPrice =>
      measure != null &&
      measure!.kind != RadarUnitKind.unit &&
      measure!.normalizedQuantity > 0;

  double get normalizedPriceUsd {
    if (!hasNormalizedPrice) return unitPriceUsd;
    return unitPriceUsd / measure!.normalizedQuantity;
  }

  String get normalizedSuffix => measure?.unitSuffix ?? '/ud';

  String get packLabel {
    final m = measure;
    if (m != null) {
      if (m.isWeighedPos) {
        final qtyStr = cantidad == cantidad.roundToDouble()
            ? cantidad.toInt().toString()
            : cantidad.toStringAsFixed(2);
        return '$qtyStr kg';
      }
      return m.displayLabel;
    }
    if (cantidad != 1.0) {
      final qtyStr = cantidad == cantidad.roundToDouble()
          ? cantidad.toInt().toString()
          : cantidad.toStringAsFixed(2);
      return '$qtyStr ud';
    }
    return '1 ud';
  }
}

/// Variación temporal reciente (última compra vs. compra inmediatamente anterior).
@immutable
class PriceRadarVariation {
  final double diffUsd;
  final String suffix;
  final int latestAgeDays;

  const PriceRadarVariation({
    required this.diffUsd,
    required this.suffix,
    required this.latestAgeDays,
  });

  bool get isIncrease => diffUsd > 0;
  double get absDiffUsd => diffUsd.abs();
}

/// Producto agrupado por nombre base sin medida dentro de la ventana consultada.
@immutable
class PriceRadarProductGroup {
  final String baseKey;
  final String displayName;
  final RadarUnitKind unitKind;
  final bool hasMixedSizes;
  final bool allWeighed;
  final int entriesWithoutExplicitMeasure;
  final bool hasFractionalQuantity;
  final bool hasManualOverride;
  final List<PriceRadarEntry> entries;
  final PriceRadarEntry bestByUnitPrice;
  final PriceRadarEntry bestByNormalizedPrice;

  /// `true` si existe al menos una compra en los últimos 60 días capaz de sostener un "Mejor precio".
  /// Cuando es `false` (solo compras > 60 d en ventana `Todo`), el producto muestra "Última referencia".
  final bool hasRecentBestPrice;
  final PriceRadarVariation? temporalVariation;
  final List<String> commerces;
  final List<String> packLabels;

  const PriceRadarProductGroup({
    required this.baseKey,
    required this.displayName,
    required this.unitKind,
    required this.hasMixedSizes,
    this.allWeighed = false,
    this.entriesWithoutExplicitMeasure = 0,
    this.hasFractionalQuantity = false,
    this.hasManualOverride = false,
    required this.entries,
    required this.bestByUnitPrice,
    required this.bestByNormalizedPrice,
    this.hasRecentBestPrice = true,
    required this.temporalVariation,
    required this.commerces,
    required this.packLabels,
  });

  /// Compra más reciente del grupo (las entradas llegan ordenadas por recencia).
  PriceRadarEntry get latestEntry => entries.first;

  bool get canNormalize =>
      unitKind == RadarUnitKind.mass || unitKind == RadarUnitKind.volume;

  bool get canEditManualMeasure =>
      entriesWithoutExplicitMeasure > 0 || hasManualOverride;

  /// En grupos sin compras recientes (> 60 d), abre en `Recientes`.
  /// En grupos recientes con tamaños mixtos o 100% pesados, abre en `Por kg/L`.
  RadarSortMode get defaultSortMode {
    if (!hasRecentBestPrice) return RadarSortMode.recent;
    return ((hasMixedSizes || allWeighed) && canNormalize)
        ? RadarSortMode.perUnit
        : RadarSortMode.lowestPrice;
  }

  String get unitSuffix {
    switch (unitKind) {
      case RadarUnitKind.mass:
        return '/kg';
      case RadarUnitKind.volume:
        return '/L';
      case RadarUnitKind.unit:
        return '/ud';
    }
  }

  bool usesNormalizedDisplay(RadarSortMode mode) =>
      (mode == RadarSortMode.perUnit && canNormalize) ||
      (allWeighed && canNormalize);

  PriceRadarEntry bestForSort(RadarSortMode mode) {
    if (usesNormalizedDisplay(mode)) {
      return bestByNormalizedPrice;
    }
    return bestByUnitPrice;
  }

  double bestValueForSort(RadarSortMode mode) {
    final best = bestForSort(mode);
    if (usesNormalizedDisplay(mode)) {
      return best.normalizedPriceUsd;
    }
    return best.unitPriceUsd;
  }
}
