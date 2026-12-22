import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/domain/backup/csv_import_parser.dart';
import 'package:gastoscan_ai/domain/backup/historical_rate_book.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/csv_import_service.dart';
import 'package:gastoscan_ai/services/review_prompt_service.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database_harness.dart';

class _NoopSyncService extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _FakeConnectivity extends Fake implements ConnectivityService {
  @override
  Future<bool> isConnected() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final rateBook = HistoricalRateBook.fromMaps(
    usdByDate: const {'2024-06-14': 36.50, '2026-12-15': 45.00},
    eurByDate: const {'2024-06-14': 39.20, '2026-12-15': 48.60},
    usdtByDate: const {'2024-06-14': 40.00, '2026-12-15': 51.00},
  );

  group('CsvImportService (SQLite real v20, lotes, ExpenseTuple y undo)', () {
    test('importa gastos con ExpenseTuple (incluye regla 26 EUR), creado_en=ahora y sin contaminar reseña', () async {
      final tempDir = await Directory.systemTemp.createTemp('rm_csv_import_');
      try {
        await withIsolatedSqlite((harness) async {
          final repo = GastoRepository(dbHelper: harness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final fixedNow = DateTime.utc(2026, 12, 22, 15, 30, 0);
          final service = CsvImportService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => tempDir,
            nowProvider: () => fixedNow,
          );

          const csv = '''
fecha,comercio,monto,moneda,categoria,articulo,referencia,tasa_usd,tasa_eur,tasa_usdt
2024-06-14,Farmacia Antigua,10.00,EUR,Salud,,,,,
2026-12-15,Automercado,450.00,VES,Alimentación,Arroz,,,,
''';

          final preview = CsvImportParser.parse(csvText: csv, rateBook: rateBook);
          expect(preview.readyCount, equals(2));

          final result = await service.importDraftsInBatches(
            drafts: preview.rows,
            sourceName: 'historico.csv',
          );
          expect(result.insertedCount, equals(2));
          expect(result.cancelled, isFalse);

          final rows = await harness.db.query('gastos', orderBy: 'fecha ASC');
          expect(rows, hasLength(2));

          // Gasto EUR de 2024: fecha histórica, creado_en = instante de importación, synced = 0, firestore_id = NULL
          final eurRow = rows.first;
          expect(eurRow['fecha'], equals('2024-06-14'));
          expect(eurRow['creado_en'], equals(fixedNow.toIso8601String()));
          expect(eurRow['actualizado_en'], equals(fixedNow.toIso8601String()));
          expect(eurRow['synced'], equals(0));
          expect(eurRow['firestore_id'], isNull);
          expect(eurRow['moneda'], equals('EUR'));
          // Regla 26 EUR: tasa_cambio almacena la tasa efectiva USD BCV (~36.50)
          expect((eurRow['tasa_cambio'] as num).toDouble(), closeTo(36.50, 0.05));

          // No contamina ReviewPromptService
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getInt(ReviewPromptService.prefNewExpensesCount), isNull);
        });
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('cancelar entre lotes y reanudar no duplica; deshacer omite filas editadas', () async {
      final tempDir = await Directory.systemTemp.createTemp('rm_csv_batch_undo_');
      try {
        await withIsolatedSqlite((harness) async {
          final repo = GastoRepository(dbHelper: harness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final importTime = DateTime.utc(2026, 12, 22, 16, 0, 0);
          final service = CsvImportService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => tempDir,
            nowProvider: () => importTime,
          );

          // Generar 250 filas (2 lotes: 200 + 50)
          final buffer = StringBuffer('fecha,comercio,monto,moneda,categoria\n');
          for (var i = 1; i <= 250; i++) {
            buffer.writeln('2026-12-15,Comercio $i,${i.toStringAsFixed(2)},USD,Otros');
          }

          final preview = CsvImportParser.parse(
            csvText: buffer.toString(),
            rateBook: rateBook,
          );
          expect(preview.readyCount, equals(250));

          // 1. Cancelar después del primer lote (200 filas)
          int batchesReported = 0;
          final partial = await service.importDraftsInBatches(
            drafts: preview.rows,
            sourceName: 'lote_250.csv',
            shouldCancel: () => batchesReported >= 1,
            onProgress: (_, __) => batchesReported++,
          );
          expect(partial.cancelled, isTrue);
          expect(partial.insertedCount, equals(200));

          // 2. Reanudar con el mismo archivo: inserta solo las 50 restantes (0 duplicados)
          final resumed = await service.importDraftsInBatches(
            drafts: preview.rows,
            sourceName: 'lote_250.csv',
          );
          expect(resumed.cancelled, isFalse);
          expect(resumed.insertedCount, equals(50));
          expect(resumed.skippedExistingUuidCount, equals(200));

          final totalRows = await harness.countRows('gastos');
          expect(totalRows, equals(250));

          // 3. Editar 1 fila del último lote antes de deshacer
          final undoRecord = await service.readUndoRecord();
          expect(undoRecord, isNotNull);
          expect(undoRecord!.uuids, hasLength(50));

          final editedUuid = undoRecord.uuids.first;
          await harness.db.update(
            'gastos',
            {'comercio': 'Editado por usuario', 'actualizado_en': '2026-12-22T17:00:00.000Z'},
            where: 'uuid = ?',
            whereArgs: [editedUuid],
          );

          final undoRes = await service.undoLastImport();
          expect(undoRes.softDeletedCount, equals(49));
          expect(undoRes.skippedEditedCount, equals(1));
          expect(await service.readUndoRecord(), isNull);

          // La fila editada permanece activa
          final editedRow = (await harness.db.query('gastos', where: 'uuid = ?', whereArgs: [editedUuid])).first;
          expect(editedRow['eliminado_en'], isNull);
          expect(editedRow['comercio'], equals('Editado por usuario'));
        });
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
