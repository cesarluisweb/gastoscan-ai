import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_constants.dart';
import 'connectivity_service.dart';

/// Gestiona el disparo no bloqueante del correo único de bienvenida al vincular
/// una cuenta de Google y la purga del registro técnico en Cloudflare D1 al
/// eliminar la cuenta.
class WelcomeEmailService {
  static const String _prefPrefix = 'welcome_email_sent_';
  static const Duration _sendTimeout = Duration(seconds: 8);
  static const Duration _deleteTimeout = Duration(seconds: 5);

  final http.Client? _customClient;
  final ConnectivityService? _customConnectivity;
  final Future<SharedPreferences> Function()? _prefsProvider;
  final String? _customGatewayUrl;

  WelcomeEmailService({
    http.Client? client,
    ConnectivityService? connectivity,
    Future<SharedPreferences> Function()? prefsProvider,
    String? gatewayBaseUrl,
  })  : _customClient = client,
        _customConnectivity = connectivity,
        _prefsProvider = prefsProvider,
        _customGatewayUrl = gatewayBaseUrl;

  String _prefKeyFor(String uid) => '$_prefPrefix$uid';

  Future<SharedPreferences> _getPrefs() {
    final provider = _prefsProvider;
    if (provider != null) return provider();
    return SharedPreferences.getInstance();
  }

  Future<String> _resolveGatewayUrl(SharedPreferences prefs) async {
    final override = _customGatewayUrl;
    if (override != null && override.trim().isNotEmpty) {
      return _normalizeBaseUrl(override);
    }
    final saved = prefs.getString(AppConstants.prefGatewayUrl);
    if (saved != null && saved.trim().isNotEmpty) {
      return _normalizeBaseUrl(saved);
    }
    return _normalizeBaseUrl(AppConstants.defaultGatewayUrl);
  }

  String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  bool _isGoogleAccount(User user) {
    if (user.isAnonymous) return false;
    final email = user.email?.trim() ?? '';
    if (email.isEmpty || !email.contains('@')) return false;
    return user.providerData.any((p) => p.providerId == 'google.com');
  }

  /// Dispara `POST /welcome-email` si el usuario tiene cuenta de Google,
  /// hay conectividad y no consta localmente como enviado.
  ///
  /// Nunca lanza excepciones hacia el flujo de autenticación.
  /// Retorna `true` solo cuando el servidor confirma envío nuevo (`sent: true`).
  Future<bool> sendIfNeeded(User user) async {
    if (!_isGoogleAccount(user)) return false;

    final uid = user.uid;
    if (uid.isEmpty) return false;

    SharedPreferences prefs;
    try {
      prefs = await _getPrefs();
      if (prefs.getBool(_prefKeyFor(uid)) == true) {
        return false;
      }
    } catch (e) {
      debugPrint('WelcomeEmailService: Error leyendo SharedPreferences: $e');
      return false;
    }

    final connectivity = _customConnectivity ?? ConnectivityService.instance;
    final isOnline = await connectivity.isConnected();
    if (!isOnline) {
      debugPrint('WelcomeEmailService: Sin conexión, se omite disparo de bienvenida.');
      return false;
    }

    String? idToken;
    try {
      // Forzar refresco para asegurar que el JWT incluya sign_in_provider: google.com
      // inmediatamente después de linkWithCredential().
      idToken = await user.getIdToken(true);
    } catch (e) {
      debugPrint('WelcomeEmailService: No se pudo obtener Firebase ID Token: $e');
      return false;
    }

    if (idToken == null || idToken.trim().isEmpty) {
      debugPrint('WelcomeEmailService: Firebase ID Token vacío.');
      return false;
    }

    final baseUrl = await _resolveGatewayUrl(prefs);
    final uri = Uri.parse('$baseUrl/welcome-email');
    final client = _customClient ?? http.Client();
    final shouldCloseClient = _customClient == null;

    try {
      final response = await client
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer ${idToken.trim()}',
              'Content-Type': 'application/json',
            },
            body: '{}',
          )
          .timeout(_sendTimeout);

      if (response.statusCode == 202) {
        // Envío concurrente en curso en el Worker: NO marcar bandera local.
        debugPrint('WelcomeEmailService: Envío en curso en servidor (202 inProgress).');
        return false;
      }

      if (response.statusCode == 200) {
        final decoded = _tryDecodeJson(response.body);
        final sent = decoded?['sent'] == true;
        final alreadySent = decoded?['alreadySent'] == true;
        if (sent || alreadySent) {
          try {
            await prefs.setBool(_prefKeyFor(uid), true);
          } catch (e) {
            debugPrint('WelcomeEmailService: Error guardando bandera local: $e');
          }
        }
        return sent;
      }

      debugPrint(
        'WelcomeEmailService: Respuesta HTTP ${response.statusCode} al solicitar correo de bienvenida.',
      );
      return false;
    } catch (e) {
      debugPrint('WelcomeEmailService: Error HTTP al solicitar correo de bienvenida: $e');
      return false;
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }

  /// Purga de forma best-effort el registro técnico de deduplicación en Cloudflare D1
  /// y limpia la bandera local antes de eliminar definitivamente la cuenta.
  Future<void> deleteRemoteRecord(User user) async {
    final uid = user.uid;
    try {
      final prefs = await _getPrefs();
      if (uid.isNotEmpty) {
        await prefs.remove(_prefKeyFor(uid));
      }
    } catch (e) {
      debugPrint('WelcomeEmailService: Error limpiando bandera local: $e');
    }

    if (user.isAnonymous || uid.isEmpty) return;

    final connectivity = _customConnectivity ?? ConnectivityService.instance;
    final isOnline = await connectivity.isConnected();
    if (!isOnline) return;

    String? idToken;
    try {
      idToken = await user.getIdToken();
    } catch (e) {
      debugPrint('WelcomeEmailService: No se pudo obtener token para purga D1: $e');
      return;
    }
    if (idToken == null || idToken.trim().isEmpty) return;

    final client = _customClient ?? http.Client();
    final shouldCloseClient = _customClient == null;
    try {
      final prefs = await _getPrefs();
      final baseUrl = await _resolveGatewayUrl(prefs);
      final uri = Uri.parse('$baseUrl/welcome-email');
      final response = await client
          .delete(
            uri,
            headers: {
              'Authorization': 'Bearer ${idToken.trim()}',
            },
          )
          .timeout(_deleteTimeout);

      if (response.statusCode != 200) {
        debugPrint(
          'WelcomeEmailService: Purga remota D1 respondió HTTP ${response.statusCode}.',
        );
      }
    } catch (e) {
      debugPrint('WelcomeEmailService: Error al purgar registro D1: $e');
    } finally {
      if (shouldCloseClient) {
        client.close();
      }
    }
  }

  Map<String, dynamic>? _tryDecodeJson(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(body);
      return parsed is Map<String, dynamic> ? parsed : null;
    } catch (_) {
      return null;
    }
  }
}
