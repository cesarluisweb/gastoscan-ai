import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/repositories/habito_repository.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';
import 'package:gastoscan_ai/providers/habitos_provider.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';

class _FakeSyncCoordinator extends Fake implements SyncCoordinator {
  @override
  final ValueNotifier<SyncState> stateNotifier = ValueNotifier(const SyncState.inactiva());

  int notifyLocalChangeCalls = 0;

  @override
  SyncState get state => stateNotifier.value;

  @override
  void notifyLocalChange() {
    notifyLocalChangeCalls++;
  }
}

class _FakeHabitoRepository extends HabitoRepository {
  final List<HabitoGastoInput> gastos = [];
  final Map<String, HabitoDiaRecord> dias = {};
  String freezeDesde = '2026-12-14';
  int loadInputsCalls = 0;

  @override
  Future<List<HabitoGastoInput>> obtenerInputsGastos() async {
    loadInputsCalls++;
    return List.of(gastos);
  }

  @override
  Future<List<HabitoDiaRecord>> obtenerRegistrosHabito({bool includeDeleted = false}) async {
    return dias.values.where((r) => includeDeleted || !r.isDeleted).toList();
  }

  @override
  Future<HabitoDiaRecord?> obtenerRegistroPorFecha(String fechaIso) async => dias[fechaIso];

  @override
  Future<String> obtenerOInicializarFreezeActivoDesde({DateTime? currentDate}) async => freezeDesde;

  @override
  Future<HabitoDiaRecord> confirmarSinGasto(String fechaIso, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final rec = HabitoDiaRecord(
      fecha: fechaIso,
      sinGasto: true,
      creadoEn: ts,
      actualizadoEn: ts,
      synced: 0,
    );
    dias[fechaIso] = rec;
    return rec;
  }

  @override
  Future<bool> revocarSinGastoSiExiste(String fechaIso, {DateTime? now}) async {
    final existing = dias[fechaIso];
    if (existing == null || existing.isDeleted || !existing.sinGasto) return false;
    final ts = (now ?? DateTime.now()).toIso8601String();
    dias[fechaIso] = existing.copyWith(sinGasto: false, actualizadoEn: ts, eliminadoEn: ts);
    return true;
  }

  @override
  Future<HabitoDiaRecord> registrarRecuperacion({
    required String fechaTarget,
    required String modo,
    required String recuperadoEnIso,
    String? gastoUuid,
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final rec = HabitoDiaRecord(
      fecha: fechaTarget,
      sinGasto: modo == HabitoDiaRecord.modoSinGasto,
      recuperadoModo: modo,
      recuperadoEn: recuperadoEnIso,
      gastoUuid: gastoUuid,
      creadoEn: ts,
      actualizadoEn: ts,
      synced: 0,
    );
    dias[fechaTarget] = rec;
    return rec;
  }
}

void main() {
  group('HabitosProvider (ciclo de vida, SyncCoordinator y cambio de dia)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Recarga automaticamente cuando SyncCoordinator.stateNotifier transiciona a completada', () async {
      final repo = _FakeHabitoRepository();
      final syncCoord = _FakeSyncCoordinator();
      final provider = HabitosProvider(
        repository: repo,
        syncCoordinator: syncCoord,
        clock: () => DateTime(2026, 12, 19, 12, 0),
        autoLoad: false,
        enableMidnightTimer: false,
      );
      addTearDown(() {
        provider.dispose();
        syncCoord.stateNotifier.dispose();
      });

      await provider.cargarDatos();
      final callsBefore = repo.loadInputsCalls;

      // Transicion a completada debe disparar una recarga
      syncCoord.stateNotifier.value = const SyncState(status: SyncStatus.completada);
      await Future<void>.delayed(Duration.zero);
      expect(repo.loadInputsCalls, greaterThan(callsBefore));
    });

    test('syncFromGastoProvider difiere recarga en microtask y revoca sin_gasto al guardar gasto de hoy', () async {
      final repo = _FakeHabitoRepository();
      final syncCoord = _FakeSyncCoordinator();
      final provider = HabitosProvider(
        repository: repo,
        syncCoordinator: syncCoord,
        clock: () => DateTime(2026, 12, 19, 12, 0),
        autoLoad: false,
        enableMidnightTimer: false,
      );
      addTearDown(() {
        provider.dispose();
        syncCoord.stateNotifier.dispose();
      });

      await provider.cargarDatos();
      expect(await provider.confirmarSinGastoHoy(), isTrue);
      expect(provider.snapshot!.estadoHoy.sinGastoConfirmado, isTrue);

      // Primera llamada solo registra baseline
      provider.syncFromGastoProvider(0);

      // Se agrega gasto activo con fecha de hoy -> syncFromGastoProvider revoca sin_gasto
      repo.gastos.add(
        const HabitoGastoInput(
          fecha: '2026-12-19',
          creadoEn: '2026-12-19T15:00:00.000',
        ),
      );

      int syncNotifyCountDuringCall = 0;
      void listener() => syncNotifyCountDuringCall++;
      provider.addListener(listener);
      provider.syncFromGastoProvider(1, lastSavedActiveGastoFecha: '2026-12-19');
      // Ningun notifyListeners sincrono durante build()
      expect(syncNotifyCountDuringCall, equals(0));
      provider.removeListener(listener);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(provider.snapshot!.estadoHoy.sinGastoConfirmado, isFalse);
      expect(provider.snapshot!.estadoHoy.estado, equals(EstadoDiaHabito.registrado));
    });

    test('verificarCambioDeDia recarga snapshot al avanzar al dia siguiente', () async {
      final repo = _FakeHabitoRepository();
      DateTime now = DateTime(2026, 12, 19, 23, 50);
      final provider = HabitosProvider(
        repository: repo,
        syncCoordinator: null,
        clock: () => now,
        autoLoad: false,
        enableMidnightTimer: false,
      );
      addTearDown(provider.dispose);

      await provider.cargarDatos();
      expect(provider.snapshot!.hoyIso, equals('2026-12-19'));

      now = DateTime(2026, 12, 20, 0, 5);
      provider.verificarCambioDeDia();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(provider.snapshot!.hoyIso, equals('2026-12-20'));
    });

    test('registrarRecuperacionConGasto rechaza fechas fuera de diasRecuperables', () async {
      final repo = _FakeHabitoRepository();
      final provider = HabitosProvider(
        repository: repo,
        syncCoordinator: null,
        clock: () => DateTime(2026, 12, 19, 12, 0),
        autoLoad: false,
        enableMidnightTimer: false,
      );
      addTearDown(provider.dispose);

      await provider.cargarDatos();
      // Fecha de hace 20 dias no es recuperable
      final ok = await provider.registrarRecuperacionConGasto(
        fechaTarget: '2026-11-29',
        gastoUuid: 'g-viejo',
      );
      expect(ok, isFalse);

      // Fecha de ayer vacia si es recuperable
      final okAyer = await provider.registrarRecuperacionConGasto(
        fechaTarget: '2026-12-18',
        gastoUuid: 'g-ayer',
      );
      expect(okAyer, isTrue);
    });
  });
}
