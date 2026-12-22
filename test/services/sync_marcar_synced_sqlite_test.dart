import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/datasources/remote/gastos_remote_data_source.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/test_database_harness.dart';

class _FakeRemoteDataSource implements GastosRemoteDataSource {
  List<RemoteGasto> remoteGastos = [];
  final List<String> softDeletedUuids = [];
  final List<GastoModel> upsertedGastos = [];

  @override
  Future<List<RemoteGasto>> fetchAllGastos(String uid) async => remoteGastos;

  @override
  Future<List<RemotePresupuesto>> fetchAllPresupuestos(String uid) async => const [];

  @override
  Future<void> upsertGasto(String uid, GastoModel gasto) async {
    upsertedGastos.add(gasto);
  }

  @override
  Future<void> softDeleteGasto(String uid, String uuid, String timestamp) async {
    softDeletedUuids.add(uuid);
  }

  @override
  Future<void> upsertPresupuesto(String uid, String docId, Map<String, dynamic> data) async {}
}

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'user-sqlite-sync';

  @override
  bool get isAnonymous => false;
}

class _FakeAuth extends Fake implements FirebaseAuth {
  final User _user = _FakeUser();

  @override
  User? get currentUser => _user;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SyncService + SQLite real: marcarSynced, updateGastoSyncStatus y backfill', () {
    test('marcarSynced persiste firestore_id y actualizado_en en SQLite y permite propagar tombstone', () async {
      await withIsolatedSqlite((harness) async {
        final repo = GastoRepository(dbHelper: harness.dbHelper);
        final remote = _FakeRemoteDataSource();
        final auth = _FakeAuth();
        final syncService = SyncService(
          auth: auth,
          repository: repo,
          remoteDataSource: remote,
        );

        final id = await harness.insertGastoFixture(
          uuid: 'u-sqlite-marcar-1',
          fecha: '2026-11-10',
          comercio: 'Automercado',
          moneda: 'USD',
          totalOriginal: 2500,
          totalUsd: 2500,
          totalUsdt: null,
          tasaCambio: 45.0,
          tasaUsdt: null,
          fuenteTasaCambio: null,
          fechaTasaCambio: null,
          categoria: 'Alimentación',
          creadoEn: '2026-11-10T10:00:00.000Z',
          actualizadoEn: '2026-11-10T10:00:00.000Z',
          synced: 0,
        );

        remote.remoteGastos = [
          const RemoteGasto(
            id: 'u-sqlite-marcar-1',
            data: {
              'uuid': 'u-sqlite-marcar-1',
              'fecha': '2026-11-10',
              'comercio': 'Automercado',
              'moneda': 'USD',
              'total_original': 2500,
              'total_usd': 2500,
              'tasa_cambio': 45.0,
              'categoria': 'Alimentación',
              'creado_en': '2026-11-10T10:00:00.000Z',
              'actualizado_en': '2026-11-10T10:05:00.000Z',
            },
          ),
        ];

        await syncService.syncFromFirestore(auth.currentUser!);

        final rowsAfterPull = await harness.db.query('gastos', where: 'id = ?', whereArgs: [id]);
        expect(rowsAfterPull, hasLength(1));
        expect(rowsAfterPull.first['synced'], equals(1));
        expect(rowsAfterPull.first['firestore_id'], equals('u-sqlite-marcar-1'));
        expect(rowsAfterPull.first['actualizado_en'], equals('2026-11-10T10:05:00.000Z'));

        // Borrado lógico local y push: debe propagar softDeleteGasto y purgar SQLite
        await repo.eliminarGasto(id);
        await syncService.syncToFirestore(auth.currentUser!);

        expect(remote.softDeletedUuids, equals(['u-sqlite-marcar-1']));
        final rowsAfterDeletePush = await harness.db.query('gastos', where: 'id = ?', whereArgs: [id]);
        expect(rowsAfterDeletePush, isEmpty);
      });
    });

    test('updateGastoSyncStatus no sobrescribe firestore_id con NULL y persiste actualizado_en', () async {
      await withIsolatedSqlite((harness) async {
        final id = await harness.insertGastoFixture(
          uuid: 'u-sqlite-guard-1',
          creadoEn: '2026-11-10T10:00:00.000Z',
          actualizadoEn: '2026-11-10T10:00:00.000Z',
          synced: 0,
        );
        await harness.dbHelper.repararFirestoreId(id, 'u-sqlite-guard-1');

        final gastoSinFirestoreId = GastoModel(
          id: id,
          uuid: 'u-sqlite-guard-1',
          fecha: '2026-10-31',
          comercio: 'Automercado Plaza',
          moneda: 'USD',
          totalOriginal: 2500,
          totalUsd: 2500,
          tasaCambio: 40.0,
          categoria: 'Alimentación',
          creadoEn: '2026-11-10T10:00:00.000Z',
          actualizadoEn: '2026-11-10T10:12:00.000Z',
          firestoreId: null,
          synced: 1,
        );

        await harness.dbHelper.updateGastoSyncStatus(gastoSinFirestoreId);

        final rows = await harness.db.query('gastos', where: 'id = ?', whereArgs: [id]);
        expect(rows.first['synced'], equals(1));
        expect(rows.first['firestore_id'], equals('u-sqlite-guard-1'));
        expect(rows.first['actualizado_en'], equals('2026-11-10T10:12:00.000Z'));
      });
    });

    test('repararFirestoreIdsSincronizados repara solo synced=1 válidos, es idempotente y habilita tombstone', () async {
      await withIsolatedSqlite((harness) async {
        final repo = GastoRepository(dbHelper: harness.dbHelper);
        final remote = _FakeRemoteDataSource();
        final auth = _FakeAuth();
        final syncService = SyncService(
          auth: auth,
          repository: repo,
          remoteDataSource: remote,
        );

        final idCorrupto = await harness.insertGastoFixture(
          uuid: 'u-backfill-ok',
          synced: 1,
        );
        final idPendiente = await harness.insertGastoFixture(
          uuid: 'u-backfill-unsynced',
          synced: 0,
        );
        final idInvalido = await harness.insertGastoFixture(
          uuid: 'bad/uuid',
          synced: 1,
        );

        // Forzar firestore_id NULL en las tres filas
        await harness.db.update('gastos', {'firestore_id': null});

        final repairedFirst = await repo.repararFirestoreIdsSincronizados();
        expect(repairedFirst, equals(1));

        final repairedSecond = await repo.repararFirestoreIdsSincronizados();
        expect(repairedSecond, equals(0));

        final rowOk = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [idCorrupto])).first;
        final rowUnsynced = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [idPendiente])).first;
        final rowBad = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [idInvalido])).first;

        expect(rowOk['firestore_id'], equals('u-backfill-ok'));
        expect(rowUnsynced['firestore_id'], isNull);
        expect(rowBad['firestore_id'], isNull);

        // Borrar la fila reparada debe propagar softDeleteGasto al hacer push
        await repo.eliminarGasto(idCorrupto);
        await syncService.syncToFirestore(auth.currentUser!);

        expect(remote.softDeletedUuids, equals(['u-backfill-ok']));
      });
    });

    test('onOpen ejecuta el backfill automático al reabrir una base de datos con filas afectadas', () async {
      SqliteTestHarness.ensureFfiInitialized();
      final tempDir = await Directory.systemTemp.createTemp('rindemas_backfill_test_');
      final dbPath = p.join(tempDir.path, 'test_backfill.db');
      final previousDb = DatabaseHelper.testDatabase;
      Database? db1;
      Database? db2;

      try {
        db1 = await DatabaseHelper.openTestDatabase(
          factory: databaseFactoryFfi,
          path: dbPath,
        );
        final id = await db1.insert('gastos', {
          'uuid': 'u-onopen-1',
          'fecha': '2026-11-15',
          'comercio': 'Panadería',
          'moneda': 'USD',
          'total_original': 500,
          'total_usd': 500,
          'tasa_cambio': 45.0,
          'categoria': 'Alimentación',
          'creado_en': '2026-11-15T10:00:00.000Z',
          'firestore_id': null,
          'synced': 1,
        });
        await db1.close();
        db1 = null;
        DatabaseHelper.resetTestDatabase();

        // Reabrir: _onOpen debe reparar firestore_id automáticamente
        db2 = await DatabaseHelper.openTestDatabase(
          factory: databaseFactoryFfi,
          path: dbPath,
        );
        final rows = await db2.query('gastos', where: 'id = ?', whereArgs: [id]);
        expect(rows.first['firestore_id'], equals('u-onopen-1'));
      } finally {
        if (db1 != null && db1.isOpen) {
          await db1.close();
        }
        if (db2 != null && db2.isOpen) {
          await db2.close();
        }
        DatabaseHelper.resetTestDatabase();
        if (previousDb != null && previousDb.isOpen) {
          DatabaseHelper.setTestDatabase(previousDb);
        }
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
