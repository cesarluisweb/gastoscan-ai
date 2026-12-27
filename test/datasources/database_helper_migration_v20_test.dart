import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/repositories/habito_repository.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';
import '../helpers/test_database_harness.dart';

void main() {
  group('Migracion SQLite v19 -> v20 (tablas de habitos RET-01)', () {
    setUp(() {
      SqliteTestHarness.ensureFfiInitialized();
      DatabaseHelper.resetTestDatabase();
    });

    tearDown(() {
      DatabaseHelper.resetTestDatabase();
    });

    test('Migra base v19 a v20, crea habito_dias/habito_meta y limpia en limpiarBaseDatosLocal', () async {
      final tempDir = Directory.systemTemp.createTempSync('db_migr_v20_');
      final dbPath = p.join(tempDir.path, 'migration_v19_to_v20.db');
      Database? dbV20;

      try {
        // 1. Crear base fisica en v19 sin tablas de habitos
        final dbV19 = await databaseFactoryFfi.openDatabase(
          dbPath,
          options: OpenDatabaseOptions(
            version: 19,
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
                  items TEXT,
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
                CREATE TABLE shopping_items (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  name TEXT NOT NULL,
                  is_purchased INTEGER DEFAULT 0,
                  gasto_id INTEGER,
                  created_at TEXT NOT NULL
                )
              ''');
              await db.execute('''
                CREATE TABLE scan_queue (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  image_path TEXT NOT NULL,
                  status TEXT NOT NULL,
                  extracted_data TEXT,
                  ocr_text TEXT,
                  image_hash TEXT,
                  attempt_count INTEGER DEFAULT 0,
                  last_error TEXT,
                  created_at TEXT NOT NULL
                )
              ''');
              await db.execute('''
                CREATE TABLE categorias (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  nombre TEXT NOT NULL UNIQUE,
                  presupuesto_mensual REAL NOT NULL DEFAULT 0.0
                )
              ''');
              await db.execute('''
                CREATE TABLE presupuestos_mensuales (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  anio INTEGER NOT NULL,
                  mes INTEGER NOT NULL,
                  presupuesto_general REAL NOT NULL DEFAULT 0.0,
                  meta_ahorro REAL NOT NULL DEFAULT 0.0,
                  moneda TEXT DEFAULT 'USD',
                  actualizado_en TEXT,
                  UNIQUE(anio, mes)
                )
              ''');
              await db.execute('''
                CREATE TABLE presupuestos_categorias_mensuales (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  anio INTEGER NOT NULL,
                  mes INTEGER NOT NULL,
                  categoria TEXT NOT NULL,
                  presupuesto REAL NOT NULL DEFAULT 0.0,
                  moneda TEXT DEFAULT 'USD',
                  UNIQUE(anio, mes, categoria)
                )
              ''');
            },
          ),
        );

        await dbV19.insert('gastos', {
          'uuid': 'g-v19-1',
          'fecha': '2026-12-18',
          'comercio': 'Farmatodo',
          'moneda': 'USD',
          'total_original': 1000,
          'total_usd': 1000,
          'categoria': 'Salud',
          'creado_en': '2026-12-18T14:00:00.000',
        });
        await dbV19.close();

        // 2. Abrir con DatabaseHelper (onUpgrade 19 -> 20)
        dbV20 = await DatabaseHelper.openTestDatabase(
          factory: databaseFactoryFfi,
          path: dbPath,
        );

        final versionRes = await dbV20.rawQuery('PRAGMA user_version;');
        expect((versionRes.first['user_version'] as num?)?.toInt(), greaterThanOrEqualTo(20));

        final tables = await dbV20.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('habito_dias', 'habito_meta');",
        );
        expect(tables.map((r) => r['name']).toSet(), equals({'habito_dias', 'habito_meta'}));

        // 3. Validar HabitoRepository sobre la base migrada
        final repo = HabitoRepository(dbHelper: DatabaseHelper.instance);
        final inputs = await repo.obtenerInputsGastos();
        expect(inputs.length, equals(1));
        expect(inputs.first.fecha, equals('2026-12-18'));

        final freezeDesde = await repo.obtenerOInicializarFreezeActivoDesde(
          currentDate: DateTime(2026, 12, 19, 10, 0),
        );
        expect(freezeDesde, equals('2026-12-19'));

        await repo.confirmarSinGasto('2026-12-19', now: DateTime(2026, 12, 19, 11, 0));
        var registros = await repo.obtenerRegistrosHabito();
        expect(registros.length, equals(1));
        expect(registros.first.sinGasto, isTrue);
        expect(registros.first.synced, equals(0));

        // Revocacion genera tombstone con synced=0
        final revoked = await repo.revocarSinGastoSiExiste(
          '2026-12-19',
          now: DateTime(2026, 12, 19, 15, 0),
        );
        expect(revoked, isTrue);
        expect(await repo.obtenerRegistrosHabito(), isEmpty);
        final withDeleted = await repo.obtenerRegistrosHabito(includeDeleted: true);
        expect(withDeleted.length, equals(1));
        expect(withDeleted.first.isDeleted, isTrue);

        // Recuperacion por puesta al dia
        await repo.registrarRecuperacion(
          fechaTarget: '2026-12-17',
          modo: HabitoDiaRecord.modoGasto,
          recuperadoEnIso: '2026-12-19',
          gastoUuid: 'g-rec-17',
          now: DateTime(2026, 12, 19, 16, 0),
        );
        registros = await repo.obtenerRegistrosHabito();
        expect(registros.length, equals(1));
        expect(registros.first.fecha, equals('2026-12-17'));
        expect(registros.first.gastoUuid, equals('g-rec-17'));

        // 4. limpiarBaseDatosLocal borra tambien habito_dias y habito_meta
        await DatabaseHelper.instance.limpiarBaseDatosLocal();
        expect(await repo.obtenerRegistrosHabito(includeDeleted: true), isEmpty);
        expect(await repo.obtenerFreezeActivoDesde(), isNull);
      } finally {
        if (dbV20 != null && dbV20.isOpen) {
          await dbV20.close();
        }
        DatabaseHelper.resetTestDatabase();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    });
  });
}
