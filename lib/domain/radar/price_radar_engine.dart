import '../../data/datasources/local/database_helper.dart';
import '../../data/models/item_gasto_model.dart';
import 'price_radar_models.dart';

/// Motor determinista de RADAR-01:
/// - Extrae medidas físicas (`kg`, `g`, `L`, `ml`, `cc`, multipacks `6x355ml` y prefijos POS `KG`/`GR`).
/// - Agrupa presentaciones del mismo producto por nombre base sin medida.
/// - Calcula mejor precio (priorizando 0–30 días), variación temporal y ordenamientos.
class PriceRadarEngine {
  /// Valor sentinela para consultar todo el historial sin corte de días (hasta el límite de SQLite).
  static const int allTimeWindowDays = 0;

  /// Antigüedad máxima (en días) para coronar un "Mejor precio" vigente o calcular variación reciente.
  static const int maxRecentReferenceDays = 60;

  static final RegExp _leadingPosWeightPrefix = RegExp(
    r'^(?:[|Il1]?u\.?m\.?(?:\s*:\s*|\s+[-–—]\s+|\s+))?(kgs?|kilos?|grs?|gramos?)(?:\.\s+|\s*:\s*|\s+[-–—]\s+|\s+)',
    caseSensitive: false,
  );

  static final RegExp _multipackMeasureRegex = RegExp(
    r'(?:^|[\s(/\-])(\d{1,2})\s*[x×\*]\s*(\d+(?:[.,]\d+)?)\s*(kgs?|kilos?|grs?|gramos?|g|lts?|litros?|l|ml|cc)(?=$|[\s)/\-.,;:])',
    caseSensitive: false,
  );

  static final RegExp _singleMeasureRegex = RegExp(
    r'(?:^|[\s(/\-])(\d+(?:[.,]\d+)?)\s*(kgs?|kilos?|grs?|gramos?|g|lts?|litros?|l|ml|cc)(?=$|[\s)/\-.,;:])',
    caseSensitive: false,
  );

  static final RegExp _stripMeasureForBaseKey = RegExp(
    r'\b(?:\d{1,2}\s*[x×\*]\s*)?\d+(?:[.,]\d+)?\s*(?:kgs?|kilos?|grs?|gramos?|g|lts?|litros?|l|ml|cc)\b',
    caseSensitive: false,
  );

  static final RegExp _stripMeasureForDisplay = RegExp(
    r'(?:\s*[\(\-]?\s*(?:\d{1,2}\s*[x×\*]\s*)?\d+(?:[.,]\d+)?\s*(?:kgs?|kilos?|grs?|gramos?|g|lts?|litros?|l|ml|cc)\s*[\)\-]?)',
    caseSensitive: false,
  );

  /// Normaliza una cadena al formato de búsqueda/comparación respetando el orden canónico en español.
  static String normalizeSearchText(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll('ç', 'c')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Extrae la medida física de un ítem de ticket.
  ///
  /// Prioridad:
  /// 1. Multipack explícito en descripción (ej. `6x355ml`, `2x500g`).
  /// 2. Envase simple en descripción (ej. `900g`, `1.5L`, `1,5 lt`, `750cc`).
  /// 3. Prefijo POS de balanza (`KG TOMATE`, `IUM: KG QUESO`) → `1.0 kg` (el precio unitario ya es por kg).
  /// 4. Sin unidad clara → `null` (se compara honestamente por `/ud`).
  static ParsedPackageMeasure? parsePackageMeasure(String rawDescripcion) {
    final trimmed = rawDescripcion.trim();
    if (trimmed.isEmpty) return null;

    final cleanedNoFiscal = ItemGastoModel.stripFiscalSuffix(trimmed);
    final withoutPosPrefix = ItemGastoModel.stripLeadingPosUnitPrefix(cleanedNoFiscal);

    // 1. Multipack (ej. 6x355ml, 2x500g)
    final multiMatch = _multipackMeasureRegex.firstMatch(withoutPosPrefix);
    if (multiMatch != null) {
      final packCount = int.tryParse(multiMatch.group(1) ?? '');
      final rawQty = double.tryParse((multiMatch.group(2) ?? '').replaceAll(',', '.'));
      final rawUnit = (multiMatch.group(3) ?? '').toLowerCase();
      if (packCount != null && packCount > 0 && rawQty != null && rawQty > 0) {
        final converted = _convertToBase(packCount * rawQty, rawUnit);
        if (converted != null) {
          final qtyLabel = _formatCompactNumber(rawQty);
          final unitLabel = _canonicalShortUnit(rawUnit);
          return ParsedPackageMeasure(
            kind: converted.kind,
            normalizedQuantity: converted.baseQuantity,
            displayLabel: '$packCount×$qtyLabel $unitLabel',
          );
        }
      }
    }

    // 2. Envase simple (ej. 1kg, 900g, 1.5L, 500ml)
    final singleMatch = _singleMeasureRegex.firstMatch(withoutPosPrefix);
    if (singleMatch != null) {
      final rawQty = double.tryParse((singleMatch.group(1) ?? '').replaceAll(',', '.'));
      final rawUnit = (singleMatch.group(2) ?? '').toLowerCase();
      if (rawQty != null && rawQty > 0) {
        final converted = _convertToBase(rawQty, rawUnit);
        if (converted != null) {
          final qtyLabel = _formatCompactNumber(rawQty);
          final unitLabel = _canonicalShortUnit(rawUnit);
          return ParsedPackageMeasure(
            kind: converted.kind,
            normalizedQuantity: converted.baseQuantity,
            displayLabel: '$qtyLabel $unitLabel',
          );
        }
      }
    }

    // 3. Prefijo POS de producto pesado (ej. "KG TOMATE", "IUM: KG MANZANA")
    final posMatch = _leadingPosWeightPrefix.firstMatch(cleanedNoFiscal);
    if (posMatch != null) {
      final rawUnit = (posMatch.group(1) ?? '').toLowerCase();
      if (rawUnit.startsWith('k')) {
        return const ParsedPackageMeasure(
          kind: RadarUnitKind.mass,
          normalizedQuantity: 1.0,
          displayLabel: 'Pesado (kg)',
          isWeighedPos: true,
        );
      }
      if (rawUnit.startsWith('g')) {
        return const ParsedPackageMeasure(
          kind: RadarUnitKind.mass,
          normalizedQuantity: 0.001,
          displayLabel: 'Pesado (g)',
          isWeighedPos: true,
        );
      }
    }

    return null;
  }

  /// Extrae la clave base de agrupación removiendo prefijos POS, marcadores fiscales y medidas.
  static String extractBaseProductKey(String rawDescripcion) {
    final stripped = ItemGastoModel.stripFiscalSuffix(
      ItemGastoModel.stripLeadingPosUnitPrefix(rawDescripcion),
    );
    final normalizedWithMeasure = normalizeSearchText(stripped);
    final withoutMeasure = normalizedWithMeasure
        .replaceAll(_stripMeasureForBaseKey, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (withoutMeasure.length > 2) {
      return withoutMeasure;
    }
    final fallback = DatabaseHelper.normalizeProductText(rawDescripcion);
    return fallback.isNotEmpty ? fallback : normalizedWithMeasure;
  }

  /// Construye un nombre legible para el grupo preservando la grafía más frecuente del usuario.
  static String formatProductDisplayName(List<PriceRadarEntry> entries) {
    if (entries.isEmpty) return 'Producto';

    final counts = <String, int>{};
    final latestOrder = <String, int>{};

    for (var i = 0; i < entries.length; i++) {
      final raw = entries[i].descripcion;
      var clean = ItemGastoModel.stripFiscalSuffix(
        ItemGastoModel.stripLeadingPosUnitPrefix(raw),
      );
      clean = clean
          .replaceAll(_stripMeasureForDisplay, ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (clean.length <= 2) {
        clean = ItemGastoModel.stripFiscalSuffix(
          ItemGastoModel.stripLeadingPosUnitPrefix(raw),
        ).trim();
      }
      if (clean.isEmpty) continue;
      counts[clean] = (counts[clean] ?? 0) + 1;
      latestOrder.putIfAbsent(clean, () => i);
    }

    if (counts.isEmpty) {
      return entries.first.descripcion.trim();
    }

    String winner = counts.keys.first;
    int bestCount = counts[winner]!;
    int bestIndex = latestOrder[winner]!;

    for (final entry in counts.entries) {
      final idx = latestOrder[entry.key]!;
      if (entry.value > bestCount ||
          (entry.value == bestCount && idx < bestIndex)) {
        winner = entry.key;
        bestCount = entry.value;
        bestIndex = idx;
      }
    }
    return winner;
  }

  /// Agrupa entradas dentro de la ventana [windowDays] (si es `<= 0` o `null`, incluye todo el historial),
  /// aplica ajustes manuales [measureOverrides] solo a entradas sin medida explícita (lo explícito gana)
  /// y filtra opcionalmente por [query].
  static List<PriceRadarProductGroup> buildProductGroups(
    List<PriceRadarEntry> allEntries, {
    int? windowDays = 60,
    String query = '',
    Map<String, RadarMeasureOverride> measureOverrides = const {},
  }) {
    final bool isAllTime = windowDays == null || windowDays <= allTimeWindowDays;
    final inWindow = allEntries
        .where(
          (e) =>
              e.ageDays >= 0 &&
              (isAllTime || e.ageDays <= windowDays) &&
              e.unitPriceUsd > 0,
        )
        .toList();

    final grouped = <String, List<PriceRadarEntry>>{};
    for (final entry in inWindow) {
      final key = entry.baseKey.isNotEmpty
          ? entry.baseKey
          : extractBaseProductKey(entry.descripcion);
      if (key.length <= 2) continue;
      grouped.putIfAbsent(key, () => []).add(entry);
    }

    final queryTokens = normalizeSearchText(query)
        .split(' ')
        .where((t) => t.isNotEmpty)
        .toList();

    final groups = <PriceRadarProductGroup>[];
    for (final kv in grouped.entries) {
      final rawEntries = List<PriceRadarEntry>.from(kv.value)
        ..sort(_compareRecency);
      if (rawEntries.isEmpty) continue;

      final RadarMeasureOverride? override = measureOverrides[kv.key];
      final ParsedPackageMeasure? overrideMeasure = override?.toParsedMeasure();

      int withoutExplicitCount = 0;
      bool hasFractionalQty = false;
      final entries = <PriceRadarEntry>[];
      for (final e in rawEntries) {
        if ((e.cantidad - e.cantidad.roundToDouble()).abs() > 0.001) {
          hasFractionalQty = true;
        }
        if (e.measure == null) {
          withoutExplicitCount++;
          if (overrideMeasure != null) {
            entries.add(e.withMeasure(overrideMeasure, fromOverride: true));
            continue;
          }
        }
        entries.add(e);
      }

      final displayName = formatProductDisplayName(entries);

      if (queryTokens.isNotEmpty) {
        final searchableParts = <String>[
          kv.key,
          normalizeSearchText(displayName),
          ...entries.map((e) => e.descripcionNorm),
          ...entries.map((e) => normalizeSearchText(e.comercio)),
        ];
        final haystack = searchableParts.join(' ');
        final matchesAll = queryTokens.every((t) => haystack.contains(t));
        if (!matchesAll) continue;
      }

      final unitKind = _resolveGroupUnitKind(entries);
      final hasMixedSizes = _detectMixedSizes(entries, unitKind);
      final allWeighed = entries.isNotEmpty &&
          entries.every((e) => e.measure?.isWeighedPos == true);
      final bool hasRecentBestPrice =
          entries.any((e) => e.ageDays <= maxRecentReferenceDays);
      final bestUnit = _pickBestEntry(
        entries,
        useNormalized: false,
        groupKind: unitKind,
      );
      final bestNorm = _pickBestEntry(
        entries,
        useNormalized: unitKind != RadarUnitKind.unit,
        groupKind: unitKind,
      );
      final variation = _computeTemporalVariation(entries, unitKind);

      final commerces = <String>[];
      final seenCommerces = <String>{};
      final packLabels = <String>[];
      final seenPacks = <String>{};

      for (final e in entries) {
        if (e.comercio.isNotEmpty && seenCommerces.add(e.comercioNorm)) {
          commerces.add(e.comercio);
        }
        final pack = e.packLabel;
        if (seenPacks.add(pack)) {
          packLabels.add(pack);
        }
      }

      groups.add(
        PriceRadarProductGroup(
          baseKey: kv.key,
          displayName: displayName,
          unitKind: unitKind,
          hasMixedSizes: hasMixedSizes,
          allWeighed: allWeighed,
          entriesWithoutExplicitMeasure: withoutExplicitCount,
          hasFractionalQuantity: hasFractionalQty,
          hasManualOverride: overrideMeasure != null,
          entries: entries,
          bestByUnitPrice: bestUnit,
          bestByNormalizedPrice: bestNorm,
          hasRecentBestPrice: hasRecentBestPrice,
          temporalVariation: variation,
          commerces: commerces,
          packLabels: packLabels,
        ),
      );
    }

    if (isAllTime) {
      // En ventana "Todo", ordena por compra más reciente para no enterrar compras esporádicas
      groups.sort((a, b) {
        final recencyCmp = _compareRecency(a.entries.first, b.entries.first);
        if (recencyCmp != 0) return recencyCmp;
        return b.entries.length.compareTo(a.entries.length);
      });
    } else {
      // En 30 d y 60 d, ordena por frecuencia de compra y recencia
      groups.sort((a, b) {
        final countCmp = b.entries.length.compareTo(a.entries.length);
        if (countCmp != 0) return countCmp;
        return a.entries.first.ageDays.compareTo(b.entries.first.ageDays);
      });
    }

    return groups;
  }

  /// Devuelve el subconjunto de grupos con variación temporal reciente ordenados por magnitud.
  static List<PriceRadarProductGroup> recentChanges(
    List<PriceRadarProductGroup> groups, {
    int limit = 4,
  }) {
    final withDelta = groups.where((g) => g.temporalVariation != null).toList()
      ..sort((a, b) {
        final diffCmp = b.temporalVariation!.absDiffUsd
            .compareTo(a.temporalVariation!.absDiffUsd);
        if (diffCmp != 0) return diffCmp;
        return a.temporalVariation!.latestAgeDays
            .compareTo(b.temporalVariation!.latestAgeDays);
      });
    return withDelta.take(limit).toList();
  }

  /// Encuentra el grupo del Radar que mejor corresponde a un ítem escrito en la Lista de Compras.
  ///
  /// Prioridad:
  /// 1. Coincidencia exacta de `baseKey`.
  /// 2. Todos los tokens significativos del ítem (`>= 2` caracteres) están contenidos en `group.baseKey`.
  /// 3. Todos los tokens significativos de `group.baseKey` están contenidos en el ítem.
  /// Devuelve `null` si no hay coincidencia clara (evita falsos positivos).
  static PriceRadarProductGroup? findBestMatchForShoppingItem(
    String shoppingItemName,
    List<PriceRadarProductGroup> groups,
  ) {
    if (groups.isEmpty) return null;
    final itemBase = extractBaseProductKey(shoppingItemName);
    if (itemBase.length < 2) return null;

    for (final g in groups) {
      if (g.baseKey == itemBase) return g;
    }

    final itemTokens = itemBase
        .split(' ')
        .where((t) => t.length >= 2)
        .toList();
    if (itemTokens.isEmpty) return null;

    PriceRadarProductGroup? bestForward;
    for (final g in groups) {
      final groupTokens = g.baseKey
          .split(' ')
          .where((t) => t.length >= 2)
          .toList();
      if (groupTokens.isEmpty) continue;

      final allItemInGroup = itemTokens.every(
        (it) => groupTokens.any((gt) => gt == it || gt.startsWith(it)),
      );
      if (allItemInGroup) {
        if (bestForward == null ||
            g.entries.length > bestForward.entries.length ||
            (g.entries.length == bestForward.entries.length &&
                g.baseKey.length < bestForward.baseKey.length)) {
          bestForward = g;
        }
      }
    }
    if (bestForward != null) return bestForward;

    PriceRadarProductGroup? bestReverse;
    for (final g in groups) {
      final groupTokens = g.baseKey
          .split(' ')
          .where((t) => t.length >= 2)
          .toList();
      if (groupTokens.isEmpty) continue;

      final allGroupInItem = groupTokens.every(
        (gt) => itemTokens.any((it) => it == gt || it.startsWith(gt)),
      );
      if (allGroupInItem) {
        final int bestTokens = bestReverse == null
            ? 0
            : bestReverse.baseKey.split(' ').where((t) => t.length >= 2).length;
        if (bestReverse == null ||
            groupTokens.length > bestTokens ||
            (groupTokens.length == bestTokens &&
                g.entries.length > bestReverse.entries.length)) {
          bestReverse = g;
        }
      }
    }
    return bestReverse;
  }

  /// Ordena las entradas de un producto según el chip seleccionado.
  static List<PriceRadarEntry> sortEntries(
    List<PriceRadarEntry> entries,
    RadarSortMode mode,
    RadarUnitKind groupKind,
  ) {
    final list = List<PriceRadarEntry>.from(entries);
    switch (mode) {
      case RadarSortMode.recent:
        list.sort(_compareRecency);
        break;
      case RadarSortMode.lowestPrice:
        list.sort((a, b) {
          final cmp = a.unitPriceUsd.compareTo(b.unitPriceUsd);
          if (cmp != 0) return cmp;
          return _compareRecency(a, b);
        });
        break;
      case RadarSortMode.perUnit:
        if (groupKind == RadarUnitKind.unit) {
          list.sort((a, b) {
            final cmp = a.unitPriceUsd.compareTo(b.unitPriceUsd);
            if (cmp != 0) return cmp;
            return _compareRecency(a, b);
          });
        } else {
          list.sort((a, b) {
            final aNorm = a.measure?.kind == groupKind && a.hasNormalizedPrice;
            final bNorm = b.measure?.kind == groupKind && b.hasNormalizedPrice;
            if (aNorm != bNorm) return aNorm ? -1 : 1;
            final aVal = aNorm ? a.normalizedPriceUsd : a.unitPriceUsd;
            final bVal = bNorm ? b.normalizedPriceUsd : b.unitPriceUsd;
            final cmp = aVal.compareTo(bVal);
            if (cmp != 0) return cmp;
            return _compareRecency(a, b);
          });
        }
        break;
    }
    return list;
  }

  static int _compareRecency(PriceRadarEntry a, PriceRadarEntry b) {
    final ageCmp = a.ageDays.compareTo(b.ageDays);
    if (ageCmp != 0) return ageCmp;
    final dateCmp = b.fecha.compareTo(a.fecha);
    if (dateCmp != 0) return dateCmp;
    return b.gastoId.compareTo(a.gastoId);
  }

  static RadarUnitKind _resolveGroupUnitKind(List<PriceRadarEntry> entries) {
    int massCount = 0;
    int volumeCount = 0;
    for (final e in entries) {
      if (e.measure?.kind == RadarUnitKind.mass) massCount++;
      if (e.measure?.kind == RadarUnitKind.volume) volumeCount++;
    }
    if (massCount > 0 && volumeCount == 0) return RadarUnitKind.mass;
    if (volumeCount > 0 && massCount == 0) return RadarUnitKind.volume;
    return RadarUnitKind.unit;
  }

  static bool _detectMixedSizes(
    List<PriceRadarEntry> entries,
    RadarUnitKind groupKind,
  ) {
    if (groupKind == RadarUnitKind.unit) return false;
    final quantities = <String>{};
    for (final e in entries) {
      if (e.measure?.kind == groupKind && e.hasNormalizedPrice) {
        quantities.add(e.measure!.normalizedQuantity.toStringAsFixed(4));
      }
    }
    return quantities.length >= 2;
  }

  static PriceRadarEntry _pickBestEntry(
    List<PriceRadarEntry> entries, {
    required bool useNormalized,
    required RadarUnitKind groupKind,
  }) {
    // Escalera de 3 pasos:
    // 1. Compras <= 30 días.
    // 2. Si no hay, compras <= 60 días (evita que una compra de hace 250 d desplace a una de 45 d).
    // 3. Si todas tienen > 60 días, no hay "Mejor precio" vigente: devuelve la compra más reciente.
    final recent30 = entries.where((e) => e.ageDays <= 30).toList();
    final recent60 = recent30.isEmpty
        ? entries.where((e) => e.ageDays <= maxRecentReferenceDays).toList()
        : const <PriceRadarEntry>[];
    if (recent30.isEmpty && recent60.isEmpty) {
      return entries.first;
    }
    var pool = recent30.isNotEmpty ? recent30 : recent60;

    if (useNormalized && groupKind != RadarUnitKind.unit) {
      final normPool = pool
          .where((e) => e.measure?.kind == groupKind && e.hasNormalizedPrice)
          .toList();
      if (normPool.isNotEmpty) {
        pool = normPool;
      }
    }

    PriceRadarEntry best = pool.first;
    double bestVal = (useNormalized && best.measure?.kind == groupKind)
        ? best.normalizedPriceUsd
        : best.unitPriceUsd;

    for (final e in pool.skip(1)) {
      final val = (useNormalized && e.measure?.kind == groupKind)
          ? e.normalizedPriceUsd
          : e.unitPriceUsd;
      if (val < bestVal) {
        best = e;
        bestVal = val;
      }
    }
    return best;
  }

  static PriceRadarVariation? _computeTemporalVariation(
    List<PriceRadarEntry> sortedByRecency,
    RadarUnitKind groupKind,
  ) {
    if (sortedByRecency.length < 2) return null;
    final latest = sortedByRecency[0];
    final previous = sortedByRecency[1];

    // Suprime variaciones viejas o brechas > 60 días para no contaminar "Cambios recientes".
    if (latest.ageDays > maxRecentReferenceDays ||
        previous.ageDays > maxRecentReferenceDays) {
      return null;
    }

    final bothNormalized = groupKind != RadarUnitKind.unit &&
        latest.measure?.kind == groupKind &&
        previous.measure?.kind == groupKind &&
        latest.hasNormalizedPrice &&
        previous.hasNormalizedPrice;

    final latestVal = bothNormalized ? latest.normalizedPriceUsd : latest.unitPriceUsd;
    final prevVal = bothNormalized ? previous.normalizedPriceUsd : previous.unitPriceUsd;
    final diff = latestVal - prevVal;
    if (diff.abs() < 0.01) return null;

    final suffix = bothNormalized
        ? (groupKind == RadarUnitKind.mass ? '/kg' : '/L')
        : '/ud';

    return PriceRadarVariation(
      diffUsd: diff,
      suffix: suffix,
      latestAgeDays: latest.ageDays,
    );
  }

  static ({RadarUnitKind kind, double baseQuantity})? _convertToBase(
    double qty,
    String rawUnit,
  ) {
    if (qty <= 0) return null;
    switch (rawUnit) {
      case 'kg':
      case 'kgs':
      case 'kilo':
      case 'kilos':
        return (kind: RadarUnitKind.mass, baseQuantity: qty);
      case 'g':
      case 'gr':
      case 'grs':
      case 'gramo':
      case 'gramos':
        return (kind: RadarUnitKind.mass, baseQuantity: qty / 1000.0);
      case 'l':
      case 'lt':
      case 'lts':
      case 'litro':
      case 'litros':
        return (kind: RadarUnitKind.volume, baseQuantity: qty);
      case 'ml':
      case 'cc':
        return (kind: RadarUnitKind.volume, baseQuantity: qty / 1000.0);
      default:
        return null;
    }
  }

  static String _canonicalShortUnit(String rawUnit) {
    switch (rawUnit) {
      case 'kg':
      case 'kgs':
      case 'kilo':
      case 'kilos':
        return 'kg';
      case 'g':
      case 'gr':
      case 'grs':
      case 'gramo':
      case 'gramos':
        return 'g';
      case 'l':
      case 'lt':
      case 'lts':
      case 'litro':
      case 'litros':
        return 'L';
      case 'ml':
      case 'cc':
        return 'ml';
      default:
        return rawUnit;
    }
  }

  static String _formatCompactNumber(double v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toString().replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }

  /// [RADAR-04] Filtra entradas del Radar por origen (`Todos`, `Compras`, `Listas`).
  static List<PriceRadarEntry> filterBySource(
    List<PriceRadarEntry> entries,
    RadarSourceFilter filter,
  ) {
    switch (filter) {
      case RadarSourceFilter.all:
        return entries;
      case RadarSourceFilter.purchases:
        return entries.where((e) => !e.isPriceList).toList(growable: false);
      case RadarSourceFilter.priceLists:
        return entries.where((e) => e.isPriceList).toList(growable: false);
    }
  }

  /// [RADAR-04 v2] Agrupa las observaciones de listas de precios por lista (`listaId`) o
  /// por `(comercioNorm, fecha)` para ver listas completas por comercio.
  static List<RadarPriceListSummary> buildPriceListSummaries(
    List<PriceRadarEntry> entries, {
    int windowDays = 60,
  }) {
    final bool isAllTime = windowDays <= allTimeWindowDays;
    final Map<String, List<PriceRadarEntry>> buckets = {};

    for (final entry in entries) {
      if (!entry.isPriceList) continue;
      if (!isAllTime && entry.ageDays > windowDays) continue;
      final lid = entry.listaId?.trim();
      final key = (lid != null && lid.isNotEmpty)
          ? 'id:$lid'
          : '${entry.comercioNorm}|${entry.fecha}';
      buckets.putIfAbsent(key, () => <PriceRadarEntry>[]).add(entry);
    }

    final summaries = <RadarPriceListSummary>[];
    for (final MapEntry(key: key, value: items) in buckets.entries) {
      items.sort((a, b) => a.descripcion.toLowerCase().compareTo(b.descripcion.toLowerCase()));
      final first = items.first;
      String? photoPath;
      for (final item in items) {
        final p = item.rutaFotoLocal?.trim();
        if (p != null && p.isNotEmpty) {
          photoPath = p;
          break;
        }
      }
      summaries.add(
        RadarPriceListSummary(
          listaKey: key,
          listaId: first.listaId,
          comercio: first.comercio,
          comercioNorm: first.comercioNorm,
          fecha: first.fecha,
          ageDays: first.ageDays,
          rutaFotoLocal: photoPath,
          entries: List<PriceRadarEntry>.unmodifiable(items),
        ),
      );
    }

    summaries.sort((a, b) {
      final dateCmp = b.fecha.compareTo(a.fecha);
      if (dateCmp != 0) return dateCmp;
      return a.comercio.toLowerCase().compareTo(b.comercio.toLowerCase());
    });
    return summaries;
  }
}
