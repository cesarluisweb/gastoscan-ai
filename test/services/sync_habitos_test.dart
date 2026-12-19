import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/datasources/remote/gastos_remote_data_source.dart';
import 'package:gastoscan_ai/data/datasources/remote/habitos_remote_data_source.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/data/repositories/habito_repository.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import '../helpers/test_database_harness.dart';

class _FakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final bool isAnonymous;

  _FakeUser({required this.uid, this.isAnonymous = false});
}

class _FakeAuth extends Fake implements FirebaseAuth {
  final User? _user;
  _FakeAuth(this._user);

  @override
  User? get currentUser => _user;
}

class _EmptyGastosRemote extends Fake implements GastosRemoteDataSource {
  @override
  Future<List<RemoteGasto>> fetchAllGastos(String uid) async => const [];

  @override
  Future<List<RemotePresupuesto>> fetchAllPresupuestos(String uid) async => const [];

  @override
  Future<void> upsertGasto(String uid, GastoModel gasto) async {}

  @override
  Future<void> softDeleteGasto(String uid, String uuid, String timestamp) async {}

  @override
  Future<void> upsertPresupuesto(String uid, String docId, Map<String, dynamic> data) async {}
}

class _FakeHabitosRemote implements HabitosRemoteDataSource {
  final Map<String, Map<String, dynamic>> docs = {};
  int upsertDiaCalls = 0;
  int upsertMetaCalls = 0;

  @override
  Future<List<RemoteHabitoDoc>> fetchAllHabitos(String uid) async {
    return docs.entries
        .map((e) => RemoteHabitoDoc(id: e.key, data: Map<String, dynamic>.from(e.value)))
        .toList();
  }

  @override
  Future<void> upsertHabitoDia(String uid, HabitoDiaRecord record) async {
    upsertDiaCalls++;
    docs[record.fecha] = record.toFirestorePayload();
  }

  @override
  Future<void> upsertHabitoMeta(
    String uid, {
    required String freezeActivoDesde,
    required String actualizadoEn,
  }) async {
    upsertMetaCalls++;
    docs[HabitosRemoteDataSource.metaDocId] = {
      'freeze_activo_desde': freezeActivoDesde,
      'actualizado_en': actualizadoEn,
    };
  }
}

void main() {
  group('Sincronizacion bidireccional de Habitos (RET-01)', () {
    late SqliteTestHarness harness;
    late HabitoRepository habitoRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      harness = SqliteTestHarness();
      await harness.setUp();
      habitoRepo = HabitoRepository(dbHelper: DatabaseHelper.instance);
    });

    tearDown(() async {
      await harness.tearDown();
    });

    test('Converge meta freeze_activo_desde por minimo y sincroniza habito_dias con LWW', () async {
      final remoteHabitos = _FakeHabitosRemote();
      // Remoto tiene meta mas reciente (2026-12-19) y un dia sin_gasto remoto (2026-12-17)
      remoteHabitos.docs['meta'] = {
        'freeze_activo_desde': '2026-12-19',
        'actualizado_en': '2026-12-19T10:00:00.000',
      };
      remoteHabitos.docs['2026-12-17'] = {
        'fecha': '2026-12-17',
        'sin_gasto': true,
        'recuperado_modo': null,
        'recuperado_en': null,
        'gasto_uuid': null,
        'creado_en': '2026-12-17T20:00:00.000',
        'actualizado_en': '2026-12-17T20:00:00.000',
        'eliminado_en': null,
      };

      // Local tiene freeze_activo_desde mas antiguo (2026-12-10) y dia 2026-12-18 pendiente
      await habitoRepo.guardarFreezeActivoDesde(
        '2026-12-10',
        actualizadoEn: '2026-12-10T09:00:00.000',
        synced: 1,
      );
      await habitoRepo.confirmarSinGasto('2026-12-18', now: DateTime(2026, 12, 18, 21, 0));

      final syncService = SyncService(
        repository: GastoRepository(),
        habitoRepository: habitoRepo,
        auth: _FakeAuth(_FakeUser(uid: 'uid-google-1')),
        remoteDataSource: _EmptyGastosRemote(),
        habitosRemoteDataSource: remoteHabitos,
      );

      final report = await syncService.syncBidirectional();
      expect(report.hasErrors, isFalse);

      // 1. Dia remoto 17 dic bajo a SQLite como synced=1
      final local17 = await habitoRepo.obtenerRegistroPorFecha('2026-12-17');
      expect(local17, isNotNull);
      expect(local17!.sinGasto, isTrue);
      expect(local17.synced, equals(1));

      // 2. Dia local 18 dic subio a remoto y quedo synced=1
      expect(remoteHabitos.docs.containsKey('2026-12-18'), isTrue);
      final local18 = await habitoRepo.obtenerRegistroPorFecha('2026-12-18');
      expect(local18, isNotNull);
      expect(local18!.synced, equals(1));

      // 3. freeze_activo_desde convergio a min(2026-12-10, 2026-12-19) == 2026-12-10 en ambos lados
      expect(await habitoRepo.obtenerFreezeActivoDesde(), equals('2026-12-10'));
      expect(remoteHabitos.docs['meta']?['freeze_activo_desde'], equals('2026-12-10'));
      expect(remoteHabitos.upsertMetaCalls, equals(1));
    });

    test('Modo anonimo no lee ni sube habitos a Firestore', () async {
      final remoteHabitos = _FakeHabitosRemote();
      await habitoRepo.confirmarSinGasto('2026-12-19', now: DateTime(2026, 12, 19, 10, 0));

      final syncService = SyncService(
        repository: GastoRepository(),
        habitoRepository: habitoRepo,
        auth: _FakeAuth(_FakeUser(uid: 'uid-anon', isAnonymous: true)),
        remoteDataSource: _EmptyGastosRemote(),
        habitosRemoteDataSource: remoteHabitos,
      );

      await syncService.syncBidirectional();
      expect(remoteHabitos.upsertDiaCalls, equals(0));
      expect(remoteHabitos.docs, isEmpty);
    });
  });
}
