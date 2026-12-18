import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Abstracción mínima sobre el plugin `in_app_review` para facilitar pruebas unitarias.
abstract class InAppReviewClient {
  Future<bool> isAvailable();
  Future<void> requestReview();
}

/// Implementación real conectada a Google Play In-App Review API.
class PlayInAppReviewClient implements InAppReviewClient {
  final InAppReview _inAppReview;

  PlayInAppReviewClient({InAppReview? inAppReview})
      : _inAppReview = inAppReview ?? InAppReview.instance;

  @override
  Future<bool> isAvailable() => _inAppReview.isAvailable();

  @override
  Future<void> requestReview() => _inAppReview.requestReview();
}

/// Gestiona la solicitud discreta de calificación en Google Play mediante
/// la API oficial In-App Review, respetando políticas de Google Play y
/// protegiendo la experiencia de usuario ante interrupciones o fricciones.
class ReviewPromptService {
  static const String prefFirstSeenMs = 'review_first_seen_ms';
  static const String prefNewExpensesCount = 'review_new_expenses_count';
  static const String prefActiveDays = 'review_active_days';
  static const String prefPromptAttempts = 'review_prompt_attempts';
  static const String prefLastPromptMs = 'review_last_prompt_ms';
  static const String prefLastAiReportMs = 'review_last_ai_report_ms';

  static const int minDaysSinceFirstSeen = 10;
  static const int minNewExpenses = 8;
  static const int minActiveDays = 3;
  static const int cooldownDaysBetweenAttempts = 90;
  static const int maxAttempts = 2;
  static const int aiReportCooldownDays = 14;

  static const String playStoreInstaller = 'com.android.vending';
  static const Duration availabilityTimeout = Duration(seconds: 3);
  static const Duration requestTimeout = Duration(seconds: 5);

  static ReviewPromptService _instance = ReviewPromptService();

  static ReviewPromptService get instance => _instance;

  @visibleForTesting
  static set instance(ReviewPromptService value) {
    _instance = value;
  }

  @visibleForTesting
  static void resetInstance() {
    _instance = ReviewPromptService();
  }

  final InAppReviewClient _client;
  final Future<String?> Function() _installerStoreProvider;
  final DateTime Function() _clock;
  final Future<SharedPreferences> Function() _prefsProvider;

  bool _sessionBlocked = false;
  bool _hasPendingUpdate = false;
  bool _isRequestInFlight = false;

  ReviewPromptService({
    InAppReviewClient? client,
    Future<String?> Function()? installerStoreProvider,
    DateTime Function()? clock,
    Future<SharedPreferences> Function()? prefsProvider,
  })  : _client = client ?? PlayInAppReviewClient(),
        _installerStoreProvider = installerStoreProvider ?? _defaultInstallerStore,
        _clock = clock ?? DateTime.now,
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static Future<String?> _defaultInstallerStore() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.installerStore;
    } catch (e) {
      debugPrint('ReviewPromptService: error obteniendo installerStore: $e');
      return null;
    }
  }

  static String _dayKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Registra el inicio de sesión del día actual y fija `first_seen` si aún no existe.
  Future<void> recordAppSession({DateTime? now}) async {
    try {
      final prefs = await _prefsProvider();
      final current = now ?? _clock();
      await _ensureFirstSeenAndActiveDay(prefs, current);
    } catch (e) {
      debugPrint('ReviewPromptService: error registrando sesion de app: $e');
    }
  }

  /// Incrementa el contador de gastos nuevos creados por el usuario.
  /// No debe llamarse en ediciones, duplicados ni registros traidos por sincronizacion.
  Future<void> recordNewExpenseSaved({DateTime? now}) async {
    try {
      final prefs = await _prefsProvider();
      final current = now ?? _clock();
      await _ensureFirstSeenAndActiveDay(prefs, current);
      final count = prefs.getInt(prefNewExpensesCount) ?? 0;
      await prefs.setInt(prefNewExpensesCount, count + 1);
    } catch (e) {
      debugPrint('ReviewPromptService: error registrando gasto nuevo: $e');
    }
  }

  /// Registra un reporte reciente de fallo de IA (AI-10) para posponer el prompt 14 dias.
  Future<void> recordAiReportSubmitted({DateTime? now}) async {
    _sessionBlocked = true;
    try {
      final prefs = await _prefsProvider();
      final current = now ?? _clock();
      await prefs.setInt(prefLastAiReportMs, current.millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('ReviewPromptService: error registrando reporte de IA: $e');
    }
  }

  /// Bloquea el prompt únicamente durante la sesión actual (p. ej. tras un fallo de OCR).
  void recordSessionFriction() {
    _sessionBlocked = true;
  }

  /// Indica si hay una actualización pendiente en Play Store; si la hay, tiene prioridad.
  void setHasPendingUpdate(bool value) {
    _hasPendingUpdate = value;
  }

  @visibleForTesting
  void resetSessionState() {
    _sessionBlocked = false;
    _hasPendingUpdate = false;
    _isRequestInFlight = false;
  }

  Future<void> _ensureFirstSeenAndActiveDay(
    SharedPreferences prefs,
    DateTime current,
  ) async {
    if (!prefs.containsKey(prefFirstSeenMs)) {
      await prefs.setInt(prefFirstSeenMs, current.millisecondsSinceEpoch);
    }

    final existingDays = prefs.getStringList(prefActiveDays) ?? <String>[];
    if (existingDays.length < minActiveDays) {
      final today = _dayKey(current);
      if (!existingDays.contains(today)) {
        final updated = List<String>.from(existingDays)..add(today);
        await prefs.setStringList(prefActiveDays, updated);
      }
    }
  }

  /// Evalúa todas las condiciones de elegibilidad sin invocar la API nativa.
  Future<bool> isEligible({DateTime? now}) async {
    if (_sessionBlocked || _hasPendingUpdate || _isRequestInFlight) {
      return false;
    }

    try {
      final prefs = await _prefsProvider();
      final current = now ?? _clock();

      final attempts = prefs.getInt(prefPromptAttempts) ?? 0;
      if (attempts >= maxAttempts) {
        return false;
      }

      final lastPromptMs = prefs.getInt(prefLastPromptMs);
      if (lastPromptMs != null) {
        final lastPrompt = DateTime.fromMillisecondsSinceEpoch(lastPromptMs);
        if (current.difference(lastPrompt).inDays < cooldownDaysBetweenAttempts) {
          return false;
        }
      }

      final lastAiReportMs = prefs.getInt(prefLastAiReportMs);
      if (lastAiReportMs != null) {
        final lastAiReport = DateTime.fromMillisecondsSinceEpoch(lastAiReportMs);
        if (current.difference(lastAiReport).inDays < aiReportCooldownDays) {
          return false;
        }
      }

      final firstSeenMs = prefs.getInt(prefFirstSeenMs);
      if (firstSeenMs == null) {
        return false;
      }
      final firstSeen = DateTime.fromMillisecondsSinceEpoch(firstSeenMs);
      if (current.difference(firstSeen).inDays < minDaysSinceFirstSeen) {
        return false;
      }

      final newExpenses = prefs.getInt(prefNewExpensesCount) ?? 0;
      if (newExpenses < minNewExpenses) {
        return false;
      }

      final activeDays = prefs.getStringList(prefActiveDays) ?? const <String>[];
      if (activeDays.length < minActiveDays) {
        return false;
      }

      final installerStore = await _installerStoreProvider();
      if (installerStore != playStoreInstaller) {
        return false;
      }

      return true;
    } catch (e) {
      debugPrint('ReviewPromptService: error evaluando elegibilidad: $e');
      return false;
    }
  }

  /// Solicita el diálogo nativo de Google Play In-App Review si se cumplen
  /// todos los requisitos. Falla en silencio y nunca incrementa intentos ante error.
  Future<bool> maybeRequestReview({DateTime? now}) async {
    final eligible = await isEligible(now: now);
    if (!eligible) return false;

    _isRequestInFlight = true;
    try {
      final available = await _client.isAvailable().timeout(availabilityTimeout);
      if (!available) {
        _sessionBlocked = true;
        return false;
      }

      await _client.requestReview().timeout(requestTimeout);

      final prefs = await _prefsProvider();
      final current = now ?? _clock();
      final attempts = prefs.getInt(prefPromptAttempts) ?? 0;
      await prefs.setInt(prefPromptAttempts, attempts + 1);
      await prefs.setInt(prefLastPromptMs, current.millisecondsSinceEpoch);
      _sessionBlocked = true;
      return true;
    } catch (e) {
      debugPrint('ReviewPromptService: error solicitando resena in-app: $e');
      _sessionBlocked = true;
      return false;
    } finally {
      _isRequestInFlight = false;
    }
  }
}
