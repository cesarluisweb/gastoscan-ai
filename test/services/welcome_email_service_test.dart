import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/welcome_email_service.dart';

class _FakeUserInfo extends Fake implements UserInfo {
  @override
  final String providerId;

  _FakeUserInfo(this.providerId);
}

class _FakeGoogleUser extends Fake implements User {
  @override
  final String uid;
  @override
  final bool isAnonymous;
  @override
  final String? email;
  @override
  final List<UserInfo> providerData;

  final String? tokenToReturn;
  bool? lastForceRefresh;
  int getIdTokenCalls = 0;

  _FakeGoogleUser({
    this.uid = 'uid_test_1',
    this.isAnonymous = false,
    this.email = 'usuario@gmail.com',
    List<UserInfo>? providerData,
    this.tokenToReturn = 'fake_firebase_jwt_token',
  }) : providerData = providerData ?? [_FakeUserInfo('google.com')];

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    getIdTokenCalls++;
    lastForceRefresh = forceRefresh;
    return tokenToReturn;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('no envía si el usuario es anónimo o no tiene proveedor Google', () async {
    int httpCalls = 0;
    final client = MockClient((_) async {
      httpCalls++;
      return http.Response('{"sent":true}', 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: true),
      gatewayBaseUrl: 'https://gateway.example.test',
    );

    final anon = _FakeGoogleUser(isAnonymous: true);
    final passwordUser = _FakeGoogleUser(providerData: [_FakeUserInfo('password')]);

    expect(await service.sendIfNeeded(anon), isFalse);
    expect(await service.sendIfNeeded(passwordUser), isFalse);
    expect(httpCalls, 0);
  });

  test('fail-fast offline: no realiza peticiones HTTP si no hay conexión', () async {
    int httpCalls = 0;
    final client = MockClient((_) async {
      httpCalls++;
      return http.Response('{"sent":true}', 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: false),
      gatewayBaseUrl: 'https://gateway.example.test',
    );

    final user = _FakeGoogleUser();
    expect(await service.sendIfNeeded(user), isFalse);
    expect(httpCalls, 0);
    expect(user.getIdTokenCalls, 0);
  });

  test('envía POST /welcome-email con getIdToken(true) y marca bandera local al recibir 200 sent:true', () async {
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      return http.Response(jsonEncode({'sent': true, 'messageId': 're_123'}), 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: true),
      gatewayBaseUrl: 'https://gateway.example.test/',
    );

    final user = _FakeGoogleUser();
    final firstResult = await service.sendIfNeeded(user);
    expect(firstResult, isTrue);
    expect(user.lastForceRefresh, isTrue);
    expect(requests.length, 1);
    expect(requests.first.method, 'POST');
    expect(requests.first.url.toString(), 'https://gateway.example.test/welcome-email');
    expect(requests.first.headers['Authorization'], 'Bearer fake_firebase_jwt_token');

    // Segunda llamada debe evitar red por bandera local
    final secondResult = await service.sendIfNeeded(user);
    expect(secondResult, isFalse);
    expect(requests.length, 1);
  });

  test('marca bandera local si el servidor responde 200 alreadySent:true', () async {
    int calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(jsonEncode({'sent': false, 'alreadySent': true}), 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: true),
      gatewayBaseUrl: 'https://gateway.example.test',
    );

    final user = _FakeGoogleUser(uid: 'uid_already');
    expect(await service.sendIfNeeded(user), isFalse);
    expect(calls, 1);

    // Ya quedó marcado localmente: no vuelve a llamar al Worker
    expect(await service.sendIfNeeded(user), isFalse);
    expect(calls, 1);
  });

  test('NO marca bandera local ante 202 inProgress ni ante error 502', () async {
    int calls = 0;
    final client = MockClient((_) async {
      calls++;
      if (calls == 1) {
        return http.Response(jsonEncode({'sent': false, 'inProgress': true}), 202);
      }
      if (calls == 2) {
        return http.Response(jsonEncode({'sent': false, 'retryable': true}), 502);
      }
      return http.Response(jsonEncode({'sent': true, 'messageId': 're_ok'}), 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: true),
      gatewayBaseUrl: 'https://gateway.example.test',
    );

    final user = _FakeGoogleUser(uid: 'uid_retry');
    expect(await service.sendIfNeeded(user), isFalse); // 202 inProgress
    expect(await service.sendIfNeeded(user), isFalse); // 502 error
    expect(await service.sendIfNeeded(user), isTrue);  // 200 sent
    expect(calls, 3);
  });

  test('deleteRemoteRecord envía DELETE /welcome-email y limpia bandera local', () async {
    SharedPreferences.setMockInitialValues({'welcome_email_sent_uid_del': true});
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      return http.Response(jsonEncode({'deleted': true}), 200);
    });

    final service = WelcomeEmailService(
      client: client,
      connectivity: ConnectivityService(testConnected: true),
      gatewayBaseUrl: 'https://gateway.example.test',
    );

    final user = _FakeGoogleUser(uid: 'uid_del');
    await service.deleteRemoteRecord(user);

    expect(requests.length, 1);
    expect(requests.first.method, 'DELETE');
    expect(requests.first.url.toString(), 'https://gateway.example.test/welcome-email');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('welcome_email_sent_uid_del'), isNull);
  });
}
