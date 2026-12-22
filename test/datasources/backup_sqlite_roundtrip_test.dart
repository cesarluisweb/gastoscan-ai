import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/domain/backup/backup_format.dart';
import 'package:gastoscan_ai/services/review_prompt_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DatabaseHelper BACKUP-01 (SQLite real v20)', () {
    test('ida y vuelta completa: gastos, ítems, presupuestos, lista, hábitos, synced=0 y firestore_id=NULL', () async {
      late String exportedJson;

      // 1. Poblar base de datos origen y exportar snapshot
      await withIsolatedSqlite((source) async {
        final gastoId = await source.insertGastoFixture(
          uuid: 'u-roundtrip-1',
          fecha: '2026-12-15',
          comercio: 'Automercado Plaza',
          moneda: 'VES',
          totalOriginal: 450000,
          totalUsd: 10000,
          totalUsdt: 9800,
          totalEur: 9200,
          tasaCambio: 45.0,
          tasaUsdt: 45.92,
          tasaEur: 48.91,
          fuenteTasaCambio: 'VES_DIRECTO',
          fechaTasaCambio: '2026-12-15',
          categoria: 'Alimentación',
          creadoEn: '2026-12-15T14:00:00.000Z',
          actualizadoEn: '2026-12-15T14:05:00.000Z',
          synced: 1,
          ocrText: 'HARINA PAN 2KG',
          items: [
            ItemGastoModel(
              descripcion: 'Harina P.A.N.',
              cantidad: 2,
              precioUnitario: 225000,
              total: 450000,
              categoria: 'Alimentación',
            ),
          ],
        );
        await source.dbHelper.repararFirestoreId(gastoId, 'u-roundtrip-1');

        // Gasto borrado lógicamente: NO debe exportarse
        await source.insertGastoFixture(
          uuid: 'u-deleted-excluded',
          eliminadoEn: '2026-12-16T10:00:00.000Z',
          synced: 0,
        );

        await source.insertCategoriaFixture(nombre: 'Alimentación', presupuestoMensual: 200.0);
        await source.insertPresupuestoMensualFixture(
          anio: 2026,
          mes: 12,
          presupuestoGeneral: 500.0,
          metaAhorro: 100.0,
          moneda: 'USD',
          actualizadoEn: '2026-12-01T08:00:00.000Z',
        );
        await source.db.insert('presupuestos_categorias_mensuales', {
          'anio': 2026,
          'mes': 12,
          'categoria': 'Alimentación',
          'presupuesto': 250.0,
          'moneda': 'USD',
        });
        await source.db.insert('shopping_items', {
          'name': 'Café molido',
          'is_purchased': 1,
          'gasto_id': gastoId,
          'created_at': '2026-12-14T09:00:00.000Z',
        });
        await source.db.insert('habito_dias', {
          'fecha': '2026-12-15',
          'sin_gasto': 0,
          'gasto_uuid': 'u-roundtrip-1',
          'creado_en': '2026-12-15T14:00:00.000Z',
          'actualizado_en': '2026-12-15T14:00:00.000Z',
          'synced': 1,
        });
        await source.db.insert('habito_meta', {
          'clave': 'freeze_activo_desde',
          'valor': '2026-12-01',
          'actualizado_en': '2026-12-01T08:00:00.000Z',
          'synced': 1,
        });

        final snapshot = await source.dbHelper.exportarSnapshotRespaldo();
        expect(snapshot.esquemaSqlite, equals(20));
        expect(snapshot.gastos, hasLength(1));
        expect(snapshot.gastos.single.uuid, equals('u-roundtrip-1'));
        expect(snapshot.shoppingItems.single.gastoUuid, equals('u-roundtrip-1'));
        expect(snapshot.habitoDias, hasLength(1));
        expect(snapshot.habitoMeta, hasLength(1));

        exportedJson = jsonEncode(snapshot.toJson());
        expect(exportedJson.contains('firestore_id'), isFalse);
        expect(exportedJson.contains('ruta_foto_local'), isFalse);
      });

      // 2. Restaurar en base de datos limpia y validar fidelidad + idempotencia
      await withIsolatedSqlite((target) async {
        // Insertar un gasto previo para forzar un ID nuevo distinto al origen
        await target.insertGastoFixture(uuid: 'u-preexisting-other');

        final decoded = BackupDocument.fromJson(
          jsonDecode(exportedJson) as Map<String, dynamic>,
        );

        final first = await target.dbHelper.importarRespaldo(decoded);
        expect(first.gastosInserted, equals(1));
        expect(first.presupuestosInserted, equals(1));
        expect(first.shoppingItemsInserted, equals(1));
        expect(first.habitoDiasInserted, equals(1));
        expect(first.habitoMetaInserted, equals(1));

        final restoredRows = await target.db.query(
          'gastos',
          where: 'uuid = ?',
          whereArgs: ['u-roundtrip-1'],
        );
        expect(restoredRows, hasLength(1));
        final restored = restoredRows.first;
        final newGastoId = restored['id'] as int;
        expect(newGastoId, greaterThan(1));
        expect(restored['total_original'], equals(450000));
        expect(restored['total_usd'], equals(10000));
        expect(restored['total_usdt'], equals(9800));
        expect(restored['total_eur'], equals(9200));
        expect(restored['ocr_text'], equals('HARINA PAN 2KG'));
        expect(restored['synced'], equals(0));
        expect(restored['firestore_id'], isNull);

        // Ítems remapeados al nuevo id y con descripcion_norm poblada
        final items = await target.db.query(
          'items_gasto',
          where: 'gasto_id = ?',
          whereArgs: [newGastoId],
        );
        expect(items, hasLength(1));
        expect(items.first['descripcion'], equals('Harina P.A.N.'));
        expect((items.first['descripcion_norm'] as String).isNotEmpty, isTrue);

        // Lista de compras remapeada al nuevo gasto_id
        final shopRows = await target.db.query('shopping_items');
        expect(shopRows, hasLength(1));
        expect(shopRows.first['gasto_id'], equals(newGastoId));
        expect(shopRows.first['is_purchased'], equals(1));

        // Hábitos restaurados con synced = 0
        final habRows = await target.db.query('habito_dias');
        expect(habRows, hasLength(1));
        expect(habRows.first['synced'], equals(0));
        final metaRows = await target.db.query('habito_meta');
        expect(metaRows, hasLength(1));
        expect(metaRows.first['synced'], equals(0));

        // Segunda restauración del mismo archivo: idempotencia total (0 inserciones)
        final second = await target.dbHelper.importarRespaldo(decoded);
        expect(second.gastosInserted, equals(0));
        expect(second.gastosSkippedActive, equals(1));
        expect(second.presupuestosInserted, equals(0));
        expect(second.presupuestosSkipped, equals(1));
        expect(second.shoppingItemsInserted, equals(0));
        expect(second.habitoDiasInserted, equals(0));
        expect(second.habitoMetaInserted, equals(0));

        // No contamina ReviewPromptService
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(ReviewPromptService.prefNewExpensesCount), isNull);
      });
    });

    test('mes de presupuesto local parcial no se mezcla con categorías del respaldo', () async {
      await withIsolatedSqlite((harness) async {
        // Mes 2026-12 existe localmente solo con presupuesto general (sin categorías)
        await harness.insertPresupuestoMensualFixture(
          anio: 2026,
          mes: 12,
          presupuestoGeneral: 400.0,
          metaAhorro: 80.0,
          moneda: 'USD',
        );

        const doc = BackupDocument(
          esquemaSqlite: 20,
          gastos: [],
          categorias: [],
          presupuestos: [
            BackupPresupuestoMensual(
              anio: 2026,
              mes: 12,
              presupuestoGeneral: 999.0,
              metaAhorro: 10.0,
              moneda: 'USD',
              categorias: {'Alimentación': 300.0},
            ),
            BackupPresupuestoMensual(
              anio: 2026,
              mes: 11,
              presupuestoGeneral: 350.0,
              metaAhorro: 50.0,
              moneda: 'USD',
              categorias: {'Salud': 90.0},
            ),
          ],
          shoppingItems: [],
          habitoDias: [],
          habitoMeta: [],
        );

        final res = await harness.dbHelper.importarRespaldo(doc);
        expect(res.presupuestosSkipped, equals(1));
        expect(res.presupuestosInserted, equals(1));

        // El mes 2026-12 sigue sin categorías inyectadas del respaldo
        final decCats = await harness.db.query(
          'presupuestos_categorias_mensuales',
          where: 'anio = 2026 AND mes = 12',
        );
        expect(decCats, isEmpty);

        // El mes 2026-11 sí se insertó completo
        final novCats = await harness.db.query(
          'presupuestos_categorias_mensuales',
          where: 'anio = 2026 AND mes = 11',
        );
        expect(novCats, hasLength(1));
      });
    });

    test('gastos borrados localmente no se reviven ni reciben fotos salvo autorización explícita', () async {
      await withIsolatedSqlite((harness) async {
        final deletedId = await harness.insertGastoFixture(
          uuid: 'u-local-deleted',
          eliminadoEn: '2026-12-18T12:00:00.000Z',
          synced: 1,
        );
        final activeId = await harness.insertGastoFixture(
          uuid: 'u-local-active',
          actualizadoEn: '2026-12-18T10:00:00.000Z',
          synced: 1,
        );

        final doc = BackupDocument(
          esquemaSqlite: 20,
          gastos: [
            BackupGasto(
              uuid: 'u-local-deleted',
              fecha: '2026-12-15',
              comercio: 'Farmacia',
              moneda: 'USD',
              totalOriginal: 1000,
              totalUsd: 1000,
              tasaCambio: 45.0,
              categoria: 'Salud',
              creadoEn: '2026-12-15T10:00:00.000Z',
              foto: 'fotos/u-local-deleted.jpg',
              fotoSha256: 'a' * 64,
            ),
            BackupGasto(
              uuid: 'u-local-active',
              fecha: '2026-12-15',
              comercio: 'Panadería',
              moneda: 'USD',
              totalOriginal: 500,
              totalUsd: 500,
              tasaCambio: 45.0,
              categoria: 'Alimentación',
              creadoEn: '2026-12-15T10:00:00.000Z',
              foto: 'fotos/u-local-active.jpg',
              fotoSha256: 'b' * 64,
            ),
          ],
          categorias: const [],
          presupuestos: const [],
          shoppingItems: const [],
          habitoDias: const [],
          habitoMeta: const [],
        );

        // Modo por defecto (solo aditivo): borrado se omite; activo sin foto recibe foto sin tocar synced/actualizado_en
        final resDefault = await harness.dbHelper.importarRespaldo(
          doc,
          reviveDeletedLocal: false,
          restoredPhotoPathsByUuid: const {
            'u-local-deleted': '/app/recibo_r_u-local-deleted.jpg',
            'u-local-active': '/app/recibo_r_u-local-active.jpg',
          },
        );
        expect(resDefault.gastosRevived, equals(0));
        expect(resDefault.gastosSkippedDeleted, equals(1));
        expect(resDefault.photosAttached, equals(1));

        final deletedRow = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [deletedId])).first;
        expect(deletedRow['eliminado_en'], isNotNull);
        expect(deletedRow['ruta_foto_local'], isNull);

        final activeRow = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [activeId])).first;
        expect(activeRow['ruta_foto_local'], equals('/app/recibo_r_u-local-active.jpg'));
        expect(activeRow['synced'], equals(1));
        expect(activeRow['actualizado_en'], equals('2026-12-18T10:00:00.000Z'));

        // Con reviveDeletedLocal: true, revive con eliminado_en = NULL y synced = 0
        final resRevive = await harness.dbHelper.importarRespaldo(
          doc,
          reviveDeletedLocal: true,
          restoredPhotoPathsByUuid: const {
            'u-local-deleted': '/app/recibo_r_u-local-deleted.jpg',
          },
        );
        expect(resRevive.gastosRevived, equals(1));
        final revivedRow = (await harness.db.query('gastos', where: 'id = ?', whereArgs: [deletedId])).first;
        expect(revivedRow['eliminado_en'], isNull);
        expect(revivedRow['synced'], equals(0));
        expect(revivedRow['ruta_foto_local'], equals('/app/recibo_r_u-local-deleted.jpg'));
      });
    });

    test('categorias existentes no son sobrescritas al restaurar', () async {
      await withIsolatedSqlite((harness) async {
        await harness.insertCategoriaFixture(nombre: 'Alimentación', presupuestoMensual: 350.0);

        const doc = BackupDocument(
          esquemaSqlite: 20,
          gastos: [],
          categorias: [
            BackupCategoria(nombre: 'Alimentación', presupuestoMensual: 99.0),
            BackupCategoria(nombre: 'Salud', presupuestoMensual: 80.0),
          ],
          presupuestos: [],
          shoppingItems: [],
          habitoDias: [],
          habitoMeta: [],
        );

        final res = await harness.dbHelper.importarRespaldo(doc);
        expect(res.categoriasInserted, equals(1));

        final alim = (await harness.db.query('categorias', where: 'nombre = ?', whereArgs: ['Alimentación'])).first;
        expect(alim['presupuesto_mensual'], equals(350.0));
      });
    });
  });
}
