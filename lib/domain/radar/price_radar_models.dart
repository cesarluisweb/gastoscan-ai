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

/// Origen de una entrada en el Radar de Precios (`RADAR-04`).
enum RadarEntrySource {
  purchase,
  priceList,
}

/// Filtro de origen en el tablero y detalle del Radar de Precios (`RADAR-04`).
enum RadarSourceFilter {
  all,
  purchases,
  priceLists,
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

  /// Origen del precio: compra real (`purchase`) o lista de precios observada (`priceList`).
  final RadarEntrySource source;

  /// ID local en `radar_observaciones` cuando [source] es [RadarEntrySource.priceList].
  final int? observacionId;

  /// Identificador de lote/lista de precios (`RADAR-04 v2`) para agrupar por comercio y fecha.
  final String? listaId;

  /// Ruta local opcional de la fotografía de la lista de precios (`RADAR-04 v2`).
  final String? rutaFotoLocal;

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
    this.source = RadarEntrySource.purchase,
    this.observacionId,
    this.listaId,
    this.rutaFotoLocal,
  });

  bool get isPriceList => source == RadarEntrySource.priceList;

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
      source: source,
      observacionId: observacionId,
      listaId: listaId,
      rutaFotoLocal: rutaFotoLocal,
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

  /// `true` si todas las entradas del grupo provienen de listas de precios observadas (`RADAR-04`).
  bool get isOnlyPriceList =>
      entries.isNotEmpty && entries.every((e) => e.isPriceList);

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

/// Observación de precio proveniente de una lista/cartel (`radar_observaciones` — `RADAR-04`).
/// Nunca representa un gasto ni afecta presupuesto, balance ni rachas.
@immutable
class RadarObservationModel {
  final int? id;
  final String uuid;
  final String descripcion;
  final String descripcionNorm;
  final String comercio;
  final String comercioNorm;
  final String fecha;
  final double precioOriginal;
  final String monedaOriginal;
  final double tasaBcv;
  final double precioUsd;
  final bool incluyeIva;
  final String? unidadTexto;
  final String? listaId;
  final String? rutaFotoLocal;
  final String creadoEn;
  final String? eliminadoEn;

  const RadarObservationModel({
    this.id,
    required this.uuid,
    required this.descripcion,
    required this.descripcionNorm,
    required this.comercio,
    required this.comercioNorm,
    required this.fecha,
    required this.precioOriginal,
    required this.monedaOriginal,
    required this.tasaBcv,
    required this.precioUsd,
    this.incluyeIva = true,
    this.unidadTexto,
    this.listaId,
    this.rutaFotoLocal,
    required this.creadoEn,
    this.eliminadoEn,
  });

  bool get esEliminado => eliminadoEn != null && eliminadoEn!.trim().isNotEmpty;

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'uuid': uuid,
      'descripcion': descripcion,
      'descripcion_norm': descripcionNorm,
      'comercio': comercio,
      'comercio_norm': comercioNorm,
      'fecha': fecha,
      'precio_original': precioOriginal,
      'moneda_original': monedaOriginal,
      'tasa_bcv': tasaBcv,
      'precio_usd': precioUsd,
      'incluye_iva': incluyeIva ? 1 : 0,
      'unidad_texto': unidadTexto,
      'lista_id': listaId,
      'ruta_foto_local': rutaFotoLocal,
      'creado_en': creadoEn,
      'eliminado_en': eliminadoEn,
    };
  }

  Map<String, dynamic> toBackupJson() {
    return {
      'uuid': uuid,
      'descripcion': descripcion,
      'descripcion_norm': descripcionNorm,
      'comercio': comercio,
      'comercio_norm': comercioNorm,
      'fecha': fecha,
      'precio_original': precioOriginal,
      'moneda_original': monedaOriginal,
      'tasa_bcv': tasaBcv,
      'precio_usd': precioUsd,
      'incluye_iva': incluyeIva ? 1 : 0,
      if (unidadTexto != null && unidadTexto!.trim().isNotEmpty)
        'unidad_texto': unidadTexto,
      if (listaId != null && listaId!.trim().isNotEmpty) 'lista_id': listaId,
      'creado_en': creadoEn,
    };
  }

  factory RadarObservationModel.fromMap(Map<String, dynamic> map) {
    final rawMoneda = (map['moneda_original']?.toString() ?? 'USD').trim().toUpperCase();
    final moneda = rawMoneda == 'VES' ? 'VES' : 'USD';
    final rawIva = map['incluye_iva'];
    final incluyeIva = rawIva is bool ? rawIva : ((rawIva as num?)?.toInt() ?? 1) != 0;
    final rawUnidad = map['unidad_texto']?.toString().trim();
    final rawListaId = map['lista_id']?.toString().trim();
    final rawFoto = map['ruta_foto_local']?.toString().trim();

    return RadarObservationModel(
      id: (map['id'] as num?)?.toInt(),
      uuid: (map['uuid']?.toString() ?? '').trim(),
      descripcion: (map['descripcion']?.toString() ?? '').trim(),
      descripcionNorm: (map['descripcion_norm']?.toString() ?? '').trim(),
      comercio: (map['comercio']?.toString() ?? '').trim(),
      comercioNorm: (map['comercio_norm']?.toString() ?? '').trim(),
      fecha: (map['fecha']?.toString() ?? '').trim(),
      precioOriginal: (map['precio_original'] as num?)?.toDouble() ?? 0.0,
      monedaOriginal: moneda,
      tasaBcv: (map['tasa_bcv'] as num?)?.toDouble() ?? 0.0,
      precioUsd: (map['precio_usd'] as num?)?.toDouble() ?? 0.0,
      incluyeIva: incluyeIva,
      unidadTexto: (rawUnidad == null || rawUnidad.isEmpty) ? null : rawUnidad,
      listaId: (rawListaId == null || rawListaId.isEmpty) ? null : rawListaId,
      rutaFotoLocal: (rawFoto == null || rawFoto.isEmpty) ? null : rawFoto,
      creadoEn: (map['creado_en']?.toString() ?? '').trim(),
      eliminadoEn: map['eliminado_en']?.toString(),
    );
  }

  RadarObservationModel copyWith({
    int? id,
    String? uuid,
    String? descripcion,
    String? descripcionNorm,
    String? comercio,
    String? comercioNorm,
    String? fecha,
    double? precioOriginal,
    String? monedaOriginal,
    double? tasaBcv,
    double? precioUsd,
    bool? incluyeIva,
    String? unidadTexto,
    bool clearUnidadTexto = false,
    String? listaId,
    String? rutaFotoLocal,
    bool clearRutaFotoLocal = false,
    String? creadoEn,
    String? eliminadoEn,
    bool clearEliminadoEn = false,
  }) {
    return RadarObservationModel(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      descripcion: descripcion ?? this.descripcion,
      descripcionNorm: descripcionNorm ?? this.descripcionNorm,
      comercio: comercio ?? this.comercio,
      comercioNorm: comercioNorm ?? this.comercioNorm,
      fecha: fecha ?? this.fecha,
      precioOriginal: precioOriginal ?? this.precioOriginal,
      monedaOriginal: monedaOriginal ?? this.monedaOriginal,
      tasaBcv: tasaBcv ?? this.tasaBcv,
      precioUsd: precioUsd ?? this.precioUsd,
      incluyeIva: incluyeIva ?? this.incluyeIva,
      unidadTexto: clearUnidadTexto ? null : (unidadTexto ?? this.unidadTexto),
      listaId: listaId ?? this.listaId,
      rutaFotoLocal: clearRutaFotoLocal
          ? null
          : (rutaFotoLocal ?? this.rutaFotoLocal),
      creadoEn: creadoEn ?? this.creadoEn,
      eliminadoEn: clearEliminadoEn ? null : (eliminadoEn ?? this.eliminadoEn),
    );
  }
}

/// Resumen agrupado de una lista de precios guardada por comercio y fecha (`RADAR-04 v2`).
@immutable
class RadarPriceListSummary {
  final String listaKey;
  final String? listaId;
  final String comercio;
  final String comercioNorm;
  final String fecha;
  final int ageDays;
  final String? rutaFotoLocal;
  final List<PriceRadarEntry> entries;

  const RadarPriceListSummary({
    required this.listaKey,
    this.listaId,
    required this.comercio,
    required this.comercioNorm,
    required this.fecha,
    required this.ageDays,
    this.rutaFotoLocal,
    required this.entries,
  });

  int get itemCount => entries.length;
  bool get hasPhoto =>
      rutaFotoLocal != null && rutaFotoLocal!.trim().isNotEmpty;
}

/// Artículo editable en la pantalla de revisión en lote (`ReviewPriceListScreen` — `RADAR-04`).
@immutable
class PriceListDraftItem {
  final String descripcion;
  final double precio;
  final String moneda;
  final String? unidad;
  final bool selected;

  const PriceListDraftItem({
    required this.descripcion,
    required this.precio,
    required this.moneda,
    this.unidad,
    this.selected = true,
  });

  /// Calcula de forma determinista el precio equivalente en USD BCV (con +16% IVA si aplica).
  double computeUnitPriceUsd({
    required double bcvRate,
    required bool pricesIncludeIva,
  }) {
    if (precio <= 0) return 0.0;
    final double baseUsd;
    if (moneda == 'VES') {
      if (bcvRate <= 0) return 0.0;
      baseUsd = precio / bcvRate;
    } else {
      baseUsd = precio;
    }
    return pricesIncludeIva ? baseUsd : baseUsd * 1.16;
  }

  PriceListDraftItem copyWith({
    String? descripcion,
    double? precio,
    String? moneda,
    String? unidad,
    bool clearUnidad = false,
    bool? selected,
  }) {
    return PriceListDraftItem(
      descripcion: descripcion ?? this.descripcion,
      precio: precio ?? this.precio,
      moneda: moneda ?? this.moneda,
      unidad: clearUnidad ? null : (unidad ?? this.unidad),
      selected: selected ?? this.selected,
    );
  }
}

/// Resultado estructurado devuelto por el Worker (`tipo: "lista_precios"` — `RADAR-04`).
@immutable
class PriceListExtractionResult {
  final String? comercioSugerido;
  final String monedaPredominante;
  final bool preciosIncluyenIva;
  final List<PriceListDraftItem> items;
  final String modoProcesamiento;

  const PriceListExtractionResult({
    this.comercioSugerido,
    this.monedaPredominante = 'USD',
    this.preciosIncluyenIva = true,
    required this.items,
    this.modoProcesamiento = 'vision',
  });

  factory PriceListExtractionResult.fromJson(Map<String, dynamic> json) {
    final predominante =
        (json['moneda_predominante']?.toString().trim().toUpperCase() == 'VES')
            ? 'VES'
            : 'USD';
    final comercioRaw = json['comercio_sugerido']?.toString().trim();
    final incluyeIva = json['precios_incluyen_iva'] != false;
    final modo = (json['modo_procesamiento']?.toString().trim() ?? 'vision');
    final rawItems = json['items'];
    final parsedItems = <PriceListDraftItem>[];

    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final desc = (raw['descripcion']?.toString() ?? '').trim();
        final rawPrecio = raw['precio'];
        final double? precio = rawPrecio is num
            ? rawPrecio.toDouble()
            : double.tryParse(rawPrecio?.toString().replaceAll(',', '.') ?? '');
        if (desc.isEmpty || precio == null || !precio.isFinite || precio <= 0) {
          continue;
        }
        final rawMoneda = raw['moneda']?.toString().trim().toUpperCase();
        final moneda =
            (rawMoneda == 'VES' || rawMoneda == 'USD') ? rawMoneda! : predominante;
        final rawUnidad = raw['unidad']?.toString().trim();
        parsedItems.add(
          PriceListDraftItem(
            descripcion: desc,
            precio: precio,
            moneda: moneda,
            unidad: (rawUnidad == null || rawUnidad.isEmpty) ? null : rawUnidad,
          ),
        );
      }
    }

    return PriceListExtractionResult(
      comercioSugerido:
          (comercioRaw == null || comercioRaw.isEmpty) ? null : comercioRaw,
      monedaPredominante: predominante,
      preciosIncluyenIva: incluyeIva,
      items: parsedItems,
      modoProcesamiento: modo,
    );
  }

  /// Serializa el resultado con marcador `__kind: price_list` para `scan_queue`.
  Map<String, dynamic> toQueueMap({String? fechaIso}) {
    return {
      '__kind': 'price_list',
      'comercio_sugerido': comercioSugerido,
      'moneda_predominante': monedaPredominante,
      'precios_incluyen_iva': preciosIncluyenIva,
      'modo_procesamiento': modoProcesamiento,
      if (fechaIso != null && fechaIso.trim().isNotEmpty) 'fecha_iso': fechaIso,
      'items': items
          .map(
            (i) => {
              'descripcion': i.descripcion,
              'precio': i.precio,
              'moneda': i.moneda,
              'unidad': i.unidad,
              'selected': i.selected,
            },
          )
          .toList(),
    };
  }

  /// Reconstruye un borrador o extracción de lista de precios desde `scan_queue`.
  static PriceListExtractionResult fromQueueMap(Map<String, dynamic> json) {
    final base = PriceListExtractionResult.fromJson(json);
    final rawItems = json['items'];
    if (rawItems is! List) return base;
    final itemsWithSelection = <PriceListDraftItem>[];
    int parsedIdx = 0;
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      if (parsedIdx >= base.items.length) break;
      final desc = (raw['descripcion']?.toString() ?? '').trim();
      final rawPrecio = raw['precio'];
      final double? precio = rawPrecio is num
          ? rawPrecio.toDouble()
          : double.tryParse(rawPrecio?.toString().replaceAll(',', '.') ?? '');
      if (desc.isEmpty || precio == null || !precio.isFinite || precio <= 0) {
        continue;
      }
      final sel = raw['selected'] is bool ? raw['selected'] as bool : true;
      itemsWithSelection.add(base.items[parsedIdx].copyWith(selected: sel));
      parsedIdx++;
    }
    return PriceListExtractionResult(
      comercioSugerido: base.comercioSugerido,
      monedaPredominante: base.monedaPredominante,
      preciosIncluyenIva: base.preciosIncluyenIva,
      items: itemsWithSelection.isNotEmpty ? itemsWithSelection : base.items,
      modoProcesamiento: base.modoProcesamiento,
    );
  }
}
