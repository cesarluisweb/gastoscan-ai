import '../../core/constants/app_constants.dart';
import '../monetary/rate_market.dart';
import '../monetary/rate_quote_input.dart';

/// Tasas manuales ingresadas por el usuario (por fila CSV o agrupadas por fecha).
class ManualDateRates {
  final double? usd;
  final double? eur;
  final double? usdt;

  const ManualDateRates({this.usd, this.eur, this.usdt});

  bool get isEmpty => usd == null && eur == null && usdt == null;

  ManualDateRates mergeWith(ManualDateRates? other) {
    if (other == null) return this;
    return ManualDateRates(
      usd: other.usd ?? usd,
      eur: other.eur ?? eur,
      usdt: other.usdt ?? usdt,
    );
  }
}

/// Resultado de resolver las 3 cotizaciones obligatorias (`USD`, `EUR`, `USDT`) para una fecha.
class DateRatesResolution {
  final String fechaIso;
  final RateQuoteInput? usdQuote;
  final RateQuoteInput? eurQuote;
  final RateQuoteInput? usdtQuote;
  final Set<RateMarket> missingMarkets;
  final bool usesReferenceRate;

  const DateRatesResolution({
    required this.fechaIso,
    required this.usdQuote,
    required this.eurQuote,
    required this.usdtQuote,
    required this.missingMarkets,
    required this.usesReferenceRate,
  });

  bool get hasAllThreeRates =>
      usdQuote != null && eurQuote != null && usdtQuote != null && missingMarkets.isEmpty;

  bool get isReadyForTuple {
    if (!hasAllThreeRates) return false;
    return usdQuote!.validateFor(
              expectedMarket: RateMarket.usdOficial,
              fechaGasto: fechaIso,
            ) ==
            null &&
        eurQuote!.validateFor(
              expectedMarket: RateMarket.eurOficial,
              fechaGasto: fechaIso,
            ) ==
            null &&
        usdtQuote!.validateFor(
              expectedMarket: RateMarket.usdtP2p,
              fechaGasto: fechaIso,
            ) ==
            null;
  }

  /// Indica que las 3 tasas existen, pero al menos una es referencia (fin de semana/feriado)
  /// y requiere confirmación explícita del usuario.
  bool get needsReferenceConfirmation =>
      hasAllThreeRates && usesReferenceRate && !isReadyForTuple;
}

class _RateSeriesPoint {
  final String fecha;
  final double valor;

  const _RateSeriesPoint(this.fecha, this.valor);
}

/// Libro puro de tasas históricas (`USD BCV`, `EUR BCV`, `USDT P2P`) para `BACKUP-02`.
///
/// Resuelve miles de filas en memoria sin golpear `SharedPreferences` ni repetir
/// descargas HTTP por fila. Nunca inventa tasas para fechas `< 2023-01-03` ni
/// sustituye una fecha histórica sin dato por la tasa de hoy (D-04 / RM-03).
class HistoricalRateBook {
  final List<_RateSeriesPoint> _usdSeries;
  final List<_RateSeriesPoint> _eurSeries;
  final List<_RateSeriesPoint> _usdtSeries;
  final String? todayIso;
  final double? todayUsd;
  final double? todayEur;
  final double? todayUsdt;

  HistoricalRateBook._({
    required List<_RateSeriesPoint> usdSeries,
    required List<_RateSeriesPoint> eurSeries,
    required List<_RateSeriesPoint> usdtSeries,
    this.todayIso,
    this.todayUsd,
    this.todayEur,
    this.todayUsdt,
  })  : _usdSeries = usdSeries,
        _eurSeries = eurSeries,
        _usdtSeries = usdtSeries;

  factory HistoricalRateBook.fromMaps({
    Map<String, double> usdByDate = const {},
    Map<String, double> eurByDate = const {},
    Map<String, double> usdtByDate = const {},
    String? todayIso,
    double? todayUsd,
    double? todayEur,
    double? todayUsdt,
  }) {
    return HistoricalRateBook._(
      usdSeries: _buildSortedSeries(usdByDate),
      eurSeries: _buildSortedSeries(eurByDate),
      usdtSeries: _buildSortedSeries(usdtByDate),
      todayIso: todayIso,
      todayUsd: isValidMonetaryRate(todayUsd) ? todayUsd : null,
      todayEur: isValidMonetaryRate(todayEur) ? todayEur : null,
      todayUsdt: isValidMonetaryRate(todayUsdt) ? todayUsdt : null,
    );
  }

  /// Construye un mapa `YYYY-MM-DD -> promedio` desde el formato JSON de DolarAPI históricos.
  static Map<String, double> parseDolarApiHistoricalList(List<dynamic> rawList) {
    final result = <String, double>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final fecha = item['fecha']?.toString().trim() ?? '';
      final promedio = item['promedio'];
      if (fecha.length == 10 && isValidMonetaryRate(promedio)) {
        result[fecha] = (promedio as num).toDouble();
      }
    }
    return result;
  }

  static List<_RateSeriesPoint> _buildSortedSeries(Map<String, double> map) {
    final list = <_RateSeriesPoint>[];
    for (final entry in map.entries) {
      if (entry.key.length == 10 &&
          entry.key.compareTo(AppConstants.fechaMinimaHistoricoTasasIso) >= 0 &&
          isValidMonetaryRate(entry.value)) {
        list.add(_RateSeriesPoint(entry.key, entry.value));
      }
    }
    list.sort((a, b) => a.fecha.compareTo(b.fecha));
    return list;
  }

  /// Resuelve las 3 cotizaciones (`USD`, `EUR`, `USDT`) para [fechaIso].
  DateRatesResolution resolveForDate(
    String fechaIso, {
    ManualDateRates? manualRates,
    bool confirmReferenceRates = false,
    bool confirmManualRates = true,
  }) {
    final missing = <RateMarket>{};
    bool usesRef = false;

    final usd = _resolveMarket(
      market: RateMarket.usdOficial,
      fechaIso: fechaIso,
      series: _usdSeries,
      sourceId: RateSourceId.dolarApiUsdOficial,
      endpoint: 'dolarapi:/v1/historicos/dolares/oficial#promedio',
      todayRate: todayUsd,
      manualValue: manualRates?.usd,
      confirmReference: confirmReferenceRates,
      confirmManual: confirmManualRates,
    );
    if (usd == null) {
      missing.add(RateMarket.usdOficial);
    } else if (usd.esReferencia) {
      usesRef = true;
    }

    final eur = _resolveMarket(
      market: RateMarket.eurOficial,
      fechaIso: fechaIso,
      series: _eurSeries,
      sourceId: RateSourceId.dolarApiEurOficial,
      endpoint: 'dolarapi:/v1/historicos/euros/oficial#promedio',
      todayRate: todayEur,
      manualValue: manualRates?.eur,
      confirmReference: confirmReferenceRates,
      confirmManual: confirmManualRates,
    );
    if (eur == null) {
      missing.add(RateMarket.eurOficial);
    } else if (eur.esReferencia) {
      usesRef = true;
    }

    final usdt = _resolveMarket(
      market: RateMarket.usdtP2p,
      fechaIso: fechaIso,
      series: _usdtSeries,
      sourceId: RateSourceId.dolarApiParalelo,
      endpoint: 'dolarapi:/v1/historicos/dolares/paralelo#promedio',
      todayRate: todayUsdt,
      manualValue: manualRates?.usdt,
      confirmReference: confirmReferenceRates,
      confirmManual: confirmManualRates,
    );
    if (usdt == null) {
      missing.add(RateMarket.usdtP2p);
    } else if (usdt.esReferencia) {
      usesRef = true;
    }

    return DateRatesResolution(
      fechaIso: fechaIso,
      usdQuote: usd,
      eurQuote: eur,
      usdtQuote: usdt,
      missingMarkets: missing,
      usesReferenceRate: usesRef,
    );
  }

  RateQuoteInput? _resolveMarket({
    required RateMarket market,
    required String fechaIso,
    required List<_RateSeriesPoint> series,
    required RateSourceId sourceId,
    required String endpoint,
    required double? todayRate,
    required double? manualValue,
    required bool confirmReference,
    required bool confirmManual,
  }) {
    // 1. Tasa manual explícita prevalece sobre la serie descargada
    if (manualValue != null && isValidMonetaryRate(manualValue)) {
      return RateQuoteInput(
        mercado: market,
        sourceId: RateSourceId.manualUsuario,
        endpointOrField: 'manual:import_csv',
        valor: manualValue,
        fechaSolicitada: fechaIso,
        fechaEfectiva: fechaIso,
        esExacta: false,
        esReferencia: false,
        confirmadaPorUsuario: confirmManual,
      );
    }

    // 2. Si es hoy y hay tasa en vivo válida
    if (todayIso != null && fechaIso == todayIso && todayRate != null) {
      return RateQuoteInput(
        mercado: market,
        sourceId: sourceId,
        endpointOrField: 'live:today',
        valor: todayRate,
        fechaSolicitada: fechaIso,
        fechaEfectiva: fechaIso,
        esExacta: true,
        esReferencia: false,
        confirmadaPorUsuario: true,
      );
    }

    // 3. Fechas anteriores al mínimo histórico confiable (2023-01-03) no tienen dato automático
    if (fechaIso.compareTo(AppConstants.fechaMinimaHistoricoTasasIso) < 0) {
      return null;
    }

    if (series.isEmpty) return null;

    // Búsqueda binaria del último punto con point.fecha <= fechaIso
    int lo = 0;
    int hi = series.length - 1;
    int best = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final cmp = series[mid].fecha.compareTo(fechaIso);
      if (cmp <= 0) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }

    if (best < 0) return null;
    final found = series[best];
    final isExact = found.fecha == fechaIso;

    return RateQuoteInput(
      mercado: market,
      sourceId: sourceId,
      endpointOrField: endpoint,
      valor: found.valor,
      fechaSolicitada: fechaIso,
      fechaEfectiva: found.fecha,
      esExacta: isExact,
      esReferencia: !isExact,
      confirmadaPorUsuario: isExact ? true : confirmReference,
    );
  }
}
