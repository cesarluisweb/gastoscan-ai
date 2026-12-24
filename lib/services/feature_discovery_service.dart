import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/gasto_model.dart';

/// Registro local ligero (sin migración SQLite) para las 3 funciones de
/// descubrimiento de Fase 2 (`AI-13`): escáner, voz y lista de compras.
class FeatureDiscoveryService {
  static const String idScanner = 'disc_escaner';
  static const String idVoice = 'disc_voz';
  static const String idShoppingList = 'disc_lista_compras';

  static const List<String> allFeatureIds = [
    idScanner,
    idVoice,
    idShoppingList,
  ];

  static const String prefSeededKey = 'feature_discovery_seeded_v1';
  static const String prefLastShownDateKey = 'feature_discovery_last_shown_date_v1';
  static const String _prefUsedPrefix = 'feature_discovery_used_';

  /// Enfriamiento mínimo entre consejos de descubrimiento para evitar spam.
  static const int cooldownDays = 7;

  static bool isDiscoveryCandidateId(String? id) {
    if (id == null) return false;
    return allFeatureIds.contains(id.trim());
  }

  /// Metadatos de candidato enviados a Gemini dentro de `menu_candidatos`.
  static Map<String, dynamic>? buildDiscoveryCandidate(String featureId) {
    switch (featureId) {
      case idScanner:
        return const {
          'id': idScanner,
          'tipo': 'descubrimiento_funcion',
          'datos': {
            'funcion': 'Escanear factura',
            'beneficio': 'Con una foto rápida de la factura guardas cada producto y activas el comparador de precios.',
          },
        };
      case idVoice:
        return const {
          'id': idVoice,
          'tipo': 'descubrimiento_funcion',
          'datos': {
            'funcion': 'Dictar gasto por voz',
            'beneficio': 'Dictar compras pequeñas toma menos de 5 segundos y evita que se olviden al cerrar la semana.',
          },
        };
      case idShoppingList:
        return const {
          'id': idShoppingList,
          'tipo': 'descubrimiento_funcion',
          'datos': {
            'funcion': 'Lista de compras',
            'beneficio': 'Al anotar tu lista en la app, Rinde Más tacha automáticamente cada producto cuando guardas la factura.',
          },
        };
      default:
        return null;
    }
  }

  /// Marca una función como utilizada para no recomendarla de nuevo.
  static Future<void> markUsed(
    String featureId, {
    SharedPreferences? prefsInstance,
  }) async {
    if (!isDiscoveryCandidateId(featureId)) return;
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final key = '$_prefUsedPrefix$featureId';
      if (prefs.getBool(key) != true) {
        await prefs.setBool(key, true);
      }
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error marcando uso de $featureId: $e');
    }
  }

  /// Siembra el estado inicial una sola vez para usuarios existentes (backfill)
  /// evitando sugerir funciones que ya usan o molestar a usuarios veteranos el primer día.
  static Future<void> seedIfNeeded({
    required List<GastoModel> gastos,
    int shoppingItemsCount = 0,
    int? totalHistoricalExpenses,
    DateTime? currentDate,
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      if (prefs.getBool(prefSeededKey) == true) return;

      final bool usedScanner = gastos.any(
        (g) =>
            (g.rutaFotoLocal != null && g.rutaFotoLocal!.trim().isNotEmpty) ||
            (g.ocrText != null && g.ocrText!.trim().isNotEmpty),
      );
      if (usedScanner) {
        await prefs.setBool('$_prefUsedPrefix$idScanner', true);
      }

      if (shoppingItemsCount > 0) {
        await prefs.setBool('$_prefUsedPrefix$idShoppingList', true);
      }

      final int historyCount = totalHistoricalExpenses ?? gastos.length;
      if (historyCount >= 20) {
        // Usuario existente veterano: activa enfriamiento inicial de 7 días
        final now = currentDate ?? DateTime.now();
        final todayIso = now.toIso8601String().substring(0, 10);
        await prefs.setString(prefLastShownDateKey, todayIso);
      }

      await prefs.setBool(prefSeededKey, true);
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error en backfill inicial: $e');
    }
  }

  /// Retorna los IDs de las funciones aún no utilizadas.
  static Future<List<String>> getUnusedFeatureIds({
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final unused = <String>[];
      for (final id in allFeatureIds) {
        if (prefs.getBool('$_prefUsedPrefix$id') != true) {
          unused.add(id);
        }
      }
      return unused;
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error leyendo funciones no usadas: $e');
      return const [];
    }
  }

  /// Verifica si ya pasaron al menos [cooldownDays] días desde el último consejo de descubrimiento.
  static Future<bool> canShowDiscoveryToday({
    DateTime? currentDate,
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final lastIso = prefs.getString(prefLastShownDateKey);
      if (lastIso == null || lastIso.trim().isEmpty) return true;
      final lastDt = DateTime.tryParse(lastIso.trim());
      if (lastDt == null) return true;
      final now = currentDate ?? DateTime.now();
      final todayDt = DateTime(now.year, now.month, now.day);
      final diffDays = todayDt.difference(DateTime(lastDt.year, lastDt.month, lastDt.day)).inDays;
      return diffDays >= cooldownDays;
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error evaluando enfriamiento: $e');
      return false;
    }
  }

  /// Registra que hoy se mostró un consejo de descubrimiento.
  static Future<void> markDiscoveryShown({
    DateTime? currentDate,
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final now = currentDate ?? DateTime.now();
      final todayIso = now.toIso8601String().substring(0, 10);
      await prefs.setString(prefLastShownDateKey, todayIso);
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error guardando fecha de descubrimiento: $e');
    }
  }

  /// Máscara determinista (ej. `101`) para componer la firma de caché de `AiInsightService`.
  /// Retorna cadena vacía si aún no se ha usado ninguna función para mantener compatibilidad con firma base.
  static Future<String> buildFeatureMask({
    SharedPreferences? prefsInstance,
  }) async {
    try {
      final prefs = prefsInstance ?? await SharedPreferences.getInstance();
      final buffer = StringBuffer();
      bool anyUsed = false;
      for (final id in allFeatureIds) {
        final used = prefs.getBool('$_prefUsedPrefix$id') == true;
        if (used) anyUsed = true;
        buffer.write(used ? '1' : '0');
      }
      return anyUsed ? buffer.toString() : '';
    } catch (e) {
      debugPrint('FeatureDiscoveryService: Error generando máscara: $e');
      return '';
    }
  }
}
