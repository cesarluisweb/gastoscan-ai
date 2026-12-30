import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/currency_formatter.dart';
import '../core/utils/date_formatter.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/datasources/remote/gemini_service.dart';
import '../data/models/gasto_model.dart';
import '../domain/finance/periodo_observado.dart';
import '../domain/finance/savings_health_calculator.dart';
import '../domain/finance/savings_health_models.dart';
import 'chat_context_builder.dart';
import 'feature_discovery_service.dart';

/// Señales financieras ocultas precalculadas desde los datos locales y SQLite
/// que no se ven a simple vista en `SummaryCard` ni en `CategoryChart`.
class AiHiddenSignals {
  final Map<String, dynamic>? prevMonthComparison;
  final List<Map<String, dynamic>> priceFindings;
  final Map<String, dynamic>? antExpenses;

  const AiHiddenSignals({
    this.prevMonthComparison,
    this.priceFindings = const [],
    this.antExpenses,
  });

  bool get hasAnySignal =>
      prevMonthComparison != null ||
      priceFindings.isNotEmpty ||
      antExpenses != null;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (prevMonthComparison != null) {
      map['comparativa_mes_anterior'] = prevMonthComparison;
    }
    if (priceFindings.isNotEmpty) {
      map['diferencias_precios'] = priceFindings;
    }
    if (antExpenses != null) {
      map['gastos_hormiga'] = antExpenses;
    }
    return map;
  }
}

/// Resultado estructurado al parsear la respuesta JSON de `insight_inicio`.
class ParsedDashboardInsight {
  final String consejo;
  final String? candidateId;

  const ParsedDashboardInsight({
    required this.consejo,
    this.candidateId,
  });
}

/// Modelo inmutable que representa el consejo único mostrado en la tarjeta de Inicio.
class AiDashboardInsight {
  final String text;
  final String source;

  const AiDashboardInsight({
    required this.text,
    this.source = 'curated',
  });
}

/// Servicio encargado de:
/// 1. Precalcular señales ocultas de alto valor (comparativa vs. mes pasado,
///    diferencias de precios entre comercios, variación BCV y gastos hormiga).
/// 2. Generar en segundo plano (con frescura diaria, invalidación estricta por
///    firma canónica de gastos y tope independiente de 3 llamadas/día con >= 3 gastos)
///    un consejo personalizado con Gemini mediante menú de candidatos y validación
///    estructural por `candidato_id` (`{"razonamiento", "candidato_id", "consejo"}`).
/// 3. Proveer un respaldo local inteligente cuando no hay conexión, se alcanza el tope
///    diario o aún no hay caché IA vigente.
class AiInsightService {
  // Categorías sensibles (no discrecionales) y episódicas (picos puntuales)
  static const Set<String> sensitiveCategories = {'Salud'};
  static const Set<String> episodicCategories = {
    'Salud',
    'Educación',
    'Hogar',
    'Ropa',
    'Otros',
  };

  static bool isSensitiveCategory(String category) =>
      sensitiveCategories.contains(category.trim());

  static bool isEpisodicCategory(String category) =>
      episodicCategories.contains(category.trim());

  // Claves vigentes v4 para contenido (purgan cachés previas v1, v2 y v3)
  // Se preservan las claves de cuota diaria v3 para no reiniciar el tope al actualizar.
  static const String prefTextKey = 'ai_insight_cached_text_v4';
  static const String prefLastFetchDateKey = 'ai_insight_last_fetch_date_v3';
  static const String prefFetchCountKey = 'ai_insight_fetch_count_v3';
  static const String prefSignatureKey = 'ai_insight_signature_v4';
  static const String prefYearMonthKey = 'ai_insight_year_month_v4';
  static const String prefCachedDateKey = 'ai_insight_cached_date_v4';
  static const String prefCandidateIdKey = 'ai_insight_candidate_id_v4';
  static const String prefRecentHistoryKey = 'ai_insight_recent_history_v4';

  /// Mínimo de gastos en nivel nuevo para disparar descubrimiento con Gemini (máx. 1/día).
  static const int minExpensesForNewUserGemini = 2;

  /// Máximo de consejos recientes recordados para evitar repeticiones entre regeneraciones.
  static const int maxRecentHistoryEntries = 3;

  static const List<String> _legacyKeys = [
    'ai_insight_cached_short_v1',
    'ai_insight_cached_detailed_v1',
    'ai_insight_last_fetch_date_v1',
    'ai_insight_signature_v1',
    'ai_insight_year_month_v1',
    'ai_insight_cached_text_v2',
    'ai_insight_last_fetch_date_v2',
    'ai_insight_signature_v2',
    'ai_insight_year_month_v2',
    'ai_insight_cached_text_v3',
    'ai_insight_signature_v3',
    'ai_insight_year_month_v3',
    'ai_insight_cached_date_v3',
  ];

  /// Umbral único de gasto hormiga (USD), alineado con `PurchaseRadiographyCard` y `ChatContextBuilder`.
  static const double antExpenseThresholdUsd =
      ChatContextBuilder.antExpenseThresholdUsd;

  /// Mínimo de gastos en el mes actual para disparar generación en segundo plano con Gemini.
  static const int minExpensesForBackgroundGemini = 3;

  /// Máximo de regeneraciones automáticas de `insight_inicio` por día calendario.
  static const int maxDailyBackgroundGeminiCalls = 3;

  // Control de concurrencia y reserva síncrona de cuota en memoria
  static final Map<String, Object> _inFlightTokens = <String, Object>{};
  static int _latestFetchEpoch = 0;
  static String? _quotaDayIso;
  static int _completedTodayCount = 0;
  static int _inFlightReservations = 0;

  @visibleForTesting
  static void resetInFlightStateForTesting() {
    _inFlightTokens.clear();
    _latestFetchEpoch = 0;
    _quotaDayIso = null;
    _completedTodayCount = 0;
    _inFlightReservations = 0;
  }

  /// Banco curado de consejos sustanciosos (3 líneas) para usuarios con poco historial
  /// o cuando aún no existen señales ocultas suficientes en SQLite.
  static const List<AiDashboardInsight> kCuratedValueInsights = [
    AiDashboardInsight(
      source: 'curated',
      text:
          'Comprar en el sitio correcto estira tu presupuesto sin sacrificar calidad. Cada factura que registras alimenta tu **comparador de precios** para avisarte **dónde te salió más barato** cada producto en los últimos **60 días**.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'En Venezuela no cuesta igual pagar en efectivo que en bolívares a tasa oficial. Al marcar **Bs. a BCV**, **USDT** o **Efectivo** en cada compra, podrás ver cuánto te rindió realmente el mes frente a la **brecha cambiaria**.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'La tinta de las facturas térmicas se borra en pocos días y pierdes la referencia de precios. Tómales una foto rápida al salir del local, incluso sin internet, para guardar el detalle de **cada producto** y detectar subidas a tiempo.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'Los pagos pequeños del día a día suelen pasar desapercibidos hasta que suman más del **15%** del mes. Dictarlos **por voz en 5 segundos** te permite descubrir qué compras frecuentes están fugando tu efectivo.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'Salir al mercado con tu **lista de compras** evita gastos impulsivos y viajes extra. Puedes dictármela en el chat y Rinde Más tachará automáticamente cada artículo cuando escanees o registres la factura.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'Registrar cada gasto **al momento** toma menos de **10 segundos** y evita que se te olviden los pagos chicos. Cuando dejas pasar varios días, se pierde justo el rastro de las fugas.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'No hace falta tener un mes perfecto: basta con dedicar **un minuto antes de dormir** a anotar lo que salió hoy. La claridad sobre tu quincena llega por constancia, no por hacer cuentas largas.',
    ),
    AiDashboardInsight(
      source: 'curated',
      text:
          'Los gastos de **\$ 1 o \$ 2** son los primeros que uno deja por fuera, y también los que más descuadran el presupuesto. Anotar **incluso lo pequeño** es lo que hace útiles tus reportes.',
    ),
  ];

  /// Calcula el índice de día calendario del año de forma inmune a cambios de horario de verano (DST).
  static int _dayOfYearUtc(DateTime date) {
    final normalizedUtc = DateTime.utc(date.year, date.month, date.day);
    final startOfYearUtc = DateTime.utc(date.year, 1, 1);
    return normalizedUtc.difference(startOfYearUtc).inDays.abs();
  }

  /// Selecciona de forma determinista el consejo curado del día.
  static AiDashboardInsight getCuratedInsightForDate(DateTime date) {
    final dayOfYear = _dayOfYearUtc(date);
    final index = dayOfYear % kCuratedValueInsights.length;
    return kCuratedValueInsights[index];
  }

  /// Hash FNV-1a de 32 bits puro y determinista (estable entre reinicios, VM 64-bit y JS).
  static int _fnv1a32(String input) {
    int hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash +
              ((hash << 1) & 0xffffffff) +
              ((hash << 4) & 0xffffffff) +
              ((hash << 7) & 0xffffffff) +
              ((hash << 8) & 0xffffffff) +
              ((hash << 24) & 0xffffffff)) &
          0xffffffff;
    }
    return hash;
  }

  /// Genera una firma canónica determinista de los gastos del mes para detectar
  /// cualquier alta, borrado o edición real (excluyendo metadatos volátiles de sync).
  static String buildExpenseSignature({
    required int year,
    required int month,
    required List<GastoModel> gastos,
    required double totalMesUsd,
  }) {
    final List<String> encodedExpenses = gastos.map((g) {
      final List<String> encodedItems = g.items.map((it) {
        final qtyMillis = (it.cantidad * 1000).round();
        return jsonEncode(<Object>[
          it.descripcion.trim(),
          qtyMillis,
          it.precioUnitario,
          it.total,
          it.categoria.trim(),
        ]);
      }).toList()
        ..sort();

      final keyId = g.uuid.isNotEmpty ? g.uuid : 'id:${g.id ?? 0}';
      return jsonEncode(<String, Object>{
        'k': keyId,
        'f': g.fecha,
        'c': g.categoria.trim(),
        'm': g.comercio.trim(),
        'mo': g.moneda.trim().toUpperCase(),
        'to': g.totalOriginal,
        'tu': g.totalUsd,
        'i': encodedItems,
      });
    }).toList()
      ..sort();

    final canonical = jsonEncode(encodedExpenses);
    final digest = _fnv1a32(canonical).toRadixString(16).padLeft(8, '0');
    final totalCents = (totalMesUsd * 100).round();
    return '${year}_${month}_${gastos.length}_${totalCents}_$digest';
  }

  /// Combina la firma de gastos con la máscara de funciones usadas para invalidar
  /// consejos de descubrimiento en cuanto el usuario prueba la función sugerida.
  static String buildContextSignature({
    required String expenseSignature,
    String featureMask = '',
  }) {
    final trimmed = featureMask.trim();
    if (trimmed.isEmpty) return expenseSignature;
    return '${expenseSignature}_f$trimmed';
  }

  /// Extrae el día del mes de una fecha ISO (`YYYY-MM-DD...`).
  static int _extractDay(String fecha) {
    if (fecha.length >= 10) {
      final parsed = int.tryParse(fecha.substring(8, 10));
      if (parsed != null && parsed >= 1 && parsed <= 31) return parsed;
    }
    return 1;
  }

  /// Calcula las señales financieras ocultas a partir de los gastos del mes actual
  /// y consultas ligeras a SQLite (con tolerancia total a entornos de test sin DB).
  static Future<AiHiddenSignals> computeHiddenSignals({
    required List<GastoModel> gastos,
    required int selectedYear,
    required int selectedMonth,
    required double totalMesUsd,
    required double totalMesUsdt,
    DateTime? currentDate,
    DatabaseHelper? dbHelper,
    bool includeAntExpenses = true,
    bool includePrevMonthComparison = true,
    bool includePriceFindings = true,
    PeriodoObservado? periodoObservadoMesAnterior,
  }) async {
    final now = ChatContextBuilder.resolveVenezuelaDate(currentDate: currentDate);
    final isCurrentMonth = selectedYear == now.year && selectedMonth == now.month;
    if (gastos.isEmpty ||
        (!includeAntExpenses &&
            !includePrevMonthComparison &&
            !includePriceFindings)) {
      return const AiHiddenSignals();
    }

    // 1. Señal en memoria: Gastos hormiga (compras individuales < $4 USD)
    Map<String, dynamic>? antExpenses;
    if (includeAntExpenses) {
      int smallCount = 0;
      double smallTotalUsd = 0.0;
      final Map<String, int> smallCommerceCounts = {};
      final canonicalDisplayMap =
          ChatContextBuilder.buildCanonicalCommerceDisplayMap(gastos);

      for (final g in gastos) {
        final usd = g.totalUsd / 100.0;
        if (usd <= 0 || usd >= antExpenseThresholdUsd) continue;

        // Ignorar si todos los ítems del gasto fuesen estrictamente impuestos
        final hasNonTaxItem = g.items.isEmpty ||
            g.items.any((it) => !DatabaseHelper.isTaxItem(it.descripcion));
        if (!hasNonTaxItem) continue;

        smallCount++;
        smallTotalUsd += usd;
        final normKey = DatabaseHelper.normalizeCommerce(g.comercio);
        if (normKey.isNotEmpty) {
          smallCommerceCounts[normKey] = (smallCommerceCounts[normKey] ?? 0) + 1;
        }
      }

      if (smallCount >= 4 && totalMesUsd > 0) {
        final pct = ((smallTotalUsd / totalMesUsd) * 100).round().clamp(1, 100);
        if (pct >= 12 || smallTotalUsd >= 12.0) {
          String? topSmallNormKey;
          int topSmallVisits = 0;
          for (final entry in smallCommerceCounts.entries) {
            if (entry.value > topSmallVisits) {
              topSmallVisits = entry.value;
              topSmallNormKey = entry.key;
            }
          }
          final topSmallCommerce = topSmallNormKey != null
              ? (canonicalDisplayMap[topSmallNormKey] ??
                  DatabaseHelper.formatCommerceDisplay(topSmallNormKey))
              : null;
          antExpenses = {
            'cantidad_compras': smallCount,
            'total_usd': double.parse(smallTotalUsd.toStringAsFixed(2)),
            'porcentaje_del_mes': pct,
            'umbral_usd': antExpenseThresholdUsd,
            'moneda': 'USD',
            if (topSmallCommerce != null && topSmallVisits >= 2)
              'comercio_mas_repetido': topSmallCommerce,
          };
        }
      }
    }

    if (!isCurrentMonth ||
        (!includePrevMonthComparison && !includePriceFindings)) {
      return AiHiddenSignals(
        antExpenses: antExpenses,
      );
    }

    final db = dbHelper ?? DatabaseHelper.instance;

    // 3. Señal SQLite: Comparativa vs. mes anterior a la misma altura del mes (días 1..hoy)
    final bool canComparePrevMonth = includePrevMonthComparison &&
        (periodoObservadoMesAnterior == null ||
            periodoObservadoMesAnterior.esComparableComoMesAnterior);
    Map<String, dynamic>? prevMonthComparison;
    if (canComparePrevMonth) {
      try {
        final prevYear = selectedMonth == 1 ? selectedYear - 1 : selectedYear;
        final prevMonth = selectedMonth == 1 ? 12 : selectedMonth - 1;
        final prevGastosAll = await db.getGastosByMonth(prevYear, prevMonth);

        final prevGastosToDate = prevGastosAll
            .where((g) => _extractDay(g.fecha) <= now.day)
            .toList();

        if (prevGastosToDate.isNotEmpty) {
          final double prevTotalUsd = prevGastosToDate.fold(
            0.0,
            (sum, g) => sum + (g.totalUsd / 100.0),
          );

          final Map<String, double> curByCat =
              ChatContextBuilder.buildCategoryTotalsUsd(gastos);
          final Map<String, double> prevByCat =
              ChatContextBuilder.buildCategoryTotalsUsd(prevGastosToDate);
          final Map<String, int> curCountByCat = _countPurchasesByCategory(gastos);
          final Map<String, int> prevCountByCat = _countPurchasesByCategory(prevGastosToDate);

          Map<String, dynamic>? biggestSpike;
          int biggestSpikePct = 0;
          Map<String, dynamic>? biggestSaving;
          int biggestSavingPct = 0;
          final List<Map<String, dynamic>> categoryMovements = [];

          final allCats = <String>{...curByCat.keys, ...prevByCat.keys};
          for (final cat in allCats) {
            final curVal = curByCat[cat] ?? 0.0;
            final prevVal = prevByCat[cat] ?? 0.0;
            if (prevVal < 10.0) continue;

            final deltaUsd = curVal - prevVal;
            final deltaPct = ((deltaUsd / prevVal) * 100).round();
            final curCount = curCountByCat[cat] ?? 0;
            final prevCount = prevCountByCat[cat] ?? 0;
            final bool sensitive = isSensitiveCategory(cat);
            final bool episodic = isEpisodicCategory(cat);

            if (deltaUsd.abs() >= 10.0 && deltaPct.abs() >= 15) {
              categoryMovements.add({
                'categoria': cat,
                'actual_usd': double.parse(curVal.toStringAsFixed(2)),
                'mes_anterior_usd': double.parse(prevVal.toStringAsFixed(2)),
                'delta_usd': double.parse(deltaUsd.toStringAsFixed(2)),
                'variacion_pct': deltaPct,
                'compras_actual': curCount,
                'compras_anterior': prevCount,
                'naturaleza': episodic ? 'episodica' : 'recurrente',
                if (sensitive) 'sensible': true,
              });
            }

            if (deltaPct >= 20 && deltaUsd >= 10.0 && deltaPct > biggestSpikePct) {
              biggestSpikePct = deltaPct;
              biggestSpike = {
                'categoria': cat,
                'actual_usd': double.parse(curVal.toStringAsFixed(2)),
                'mes_anterior_usd': double.parse(prevVal.toStringAsFixed(2)),
                'variacion_pct': deltaPct,
                'compras_actual': curCount,
                'compras_anterior': prevCount,
                if (sensitive) 'sensible': true,
              };
            } else if (!sensitive &&
                (!episodic || (curCount >= 2 && prevCount >= 2)) &&
                deltaPct <= -15 &&
                (-deltaUsd) >= 10.0 &&
                (-deltaPct) > biggestSavingPct) {
              biggestSavingPct = -deltaPct;
              biggestSaving = {
                'categoria': cat,
                'actual_usd': double.parse(curVal.toStringAsFixed(2)),
                'mes_anterior_usd': double.parse(prevVal.toStringAsFixed(2)),
                'ahorro_pct': -deltaPct,
                'compras_actual': curCount,
                'compras_anterior': prevCount,
              };
            }
          }

          categoryMovements.sort((a, b) {
            final absA = ((a['delta_usd'] as num?) ?? 0).abs();
            final absB = ((b['delta_usd'] as num?) ?? 0).abs();
            return absB.compareTo(absA);
          });

          final int? totalDeltaPct = prevTotalUsd >= 15.0
              ? (((totalMesUsd - prevTotalUsd) / prevTotalUsd) * 100).round()
              : null;

          if (biggestSpike != null ||
              biggestSaving != null ||
              categoryMovements.isNotEmpty ||
              (totalDeltaPct != null && totalDeltaPct.abs() >= 15)) {
            final curLastDay = DateTime(selectedYear, selectedMonth + 1, 0).day;
            final prevLastDay = DateTime(prevYear, prevMonth + 1, 0).day;
            final curCutDay = now.day.clamp(1, curLastDay);
            final prevCutDay = now.day.clamp(1, prevLastDay);
            final curStart = ChatContextBuilder.formatIsoDate(
              DateTime(selectedYear, selectedMonth, 1),
            );
            final curEnd = ChatContextBuilder.formatIsoDate(
              DateTime(selectedYear, selectedMonth, curCutDay),
            );
            final prevStart = ChatContextBuilder.formatIsoDate(
              DateTime(prevYear, prevMonth, 1),
            );
            final prevEnd = ChatContextBuilder.formatIsoDate(
              DateTime(prevYear, prevMonth, prevCutDay),
            );

            prevMonthComparison = {
              'mes_anterior': DateFormatter.getMonthName(prevMonth),
              'dia_corte': curCutDay,
              'periodo_actual': '$curStart..$curEnd',
              'periodo_anterior': '$prevStart..$prevEnd',
              'comparacion_parcial': true,
              'moneda': 'USD',
              'actual_a_la_fecha_usd': double.parse(totalMesUsd.toStringAsFixed(2)),
              'anterior_a_la_fecha_usd': double.parse(prevTotalUsd.toStringAsFixed(2)),
              if (totalDeltaPct != null) 'variacion_total_pct': totalDeltaPct,
              if (biggestSpike != null) 'categoria_en_alza': biggestSpike,
              if (biggestSaving != null) 'categoria_con_ahorro': biggestSaving,
              if (categoryMovements.isNotEmpty)
                'variaciones_categoria': categoryMovements.take(5).toList(),
            };
          }
        }
      } catch (e) {
        debugPrint('AiInsightService: Comparativa mes anterior omitida: $e');
      }
    }

    // 4. Señal SQLite: Diferencias de precios entre comercios o subidas en los últimos 60 días
    final List<Map<String, dynamic>> priceFindings = [];
    if (includePriceFindings) {
      try {
        final Map<String, String> normToDisplayName = {};
        for (final g in gastos) {
          for (final item in g.items) {
            final clean = item.descripcion.trim();
            if (clean.length <= 2 ||
                DatabaseHelper.isTaxItem(clean) ||
                AppConstants.isOtrosArticulosMarker(clean) ||
                item.total <= 0) {
              continue;
            }
            final norm = DatabaseHelper.normalizeProductText(clean);
            if (norm.length > 2 && !normToDisplayName.containsKey(norm)) {
              normToDisplayName[norm] = clean;
            }
          }
        }

        if (normToDisplayName.isNotEmpty) {
          final historyMap = await db.findPriceHistory(
            normToDisplayName.keys.take(40).toList(),
            diasVentana: 60,
            referenceDate: now,
          );

          for (final entry in historyMap.entries) {
            final history = entry.value;
            if (history.entradas.length < 2) continue;

            // Entradas vienen ordenadas por fecha DESC desde SQLite
            final latest = history.entradas.first;
            final best = history.mejorPrecio;
            final displayName = normToDisplayName[entry.key] ?? entry.key;

            if (best != null &&
                best.precioUsd > 0 &&
                latest.precioUsd > best.precioUsd &&
                best.comercioNorm.isNotEmpty &&
                latest.comercioNorm.isNotEmpty &&
                best.comercioNorm != latest.comercioNorm) {
              final diffUsd = latest.precioUsd - best.precioUsd;
              final diffPct = ((diffUsd / best.precioUsd) * 100).round();
              if (diffPct >= 10 && diffUsd >= 0.30) {
                priceFindings.add({
                  'tipo': 'otro_comercio_mas_barato',
                  'producto': displayName,
                  'comercio_reciente': DatabaseHelper.formatCommerceDisplay(latest.comercio),
                  'precio_reciente_usd': double.parse(latest.precioUsd.toStringAsFixed(2)),
                  if (latest.fecha.isNotEmpty) 'fecha_reciente': latest.fecha,
                  'cantidad_reciente': double.parse(latest.cantidad.toStringAsFixed(2)),
                  if (latest.gastoId > 0) 'gasto_id_reciente': latest.gastoId,
                  'comercio_mas_barato': DatabaseHelper.formatCommerceDisplay(best.comercio),
                  'precio_mas_barato_usd': double.parse(best.precioUsd.toStringAsFixed(2)),
                  if (best.fecha.isNotEmpty) 'fecha_mas_barato': best.fecha,
                  'cantidad_mas_barato': double.parse(best.cantidad.toStringAsFixed(2)),
                  if (best.gastoId > 0) 'gasto_id_mas_barato': best.gastoId,
                  'diferencia_pct': diffPct,
                  'ventana_dias': 60,
                  'moneda': 'USD',
                });
                continue;
              }
            }

            // Fallback: subida notable en el mismo comercio
            final prevSame = history.entradas.skip(1).firstWhere(
              (e) => e.comercioNorm == latest.comercioNorm && e.precioUsd > 0,
              orElse: () => const UnitPriceRef(
                precioUsd: 0,
                fecha: '',
                comercio: '',
                comercioNorm: '',
                cantidad: 0,
              ),
            );
            if (prevSame.precioUsd > 0 && latest.precioUsd > prevSame.precioUsd) {
              final diffUsd = latest.precioUsd - prevSame.precioUsd;
              final diffPct = ((diffUsd / prevSame.precioUsd) * 100).round();
              if (diffPct >= 12 && diffUsd >= 0.30) {
                priceFindings.add({
                  'tipo': 'subida_mismo_comercio',
                  'producto': displayName,
                  'comercio': DatabaseHelper.formatCommerceDisplay(latest.comercio),
                  'precio_reciente_usd': double.parse(latest.precioUsd.toStringAsFixed(2)),
                  if (latest.fecha.isNotEmpty) 'fecha_reciente': latest.fecha,
                  'cantidad_reciente': double.parse(latest.cantidad.toStringAsFixed(2)),
                  if (latest.gastoId > 0) 'gasto_id_reciente': latest.gastoId,
                  'precio_anterior_usd': double.parse(prevSame.precioUsd.toStringAsFixed(2)),
                  if (prevSame.fecha.isNotEmpty) 'fecha_anterior': prevSame.fecha,
                  'cantidad_anterior': double.parse(prevSame.cantidad.toStringAsFixed(2)),
                  if (prevSame.gastoId > 0) 'gasto_id_anterior': prevSame.gastoId,
                  'variacion_pct': diffPct,
                  'ventana_dias': 60,
                  'moneda': 'USD',
                });
              }
            }
          }

          priceFindings.sort((a, b) {
            final pctA = (a['diferencia_pct'] ?? a['variacion_pct'] ?? 0) as int;
            final pctB = (b['diferencia_pct'] ?? b['variacion_pct'] ?? 0) as int;
            return pctB.compareTo(pctA);
          });
        }
      } catch (e) {
        debugPrint('AiInsightService: Historial de precios omitido: $e');
      }
    }

    return AiHiddenSignals(
      prevMonthComparison: prevMonthComparison,
      priceFindings: priceFindings.take(3).toList(),
      antExpenses: antExpenses,
    );
  }

  /// Construye un consejo local de alto valor (2 a 4 líneas) a partir de las señales
  /// ocultas precalculadas, en orden de mayor impacto real (nunca repite `SummaryCard`).
  static AiDashboardInsight? _buildLocalSmartInsight({
    required AiHiddenSignals? signals,
    required Map<String, double> totalesPorCategoria,
    required Map<String, double> presupuestosPorCategoria,
    required String monedaPresupuesto,
  }) {
    // 1. Diferencia de precios entre comercios o subida fuerte de un producto
    if (signals != null && signals.priceFindings.isNotEmpty) {
      final top = signals.priceFindings.first;
      final prod = top['producto']?.toString() ?? 'un producto';
      if (top['tipo'] == 'otro_comercio_mas_barato') {
        final comCaro = top['comercio_reciente']?.toString() ?? 'tu última compra';
        final pCaro = CurrencyFormatter.formatUsd((top['precio_reciente_usd'] as num).toDouble());
        final comBarato = top['comercio_mas_barato']?.toString() ?? 'otro comercio';
        final pBarato = CurrencyFormatter.formatUsd((top['precio_mas_barato_usd'] as num).toDouble());
        final pct = top['diferencia_pct'];
        return AiDashboardInsight(
          source: 'price_diff',
          text:
              'Pagaste **$pCaro** por **$prod** en **$comCaro**, un **$pct%** más que los **$pBarato** que te costó en **$comBarato**. ¿Vemos las fechas y el historial de ese producto?',
        );
      } else {
        final com = top['comercio']?.toString() ?? 'el mismo local';
        final pActual = CurrencyFormatter.formatUsd((top['precio_reciente_usd'] as num).toDouble());
        final pPrev = CurrencyFormatter.formatUsd((top['precio_anterior_usd'] as num).toDouble());
        final pct = top['variacion_pct'];
        return AiDashboardInsight(
          source: 'price_diff',
          text:
              '**$prod** subió un **$pct%** en **$com** (pasó de **$pPrev** a **$pActual**). ¿Vemos cuándo subió y en qué otro local sale mejor?',
        );
      }
    }

    // 2. Presupuesto específico de categoría al >= 80%
    if (presupuestosPorCategoria.isNotEmpty) {
      String? alertCat;
      double highestRatio = 0.0;
      double catSpent = 0.0;
      double catBudget = 0.0;

      for (final entry in presupuestosPorCategoria.entries) {
        final b = entry.value;
        if (b <= 0) continue;
        final s = totalesPorCategoria[entry.key] ?? 0.0;
        final ratio = s / b;
        if (ratio >= 0.80 && ratio > highestRatio) {
          highestRatio = ratio;
          alertCat = entry.key;
          catSpent = s;
          catBudget = b;
        }
      }

      if (alertCat != null) {
        final pct = (highestRatio * 100).round();
        final fSpent = CurrencyFormatter.formatAmount(catSpent, monedaPresupuesto);
        final fBudget = CurrencyFormatter.formatAmount(catBudget, monedaPresupuesto);
        final msg = highestRatio > 1.0
            ? 'En **$alertCat** superaste el tope que asignaste (**$fSpent** de **$fBudget**). ¿Vemos qué compras impulsaron ese desfase?'
            : 'Atención en **$alertCat**: ya usaste el **$pct%** de su presupuesto asignado (**$fSpent** de **$fBudget**). ¿Revisamos qué compras pesan más allí?';
        return AiDashboardInsight(
          source: 'category_budget',
          text: msg,
        );
      }
    }

    // 3. Gastos hormiga acumulados (< $4)
    if (signals?.antExpenses != null) {
      final ant = signals!.antExpenses!;
      final cant = ant['cantidad_compras'];
      final totalStr = CurrencyFormatter.formatUsd((ant['total_usd'] as num).toDouble());
      final pct = ant['porcentaje_del_mes'];
      final umbralStr = CurrencyFormatter.formatUsd(
        (ant['umbral_usd'] as num?)?.toDouble() ?? antExpenseThresholdUsd,
      );
      final com = ant['comercio_mas_repetido']?.toString();
      final comExtra = com != null ? ', con varias visitas en **$com**' : '';
      return AiDashboardInsight(
        source: 'ant_expenses',
        text:
            'Llevas **$cant compras pequeñas** menores a **$umbralStr** que ya suman **$totalStr** (**$pct%** de tu gasto mensual)$comExtra. ¿Revisamos cuáles se repiten más este mes?',
      );
    }

    // 4. Comparativa vs. mes pasado a la misma fecha (alza o felicitación ganada por ahorro real)
    if (signals?.prevMonthComparison != null) {
      final cmp = signals!.prevMonthComparison!;
      final prevName = cmp['mes_anterior']?.toString() ?? 'el mes pasado';

      if (cmp['categoria_con_ahorro'] is Map) {
        final sav = cmp['categoria_con_ahorro'] as Map;
        final cat = sav['categoria']?.toString() ?? 'tus compras';
        if (!isSensitiveCategory(cat)) {
          final pct = sav['ahorro_pct'];
          final curStr = CurrencyFormatter.formatUsd((sav['actual_usd'] as num).toDouble());
          final prevStr = CurrencyFormatter.formatUsd((sav['mes_anterior_usd'] as num).toDouble());
          return AiDashboardInsight(
            source: 'prev_month',
            text:
                '¡Buen ritmo en **$cat**! A esta altura del mes llevas un **$pct%** menos que en $prevName (**$curStr** frente a **$prevStr**). ¿Vemos qué cambios te ayudaron a bajar ese gasto?',
          );
        }
      }

      if (cmp['categoria_en_alza'] is Map) {
        final spike = cmp['categoria_en_alza'] as Map;
        final cat = spike['categoria']?.toString() ?? 'una categoría';
        final pct = spike['variacion_pct'];
        final curStr = CurrencyFormatter.formatUsd((spike['actual_usd'] as num).toDouble());
        final prevStr = CurrencyFormatter.formatUsd((spike['mes_anterior_usd'] as num).toDouble());
        if (isSensitiveCategory(cat)) {
          return AiDashboardInsight(
            source: 'prev_month',
            text:
                'En **$cat** llevas **$curStr** este mes frente a **$prevStr** en $prevName a esta misma fecha. ¿Revisamos el detalle de esos gastos?',
          );
        }
        return AiDashboardInsight(
          source: 'prev_month',
          text:
              'Tu gasto en **$cat** va un **$pct%** por encima de $prevName a esta misma fecha (**$curStr** frente a **$prevStr**). ¿Vemos si fue por precios más altos o más compras?',
        );
      }

      final totalDelta = cmp['variacion_total_pct'] as int?;
      if (totalDelta != null && totalDelta <= -15) {
        return AiDashboardInsight(
          source: 'prev_month',
          text:
              '¡Buen desempeño este mes! A esta fecha llevas un **${totalDelta.abs()}%** menos gastado que en $prevName. ¿Vemos en qué categorías ahorraste más?',
        );
      } else if (totalDelta != null && totalDelta >= 20) {
        return AiDashboardInsight(
          source: 'prev_month',
          text:
              'A esta altura del mes tu ritmo de gasto va un **$totalDelta%** más acelerado que en $prevName. ¿Vemos qué categorías están empujando esa diferencia?',
        );
      }
    }

    return null;
  }

  /// Resuelve de forma síncrona el consejo único a mostrar en `AiInsightCard`.
  static AiDashboardInsight resolveInsight({
    required List<GastoModel> gastos,
    required double presupuestoGeneral,
    double metaAhorro = 0.0,
    required Map<String, double> totalesPorCategoria,
    Map<String, double> presupuestosPorCategoria = const {},
    required double totalGastadoMes,
    String monedaPresupuesto = 'USD',
    double tasaCambio = 1.0,
    int? mes,
    int? anio,
    DateTime? currentDate,
    String? cachedGeminiText,
    AiHiddenSignals? hiddenSignals,
    PeriodoObservado? periodoObservado,
    SavingsHealthSnapshot? savingsSnapshot,
    bool isFirstTimeEmpty = false,
  }) {
    final now = currentDate ?? DateTime.now();
    final targetYear = anio ?? now.year;
    final targetMonth = mes ?? now.month;
    final diasEnMes = DateTime(targetYear, targetMonth + 1, 0).day;
    final isPastMonth = targetYear < now.year ||
        (targetYear == now.year && targetMonth < now.month);
    final isCurrentMonth = targetYear == now.year && targetMonth == now.month;
    final diasRestantes = isCurrentMonth
        ? (diasEnMes - now.day).clamp(1, diasEnMes)
        : 1;
    final mesActualNombre = DateFormatter.getMonthName(targetMonth);
    final curatedTip = getCuratedInsightForDate(now);

    final hasValidGeminiTip = isCurrentMonth &&
        cachedGeminiText != null &&
        cachedGeminiText.trim().isNotEmpty &&
        !_hasMalformedPrefix(cachedGeminiText);

    // 1. Caso: Sin gastos registrados en el mes
    if (gastos.isEmpty) {
      if (isFirstTimeEmpty) {
        return const AiDashboardInsight(
          source: 'welcome',
          text:
              '**¡Bienvenido! Llevar tus gastos claros te tomará segundos:**\n'
              '1. Toca **+** abajo para registrar con **foto, voz o texto**.\n'
              '2. Yo calculo el cambio a **tasa BCV** y ordeno tus categorías.\n'
              '3. Cuando quieras, fija arriba tu **presupuesto** para cuidar tu mes.',
        );
      }

      if (now.day <= 5 && presupuestoGeneral > 0 && isCurrentMonth) {
        return AiDashboardInsight(
          source: 'welcome',
          text:
              '¡Nuevo mes! Tu presupuesto de **$mesActualNombre** ya está listo para aplicar lo aprendido el mes pasado.',
        );
      }

      if (isCurrentMonth &&
          (periodoObservado == null || !periodoObservado.esDesconocido)) {
        if (now.day >= 21) {
          return const AiDashboardInsight(
            source: 'welcome',
            text:
                'Registra tus compras de esta semana con el botón **+** y cierra el mes con tus gastos claros.',
          );
        }
        if (now.day >= 11) {
          return const AiDashboardInsight(
            source: 'welcome',
            text:
                'Registra tus compras de estos días con el botón **+** y empieza a ver en qué se te va el dinero.',
          );
        }
      }

      return const AiDashboardInsight(
        source: 'welcome',
        text:
            'Registra tu primera compra con el botón **+** para activar tu comparador de precios, análisis por categoría y consejos personalizados.',
      );
    }

    // 2. Caso: Mes pasado cerrado (solo si tiene presupuesto)
    final hasSavingsGoal = metaAhorro > 0;
    final limiteParaGastar = hasSavingsGoal
        ? (presupuestoGeneral - metaAhorro).clamp(0.0, double.infinity)
        : presupuestoGeneral;

    if (presupuestoGeneral > 0 && isPastMonth) {
      if (totalGastadoMes > limiteParaGastar) {
        final exceso = totalGastadoMes - limiteParaGastar;
        final formattedExceso = CurrencyFormatter.formatAmount(exceso, monedaPresupuesto);
        return AiDashboardInsight(
          source: 'alert',
          text:
              'En $mesActualNombre superaste tu ${hasSavingsGoal ? "límite" : "presupuesto"} por **$formattedExceso**. ¿Revisamos qué compras impulsaron ese desfase?',
        );
      } else if (periodoObservado != null &&
          (periodoObservado.esMesParcial || periodoObservado.esSinCobertura)) {
        final formattedSpent =
            CurrencyFormatter.formatAmount(totalGastadoMes, monedaPresupuesto);
        return AiDashboardInsight(
          source: 'partial_month_closed',
          text:
              'En $mesActualNombre registraste **$formattedSpent** en tus días activos. Como el mes tuvo un registro parcial, el saldo no refleja el mes completo.',
        );
      } else {
        final rem = limiteParaGastar - totalGastadoMes;
        final formattedRem = CurrencyFormatter.formatAmount(rem, monedaPresupuesto);
        return AiDashboardInsight(
          source: 'alert',
          text:
              '¡Mes cerrado con éxito! En $mesActualNombre te sobraron **$formattedRem** de tu ${hasSavingsGoal ? "límite" : "presupuesto"}.',
        );
      }
    }

    // 3. Caso: Excedido en el mes actual (alerta crítica prioritaria)
    if (presupuestoGeneral > 0 && totalGastadoMes > limiteParaGastar) {
      final exceso = totalGastadoMes - limiteParaGastar;
      final formattedExceso = CurrencyFormatter.formatAmount(exceso, monedaPresupuesto);
      if (hasSavingsGoal) {
        final formattedMeta = CurrencyFormatter.formatAmount(metaAhorro, monedaPresupuesto);
        return AiDashboardInsight(
          source: 'alert',
          text:
              'Superaste tu límite por **$formattedExceso**. Tu meta de ahorro de **$formattedMeta** está comprometida. ¿Vemos en qué categorías puedes ajustar?',
        );
      } else {
        return AiDashboardInsight(
          source: 'alert',
          text:
              'Superaste tu presupuesto por **$formattedExceso**. ¿Vemos qué categorías tienen mayor desvío esta semana?',
        );
      }
    }

    // 4. Caso: Meta de ahorro en riesgo por ritmo proyectado (una sola fuente de verdad)
    if (presupuestoGeneral > 0 && hasSavingsGoal) {
      final bool puedeEvaluarRiesgoProyectado =
          periodoObservado == null || periodoObservado.proyeccionConfiable;
      if (puedeEvaluarRiesgoProyectado) {
        final effectiveSnapshot = savingsSnapshot ??
            SavingsHealthCalculator.calculate(
              presupuestoGeneral: presupuestoGeneral,
              metaAhorro: metaAhorro,
              gastoAcumulado: totalGastadoMes,
              diaActual: now.day,
              diasTotalesMes: diasEnMes,
              moneda: monedaPresupuesto,
              periodoObservado: periodoObservado,
            );

        if (effectiveSnapshot.status == SavingsGoalStatus.enRiesgo &&
            effectiveSnapshot.proyeccionConfiable) {
          final formattedProy = CurrencyFormatter.formatAmount(
            effectiveSnapshot.gastoProyectadoFinDeMes,
            effectiveSnapshot.moneda,
          );
          final formattedMeta = CurrencyFormatter.formatAmount(
            effectiveSnapshot.metaAhorro,
            effectiveSnapshot.moneda,
          );
          return AiDashboardInsight(
            source: 'alert',
            text:
                'A tu ritmo actual proyectas cerrar en **$formattedProy**, lo que comprometería tu meta de **$formattedMeta**. ¿Revisamos dónde moderar el gasto esta semana?',
          );
        }
      }
    }

    // 5. Prioridad principal en operación normal: Consejo de Gemini en caché (basado en las 4 señales ocultas)
    if (hasValidGeminiTip) {
      return AiDashboardInsight(
        source: 'gemini',
        text: cachedGeminiText.trim(),
      );
    }

    // 6. Respaldo inteligente local: hallazgo real calculado desde las 4 señales ocultas o presupuesto de categoría
    final localSmart = _buildLocalSmartInsight(
      signals: hiddenSignals,
      totalesPorCategoria: totalesPorCategoria,
      presupuestosPorCategoria: presupuestosPorCategoria,
      monedaPresupuesto: monedaPresupuesto,
    );
    if (localSmart != null) {
      return localSmart;
    }

    // 7. Sin presupuesto mensual definido (y sin hallazgo oculto aún)
    if (presupuestoGeneral <= 0) {
      return const AiDashboardInsight(
        source: 'budget_prompt',
        text:
            'Define un **presupuesto mensual** y podré calcular tu ritmo diario ideal y alertarte antes de que alguna categoría se desvíe.',
      );
    }

    // 8. Usuario con presupuesto saludable y poco historial aún: alterna ritmo diario limpio y consejos de valor.
    // En meses parciales o sin observación completa no se sugiere un ritmo diario basado en saldo incompleto.
    final bool puedeSugerirRitmoDiario =
        periodoObservado == null || periodoObservado.esNormal;
    final dayOfYear = _dayOfYearUtc(now);
    if (puedeSugerirRitmoDiario && dayOfYear.isOdd) {
      final disponible = limiteParaGastar - totalGastadoMes;
      final ritmoDiario = disponible / diasRestantes;
      final formattedRitmo = CurrencyFormatter.formatAmount(ritmoDiario, monedaPresupuesto);
      final diasTexto = diasRestantes == 1
          ? 'el **día restante**'
          : 'los **$diasRestantes días** restantes';
      return AiDashboardInsight(
        source: 'daily_pace',
        text:
            'Puedes gastar hasta **$formattedRitmo/día** durante $diasTexto sin salirte de tu plan mensual.',
      );
    }

    return curatedTip;
  }

  /// Cuenta cuántas compras distintas incluyen cada categoría (respetando prorrateo por ítems).
  static Map<String, int> _countPurchasesByCategory(List<GastoModel> gastos) {
    final counts = <String, int>{};
    for (final g in gastos) {
      final catsInExpense = <String>{};
      final nonTaxItems = g.items
          .where((it) => !DatabaseHelper.isTaxItem(it.descripcion) && it.total > 0)
          .toList();
      if (nonTaxItems.isNotEmpty) {
        for (final it in nonTaxItems) {
          final cat = it.categoria.trim().isNotEmpty ? it.categoria.trim() : g.categoria.trim();
          if (cat.isNotEmpty) catsInExpense.add(cat);
        }
      } else if (g.categoria.trim().isNotEmpty) {
        catsInExpense.add(g.categoria.trim());
      }
      for (final cat in catsInExpense) {
        counts[cat] = (counts[cat] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Normaliza el nombre de categoría para construir IDs estables en `menu_candidatos`.
  static String _slugifyCategory(String cat) {
    return cat
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  /// Calcula la variación de la tasa BCV USD observada localmente en las compras
  /// del mes (solo compras en VES o USD, excluyendo EUR para no mezclar divisas).
  static Map<String, dynamic>? computeBcvRateShift(List<GastoModel> gastos) {
    final Map<String, List<double>> ratesByDate = {};
    for (final g in gastos) {
      final mon = g.moneda.trim().toUpperCase();
      if (mon != 'VES' && mon != 'USD') continue;
      if (g.tasaCambio <= 1.0) continue;
      if (g.fecha.length < 10) continue;
      final isoDay = g.fecha.substring(0, 10);
      if (DateTime.tryParse(isoDay) == null) continue;
      ratesByDate.putIfAbsent(isoDay, () => <double>[]).add(g.tasaCambio);
    }

    if (ratesByDate.length < 2) return null;
    final sortedDays = ratesByDate.keys.toList()..sort();
    final firstDay = sortedDays.first;
    final lastDay = sortedDays.last;
    final firstDt = DateTime.parse(firstDay);
    final lastDt = DateTime.parse(lastDay);
    if (lastDt.difference(firstDt).inDays < 5) return null;

    double avg(List<double> values) =>
        values.reduce((a, b) => a + b) / values.length;

    final firstRate = avg(ratesByDate[firstDay]!);
    final lastRate = avg(ratesByDate[lastDay]!);
    if (firstRate <= 0) return null;

    final pct = ((lastRate - firstRate) / firstRate) * 100.0;
    if (pct.abs() < 4.0) return null;

    return {
      'tasa_inicial_bs': double.parse(firstRate.toStringAsFixed(2)),
      'fecha_inicial': firstDay,
      'tasa_reciente_bs': double.parse(lastRate.toStringAsFixed(2)),
      'fecha_reciente': lastDay,
      'variacion_pct': double.parse(pct.toStringAsFixed(1)),
      'fuente': 'tasa_bcv_registrada_en_tus_compras',
    };
  }

  /// Construye el menú verificado de candidatos con `id` canónico para que Gemini
  /// razone y elija un único hallazgo sin inventar señales ni celebrar bajas en Salud.
  static List<Map<String, dynamic>> buildCandidateMenu({
    required List<GastoModel> gastos,
    required List<Map<String, dynamic>> topComercios,
    required List<Map<String, dynamic>> topProductos,
    AiHiddenSignals? hiddenSignals,
    List<String> unusedDiscoveryIds = const [],
    bool allowDiscovery = false,
  }) {
    final List<Map<String, dynamic>> menu = [];

    if (hiddenSignals != null) {
      for (int i = 0; i < hiddenSignals.priceFindings.length && i < 2; i++) {
        menu.add({
          'id': 'price_diff_$i',
          'tipo': 'diferencia_precio',
          'datos': hiddenSignals.priceFindings[i],
        });
      }

      if (hiddenSignals.antExpenses != null) {
        menu.add({
          'id': 'ant_expenses',
          'tipo': 'gastos_hormiga',
          'datos': hiddenSignals.antExpenses,
        });
      }

      final cmp = hiddenSignals.prevMonthComparison;
      if (cmp != null) {
        final rawMovs = cmp['variaciones_categoria'];
        int addedCatMovs = 0;
        if (rawMovs is List) {
          for (final raw in rawMovs) {
            if (addedCatMovs >= 3) break;
            if (raw is! Map) continue;
            final cat = raw['categoria']?.toString() ?? '';
            if (cat.isEmpty) continue;
            final pct = (raw['variacion_pct'] as num?)?.toInt() ?? 0;
            final bool sensitive = isSensitiveCategory(cat);
            final bool episodic = isEpisodicCategory(cat);
            final int curCount = (raw['compras_actual'] as num?)?.toInt() ?? 0;
            final int prevCount = (raw['compras_anterior'] as num?)?.toInt() ?? 0;

            // Salud nunca entra como candidato de baja/ahorro
            if (sensitive && pct < 0) continue;
            // Categorías episódicas que bajaron sin recurrencia no entran como logro de ahorro
            if (episodic && pct < 0 && (curCount < 2 || prevCount < 2)) continue;

            final slug = _slugifyCategory(cat);
            if (slug.isEmpty) continue;
            menu.add({
              'id': 'cat_var_$slug',
              'tipo': sensitive
                  ? 'variacion_sensible_neutra'
                  : (episodic
                      ? 'variacion_categoria_episodica'
                      : 'variacion_categoria_recurrente'),
              'mes_anterior': cmp['mes_anterior'],
              'dia_corte': cmp['dia_corte'],
              'datos': Map<String, dynamic>.from(raw),
            });
            addedCatMovs++;
          }
        }

        final totalDelta = (cmp['variacion_total_pct'] as num?)?.toInt();
        if (totalDelta != null && totalDelta.abs() >= 15) {
          menu.add({
            'id': 'month_comparison_total',
            'tipo': 'comparativa_total_mes',
            'datos': {
              'mes_anterior': cmp['mes_anterior'],
              'dia_corte': cmp['dia_corte'],
              'actual_a_la_fecha_usd': cmp['actual_a_la_fecha_usd'],
              'anterior_a_la_fecha_usd': cmp['anterior_a_la_fecha_usd'],
              'variacion_total_pct': totalDelta,
            },
          });
        }
      }
    }

    final bcvShift = computeBcvRateShift(gastos);
    if (bcvShift != null) {
      menu.add({
        'id': 'bcv_rate_shift',
        'tipo': 'variacion_tasa_bcv_compras',
        'datos': bcvShift,
      });
    }

    if (topComercios.isNotEmpty) {
      final firstCom = topComercios.first;
      final visitas = (firstCom['visitas'] as num?)?.toInt() ??
          (firstCom['compras'] as num?)?.toInt() ??
          0;
      if (visitas >= 2 || topComercios.length == 1) {
        menu.add({
          'id': 'top_commerce',
          'tipo': 'concentracion_comercio',
          'datos': firstCom,
        });
      }
    }

    if (topProductos.isNotEmpty) {
      menu.add({
        'id': 'top_product',
        'tipo': 'producto_frecuente',
        'datos': topProductos.first,
      });
    }

    if (allowDiscovery && unusedDiscoveryIds.isNotEmpty) {
      int addedDiscovery = 0;
      for (final id in unusedDiscoveryIds) {
        if (addedDiscovery >= 2) break;
        final candidate = FeatureDiscoveryService.buildDiscoveryCandidate(id);
        if (candidate != null) {
          menu.add(candidate);
          addedDiscovery++;
        }
      }
    }

    return menu;
  }

  /// Construye el contexto compacto y rico en señales ocultas (sin IVA) que se envía a Gemini.
  static Map<String, dynamic> buildCompactContextForGemini({
    required List<GastoModel> gastos,
    required double totalMesUsd,
    required double presupuestoUsd,
    required double metaAhorroUsd,
    required String monedaLente,
    required DateTime now,
    AiHiddenSignals? hiddenSignals,
    List<Map<String, String>> recentHistory = const [],
    List<String> unusedDiscoveryIds = const [],
    bool allowDiscovery = false,
  }) {
    final vetNow = ChatContextBuilder.resolveVenezuelaDate(currentDate: now);
    final diasEnMes = DateTime(vetNow.year, vetNow.month + 1, 0).day;
    final Map<String, double> totalesCat =
        ChatContextBuilder.buildCategoryTotalsUsd(gastos);

    final topComercios = ChatContextBuilder.buildTopComercios(gastos, limit: 3);
    final topProductos = ChatContextBuilder.buildTopProducts(
      gastos,
      limit: 5,
      includeQuantity: false,
    );

    final menuCandidatos = buildCandidateMenu(
      gastos: gastos,
      topComercios: topComercios,
      topProductos: topProductos,
      hiddenSignals: hiddenSignals,
      unusedDiscoveryIds: unusedDiscoveryIds,
      allowDiscovery: allowDiscovery,
    );

    final ritmoMes = <String, dynamic>{
      'dia_del_mes': vetNow.day,
      'dias_en_mes': diasEnMes,
      'tiene_presupuesto': presupuestoUsd > 0,
      'tiene_meta_ahorro': metaAhorroUsd > 0,
      if (presupuestoUsd > 0)
        'pct_presupuesto_usado': ((totalMesUsd / presupuestoUsd) * 100).round(),
    };

    final contextMap = <String, dynamic>{
      'fecha_hoy': ChatContextBuilder.formatIsoDate(vetNow),
      'moneda_principal': monedaLente,
      'cantidad_compras_mes': gastos.length,
      'ritmo_mes': ritmoMes,
      'totales_categoria_usd': totalesCat.map(
        (k, v) => MapEntry(k, double.parse(v.toStringAsFixed(2))),
      ),
      'top_comercios': topComercios,
      'top_productos_sin_iva': topProductos,
      'menu_candidatos': menuCandidatos,
      if (recentHistory.isNotEmpty) 'ultimos_consejos': recentHistory,
    };

    if (hiddenSignals != null && hiddenSignals.hasAnySignal) {
      contextMap.addAll(hiddenSignals.toJson());
    }

    return contextMap;
  }

  /// Limpia marcadores Markdown (`**negrita**` y `*cursiva*`) para copiar texto limpio al portapapeles.
  static String stripMarkdownForCopy(String text) {
    return text
        .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'\*(?!\s)(.+?)(?<!\s)\*', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAll('**', '')
        .trim();
  }

  static bool _hasMalformedPrefix(String text) {
    final lower = text.trim().toLowerCase();
    return lower.startsWith('consejo corto:') ||
        lower.startsWith('**consejo corto') ||
        lower.startsWith('consejo:') ||
        lower.startsWith('**consejo:') ||
        lower.contains('en lugar de usdt') ||
        lower.contains('tasa bcv en lugar de');
  }

  /// Guarda defensiva secundaria para evitar consejos que celebren caídas en Salud
  /// o recomienden recortar gastos médicos/farmacia.
  static bool _violatesHealthSensitivity(String text) {
    final lower = text.toLowerCase();
    final mentionsHealth = RegExp(
      r'\b(salud|farmacia|medicinas?|medicamentos?|consultas?\s+m[eé]dicas?)\b',
    ).hasMatch(lower);
    if (!mentionsHealth) return false;

    final praisesOrCuts = RegExp(
      r'(lograste\s+reducir|has\s+logrado\s+reducir|buen\s+ritmo\s+en\s+\*{0,2}salud|ahorraste\s+en\s+\*{0,2}salud|recortar?\s+.*(salud|farmacia|medicina)|evita\s+gastar\s+.*(salud|farmacia|medicina))',
    ).hasMatch(lower);
    return praisesOrCuts;
  }

  /// Parsea y valida de forma estructurada la respuesta JSON de `insight_inicio`.
  /// Si el JSON incluye `candidato_id`, exige que exista en [allowedCandidateIds]
  /// (o tenga prefijo `ve_` para contexto venezolano inyectado por el Worker).
  static ParsedDashboardInsight? parseStrictDashboardInsightDetailed(
    String rawText, {
    Set<String>? allowedCandidateIds,
    bool requireCandidateId = false,
  }) {
    final trimmedRaw = rawText.trim();
    if (trimmedRaw.isEmpty) return null;

    final cleaned = trimmedRaw
        .replaceFirst(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
        .replaceFirst(RegExp(r'\s*```$', multiLine: true), '')
        .trim();

    final firstBrace = cleaned.indexOf('{');
    final lastBrace = cleaned.lastIndexOf('}');
    if (firstBrace == -1 || lastBrace == -1 || lastBrace <= firstBrace) {
      debugPrint('AiInsightService: Respuesta descartada por no ser JSON estructurado.');
      return null;
    }

    final candidateJson = cleaned.substring(firstBrace, lastBrace + 1);
    try {
      final decoded = jsonDecode(candidateJson);
      if (decoded is Map) {
        final rawConsejo = (decoded['consejo'] ?? decoded['resumen'] ?? '').toString();
        final normalized = rawConsejo.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (normalized.length < 20 ||
            _hasMalformedPrefix(normalized) ||
            _violatesHealthSensitivity(normalized)) {
          debugPrint('AiInsightService: Consejo JSON descartado por prefijo/sensibilidad inválida o demasiado corto.');
          return null;
        }

        final bool hasCandidateKey = decoded.containsKey('candidato_id');
        final String? candidateId = hasCandidateKey
            ? decoded['candidato_id']?.toString().trim()
            : null;

        if (requireCandidateId && (candidateId == null || candidateId.isEmpty)) {
          debugPrint('AiInsightService: Consejo JSON descartado por faltar candidato_id requerido.');
          return null;
        }

        if (hasCandidateKey) {
          if (candidateId == null || candidateId.isEmpty) {
            debugPrint('AiInsightService: Consejo JSON descartado por candidato_id vacío.');
            return null;
          }
          if (allowedCandidateIds != null &&
              allowedCandidateIds.isNotEmpty &&
              !allowedCandidateIds.contains(candidateId) &&
              !candidateId.startsWith('ve_')) {
            debugPrint('AiInsightService: Consejo JSON descartado por candidato_id fuera de menú ($candidateId).');
            return null;
          }
        }

        return ParsedDashboardInsight(
          consejo: normalized,
          candidateId: (candidateId != null && candidateId.isNotEmpty) ? candidateId : null,
        );
      }
    } catch (e) {
      debugPrint('AiInsightService: JSON inválido en insight_inicio, respuesta descartada: $e');
    }
    return null;
  }

  /// Parsea de forma ESTRICTA la respuesta JSON de `insight_inicio` devolviendo solo el texto.
  static String? parseStrictDashboardInsight(
    String rawText, {
    Set<String>? allowedCandidateIds,
    bool requireCandidateId = false,
  }) {
    return parseStrictDashboardInsightDetailed(
      rawText,
      allowedCandidateIds: allowedCandidateIds,
      requireCandidateId: requireCandidateId,
    )?.consejo;
  }

  static List<Map<String, String>> _loadRecentHistory(SharedPreferences prefs) {
    final raw = prefs.getString(prefRecentHistoryKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final result = <Map<String, String>>[];
        for (final entry in decoded) {
          if (entry is Map) {
            final id = entry['id']?.toString().trim() ?? '';
            final resumen = entry['resumen']?.toString().trim() ?? '';
            if (resumen.isNotEmpty) {
              result.add({
                if (id.isNotEmpty) 'id': id,
                'resumen': resumen,
              });
            }
          }
        }
        return result.take(maxRecentHistoryEntries).toList();
      }
    } catch (e) {
      debugPrint('AiInsightService: Historial reciente de consejos corrupto, omitiendo: $e');
    }
    return const [];
  }

  static Future<void> _appendRecentHistory(
    SharedPreferences prefs, {
    required String consejo,
    String? candidateId,
  }) async {
    try {
      final existing = List<Map<String, String>>.from(_loadRecentHistory(prefs));
      final cleanSummary = stripMarkdownForCopy(consejo);
      final compactSummary = cleanSummary.length > 90
          ? '${cleanSummary.substring(0, 87).trim()}...'
          : cleanSummary;
      existing.insert(0, {
        if (candidateId != null && candidateId.isNotEmpty) 'id': candidateId,
        'resumen': compactSummary,
      });
      final trimmed = existing.take(maxRecentHistoryEntries).toList();
      await prefs.setString(prefRecentHistoryKey, jsonEncode(trimmed));
    } catch (e) {
      debugPrint('AiInsightService: Error guardando historial reciente de consejos: $e');
    }
  }

  static Future<void> _purgeLegacyCache(SharedPreferences prefs) async {
    for (final key in _legacyKeys) {
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
    }
  }

  /// Limpia únicamente el contenido cacheado del consejo preservando los
  /// contadores de cuota diaria (`prefLastFetchDateKey` y `prefFetchCountKey`).
  static Future<void> _clearCachedInsightContent(SharedPreferences prefs) async {
    if (prefs.containsKey(prefTextKey)) {
      await prefs.remove(prefTextKey);
    }
    if (prefs.containsKey(prefSignatureKey)) {
      await prefs.remove(prefSignatureKey);
    }
    if (prefs.containsKey(prefYearMonthKey)) {
      await prefs.remove(prefYearMonthKey);
    }
    if (prefs.containsKey(prefCachedDateKey)) {
      await prefs.remove(prefCachedDateKey);
    }
    if (prefs.containsKey(prefCandidateIdKey)) {
      await prefs.remove(prefCandidateIdKey);
    }
  }

  /// Sincroniza el contador de cuota en memoria con el persistido para `todayIso`.
  /// Migra con `?? 1` a usuarios que ya hicieron su llamada hoy antes de `prefFetchCountKey`.
  static void _syncQuotaCountersForDay(SharedPreferences prefs, String todayIso) {
    final sameDayPrefs = prefs.getString(prefLastFetchDateKey) == todayIso;
    final persistedCount = sameDayPrefs ? (prefs.getInt(prefFetchCountKey) ?? 1) : 0;
    if (_quotaDayIso != todayIso) {
      _quotaDayIso = todayIso;
      _completedTodayCount = persistedCount;
      _inFlightReservations = 0;
    } else if (persistedCount > _completedTodayCount) {
      _completedTodayCount = persistedCount;
    }
  }

  /// Lee el consejo de Gemini cacheado en `SharedPreferences` (v3) solo si
  /// coincide exactamente con el mes, la firma canónica de gastos y la fecha del día.
  /// Si existe caché obsoleta para el mes indicado, la purga preservando la cuota diaria.
  static Future<String?> getCachedGeminiInsight({
    required int year,
    required int month,
    required String expectedSignature,
    DateTime? currentDate,
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      await _purgeLegacyCache(prefs);

      final now = currentDate ?? DateTime.now();
      final todayIso = now.toIso8601String().substring(0, 10);
      final tokenKey = '${todayIso}_$expectedSignature';
      if (year == now.year &&
          month == now.month &&
          _inFlightTokens.isNotEmpty &&
          !_inFlightTokens.containsKey(tokenKey)) {
        _latestFetchEpoch++;
      }

      final cachedYm = prefs.getString(prefYearMonthKey);
      if (cachedYm != '${year}_$month') return null;

      final cachedSignature = prefs.getString(prefSignatureKey);
      final cachedDate = prefs.getString(prefCachedDateKey) ?? prefs.getString(prefLastFetchDateKey);

      if (cachedSignature != expectedSignature || cachedDate != todayIso) {
        await _clearCachedInsightContent(prefs);
        return null;
      }

      final text = prefs.getString(prefTextKey);
      if (text != null && text.trim().isNotEmpty && !_hasMalformedPrefix(text)) {
        return text.trim();
      }
      await _clearCachedInsightContent(prefs);
    } catch (e) {
      debugPrint('AiInsightService: Error leyendo caché v3 de consejo IA: $e');
    }
    return null;
  }

  /// Devuelve el `candidato_id` del consejo cacheado en `v4` solo si el caché es vigente.
  static Future<String?> getCachedGeminiCandidateId({
    required int year,
    required int month,
    required String expectedSignature,
    DateTime? currentDate,
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final now = currentDate ?? DateTime.now();
      final todayIso = now.toIso8601String().substring(0, 10);
      if (prefs.getString(prefYearMonthKey) != '${year}_$month') return null;
      if (prefs.getString(prefSignatureKey) != expectedSignature) return null;
      if (prefs.getString(prefCachedDateKey) != todayIso) return null;
      final id = prefs.getString(prefCandidateIdKey)?.trim();
      return (id != null && id.isNotEmpty) ? id : null;
    } catch (e) {
      debugPrint('AiInsightService: Error leyendo candidato_id cacheado: $e');
      return null;
    }
  }

  /// Verifica si corresponde generar un nuevo consejo personalizado con Gemini en segundo plano
  /// (frescura diaria por fecha local, validez estricta por firma canónica, tope independiente
  /// de `maxDailyBackgroundGeminiCalls` llamadas/día y mínimo `minExpensesForBackgroundGemini` gastos,
  /// o `minExpensesForNewUserGemini` con tope 1/día cuando hay descubrimiento elegible).
  static Future<String?> refreshBackgroundInsightIfNeeded({
    required List<GastoModel> gastos,
    required int selectedYear,
    required int selectedMonth,
    required double totalMesUsd,
    required double presupuestoUsd,
    required double metaAhorroUsd,
    String monedaLente = 'USD',
    AiHiddenSignals? hiddenSignals,
    DateTime? currentDate,
    GeminiService? geminiService,
    SharedPreferences? prefsInstance,
    List<String> unusedDiscoveryIds = const [],
    bool allowDiscovery = false,
    String featureMask = '',
  }) async {
    final now = currentDate ?? DateTime.now();
    final isCurrentMonth = selectedYear == now.year && selectedMonth == now.month;
    if (!isCurrentMonth) return null;

    SharedPreferences prefs;
    try {
      prefs = prefsInstance ?? await SharedPreferences.getInstance();
      await _purgeLegacyCache(prefs);
    } catch (e) {
      debugPrint('AiInsightService: SharedPreferences no disponible: $e');
      return null;
    }

    final todayIso = now.toIso8601String().substring(0, 10);
    final rawExpenseSig = buildExpenseSignature(
      year: selectedYear,
      month: selectedMonth,
      gastos: gastos,
      totalMesUsd: totalMesUsd,
    );
    final currentSignature = buildContextSignature(
      expenseSignature: rawExpenseSig,
      featureMask: featureMask,
    );

    final bool isNewUserDiscoveryEligible = gastos.length >= minExpensesForNewUserGemini &&
        gastos.length < minExpensesForBackgroundGemini &&
        allowDiscovery &&
        unusedDiscoveryIds.isNotEmpty;

    if (gastos.length < minExpensesForBackgroundGemini && !isNewUserDiscoveryEligible) {
      _latestFetchEpoch++;
      await _clearCachedInsightContent(prefs);
      return null;
    }

    final cached = await getCachedGeminiInsight(
      year: selectedYear,
      month: selectedMonth,
      expectedSignature: currentSignature,
      currentDate: now,
      prefsInstance: prefs,
    );

    if (cached != null) {
      return cached;
    }

    // En tests de widgets donde no se inyecta un GeminiService explícito ni hay Firebase inicializado,
    // no realizar llamadas HTTP reales.
    if (geminiService == null && Firebase.apps.isEmpty) {
      return null;
    }

    // Punto síncrono (cero awaits entre chequeo de cuota/duplicados y reserva del cupo)
    _syncQuotaCountersForDay(prefs, todayIso);
    final String tokenKey = '${todayIso}_$currentSignature';

    if (_inFlightTokens.containsKey(tokenKey)) {
      return null;
    }

    final int effectiveDailyCap =
        isNewUserDiscoveryEligible ? 1 : maxDailyBackgroundGeminiCalls;
    if (_completedTodayCount + _inFlightReservations >= effectiveDailyCap) {
      _latestFetchEpoch++;
      return null;
    }

    _inFlightReservations++;
    bool reservationActive = true;
    final Object fetchToken = Object();
    _inFlightTokens[tokenKey] = fetchToken;
    final int fetchEpoch = ++_latestFetchEpoch;
    GeminiService? ownedService;

    try {
      final service = geminiService ?? (ownedService = GeminiService());
      final recentHistory = _loadRecentHistory(prefs);
      final contextData = buildCompactContextForGemini(
        gastos: gastos,
        totalMesUsd: totalMesUsd,
        presupuestoUsd: presupuestoUsd,
        metaAhorroUsd: metaAhorroUsd,
        monedaLente: monedaLente,
        now: now,
        hiddenSignals: hiddenSignals,
        recentHistory: recentHistory,
        unusedDiscoveryIds: unusedDiscoveryIds,
        allowDiscovery: allowDiscovery,
      );

      final Set<String> allowedCandidateIds = <String>{};
      final rawMenu = contextData['menu_candidatos'];
      if (rawMenu is List) {
        for (final item in rawMenu) {
          if (item is Map) {
            final id = item['id']?.toString().trim() ?? '';
            if (id.isNotEmpty) allowedCandidateIds.add(id);
          }
        }
      }

      final responseMap = await service.chatWithAnalyst(
        messages: const [
          {
            'role': 'user',
            'text': 'Elige el candidato más útil de hoy en menu_candidatos y responde en JSON.',
          },
        ],
        contextData: contextData,
        modo: 'insight_inicio',
      );

      // Todo intento completado en el servidor consume cupo (incluido JSON inválido)
      if (reservationActive) {
        reservationActive = false;
        if (_quotaDayIso == todayIso) {
          if (_inFlightReservations > 0) _inFlightReservations--;
          _completedTodayCount++;
        }
      }
      final String? persistedDateBefore = prefs.getString(prefLastFetchDateKey);
      final bool newerDayAlreadyPersisted =
          persistedDateBefore != null && persistedDateBefore.compareTo(todayIso) > 0;
      if (!newerDayAlreadyPersisted &&
          (_quotaDayIso == todayIso || _quotaDayIso == null)) {
        final int countToWrite = _quotaDayIso == todayIso ? _completedTodayCount : 1;
        if (persistedDateBefore != todayIso) {
          await prefs.setInt(prefFetchCountKey, countToWrite);
          await prefs.setString(prefLastFetchDateKey, todayIso);
        } else {
          final int persistedCountNow = prefs.getInt(prefFetchCountKey) ?? 0;
          if (countToWrite > persistedCountNow) {
            await prefs.setInt(prefFetchCountKey, countToWrite);
          }
        }
        if (_quotaDayIso == todayIso &&
            prefs.getString(prefLastFetchDateKey) == todayIso) {
          final int latestPersisted = prefs.getInt(prefFetchCountKey) ?? 0;
          if (_completedTodayCount > latestPersisted) {
            await prefs.setInt(prefFetchCountKey, _completedTodayCount);
          }
        }
      }

      final rawText = (responseMap['text'] ?? '').toString().trim();
      final parsed = parseStrictDashboardInsightDetailed(
        rawText,
        allowedCandidateIds: allowedCandidateIds,
      );
      final consejo = parsed?.consejo;

      if (consejo != null && consejo.isNotEmpty && fetchEpoch == _latestFetchEpoch) {
        await prefs.setString(prefSignatureKey, currentSignature);
        await prefs.setString(prefYearMonthKey, '${selectedYear}_$selectedMonth');
        await prefs.setString(prefCachedDateKey, todayIso);
        if (fetchEpoch != _latestFetchEpoch) {
          if (prefs.getString(prefSignatureKey) == currentSignature &&
              prefs.getString(prefCachedDateKey) == todayIso) {
            await _clearCachedInsightContent(prefs);
          }
          return null;
        }
        await prefs.setString(prefTextKey, consejo);
        if (parsed?.candidateId != null && parsed!.candidateId!.isNotEmpty) {
          await prefs.setString(prefCandidateIdKey, parsed.candidateId!);
        } else if (prefs.containsKey(prefCandidateIdKey)) {
          await prefs.remove(prefCandidateIdKey);
        }
        if (fetchEpoch != _latestFetchEpoch) {
          if (prefs.getString(prefSignatureKey) == currentSignature &&
              prefs.getString(prefCachedDateKey) == todayIso) {
            await _clearCachedInsightContent(prefs);
          }
          return null;
        }
        await _appendRecentHistory(
          prefs,
          consejo: consejo,
          candidateId: parsed?.candidateId,
        );
        if (FeatureDiscoveryService.isDiscoveryCandidateId(parsed?.candidateId)) {
          await FeatureDiscoveryService.markDiscoveryShown(
            currentDate: now,
            prefsInstance: prefs,
          );
        }
        return consejo;
      }
    } catch (e) {
      debugPrint('AiInsightService: Generación en 2.º plano omitida: $e');
    } finally {
      ownedService?.close();
      if (reservationActive && _quotaDayIso == todayIso && _inFlightReservations > 0) {
        _inFlightReservations--;
      }
      if (identical(_inFlightTokens[tokenKey], fetchToken)) {
        _inFlightTokens.remove(tokenKey);
      }
    }

    return null;
  }
}
