import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../domain/backup/historical_rate_book.dart';
import 'exchange_rate_service.dart';

/// Descarga las 3 series históricas oficiales (USD BCV, EUR BCV y paralelo/USDT)
/// una sola vez para alimentar [HistoricalRateBook] sin contaminar `SharedPreferences`.
class HistoricalRateBookLoader {
  static const String _usdHistUrl = 'https://ve.dolarapi.com/v1/historicos/dolares/oficial';
  static const String _eurHistUrl = 'https://ve.dolarapi.com/v1/historicos/euros/oficial';
  static const String _usdtHistUrl = 'https://ve.dolarapi.com/v1/historicos/dolares/paralelo';

  final http.Client? _injectedClient;
  final DateTime Function() _nowProvider;

  const HistoricalRateBookLoader({
    http.Client? client,
    DateTime Function()? nowProvider,
  })  : _injectedClient = client,
        _nowProvider = nowProvider ?? DateTime.now;

  /// Carga en paralelo las 3 series históricas (y tasas de hoy en vivo si [needsTodayLiveRates]).
  /// Si alguna serie falla por red, continúa con las demás para no bloquear fechas que no la usen.
  Future<HistoricalRateBook> load({bool needsTodayLiveRates = false}) async {
    final ownedClient = _injectedClient == null ? http.Client() : null;
    final client = _injectedClient ?? ownedClient!;

    try {
      final results = await Future.wait<Map<String, double>>([
        _fetchSeries(client, _usdHistUrl),
        _fetchSeries(client, _eurHistUrl),
        _fetchSeries(client, _usdtHistUrl),
      ]);

      final now = _nowProvider();
      final todayIso =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      double? todayUsd;
      double? todayEur;
      double? todayUsdt;
      if (needsTodayLiveRates) {
        try {
          final live = await ExchangeRateService.getAllTodayRates(client: client);
          if (live.usdEnVivo) todayUsd = live.usd;
          if (live.eurEnVivo) todayEur = live.eur;
          if (live.usdtEnVivo) todayUsdt = live.usdt;
        } catch (e) {
          debugPrint('HistoricalRateBookLoader: Error cargando tasas en vivo de hoy: $e');
        }
      }

      return HistoricalRateBook.fromMaps(
        usdByDate: results[0],
        eurByDate: results[1],
        usdtByDate: results[2],
        todayIso: todayIso,
        todayUsd: todayUsd,
        todayEur: todayEur,
        todayUsdt: todayUsdt,
      );
    } finally {
      ownedClient?.close();
    }
  }

  Future<Map<String, double>> _fetchSeries(http.Client client, String url) async {
    try {
      final response = await client.get(
        Uri.parse(url),
        headers: const {'User-Agent': 'RindeMas/1.7 (Android; Linux)'},
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List<dynamic>) {
          return HistoricalRateBook.parseDolarApiHistoricalList(decoded);
        }
      }
    } catch (e) {
      debugPrint('HistoricalRateBookLoader: Fallo descargando serie $url: $e');
    }
    return const {};
  }
}
