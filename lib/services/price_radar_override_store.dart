import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/radar/price_radar_models.dart';

/// Persistencia local versionada de ajustes manuales de medida en RADAR-02.
///
/// Vive exclusivamente en `SharedPreferences` (`radar_measure_overrides_v1`),
/// sin migrar SQLite ni Firestore. En v1 no se exporta en respaldo `.zip`
/// ni se sincroniza con el Panel Web.
class PriceRadarOverrideStore {
  static const String prefsKey = 'radar_measure_overrides_v1';

  const PriceRadarOverrideStore();

  Future<Map<String, RadarMeasureOverride>> loadOverrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) return const {};

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};

      final result = <String, RadarMeasureOverride>{};
      decoded.forEach((key, value) {
        if (key is! String || key.trim().isEmpty) return;
        final parsed = RadarMeasureOverride.fromJson(value);
        if (parsed != null) {
          result[key] = parsed;
        }
      });
      return result;
    } catch (e, stackTrace) {
      debugPrint('Error en PriceRadarOverrideStore.loadOverrides: $e\n$stackTrace');
      return const {};
    }
  }

  Future<Map<String, RadarMeasureOverride>> saveOverride(
    String baseKey,
    RadarMeasureOverride? override,
  ) async {
    final normalizedKey = baseKey.trim();
    final current = Map<String, RadarMeasureOverride>.from(await loadOverrides());
    if (normalizedKey.isEmpty) return current;

    if (override == null) {
      current.remove(normalizedKey);
    } else {
      current[normalizedKey] = override;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        current.map((k, v) => MapEntry(k, v.toJson())),
      );
      await prefs.setString(prefsKey, encoded);
    } catch (e, stackTrace) {
      debugPrint('Error en PriceRadarOverrideStore.saveOverride: $e\n$stackTrace');
    }
    return current;
  }
}
