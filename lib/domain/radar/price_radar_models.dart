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

/// Medida extraída deterministamente de la descripción del ticket (kg/g/L/ml o prefijo POS).
@immutable
class ParsedPackageMeasure {
  final RadarUnitKind kind;

  /// Cantidad normalizada en unidad base (`kg` para [RadarUnitKind.mass], `L` para [RadarUnitKind.volume]).
  final double normalizedQuantity;

  /// Etiqueta legible para mostrar al usuario (ej. `'1 kg'`, `'500 g'`, `'6×355 ml'`, `'Pesado (kg)'`).
  final String displayLabel;

  /// Indica si la unidad se detectó por prefijo POS de balanza (`KG`/`GR`) en lugar de envase cerrado.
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

  /// Medida física extraída por regex o prefijo POS, o `null` si es unidad simple (`/ud`).
  final ParsedPackageMeasure? measure;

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
  });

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
  final List<PriceRadarEntry> entries;
  final PriceRadarEntry bestByUnitPrice;
  final PriceRadarEntry bestByNormalizedPrice;
  final PriceRadarVariation? temporalVariation;
  final List<String> commerces;
  final List<String> packLabels;

  const PriceRadarProductGroup({
    required this.baseKey,
    required this.displayName,
    required this.unitKind,
    required this.hasMixedSizes,
    required this.entries,
    required this.bestByUnitPrice,
    required this.bestByNormalizedPrice,
    required this.temporalVariation,
    required this.commerces,
    required this.packLabels,
  });

  bool get canNormalize =>
      unitKind == RadarUnitKind.mass || unitKind == RadarUnitKind.volume;

  RadarSortMode get defaultSortMode =>
      (hasMixedSizes && canNormalize) ? RadarSortMode.perUnit : RadarSortMode.lowestPrice;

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

  PriceRadarEntry bestForSort(RadarSortMode mode) {
    if (mode == RadarSortMode.perUnit && canNormalize) {
      return bestByNormalizedPrice;
    }
    return bestByUnitPrice;
  }

  double bestValueForSort(RadarSortMode mode) {
    final best = bestForSort(mode);
    if (mode == RadarSortMode.perUnit && canNormalize) {
      return best.normalizedPriceUsd;
    }
    return best.unitPriceUsd;
  }
}
