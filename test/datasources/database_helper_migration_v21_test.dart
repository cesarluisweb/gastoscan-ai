import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/commitments_repository.dart';
import 'package:gastoscan_ai/domain/commitments/commitment_models.dart';
import 'package:gastoscan_ai/domain/monetary/metodo_liquidacion.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  tearDown(() async {
    final db = DatabaseHelper.testDatabase;
    if (db != null && db.isOpen) {
      await db.close();
    }
    DatabaseHelper.resetTestDatabase();
  });

  test('Migracion SQLite v20 -> v21 crea tablas gastos_fijos y soporta pago atomico y reversion', () async {
    final tempDir = Directory.systemTemp.createTempSync('rindemas_v21_test_');
    final dbPath = p.join(tempDir.path, 'mig_v21.db');
    Database? dbV21;

    try {
      // 1. Sembrar base de datos minima en v20
      final dbOld = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 20,
          singleInstance: false,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE gastos (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                uuid TEXT NOT NULL,
                fecha TEXT NOT NULL,
                comercio TEXT NOT NULL,
                moneda TEXT NOT NULL,
                total_original INTEGER NOT NULL,
                total_usd INTEGER NOT NULL,
                total_usdt INTEGER,
                total_eur INTEGER,
                tasa_cambio REAL DEFAULT 1.0,
                tasa_usdt REAL,
                tasa_eur REAL,
                fuente_tasa_cambio TEXT,
                fecha_tasa_cambio TEXT,
                categoria TEXT NOT NULL,
                ruta_foto_local TEXT,
                creado_en TEXT NOT NULL,
                actualizado_en TEXT,
                eliminado_en TEXT,
                firestore_id TEXT,
                synced INTEGER DEFAULT 0,
                ocr_text TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE items_gasto (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                gasto_id INTEGER NOT NULL,
                descripcion TEXT NOT NULL,
                descripcion_norm TEXT DEFAULT '',
                cantidad REAL NOT NULL,
                precio_unitario INTEGER NOT NULL,
                total INTEGER NOT NULL,
                categoria TEXT DEFAULT 'Otros'
              )
            ''');
            await db.execute('''
              CREATE TABLE habito_dias (
                fecha TEXT PRIMARY KEY,
                sin_gasto INTEGER NOT NULL DEFAULT 0,
                recuperado_modo TEXT,
                recuperado_en TEXT,
                gasto_uuid TEXT,
                creado_en TEXT NOT NULL,
                actualizado_en TEXT NOT NULL,
                eliminado_en TEXT,
                synced INTEGER NOT NULL DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE habito_meta (
                clave TEXT PRIMARY KEY,
                valor TEXT NOT NULL,
                actualizado_en TEXT NOT NULL,
                synced INTEGER NOT NULL DEFAULT 0
              )
            ''');
          },
        ),
      );
      await dbOld.close();

      // 2. Migrar a v21
      dbV21 = await DatabaseHelper.openTestDatabase(
        factory: databaseFactoryFfi,
        path: dbPath,
      );

      final versionRes = await dbV21.rawQuery('PRAGMA user_version;');
      expect((versionRes.first['user_version'] as num?)?.toInt(), greaterThanOrEqualTo(21));

      final tables = await dbV21.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('gastos_fijos', 'gastos_fijos_ocurrencias');",
      );
      expect(
        tables.map((r) => r['name']).toSet(),
        equals({'gastos_fijos', 'gastos_fijos_ocurrencias'}),
      );

      // 3. Crear plantilla y registrar pago atomico
      final repo = CommitmentsRepository(dbHelper: DatabaseHelper.instance);
      final tpl = await repo.guardarPlantilla(
        const GastoFijoModel(
          uuid: 'tpl-fibex-1',
          comercio: 'Internet Fibex',
          categoria: 'Servicios',
          moneda: 'USD',
          metodoLiquidacion: MetodoLiquidacion.bsBcv,
          montoEstimado: 3500,
          frecuencia: FrecuenciaCompromiso.mensual,
          diaMes: 5,
          fechaInicio: '2027-01-01',
          vigenteDesde: '2027-01-01',
          creadoEn: '2027-01-01T08:00:00.000Z',
          actualizadoEn: '2027-01-01T08:00:00.000Z',
        ),
        now: DateTime(2027, 1, 1, 8, 0),
      );

      final gasto = GastoModel(
        uuid: '',
        fecha: '2027-01-05',
        comercio: 'Internet Fibex',
        moneda: 'USD',
        totalOriginal: 3500,
        totalUsd: 3500,
        tasaCambio: 51.80,
        categoria: 'Servicios',
        creadoEn: '2027-01-05T10:00:00.000Z',
      );

      final gastoId = await repo.registrarPagoCompromiso(
        gasto: gasto,
        plantillaUuid: tpl.uuid,
        fechaProgramada: '2027-01-05',
        now: DateTime(2027, 1, 5, 10, 0),
      );
      expect(gastoId, greaterThan(0));

      final occsAfterPay = await repo.obtenerOcurrencias();
      expect(occsAfterPay, hasLength(1));
      expect(occsAfterPay.single.estado, EstadoOcurrencia.pagado);
      expect(occsAfterPay.single.gastoUuid, isNotNull);

      // 4. Borrar gasto desde historial revierte automaticamente la ocurrencia a PENDIENTE
      await DatabaseHelper.instance.softDeleteGasto(gastoId);
      final occsAfterDelete = await repo.obtenerOcurrencias();
      expect(occsAfterDelete, isEmpty);
    } finally {
      if (dbV21 != null && dbV21.isOpen) {
        await dbV21.close();
      }
      DatabaseHelper.resetTestDatabase();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });
}
