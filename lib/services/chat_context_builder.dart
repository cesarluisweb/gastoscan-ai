import '../core/constants/app_constants.dart';
import '../core/utils/date_formatter.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/models/gasto_model.dart';
import '../data/models/shopping_item_model.dart';
import '../domain/commitments/commitment_models.dart';
import '../domain/finance/savings_health_models.dart';
import 'chat_signal_selector.dart';

/// Constructor determinista único del contexto financiero del Asistente IA (Etapa 0).
/// Garantiza:
/// - Fecha y período en hora de Venezuela (UTC-4, sin horario de verano).
/// - Normalización fiscal AI-06 y agrupación canónica de productos (`normalizeProductText`).
/// - Guarda `proyeccion_confiable` que bloquea extrapolaciones en días 1–3, con < 3 gastos
///   o en meses cerrados.
/// - Reutilización sin duplicación entre Inicio (`insight_inicio`), `Consultar ->` y Chat normal.
class ChatContextBuilder {
  static const Duration venezuelaOffset = Duration(hours: 4);
  static const int minDaysForReliableProjection = 3;
  static const int minExpensesForReliableProjection = 3;

  /// Umbral único de gasto hormiga (USD), compartido entre Análisis, Inicio y Chat IA.
  static const double antExpenseThresholdUsd = 4.0;

  static final RegExp _trailingFiscalSuffix = RegExp(
    r'(?:\s*\([GERgerExX]+\)|\s*-(?:G|E|R))\s*$',
    caseSensitive: false,
  );

  /// Convierte un instante absoluto a fecha/hora calendario de Venezuela (UTC-4).
  static DateTime venezuelaDateFromInstant(DateTime instant) {
    final vet = instant.toUtc().subtract(venezuelaOffset);
    return DateTime(
      vet.year,
      vet.month,
      vet.day,
      vet.hour,
      vet.minute,
      vet.second,
    );
  }

  /// Resuelve la fecha calendario en hora de Venezuela (UTC-4).
  /// - Sin parámetro: convierte `DateTime.now()` a UTC-4.
  /// - Con `DateTime.utc(...)`: convierte ese instante UTC a UTC-4.
  /// - Con `DateTime(y, m, d)` local (p. ej. fechas fijas en tests): respeta su fecha calendario.
  static DateTime resolveVenezuelaDate({DateTime? currentDate}) {
    if (currentDate == null) {
      return venezuelaDateFromInstant(DateTime.now());
    }
    if (currentDate.isUtc) {
      return venezuelaDateFromInstant(currentDate);
    }
    return currentDate;
  }

  /// Formatea una fecha como ISO `YYYY-MM-DD`.
  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Formatea un mes como `YYYY-MM`.
  static String formatYearMonth(int year, int month) {
    final y = year.toString().padLeft(4, '0');
    final m = month.toString().padLeft(2, '0');
    return '$y-$m';
  }

  /// Calcula la fecha exacta de Black Friday (viernes posterior al 4.º jueves de noviembre).
  static DateTime calculateBlackFriday(int year) {
    final novFirst = DateTime.utc(year, 11, 1);
    final daysUntilFirstThursday = (DateTime.thursday - novFirst.weekday + 7) % 7;
    final fourthThursdayDay = 1 + daysUntilFirstThursday + 21;
    return DateTime(year, 11, fourthThursdayDay + 1);
  }

  /// Calcula hitos puramente deterministas de calendario (preparado para Etapa 1).
  static List<Map<String, dynamic>> computeCalculableMilestones(DateTime vetDate) {
    final milestones = <Map<String, dynamic>>[];
    final daysInMonth = DateTime(vetDate.year, vetDate.month + 1, 0).day;
    final remaining = (daysInMonth - vetDate.day).clamp(0, daysInMonth);
    if (remaining <= 3) {
      milestones.add({
        'id': 'cierre_de_mes',
        'dias_restantes': remaining,
      });
    }

    final blackFriday = calculateBlackFriday(vetDate.year);
    final diffBf = DateTime.utc(blackFriday.year, blackFriday.month, blackFriday.day)
        .difference(DateTime.utc(vetDate.year, vetDate.month, vetDate.day))
        .inDays;
    if (diffBf >= 0 && diffBf <= 7) {
      milestones.add({
        'id': 'black_friday',
        'fecha': formatIsoDate(blackFriday),
        'dias_para_evento': diffBf,
      });
    }

    return milestones;
  }

  /// Construye `contexto_temporal` con fuente única sobre `SavingsHealthSnapshot` y hora VE.
  static Map<String, dynamic> buildTemporalContext({
    required int selectedYear,
    required int selectedMonth,
    required int cantidadComprasMes,
    required SavingsHealthSnapshot savingsSnapshot,
    DateTime? currentDate,
  }) {
    final vetNow = resolveVenezuelaDate(currentDate: currentDate);
    final isCurrentMonth =
        selectedYear == vetNow.year && selectedMonth == vetNow.month;
    final diasTotalesMes = DateTime(selectedYear, selectedMonth + 1, 0).day;
    final diasTranscurridos =
        isCurrentMonth ? vetNow.day.clamp(1, diasTotalesMes) : diasTotalesMes;
    final diasRestantes = isCurrentMonth
        ? (diasTotalesMes - diasTranscurridos).clamp(0, diasTotalesMes)
        : 0;
    final porcentajeMes =
        ((diasTranscurridos / diasTotalesMes) * 100).round().clamp(0, 100);
    final gastoDiarioPromedio = diasTranscurridos > 0
        ? savingsSnapshot.gastoAcumulado / diasTranscurridos
        : 0.0;

    String? motivoSinProyeccion;
    if (!isCurrentMonth) {
      motivoSinProyeccion = 'mes_cerrado';
    } else if (diasTranscurridos <= minDaysForReliableProjection) {
      motivoSinProyeccion = 'inicio_de_mes';
    } else if (cantidadComprasMes < minExpensesForReliableProjection) {
      motivoSinProyeccion = 'pocos_gastos';
    }

    final bool proyeccionConfiable = motivoSinProyeccion == null;
    final double? gastoProyectadoFinMes = proyeccionConfiable
        ? double.parse((gastoDiarioPromedio * diasTotalesMes).toStringAsFixed(2))
        : null;

    return {
      'fecha_hoy_ve': formatIsoDate(vetNow),
      'periodo_consultado': formatYearMonth(selectedYear, selectedMonth),
      'es_mes_actual': isCurrentMonth,
      'dias_transcurridos': diasTranscurridos,
      'dias_totales_mes': diasTotalesMes,
      'porcentaje_mes_transcurrido': porcentajeMes,
      'dias_restantes_mes': diasRestantes,
      'es_cierre_de_mes': isCurrentMonth && diasRestantes <= 3,
      'cantidad_compras_mes': cantidadComprasMes,
      'moneda_presupuesto': savingsSnapshot.moneda,
      'gasto_diario_promedio':
          double.parse(gastoDiarioPromedio.toStringAsFixed(2)),
      'proyeccion_confiable': proyeccionConfiable,
      'gasto_proyectado_fin_mes': gastoProyectadoFinMes,
      'motivo_sin_proyeccion': motivoSinProyeccion,
    };
  }

  static String _cleanDisplayProductName(String rawName) {
    final trimmed = rawName.trim();
    final cleaned = trimmed.replaceAll(_trailingFiscalSuffix, '').trim();
    return cleaned.isNotEmpty ? cleaned : trimmed;
  }

  /// Construye el ranking de productos más relevantes ordenados por `total_usd` descendente,
  /// agrupando con `DatabaseHelper.normalizeProductText` y aplicando el factor fiscal `AI-06`
  /// (`shelfPriceFactorForCurrentItems`) para no subestimar facturas legadas en base.
  static List<Map<String, dynamic>> buildTopProducts(
    List<GastoModel> gastos, {
    int limit = 10,
    bool includeQuantity = true,
  }) {
    final Map<String, Map<String, dynamic>> productMap = {};

    for (final g in gastos) {
      final double gastoUsd = g.totalUsd / 100.0;
      for (final item in g.items) {
        final rawName = item.descripcion.trim();
        if (rawName.isEmpty ||
            DatabaseHelper.isTaxItem(rawName) ||
            AppConstants.isOtrosArticulosMarker(rawName) ||
            item.total <= 0) {
          continue;
        }

        final norm = DatabaseHelper.normalizeProductText(rawName);
        final key = norm.isNotEmpty ? norm : rawName.toLowerCase();
        final displayName = _cleanDisplayProductName(rawName);

        final double taxFactor = DatabaseHelper.shelfPriceFactorForCurrentItems(
          targetItem: item,
          allItems: g.items,
        );
        final double rawItemUsd = (g.totalOriginal > 0)
            ? (item.total / g.totalOriginal) * gastoUsd
            : (item.total / 100.0);
        final double itemUsd = rawItemUsd * taxFactor;

        final existing = productMap[key] ??
            {
              'producto': displayName,
              'cantidad': 0.0,
              'total_usd': 0.0,
              'veces': 0,
            };

        existing['cantidad'] = (existing['cantidad'] as double) + item.cantidad;
        existing['total_usd'] = (existing['total_usd'] as double) + itemUsd;
        existing['veces'] = (existing['veces'] as int) + 1;
        productMap[key] = existing;
      }
    }

    final sorted = productMap.values.toList()
      ..sort((a, b) {
        final byUsd =
            (b['total_usd'] as double).compareTo(a['total_usd'] as double);
        if (byUsd != 0) return byUsd;
        return (b['cantidad'] as double).compareTo(a['cantidad'] as double);
      });

    return sorted.take(limit).map((p) {
      if (includeQuantity) {
        return {
          'producto': p['producto'],
          'cantidad': double.parse((p['cantidad'] as double).toStringAsFixed(1)),
          'total_usd':
              double.parse((p['total_usd'] as double).toStringAsFixed(2)),
          'veces_comprado': p['veces'],
        };
      }
      return {
        'producto': p['producto'],
        'veces': p['veces'],
        'total_usd': double.parse((p['total_usd'] as double).toStringAsFixed(2)),
      };
    }).toList();
  }

  /// Construye un mapa determinista `normKey -> nombre visible canónico` eligiendo
  /// la grafía formateada más frecuente del usuario (desempate por compra más reciente).
  static Map<String, String> buildCanonicalCommerceDisplayMap(
    List<GastoModel> gastos,
  ) {
    final Map<String, Map<String, _CommerceDisplayVariant>> variantsByNorm = {};

    for (final g in gastos) {
      final normKey = DatabaseHelper.normalizeCommerce(g.comercio);
      if (normKey.isEmpty) continue;
      final formatted = DatabaseHelper.formatCommerceDisplay(g.comercio);
      final lower = formatted.toLowerCase();
      if (formatted.isEmpty || lower == 'otro comercio' || lower == 'varios') {
        continue;
      }

      final variants = variantsByNorm.putIfAbsent(normKey, () => {});
      final existing = variants[formatted];
      if (existing == null) {
        variants[formatted] = _CommerceDisplayVariant(
          display: formatted,
          count: 1,
          latestFecha: g.fecha,
        );
      } else {
        existing.count += 1;
        if (g.fecha.compareTo(existing.latestFecha) > 0) {
          existing.latestFecha = g.fecha;
        }
      }
    }

    final Map<String, String> result = {};
    for (final entry in variantsByNorm.entries) {
      final list = entry.value.values.toList()
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          if (byCount != 0) return byCount;
          final byDate = b.latestFecha.compareTo(a.latestFecha);
          if (byDate != 0) return byDate;
          return a.display.compareTo(b.display);
        });
      if (list.isNotEmpty) {
        result[entry.key] = list.first.display;
      }
    }
    return result;
  }

  /// Resuelve el nombre visible unificado de un comercio según el mapa canónico del período.
  static String resolveCommerceDisplay(
    String rawComercio,
    Map<String, String> canonicalDisplayMap,
  ) {
    final normKey = DatabaseHelper.normalizeCommerce(rawComercio);
    if (normKey.isNotEmpty && canonicalDisplayMap.containsKey(normKey)) {
      return canonicalDisplayMap[normKey]!;
    }
    final trimmed = rawComercio.trim();
    return trimmed.isNotEmpty ? trimmed : 'Compra general';
  }

  /// Calcula los totales acumulados por categoría en USD replicando exactamente el
  /// prorrateo por ítems de `DatabaseHelper.getCategoryTotals` (`Distribución de Gastos`).
  static Map<String, double> buildCategoryTotalsUsd(List<GastoModel> gastos) {
    final Map<String, double> categoryMap = {};
    for (final g in gastos) {
      final double targetTotal = g.totalUsd / 100.0;
      final String gastoCat = AppConstants.normalizarCategoria(g.categoria);
      if (g.items.isEmpty) {
        categoryMap[gastoCat] = (categoryMap[gastoCat] ?? 0.0) + targetTotal;
      } else {
        double sumItems = 0.0;
        for (final item in g.items) {
          sumItems += item.total / 100.0;
        }
        for (final item in g.items) {
          final rawItemCat = item.categoria.trim();
          final cat = AppConstants.normalizarCategoria(
            rawItemCat.isNotEmpty ? rawItemCat : gastoCat,
          );
          final itemTotal = item.total / 100.0;
          final ratio =
              sumItems > 0 ? (itemTotal / sumItems) : (1.0 / g.items.length);
          final allocated = ratio * targetTotal;
          categoryMap[cat] = (categoryMap[cat] ?? 0.0) + allocated;
        }
      }
    }
    return categoryMap;
  }

  /// Construye el top de comercios del mes ordenados por `total_usd` descendente.
  static List<Map<String, dynamic>> buildTopComercios(
    List<GastoModel> gastos, {
    int limit = 3,
  }) {
    final canonicalDisplayMap = buildCanonicalCommerceDisplayMap(gastos);
    final Map<String, Map<String, dynamic>> comerciosMap = {};

    for (final g in gastos) {
      final normKey = DatabaseHelper.normalizeCommerce(g.comercio);
      if (normKey.isEmpty) continue;
      final comName = canonicalDisplayMap[normKey] ??
          DatabaseHelper.formatCommerceDisplay(g.comercio);
      final lower = comName.toLowerCase();
      if (comName.isEmpty || lower == 'varios' || lower == 'otro comercio') {
        continue;
      }
      final entry = comerciosMap[normKey] ??
          {
            'comercio': comName,
            'visitas': 0,
            'total_usd': 0.0,
          };
      entry['visitas'] = (entry['visitas'] as int) + 1;
      entry['total_usd'] = (entry['total_usd'] as double) + (g.totalUsd / 100.0);
      comerciosMap[normKey] = entry;
    }

    final sorted = comerciosMap.values.toList()
      ..sort((a, b) =>
          (b['total_usd'] as double).compareTo(a['total_usd'] as double));

    return sorted
        .take(limit)
        .map((c) => {
              'comercio': c['comercio'],
              'visitas': c['visitas'],
              'total_usd':
                  double.parse((c['total_usd'] as double).toStringAsFixed(2)),
            })
        .toList();
  }

  static int _extractDay(String fecha) {
    if (fecha.length >= 10) {
      final parsed = int.tryParse(fecha.substring(8, 10));
      if (parsed != null && parsed >= 1 && parsed <= 31) return parsed;
    }
    return 1;
  }

  /// Calcula resumen de gastos pequeños (< $10 USD) de cualquier lista de gastos,
  /// excluyendo ítems estrictamente fiscales. Sin umbrales de ocultamiento de Inicio.
  static Map<String, dynamic>? buildAntExpensesSummary(
    List<GastoModel> gastos, {
    required double totalUsd,
  }) {
    int smallCount = 0;
    double smallTotalUsd = 0.0;
    final Map<String, int> smallCommerceCounts = {};

    for (final g in gastos) {
      final usd = g.totalUsd / 100.0;
      if (usd <= 0 || usd >= antExpenseThresholdUsd) continue;
      final hasNonTaxItem = g.items.isEmpty ||
          g.items.any((it) => !DatabaseHelper.isTaxItem(it.descripcion));
      if (!hasNonTaxItem) continue;

      smallCount++;
      smallTotalUsd += usd;
      final com = DatabaseHelper.formatCommerceDisplay(g.comercio);
      if (com.isNotEmpty &&
          com.toLowerCase() != 'varios' &&
          com.toLowerCase() != 'otro comercio') {
        smallCommerceCounts[com] = (smallCommerceCounts[com] ?? 0) + 1;
      }
    }

    if (smallCount == 0) return null;

    final int pct = totalUsd > 0
        ? ((smallTotalUsd / totalUsd) * 100).round().clamp(1, 100)
        : 0;
    String? topSmallCommerce;
    int topSmallVisits = 0;
    for (final entry in smallCommerceCounts.entries) {
      if (entry.value > topSmallVisits) {
        topSmallVisits = entry.value;
        topSmallCommerce = entry.key;
      }
    }

    return {
      'cantidad_compras': smallCount,
      'total_usd': double.parse(smallTotalUsd.toStringAsFixed(2)),
      'porcentaje_del_mes': pct,
      'umbral_usd': antExpenseThresholdUsd,
      'moneda': 'USD',
      if (topSmallCommerce != null && topSmallVisits >= 2)
        'comercio_mas_repetido': topSmallCommerce,
    };
  }

  /// Construye un resumen compacto (~160–210 tokens) de un mes histórico específico
  /// para responder preguntas sobre meses pasados (incluyendo sus gastos hormiga).
  static Map<String, dynamic> buildSingleMonthSummary({
    required int year,
    required int month,
    required List<GastoModel> gastos,
  }) {
    double totalUsd = 0.0;
    double totalVes = 0.0;

    for (final g in gastos) {
      final usd = g.totalUsd / 100.0;
      totalUsd += usd;
      if (g.moneda.toUpperCase() == 'VES') {
        totalVes += g.totalOriginal / 100.0;
      } else if (g.tasaCambio > 0) {
        totalVes += usd * g.tasaCambio;
      }
    }

    final totalesCategoria = buildCategoryTotalsUsd(gastos);
    final antSummary = buildAntExpensesSummary(gastos, totalUsd: totalUsd);

    return {
      'periodo': formatYearMonth(year, month),
      'mes': DateFormatter.getMonthName(month),
      'anio': year,
      'cantidad_compras': gastos.length,
      'total_usd': double.parse(totalUsd.toStringAsFixed(2)),
      'total_ves': double.parse(totalVes.toStringAsFixed(2)),
      'totales_categoria': totalesCategoria
          .map((k, v) => MapEntry(k, double.parse(v.toStringAsFixed(2)))),
      'top_productos':
          buildTopProducts(gastos, limit: 5, includeQuantity: false),
      'top_comercios': buildTopComercios(gastos, limit: 3),
      'gastos_hormiga': antSummary,
    };
  }

  /// Construye la comparativa del Chat contra el mes anterior SIN umbrales de descarte,
  /// garantizando respuesta factual incluso en los primeros días del mes o con $0 gastados.
  static Map<String, dynamic> buildAlwaysOnPrevMonthComparison({
    required int selectedYear,
    required int selectedMonth,
    required List<GastoModel> currentGastos,
    required List<GastoModel> prevMonthGastos,
    DateTime? currentDate,
  }) {
    final vetNow = resolveVenezuelaDate(currentDate: currentDate);
    final prevYear = selectedMonth == 1 ? selectedYear - 1 : selectedYear;
    final prevMonth = selectedMonth == 1 ? 12 : selectedMonth - 1;
    final isCurrentMonth =
        selectedYear == vetNow.year && selectedMonth == vetNow.month;

    final curLastDay = DateTime(selectedYear, selectedMonth + 1, 0).day;
    final prevLastDay = DateTime(prevYear, prevMonth + 1, 0).day;
    final curCutDay =
        isCurrentMonth ? vetNow.day.clamp(1, curLastDay) : curLastDay;
    final prevCutDay = curCutDay.clamp(1, prevLastDay);

    final prevToDate = isCurrentMonth
        ? prevMonthGastos
            .where((g) => _extractDay(g.fecha) <= prevCutDay)
            .toList()
        : prevMonthGastos;

    final double curTotalUsd = currentGastos.fold(
      0.0,
      (sum, g) => sum + (g.totalUsd / 100.0),
    );
    final double prevToDateUsd = prevToDate.fold(
      0.0,
      (sum, g) => sum + (g.totalUsd / 100.0),
    );
    final double prevFullUsd = prevMonthGastos.fold(
      0.0,
      (sum, g) => sum + (g.totalUsd / 100.0),
    );

    final int? variacionPct = prevToDateUsd > 0
        ? (((curTotalUsd - prevToDateUsd) / prevToDateUsd) * 100).round()
        : null;

    final curByCat = buildCategoryTotalsUsd(currentGastos);
    final prevToDateByCat = buildCategoryTotalsUsd(prevToDate);
    final prevFullByCat = buildCategoryTotalsUsd(prevMonthGastos);

    final allCats = <String>{
      ...curByCat.keys,
      ...prevToDateByCat.keys,
      ...prevFullByCat.keys,
    };
    final Map<String, Map<String, dynamic>> categoriasComparadas = {};
    for (final cat in allCats) {
      categoriasComparadas[cat] = {
        'actual_usd': double.parse((curByCat[cat] ?? 0.0).toStringAsFixed(2)),
        'anterior_a_la_fecha_usd':
            double.parse((prevToDateByCat[cat] ?? 0.0).toStringAsFixed(2)),
        'mes_anterior_completo_usd':
            double.parse((prevFullByCat[cat] ?? 0.0).toStringAsFixed(2)),
      };
    }

    final curStart = formatIsoDate(DateTime(selectedYear, selectedMonth, 1));
    final curEnd =
        formatIsoDate(DateTime(selectedYear, selectedMonth, curCutDay));
    final prevStart = formatIsoDate(DateTime(prevYear, prevMonth, 1));
    final prevEnd = formatIsoDate(DateTime(prevYear, prevMonth, prevCutDay));

    return {
      'mes_anterior': DateFormatter.getMonthName(prevMonth),
      'periodo_actual': '$curStart..$curEnd',
      'periodo_anterior': '$prevStart..$prevEnd',
      'dia_corte': curCutDay,
      'comparacion_parcial': isCurrentMonth,
      'moneda': 'USD',
      'actual_a_la_fecha_usd': double.parse(curTotalUsd.toStringAsFixed(2)),
      'anterior_a_la_fecha_usd':
          double.parse(prevToDateUsd.toStringAsFixed(2)),
      'mes_anterior_completo_usd':
          double.parse(prevFullUsd.toStringAsFixed(2)),
      'mes_anterior_cantidad_compras': prevMonthGastos.length,
      if (variacionPct != null) 'variacion_total_pct': variacionPct,
      if (categoriasComparadas.isNotEmpty)
        'categorias_comparadas': categoriasComparadas,
    };
  }

  /// Construye un resumen agregado compacto de múltiples meses (hasta 12 meses).
  static Map<String, dynamic> buildMultiMonthRangeSummary({
    required String label,
    required List<MapEntry<ChatHistoryTarget, List<GastoModel>>> monthsData,
  }) {
    final List<GastoModel> allGastos = [];
    final List<Map<String, dynamic>> desgloseMensual = [];
    double totalAcumuladoUsd = 0.0;
    int mesesConDatos = 0;

    for (final entry in monthsData) {
      final target = entry.key;
      final list = entry.value;
      final double monthUsd = list.fold(
        0.0,
        (sum, g) => sum + (g.totalUsd / 100.0),
      );
      if (list.isNotEmpty) {
        mesesConDatos++;
        allGastos.addAll(list);
      }
      totalAcumuladoUsd += monthUsd;
      desgloseMensual.add({
        'periodo': formatYearMonth(target.year, target.month),
        'mes': DateFormatter.getMonthName(target.month),
        'anio': target.year,
        'cantidad_compras': list.length,
        'total_usd': double.parse(monthUsd.toStringAsFixed(2)),
      });
    }

    final totalesCategoria = buildCategoryTotalsUsd(allGastos);
    final double promedioMensualUsd =
        mesesConDatos > 0 ? totalAcumuladoUsd / mesesConDatos : 0.0;

    return {
      'rango': label,
      'cantidad_meses': monthsData.length,
      'meses_con_datos': mesesConDatos,
      'cantidad_compras_total': allGastos.length,
      'total_acumulado_usd': double.parse(totalAcumuladoUsd.toStringAsFixed(2)),
      'promedio_mensual_usd':
          double.parse(promedioMensualUsd.toStringAsFixed(2)),
      'totales_categoria_rango': totalesCategoria
          .map((k, v) => MapEntry(k, double.parse(v.toStringAsFixed(2)))),
      'top_productos_rango':
          buildTopProducts(allGastos, limit: 5, includeQuantity: false),
      'top_comercios_rango': buildTopComercios(allGastos, limit: 3),
      'gastos_hormiga_rango':
          buildAntExpensesSummary(allGastos, totalUsd: totalAcumuladoUsd),
      'desglose_mensual': desgloseMensual,
    };
  }

  /// Construye el bloque compacto `compromisos_por_venir_mes` para el Asistente IA
  /// (paridad exacta con `buildCommitmentsAiSummary` en `commitments-engine.js`).
  static Map<String, dynamic>? buildCommitmentsAiSummary(
    ResumenCompromisosMes? resumen, {
    String monedaLente = 'USD',
  }) {
    if (resumen == null || !resumen.tienePendientes) return null;
    final lente = monedaLente.trim().isEmpty ? 'USD' : monedaLente.trim().toUpperCase();
    final vencidos = resumen.pendientes.where((c) => c.esVencido).toList();
    final proximos7d = resumen.pendientes
        .where((c) => !c.esVencido && c.diasRestantes <= 7)
        .toList();

    return {
      'cantidad_pendientes': resumen.cantidadPendientes,
      'cantidad_vencidos': vencidos.length,
      'cantidad_proximos_7d': proximos7d.length,
      'total_por_pagar_usd': double.parse(resumen.totalPendienteUsd.toStringAsFixed(2)),
      'total_por_pagar_ves': double.parse(resumen.totalPendienteVes.toStringAsFixed(2)),
      'total_por_pagar_usdt': double.parse(resumen.totalPendienteUsdt.toStringAsFixed(2)),
      'total_por_pagar_eur': double.parse(resumen.totalPendienteEur.toStringAsFixed(2)),
      'moneda_lente': lente,
      'total_por_pagar_lente':
          double.parse(resumen.totalEnLente(lente).toStringAsFixed(2)),
      'items_pendientes': resumen.pendientes
          .take(8)
          .map((c) => {
                'comercio': c.comercio,
                'categoria': c.categoria,
                'fecha': c.fechaProgramada,
                'es_vencido': c.esVencido,
                'dias_restantes': c.diasRestantes,
                'frecuencia': c.frecuencia == FrecuenciaCompromiso.semanal
                    ? 'SEMANAL'
                    : 'MENSUAL',
                'monto_usd': double.parse(c.montoUsd.toStringAsFixed(2)),
              })
          .toList(),
    };
  }

  /// Construye el payload semántico unificado para Chat normal y `Consultar ->`.
  static Map<String, dynamic> buildSemanticChatContext({
    required List<GastoModel> gastos,
    required int selectedYear,
    required int selectedMonth,
    required double totalMesUsd,
    required double totalMesUsdt,
    required double totalMesVes,
    required double tasaCambioVesUsd,
    required double tasaCambioVesEur,
    required double tasaCambioVesUsdt,
    required double presupuestoGeneral,
    required double metaAhorro,
    required String monedaPresupuesto,
    required String monedaPrincipal,
    required Map<String, double> presupuestosPorCategoria,
    required SavingsHealthSnapshot savingsSnapshot,
    required List<ShoppingItemModel> shoppingItems,
    required ChatSignalSelection selection,
    Map<String, dynamic>? hiddenSignalsJson,
    Map<String, dynamic>? referencedMonthSummary,
    Map<String, dynamic>? historicalRangeSummary,
    Map<String, dynamic>? prevMonthComparisonOverride,
    List<Map<String, dynamic>>? expenseCandidates,
    Map<String, dynamic>? compromisosPorVenirMes,
    DateTime? currentDate,
  }) {
    final vetNow = resolveVenezuelaDate(currentDate: currentDate);
    final temporalContext = buildTemporalContext(
      selectedYear: selectedYear,
      selectedMonth: selectedMonth,
      cantidadComprasMes: gastos.length,
      savingsSnapshot: savingsSnapshot,
      currentDate: vetNow,
    );

    // 1. Totales acumulados por categoría en USD (prorrateo por ítems alineado con Distribución de Gastos)
    final Map<String, double> totalesCategoria = buildCategoryTotalsUsd(gastos);
    final Map<String, String> canonicalCommerceMap =
        buildCanonicalCommerceDisplayMap(gastos);

    // 2. Top 10 productos normalizados (AI-06) ordenados por impacto en USD
    final top10Productos = buildTopProducts(
      gastos,
      limit: 10,
      includeQuantity: true,
    );

    // 3. Últimas 5 compras del mes (con comercio unificado al nombre canónico del período)
    final sortedGastos = List<GastoModel>.from(gastos)
      ..sort((a, b) => b.fecha.compareTo(a.fecha));
    final ultimasCompras = sortedGastos
        .take(5)
        .map((g) => {
              'fecha': g.fecha,
              'comercio': resolveCommerceDisplay(g.comercio, canonicalCommerceMap),
              'categoria': g.categoria,
              'moneda': g.moneda,
              'monto_original':
                  double.parse((g.totalOriginal / 100.0).toStringAsFixed(2)),
              'total_usd':
                  double.parse((g.totalUsd / 100.0).toStringAsFixed(2)),
              'total_usdt': double.parse(
                ((g.totalUsdt ?? g.totalUsd) / 100.0).toStringAsFixed(2),
              ),
            })
        .toList();

    final double totalEurBcv = (tasaCambioVesEur > 0 && totalMesVes > 0)
        ? double.parse((totalMesVes / tasaCambioVesEur).toStringAsFixed(2))
        : (tasaCambioVesEur > 0
            ? double.parse(
                (totalMesUsd * tasaCambioVesUsd / tasaCambioVesEur)
                    .toStringAsFixed(2),
              )
            : totalMesUsd);

    final effectiveMainCurrency = monedaPrincipal.trim().isNotEmpty
        ? monedaPrincipal.trim()
        : (monedaPresupuesto.trim().isNotEmpty
            ? monedaPresupuesto.trim()
            : 'USD');

    final bool proyeccionConfiable =
        temporalContext['proyeccion_confiable'] == true;
    final String estadoMetaEfectivo = (!proyeccionConfiable &&
            savingsSnapshot.status == SavingsGoalStatus.enRiesgo)
        ? SavingsGoalStatus.protegida.name
        : savingsSnapshot.status.name;

    final contextMap = <String, dynamic>{
      'fecha_hoy': formatIsoDate(vetNow),
      'periodo_consultado': formatYearMonth(selectedYear, selectedMonth),
      'moneda_principal': effectiveMainCurrency,
      'tasa_bcv_usd': tasaCambioVesUsd,
      'tasa_bcv_eur': tasaCambioVesEur,
      'tasa_usdt': tasaCambioVesUsdt,
      'totales_categoria': totalesCategoria
          .map((k, v) => MapEntry(k, double.parse(v.toStringAsFixed(2)))),
      'top_productos_mes': top10Productos,
      'ultimas_compras': ultimasCompras,
      'total_usd': totalMesUsd,
      'total_usd_bcv': totalMesUsd,
      'total_usdt_p2p': totalMesUsdt,
      'total_eur_bcv': totalEurBcv,
      'total_ves': totalMesVes,
      'presupuesto_general': presupuestoGeneral,
      'meta_ahorro': metaAhorro,
      'limite_para_gastar': savingsSnapshot.limiteParaGastar,
      'gasto_proyectado_fin_mes': temporalContext['gasto_proyectado_fin_mes'],
      'estado_meta_ahorro': estadoMetaEfectivo,
      'moneda_presupuesto': monedaPresupuesto,
      'presupuestos_categoria': presupuestosPorCategoria,
      'lista_compras': shoppingItems
          .map((e) => {
                'id': e.id,
                'nombre': e.name,
                'comprado': e.isPurchased == 1,
              })
          .toList(),
    };

    if (selection.includeTemporalContext) {
      contextMap['contexto_temporal'] = temporalContext;
    }

    if (selection.includeTopComercios) {
      final topComercios = buildTopComercios(gastos, limit: 3);
      if (topComercios.isNotEmpty) {
        contextMap['top_comercios'] = topComercios;
      }
    }

    if (compromisosPorVenirMes != null && compromisosPorVenirMes.isNotEmpty) {
      contextMap['compromisos_por_venir_mes'] = compromisosPorVenirMes;
    }

    if (prevMonthComparisonOverride != null) {
      contextMap['comparativa_mes_anterior'] = prevMonthComparisonOverride;
    } else if (hiddenSignalsJson != null &&
        selection.includePrevMonthComparison &&
        hiddenSignalsJson.containsKey('comparativa_mes_anterior')) {
      contextMap['comparativa_mes_anterior'] =
          hiddenSignalsJson['comparativa_mes_anterior'];
    }

    if (hiddenSignalsJson != null) {
      if (selection.includePriceFindings &&
          hiddenSignalsJson.containsKey('diferencias_precios')) {
        contextMap['diferencias_precios'] =
            hiddenSignalsJson['diferencias_precios'];
      }
      if (selection.includeAntExpenses &&
          hiddenSignalsJson.containsKey('gastos_hormiga')) {
        contextMap['gastos_hormiga'] = hiddenSignalsJson['gastos_hormiga'];
      }
    }

    if (referencedMonthSummary != null) {
      contextMap['resumen_mes_referenciado'] = referencedMonthSummary;
    }

    if (historicalRangeSummary != null) {
      contextMap['resumen_rango_historico'] = historicalRangeSummary;
    }

    if (expenseCandidates != null && expenseCandidates.isNotEmpty) {
      contextMap['gastos_candidatos'] = expenseCandidates;
    }

    return contextMap;
  }
}

class _CommerceDisplayVariant {
  final String display;
  int count;
  String latestFecha;

  _CommerceDisplayVariant({
    required this.display,
    required this.count,
    required this.latestFecha,
  });
}
