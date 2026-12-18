import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gastoscan_ai/services/review_prompt_service.dart';

class _FakeInAppReviewClient implements InAppReviewClient {
  bool available;
  bool throwOnAvailable;
  bool throwOnRequest;
  int availableCalls = 0;
  int requestCalls = 0;

  _FakeInAppReviewClient({
    this.available = true,
    this.throwOnAvailable = false,
    this.throwOnRequest = false,
  });

  @override
  Future<bool> isAvailable() async {
    availableCalls++;
    if (throwOnAvailable) {
      throw Exception('play_core_unavailable');
    }
    return available;
  }

  @override
  Future<void> requestReview() async {
    requestCalls++;
    if (throwOnRequest) {
      throw Exception('play_core_request_failed');
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ReviewPromptService.resetInstance();
  });

  ReviewPromptService buildService({
    required _FakeInAppReviewClient client,
    String? installerStore = ReviewPromptService.playStoreInstaller,
    required DateTime Function() clock,
  }) {
    return ReviewPromptService(
      client: client,
      installerStoreProvider: () async => installerStore,
      clock: clock,
    );
  }

  Future<void> seedEligibleState(
    ReviewPromptService service, {
    required DateTime start,
    int expenses = ReviewPromptService.minNewExpenses,
    int activeDays = ReviewPromptService.minActiveDays,
  }) async {
    for (int i = 0; i < activeDays; i++) {
      await service.recordAppSession(now: start.add(Duration(days: i)));
    }
    for (int i = 0; i < expenses; i++) {
      await service.recordNewExpenseSaved(now: start.add(const Duration(days: 1)));
    }
  }

  group('ReviewPromptService', () {
    test('no es elegible antes de 10 dias, 8 gastos nuevos y 3 dias activos', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      var current = start;
      final client = _FakeInAppReviewClient();
      final service = buildService(client: client, clock: () => current);

      // Sin datos iniciales
      expect(await service.isEligible(), isFalse);

      // 7 gastos y 3 dias activos, pero dia 9 (aun faltan dias y 1 gasto)
      await seedEligibleState(service, start: start, expenses: 7, activeDays: 3);
      current = start.add(const Duration(days: 9));
      expect(await service.isEligible(), isFalse);

      // Dia 10 pero aun solo 7 gastos
      current = start.add(const Duration(days: 10));
      expect(await service.isEligible(), isFalse);

      // 8vo gasto -> ahora si cumple (>= 8, no rango cerrado)
      await service.recordNewExpenseSaved(now: current);
      expect(await service.isEligible(), isTrue);

      // Tambien sigue siendo elegible con 15 gastos (> 8)
      for (int i = 0; i < 7; i++) {
        await service.recordNewExpenseSaved(now: current);
      }
      expect(await service.isEligible(), isTrue);
    });

    test('bloquea si la app no proviene de Google Play (sideload o null)', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      final current = start.add(const Duration(days: 12));
      final client = _FakeInAppReviewClient();

      final sideloadService = buildService(
        client: client,
        installerStore: null,
        clock: () => current,
      );
      await seedEligibleState(sideloadService, start: start);
      expect(await sideloadService.maybeRequestReview(), isFalse);
      expect(client.availableCalls, 0);
      expect(client.requestCalls, 0);

      final otherStoreService = buildService(
        client: client,
        installerStore: 'com.huawei.appmarket',
        clock: () => current,
      );
      expect(await otherStoreService.maybeRequestReview(), isFalse);
      expect(client.availableCalls, 0);
    });

    test('dispara una sola vez por sesion, respeta enfriamiento de 90 dias y tope de 2 intentos', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      var current = start.add(const Duration(days: 10));
      final client = _FakeInAppReviewClient();
      final service = buildService(client: client, clock: () => current);

      await seedEligibleState(service, start: start);

      // Intento 1 exitoso
      expect(await service.maybeRequestReview(), isTrue);
      expect(client.requestCalls, 1);

      // En la misma sesion no vuelve a disparar
      expect(await service.maybeRequestReview(), isFalse);
      expect(client.requestCalls, 1);

      // Nueva sesion pero solo han pasado 89 dias -> bloqueado
      service.resetSessionState();
      current = current.add(const Duration(days: 89));
      expect(await service.maybeRequestReview(), isFalse);
      expect(client.requestCalls, 1);

      // Dia 90 -> intento 2 exitoso
      current = current.add(const Duration(days: 1));
      expect(await service.maybeRequestReview(), isTrue);
      expect(client.requestCalls, 2);

      // 120 dias despues en nueva sesion -> tope de 2 intentos alcanzado
      service.resetSessionState();
      current = current.add(const Duration(days: 120));
      expect(await service.maybeRequestReview(), isFalse);
      expect(client.requestCalls, 2);
    });

    test('fallo tecnico o indisponibilidad no consume intentos y silencia solo la sesion actual', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      final current = start.add(const Duration(days: 15));
      final client = _FakeInAppReviewClient(throwOnRequest: true);
      final service = buildService(client: client, clock: () => current);

      await seedEligibleState(service, start: start);

      expect(await service.maybeRequestReview(), isFalse);
      expect(client.requestCalls, 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(ReviewPromptService.prefPromptAttempts) ?? 0, 0);

      // En la misma sesion queda bloqueado
      client.throwOnRequest = false;
      expect(await service.maybeRequestReview(), isFalse);

      // En una sesion posterior puede intentar y tener exito
      service.resetSessionState();
      expect(await service.maybeRequestReview(), isTrue);
      expect(prefs.getInt(ReviewPromptService.prefPromptAttempts), 1);
    });

    test('indisponibilidad o error en isAvailable no consume intentos', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      final current = start.add(const Duration(days: 15));

      final unavailableClient = _FakeInAppReviewClient(available: false);
      final serviceUnavailable = buildService(
        client: unavailableClient,
        clock: () => current,
      );
      await seedEligibleState(serviceUnavailable, start: start);
      expect(await serviceUnavailable.maybeRequestReview(), isFalse);
      expect(unavailableClient.availableCalls, 1);
      expect(unavailableClient.requestCalls, 0);

      final failingClient = _FakeInAppReviewClient(throwOnAvailable: true);
      final serviceFailing = buildService(
        client: failingClient,
        clock: () => current,
      );
      expect(await serviceFailing.maybeRequestReview(), isFalse);
      expect(failingClient.availableCalls, 1);
      expect(failingClient.requestCalls, 0);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(ReviewPromptService.prefPromptAttempts) ?? 0, 0);
    });

    test('reporte de IA pospone 14 dias; friccion de sesion y actualizacion pendiente bloquean', () async {
      final start = DateTime(2026, 12, 1, 10, 0);
      var current = start.add(const Duration(days: 15));
      final client = _FakeInAppReviewClient();
      final service = buildService(client: client, clock: () => current);

      await seedEligibleState(service, start: start);

      // Actualizacion pendiente bloquea
      service.setHasPendingUpdate(true);
      expect(await service.isEligible(), isFalse);
      service.setHasPendingUpdate(false);
      expect(await service.isEligible(), isTrue);

      // Friccion de sesion bloquea solo la sesion actual
      service.recordSessionFriction();
      expect(await service.isEligible(), isFalse);
      service.resetSessionState();
      expect(await service.isEligible(), isTrue);

      // Reporte de IA (AI-10) bloquea 14 dias
      await service.recordAiReportSubmitted(now: current);
      service.resetSessionState();
      current = current.add(const Duration(days: 13));
      expect(await service.isEligible(), isFalse);

      current = current.add(const Duration(days: 1));
      expect(await service.isEligible(), isTrue);
    });
  });
}
