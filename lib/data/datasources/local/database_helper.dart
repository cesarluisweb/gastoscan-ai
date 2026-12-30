import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../../models/gasto_model.dart';
import '../../models/item_gasto_model.dart';
import '../../models/presupuesto_remoto_model.dart';
import '../../models/shopping_item_model.dart';
import '../../models/categoria_model.dart';
import '../../../core/constants/app_constants.dart';
import '../../../domain/backup/backup_format.dart';
import '../../../domain/backup/backup_restore_plan.dart';
import '../../../domain/commitments/commitment_models.dart';
import '../../../domain/monetary/rate_market.dart';
import '../../../domain/monetary/resumen_lente_monetario.dart';
import '../../../domain/radar/price_radar_engine.dart';
import '../../../domain/radar/price_radar_models.dart';

class UnitPriceRef {
  final double precioUsd;
  final String fecha;
  final String comercio;
  final String comercioNorm;
  final double cantidad;
  final int gastoId;

  const UnitPriceRef({
    required this.precioUsd,
    required this.fecha,
    required this.comercio,
    required this.comercioNorm,
    required this.cantidad,
    this.gastoId = 0,
  });
}

class PriceHistory {
  final String descripcionNorm;
  final int registros;
  final UnitPriceRef? mismoComercio;
  final UnitPriceRef? mejorPrecio;
  final List<UnitPriceRef> entradas;

  const PriceHistory({
    this.descripcionNorm = '',
    required this.registros,
    this.mismoComercio,
    this.mejorPrecio,
    this.entradas = const [],
  });

  /// Resuelve la compra más reciente en el comercio indicado a partir de las entradas
  /// o del campo precalculado `mismoComercio`.
  UnitPriceRef? mismoComercioPara(String? comercioActual) {
    if (comercioActual == null || comercioActual.trim().isEmpty) {
      return mismoComercio;
    }
    final norm = DatabaseHelper.normalizeCommerce(comercioActual);
    if (norm.isEmpty) return null;
    if (entradas.isNotEmpty) {
      for (final ref in entradas) {
        if (ref.comercioNorm == norm) return ref;
      }
      return null;
    }
    if (mismoComercio != null &&
        (mismoComercio!.comercioNorm.isEmpty || mismoComercio!.comercioNorm == norm)) {
      return mismoComercio;
    }
    return null;
  }
}

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();
  DatabaseHelper.test();

  /// [E0-01] Inyecta o sustituye la instancia de base de datos para pruebas unitarias.
  @visibleForTesting
  static void setTestDatabase(Database? db) {
    _database = db;
  }

  /// [E0-01] Restablece la instancia de prueba a null.
  @visibleForTesting
  static void resetTestDatabase() {
    _database = null;
  }

  /// [E0-01] Inspecciona la instancia de base de datos actualmente cargada.
  @visibleForTesting
  static Database? get testDatabase => _database;

  /// [E0-01] Abre una base de datos SQLite de prueba en memoria utilizando el esquema
  /// y las migraciones oficiales de produccion de DatabaseHelper (v23).
  @visibleForTesting
  static Future<Database> openTestDatabase({
    required DatabaseFactory factory,
    String? path,
  }) async {
    final dbPath = path ?? inMemoryDatabasePath;
    final db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 23,
        onCreate: instance._createDB,
        onUpgrade: instance._upgradeDB,
        onConfigure: instance._onConfigure,
        onOpen: instance._onOpen,
        singleInstance: false,
      ),
    );
    _database = db;
    return db;
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('gastoscan.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 23,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
      onConfigure: _onConfigure,
      onOpen: _onOpen,
    );
  }

  Future<void> _onOpen(Database db) async {
    try {
      await _repararFirestoreIdsSincronizadosEnDb(db);
    } catch (e) {
      debugPrint('DatabaseHelper: Error en backfill de firestore_id al abrir BD: $e');
    }
  }

  Future<int> _repararFirestoreIdsSincronizadosEnDb(Database db) async {
    return await db.rawUpdate('''
      UPDATE gastos
      SET firestore_id = TRIM(uuid)
      WHERE synced = 1
        AND (firestore_id IS NULL OR TRIM(firestore_id) = '')
        AND uuid IS NOT NULL
        AND TRIM(uuid) != ''
        AND INSTR(uuid, '/') = 0
    ''');
  }

  /// Backfill idempotente: asigna `firestore_id = uuid` en filas ya marcadas como
  /// sincronizadas (`synced = 1`) cuyo `firestore_id` quedó nulo o vacío.
  /// Seguro porque Firestore usa `.doc(gasto.uuid)` y `firestore.rules` exige `uuid == gastoId`.
  Future<int> repararFirestoreIdsSincronizados() async {
    final db = await instance.database;
    return _repararFirestoreIdsSincronizadosEnDb(db);
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE gastos ADD COLUMN firestore_id TEXT');
      await db.execute('ALTER TABLE gastos ADD COLUMN synced INTEGER DEFAULT 0');
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE shopping_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          is_purchased INTEGER DEFAULT 0,
          gasto_id INTEGER,
          created_at TEXT NOT NULL,
          FOREIGN KEY (gasto_id) REFERENCES gastos (id) ON DELETE SET NULL
        )
      ''');
    }
    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE scan_queue (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          image_path TEXT NOT NULL,
          status TEXT NOT NULL,
          extracted_data TEXT,
          created_at TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 5) {
      // El campo items faltaba en las migraciones previas
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN items TEXT');
      } catch (e) {
        // Puede que ya exista si el usuario instaló desde cero en v4
      }
    }
    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS categorias (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          nombre TEXT NOT NULL UNIQUE,
          presupuesto_mensual REAL NOT NULL DEFAULT 0.0
        )
      ''');
      try {
        await db.execute('ALTER TABLE categorias ADD COLUMN presupuesto_mensual REAL NOT NULL DEFAULT 0.0');
      } catch (e) {
        // La columna ya existe si se creó recién
      }
    }
    if (oldVersion < 7) {
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN items TEXT');
      } catch (e) {
        // La columna ya existe si el usuario actualizó desde v4
      }
    }
    if (oldVersion < 8) {
      try {
        await db.execute("ALTER TABLE items_gasto ADD COLUMN categoria TEXT DEFAULT 'Otros'");
      } catch (e) {
        // La columna ya existe
      }
    }
    if (oldVersion < 9) {
      await db.execute('ALTER TABLE gastos ADD COLUMN uuid TEXT');
      await db.execute('ALTER TABLE gastos ADD COLUMN actualizado_en TEXT');
      await db.execute('ALTER TABLE gastos ADD COLUMN eliminado_en TEXT');
      await db.execute('ALTER TABLE gastos ADD COLUMN tasa_cambio REAL DEFAULT 1.0');
      await db.execute('ALTER TABLE gastos ADD COLUMN fuente_tasa_cambio TEXT');
      await db.execute('ALTER TABLE gastos ADD COLUMN fecha_tasa_cambio TEXT');

      await db.execute("UPDATE gastos SET uuid = lower(hex(randomblob(16))) WHERE uuid IS NULL OR uuid = ''");

      await db.execute('UPDATE gastos SET total_original = CAST(ROUND(total_original * 100) AS INTEGER)');
      await db.execute('UPDATE gastos SET total_usd = CAST(ROUND(total_usd * 100) AS INTEGER)');
      await db.execute('UPDATE items_gasto SET precio_unitario = CAST(ROUND(precio_unitario * 100) AS INTEGER)');
      await db.execute('UPDATE items_gasto SET total = CAST(ROUND(total * 100) AS INTEGER)');
    }
    if (oldVersion < 10) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS presupuestos_mensuales (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          anio INTEGER NOT NULL,
          mes INTEGER NOT NULL,
          presupuesto_general REAL NOT NULL DEFAULT 0.0,
          UNIQUE(anio, mes)
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS presupuestos_categorias_mensuales (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          anio INTEGER NOT NULL,
          mes INTEGER NOT NULL,
          categoria TEXT NOT NULL,
          presupuesto REAL NOT NULL DEFAULT 0.0,
          UNIQUE(anio, mes, categoria)
        )
      ''');
      try {
        final now = DateTime.now();
        final anio = now.year;
        final mes = now.month;
        final cats = await db.query('categorias', where: 'presupuesto_mensual > 0');
        for (final row in cats) {
          final catName = row['nombre'] as String;
          final budget = (row['presupuesto_mensual'] as num?)?.toDouble() ?? 0.0;
          if (budget > 0) {
            await db.insert('presupuestos_categorias_mensuales', {
              'anio': anio,
              'mes': mes,
              'categoria': catName,
              'presupuesto': budget,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      } catch (e) {
        // Ignorar si falla migración inicial
      }
    }
    if (oldVersion < 11) {
      try {
        await db.execute("ALTER TABLE presupuestos_mensuales ADD COLUMN moneda TEXT DEFAULT 'USD'");
      } catch (e) {
        // Ignorar si ya existe
      }
      try {
        await db.execute("ALTER TABLE presupuestos_categorias_mensuales ADD COLUMN moneda TEXT DEFAULT 'USD'");
      } catch (e) {
        // Ignorar si ya existe
      }
    }
    if (oldVersion < 12) {
      try {
        await db.execute("ALTER TABLE presupuestos_mensuales ADD COLUMN actualizado_en TEXT");
      } catch (e) {
        // Ignorar si ya existe
      }
    }
    if (oldVersion < 13) {
      try {
        await db.execute("ALTER TABLE presupuestos_mensuales ADD COLUMN meta_ahorro REAL NOT NULL DEFAULT 0.0");
      } catch (e) {
        // Ignorar si ya existe
      }
    }
    if (oldVersion < 14) {
      try {
        await db.execute("ALTER TABLE scan_queue ADD COLUMN ocr_text TEXT");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE scan_queue ADD COLUMN attempt_count INTEGER DEFAULT 0");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE scan_queue ADD COLUMN last_error TEXT");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE gastos ADD COLUMN ocr_text TEXT");
      } catch (_) {}
      try {
        await db.execute('''
          CREATE VIRTUAL TABLE IF NOT EXISTS gastos_fts USING fts5(
            gasto_id UNINDEXED,
            comercio,
            ocr_text,
            tokenize = 'unicode61 remove_diacritics 2'
          )
        ''');
      } catch (_) {
        // Invariante: FTS5 es optimización de búsqueda, nunca bloquea la ejecución en dispositivos sin FTS5
      }
    }
    if (oldVersion < 15) {
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_items_gasto_gasto_id ON items_gasto (gasto_id);');
      } catch (_) {}
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_scan_queue_status ON scan_queue (status);');
      } catch (_) {}
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_gastos_synced ON gastos (synced);');
      } catch (_) {}
    }
    if (oldVersion < 16) {
      try {
        await db.execute("ALTER TABLE scan_queue ADD COLUMN image_hash TEXT");
      } catch (_) {}
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_scan_queue_image_hash ON scan_queue (image_hash);');
      } catch (_) {}
    }
    if (oldVersion < 17) {
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN tasa_usdt REAL');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN total_usdt INTEGER');
      } catch (_) {}

      // Backfill inmutable para gastos existentes:
      // 1. Gastos en divisas (USD, EUR, USDT): total_usdt = total_usd (paridad 1:1)
      await db.execute('''
        UPDATE gastos 
        SET total_usdt = total_usd,
            tasa_usdt = tasa_cambio
        WHERE moneda != 'VES' AND (total_usdt IS NULL OR total_usdt = 0)
      ''');

      // 2. Gastos en VES donde la fuente fue USDT: total_usdt = total_usd
      await db.execute('''
        UPDATE gastos 
        SET total_usdt = total_usd,
            tasa_usdt = tasa_cambio
        WHERE moneda = 'VES' 
          AND fuente_tasa_cambio LIKE '%USDT%' 
          AND (total_usdt IS NULL OR total_usdt = 0)
      ''');

      // 3. Gastos en VES restantes (fallback seguro para inmutabilidad): total_usdt = total_usd
      await db.execute('''
        UPDATE gastos 
        SET total_usdt = total_usd,
            tasa_usdt = tasa_cambio
        WHERE total_usdt IS NULL
      ''');
    }
    if (oldVersion < 18) {
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN tasa_eur REAL');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE gastos ADD COLUMN total_eur INTEGER');
      } catch (_) {}

      // Backfill inmutable para gastos existentes:
      // 1. Gastos en moneda EUR: total_eur = total_original, tasa_eur = tasa_cambio
      await db.execute('''
        UPDATE gastos 
        SET total_eur = total_original,
            tasa_eur = tasa_cambio
        WHERE moneda = 'EUR' AND (total_eur IS NULL OR total_eur = 0)
      ''');

      // 2. Gastos en VES donde la fuente fue EUR: total_eur = total_usd
      await db.execute('''
        UPDATE gastos 
        SET total_eur = total_usd,
            tasa_eur = tasa_cambio
        WHERE moneda = 'VES' 
          AND fuente_tasa_cambio LIKE '%EUR%' 
          AND (total_eur IS NULL OR total_eur = 0)
      ''');
    }
    if (oldVersion < 19) {
      try {
        await db.execute("ALTER TABLE items_gasto ADD COLUMN descripcion_norm TEXT DEFAULT ''");
      } catch (e) {
        debugPrint('DatabaseHelper: columna descripcion_norm ya existe o error en ALTER: $e');
      }

      final rows = await db.query('items_gasto', columns: ['id', 'descripcion']);
      if (rows.isNotEmpty) {
        await db.transaction((txn) async {
          for (var i = 0; i < rows.length; i += 500) {
            final end = (i + 500 > rows.length) ? rows.length : i + 500;
            final batch = txn.batch();
            for (var j = i; j < end; j++) {
              final row = rows[j];
              final id = row['id'] as int?;
              if (id == null) continue;
              final rawDesc = (row['descripcion'] as String?) ?? '';
              final norm = normalizeProductText(rawDesc);
              batch.update(
                'items_gasto',
                {'descripcion_norm': norm},
                where: 'id = ?',
                whereArgs: [id],
              );
            }
            await batch.commit(noResult: true);
          }
        });
      }

      await db.execute('CREATE INDEX IF NOT EXISTS idx_items_gasto_desc_norm ON items_gasto (descripcion_norm);');
    }
    if (oldVersion < 20) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS habito_dias (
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
        CREATE TABLE IF NOT EXISTS habito_meta (
          clave TEXT PRIMARY KEY,
          valor TEXT NOT NULL,
          actualizado_en TEXT NOT NULL,
          synced INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_habito_dias_synced ON habito_dias (synced);');
    }
    if (oldVersion < 21) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS gastos_fijos (
          uuid TEXT PRIMARY KEY,
          comercio TEXT NOT NULL,
          categoria TEXT NOT NULL,
          moneda TEXT NOT NULL,
          metodo_liquidacion TEXT NOT NULL,
          monto_estimado INTEGER NOT NULL,
          frecuencia TEXT NOT NULL,
          dia_mes INTEGER,
          dia_semana INTEGER,
          fecha_inicio TEXT NOT NULL,
          vigente_desde TEXT NOT NULL,
          recordatorio_activo INTEGER NOT NULL DEFAULT 1,
          activo INTEGER NOT NULL DEFAULT 1,
          creado_en TEXT NOT NULL,
          actualizado_en TEXT NOT NULL,
          eliminado_en TEXT,
          synced INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS gastos_fijos_ocurrencias (
          clave TEXT PRIMARY KEY,
          plantilla_uuid TEXT NOT NULL,
          fecha_programada TEXT NOT NULL,
          estado TEXT NOT NULL,
          gasto_uuid TEXT,
          creado_en TEXT NOT NULL,
          actualizado_en TEXT NOT NULL,
          eliminado_en TEXT,
          synced INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_gastos_fijos_synced ON gastos_fijos (synced);');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_synced ON gastos_fijos_ocurrencias (synced);');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_gasto_uuid ON gastos_fijos_ocurrencias (gasto_uuid);');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_plantilla_fecha ON gastos_fijos_ocurrencias (plantilla_uuid, fecha_programada);');
    }
    if (oldVersion < 22) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS radar_observaciones (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          uuid TEXT NOT NULL UNIQUE,
          descripcion TEXT NOT NULL,
          descripcion_norm TEXT NOT NULL,
          comercio TEXT NOT NULL,
          comercio_norm TEXT NOT NULL,
          fecha TEXT NOT NULL,
          precio_original REAL NOT NULL,
          moneda_original TEXT NOT NULL,
          tasa_bcv REAL NOT NULL,
          precio_usd REAL NOT NULL,
          incluye_iva INTEGER NOT NULL DEFAULT 1,
          unidad_texto TEXT,
          creado_en TEXT NOT NULL,
          eliminado_en TEXT
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_fecha ON radar_observaciones (fecha DESC);');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_comercio ON radar_observaciones (comercio_norm);');
    }
    if (oldVersion < 23) {
      try {
        await db.execute('ALTER TABLE radar_observaciones ADD COLUMN lista_id TEXT');
      } catch (e) {
        debugPrint('DatabaseHelper v23: columna lista_id ya existía: $e');
      }
      try {
        await db.execute('ALTER TABLE radar_observaciones ADD COLUMN ruta_foto_local TEXT');
      } catch (e) {
        debugPrint('DatabaseHelper v23: columna ruta_foto_local ya existía: $e');
      }
      await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_lista_id ON radar_observaciones (lista_id);');
    }
  }

  Future<void> _onConfigure(Database db) async {
    // Activa la integridad referencial para borrado en cascada
    await db.execute('PRAGMA foreign_keys = ON;');
  }

  Future<Database> getDatabaseInstance() async {
    return await database;
  }

  Future<void> _createDB(Database db, int version) async {
    // Tabla gastos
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

    // Tabla items_gasto
    await db.execute('''
      CREATE TABLE items_gasto (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        gasto_id INTEGER NOT NULL,
        descripcion TEXT NOT NULL,
        descripcion_norm TEXT DEFAULT '',
        cantidad REAL NOT NULL,
        precio_unitario INTEGER NOT NULL,
        total INTEGER NOT NULL,
        categoria TEXT DEFAULT 'Otros',
        FOREIGN KEY (gasto_id) REFERENCES gastos (id) ON DELETE CASCADE
      )
    ''');

    // Tabla shopping_items
    await db.execute('''
      CREATE TABLE shopping_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        is_purchased INTEGER DEFAULT 0,
        gasto_id INTEGER,
        created_at TEXT NOT NULL,
        FOREIGN KEY (gasto_id) REFERENCES gastos (id) ON DELETE SET NULL
      )
    ''');

    // Tabla scan_queue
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

    // Tabla categorias
    await db.execute('''
      CREATE TABLE categorias (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        nombre TEXT NOT NULL UNIQUE,
        presupuesto_mensual REAL NOT NULL DEFAULT 0.0
      )
    ''');

    // Tabla presupuestos_mensuales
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

    // Tabla presupuestos_categorias_mensuales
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

    // Tablas de hábitos financieros y rachas protegidas (RET-01, v20)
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

    // Tablas de gastos fijos y compromisos recurrentes (FIN-16, v21)
    await db.execute('''
      CREATE TABLE gastos_fijos (
        uuid TEXT PRIMARY KEY,
        comercio TEXT NOT NULL,
        categoria TEXT NOT NULL,
        moneda TEXT NOT NULL,
        metodo_liquidacion TEXT NOT NULL,
        monto_estimado INTEGER NOT NULL,
        frecuencia TEXT NOT NULL,
        dia_mes INTEGER,
        dia_semana INTEGER,
        fecha_inicio TEXT NOT NULL,
        vigente_desde TEXT NOT NULL,
        recordatorio_activo INTEGER NOT NULL DEFAULT 1,
        activo INTEGER NOT NULL DEFAULT 1,
        creado_en TEXT NOT NULL,
        actualizado_en TEXT NOT NULL,
        eliminado_en TEXT,
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE gastos_fijos_ocurrencias (
        clave TEXT PRIMARY KEY,
        plantilla_uuid TEXT NOT NULL,
        fecha_programada TEXT NOT NULL,
        estado TEXT NOT NULL,
        gasto_uuid TEXT,
        creado_en TEXT NOT NULL,
        actualizado_en TEXT NOT NULL,
        eliminado_en TEXT,
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // Índices para búsquedas y filtros rápidos por fecha, categoría, ítems y sincronización
    await db.execute('CREATE INDEX idx_gastos_fecha ON gastos (fecha);');
    await db.execute('CREATE INDEX idx_gastos_categoria ON gastos (categoria);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_items_gasto_gasto_id ON items_gasto (gasto_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_items_gasto_desc_norm ON items_gasto (descripcion_norm);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_scan_queue_status ON scan_queue (status);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_scan_queue_image_hash ON scan_queue (image_hash);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gastos_synced ON gastos (synced);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_habito_dias_synced ON habito_dias (synced);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gastos_fijos_synced ON gastos_fijos (synced);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_synced ON gastos_fijos_ocurrencias (synced);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_gasto_uuid ON gastos_fijos_ocurrencias (gasto_uuid);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gfo_plantilla_fecha ON gastos_fijos_ocurrencias (plantilla_uuid, fecha_programada);');

    // Tabla de observaciones de listas de precios (RADAR-04, separada de gastos)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS radar_observaciones (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        descripcion TEXT NOT NULL,
        descripcion_norm TEXT NOT NULL,
        comercio TEXT NOT NULL,
        comercio_norm TEXT NOT NULL,
        fecha TEXT NOT NULL,
        precio_original REAL NOT NULL,
        moneda_original TEXT NOT NULL,
        tasa_bcv REAL NOT NULL,
        precio_usd REAL NOT NULL,
        incluye_iva INTEGER NOT NULL DEFAULT 1,
        unidad_texto TEXT,
        lista_id TEXT,
        ruta_foto_local TEXT,
        creado_en TEXT NOT NULL,
        eliminado_en TEXT
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_fecha ON radar_observaciones (fecha DESC);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_comercio ON radar_observaciones (comercio_norm);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_radar_obs_lista_id ON radar_observaciones (lista_id);');

    // Tabla virtual FTS5 independiente para búsqueda profunda
    try {
      await db.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS gastos_fts USING fts5(
          gasto_id UNINDEXED,
          comercio,
          ocr_text,
          tokenize = 'unicode61 remove_diacritics 2'
        )
      ''');
    } catch (_) {
      // Invariante: Fallback seguro si FTS5 no está disponible
    }
  }

  static Map<String, dynamic> _itemRow(ItemGastoModel item, int gastoId) {
    final map = item.toMap();
    map['gasto_id'] = gastoId;
    map['descripcion_norm'] = normalizeProductText(item.descripcion);
    map.remove('id');
    return map;
  }

  /// Inserta un gasto con sus ítems asociados de forma atómica en una transacción
  Future<int> insertGasto(GastoModel gasto, List<ItemGastoModel> items) async {
    final db = await instance.database;
    final gastoId = await db.transaction((txn) async {
      final id = await txn.insert('gastos', gasto.toMap());
      for (final item in items) {
        await txn.insert('items_gasto', _itemRow(item, id));
      }
      return id;
    });

    if (gasto.ocrText != null && gasto.ocrText!.trim().isNotEmpty) {
      await syncGastoFts(gastoId, gasto.comercio, gasto.ocrText);
    }
    return gastoId;
  }

  /// Actualiza un gasto y reemplaza sus ítems en una transacción
  Future<void> updateGasto(GastoModel gasto, List<ItemGastoModel> items) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.update(
        'gastos',
        gasto.toMap(),
        where: 'id = ?',
        whereArgs: [gasto.id],
      );

      // Elimina los ítems anteriores y reinserta los actualizados
      await txn.delete('items_gasto', where: 'gasto_id = ?', whereArgs: [gasto.id]);
      if (gasto.id != null) {
        for (final item in items) {
          await txn.insert('items_gasto', _itemRow(item, gasto.id!));
        }
      }
    });

    if (gasto.id != null) {
      if (gasto.ocrText != null && gasto.ocrText!.trim().isNotEmpty) {
        await syncGastoFts(gasto.id!, gasto.comercio, gasto.ocrText);
      } else {
        await deleteGastoFts(gasto.id!);
      }
    }
  }

  /// Marca un gasto como eliminado lógicamente y no sincronizado sin recargar toda la base de datos.
  /// Si el gasto estaba vinculado a una ocurrencia de gasto fijo (`FIN-16`), la revierte a
  /// `PENDIENTE` en la misma transacción.
  Future<int> softDeleteGasto(int id) async {
    final db = await instance.database;
    final nowIso = DateTime.now().toIso8601String();
    final count = await db.transaction((txn) async {
      final rows = await txn.query(
        'gastos',
        columns: ['uuid'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      final gastoUuid = rows.isNotEmpty ? (rows.first['uuid'] as String?) : null;

      final updated = await txn.update(
        'gastos',
        {
          'eliminado_en': nowIso,
          'synced': 0,
          'actualizado_en': nowIso,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      if (updated > 0 && gastoUuid != null && gastoUuid.trim().isNotEmpty) {
        await txn.update(
          'gastos_fijos_ocurrencias',
          {
            'eliminado_en': nowIso,
            'gasto_uuid': null,
            'actualizado_en': nowIso,
            'synced': 0,
          },
          where: "gasto_uuid = ? AND eliminado_en IS NULL AND estado = 'PAGADO'",
          whereArgs: [gastoUuid],
        );
      }

      return updated;
    });
    await deleteGastoFts(id);
    return count;
  }

  /// Revierte el borrado lógico de un gasto (usado por Deshacer en AI-12 y UI),
  /// marcándolo nuevamente como pendiente de sincronización y reindexando FTS.
  Future<int> restoreSoftDeletedGasto(int id) async {
    final db = await instance.database;
    final nowIso = DateTime.now().toIso8601String();
    final count = await db.update(
      'gastos',
      {
        'eliminado_en': null,
        'synced': 0,
        'actualizado_en': nowIso,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count > 0) {
      final restored = await getGastoById(id);
      if (restored != null) {
        await syncGastoFts(id, restored.comercio, restored.ocrText);
      }
    }
    return count;
  }

  /// Desvincula la ruta de la foto local de un gasto en SQLite (cuando el usuario borra la foto para liberar espacio).
  Future<int> clearRutaFotoLocal(int gastoId) async {
    final db = await instance.database;
    return await db.update(
      'gastos',
      {
        'ruta_foto_local': null,
        'actualizado_en': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [gastoId],
    );
  }

  /// Actualiza únicamente `ruta_foto_local` de un gasto sin alterar `synced` ni `actualizado_en`.
  Future<int> updateRutaFotoLocal(int gastoId, String rutaFotoLocal) async {
    final db = await instance.database;
    return await db.update(
      'gastos',
      {
        'ruta_foto_local': rutaFotoLocal,
      },
      where: 'id = ?',
      whereArgs: [gastoId],
    );
  }

  /// Desvincula en lote las rutas de fotos locales de una lista de IDs de gastos.
  Future<int> clearRutasFotosLocales(List<int> gastoIds) async {
    if (gastoIds.isEmpty) return 0;
    final db = await instance.database;
    return await db.transaction((txn) async {
      int count = 0;
      final now = DateTime.now().toIso8601String();
      for (final id in gastoIds) {
        count += await txn.update(
          'gastos',
          {
            'ruta_foto_local': null,
            'actualizado_en': now,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      return count;
    });
  }

  /// Elimina un gasto. Los ítems se eliminan automáticamente gracias a ON DELETE CASCADE.
  /// Si el gasto estaba vinculado a una ocurrencia de gasto fijo (`FIN-16`), la revierte a
  /// `PENDIENTE` en la misma transacción.
  Future<int> deleteGasto(int id) async {
    final db = await instance.database;
    final nowIso = DateTime.now().toIso8601String();
    final count = await db.transaction((txn) async {
      final rows = await txn.query(
        'gastos',
        columns: ['uuid'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      final gastoUuid = rows.isNotEmpty ? (rows.first['uuid'] as String?) : null;

      final deleted = await txn.delete('gastos', where: 'id = ?', whereArgs: [id]);
      if (deleted > 0 && gastoUuid != null && gastoUuid.trim().isNotEmpty) {
        await txn.update(
          'gastos_fijos_ocurrencias',
          {
            'eliminado_en': nowIso,
            'gasto_uuid': null,
            'actualizado_en': nowIso,
            'synced': 0,
          },
          where: "gasto_uuid = ? AND eliminado_en IS NULL AND estado = 'PAGADO'",
          whereArgs: [gastoUuid],
        );
      }
      return deleted;
    });
    await deleteGastoFts(id);
    return count;
  }

  /// Hidrata una lista de filas de gastos con sus ítems en lotes para evitar consultas N+1
  Future<List<GastoModel>> _hydrateGastosWithItems(Database db, List<Map<String, dynamic>> gastosRows) async {
    if (gastosRows.isEmpty) return [];

    final gastoIds = gastosRows.map((m) => m['id'] as int).toList();
    final Map<int, List<ItemGastoModel>> itemsMap = {};

    for (var i = 0; i < gastoIds.length; i += 500) {
      final chunk = gastoIds.sublist(i, (i + 500 > gastoIds.length) ? gastoIds.length : i + 500);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final itemsResult = await db.query(
        'items_gasto',
        where: 'gasto_id IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final itemMap in itemsResult) {
        final gId = itemMap['gasto_id'] as int;
        final item = ItemGastoModel.fromMap(itemMap);
        itemsMap.putIfAbsent(gId, () => []).add(item);
      }
    }

    return gastosRows.map((map) {
      final gId = map['id'] as int;
      final items = itemsMap[gId] ?? [];
      return GastoModel.fromMap(map, items: items);
    }).toList();
  }

  /// Obtiene todos los gastos ordenados de más reciente a más antiguo (sin borrados lógicos)
  Future<List<GastoModel>> getAllGastos() async {
    final db = await instance.database;
    final result = await db.query(
      'gastos', 
      where: 'eliminado_en IS NULL',
      orderBy: 'fecha DESC, id DESC'
    );
    return _hydrateGastosWithItems(db, result);
  }

  /// Obtiene TODOS los gastos, incluyendo los borrados lógicos, para resolver conflictos de sincronización
  Future<List<GastoModel>> getAllGastosConBorrados() async {
    final db = await instance.database;
    final result = await db.query('gastos');
    return _hydrateGastosWithItems(db, result);
  }

  Future<List<GastoModel>> getUnsyncedGastos() async {
    final db = await instance.database;
    final result = await db.query(
      'gastos',
      where: 'synced = 0 OR synced IS NULL',
    );
    return _hydrateGastosWithItems(db, result);
  }

  Future<void> updateGastoSyncStatus(GastoModel gasto) async {
    final db = await instance.database;
    final values = <String, dynamic>{
      'synced': gasto.synced,
    };
    final cleanFirestoreId = gasto.firestoreId?.trim();
    if (cleanFirestoreId != null && cleanFirestoreId.isNotEmpty) {
      values['firestore_id'] = cleanFirestoreId;
    }
    final cleanActualizadoEn = gasto.actualizadoEn?.trim();
    if (cleanActualizadoEn != null && cleanActualizadoEn.isNotEmpty) {
      values['actualizado_en'] = cleanActualizadoEn;
    }
    await db.update(
      'gastos',
      values,
      where: 'id = ?',
      whereArgs: [gasto.id],
    );
  }

  /// Marca un gasto como sincronizado (synced = 1) ÚNICAMENTE si el 'actualizado_en'
  /// local coincide con 'expectedActualizadoEn' (control de concurrencia optimista).
  /// Previene Lost Updates si el usuario modifica localmente el gasto mientras el push
  /// viajaba por la red.
  /// Retorna el número de filas afectadas (1 si tuvo éxito, 0 si divergente en vuelo).
  Future<int> marcarGastoSincronizadoCondicional(
    int id,
    String expectedActualizadoEn, {
    String? firestoreId,
  }) async {
    final db = await instance.database;
    final values = <String, dynamic>{
      'synced': 1,
    };
    if (firestoreId != null) {
      values['firestore_id'] = firestoreId;
    }
    return await db.update(
      'gastos',
      values,
      where: 'id = ? AND (actualizado_en = ? OR (actualizado_en IS NULL AND creado_en = ?))',
      whereArgs: [id, expectedActualizadoEn, expectedActualizadoEn],
    );
  }

  /// Obtiene el año y mes del gasto activo más reciente registrado en la base de datos.
  /// Retorna un mapa {'year': int, 'month': int} o null si no hay gastos registrados.
  Future<Map<String, int>?> getLatestExpenseMonth() async {
    try {
      final db = await database;
      final result = await db.query(
        'gastos',
        columns: ['fecha'],
        where: 'eliminado_en IS NULL',
        orderBy: 'fecha DESC, id DESC',
        limit: 1,
      );
      if (result.isEmpty) return null;
      final fecha = result.first['fecha'] as String?;
      if (fecha == null || fecha.length < 7) return null;
      final parts = fecha.split('-');
      if (parts.length >= 2) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (y != null && m != null && y >= 2000 && m >= 1 && m <= 12) {
          return {'year': y, 'month': m};
        }
      }
      return null;
    } catch (e) {
      debugPrint('DatabaseHelper: Error en getLatestExpenseMonth: $e');
      return null;
    }
  }

  /// Devuelve las cadenas crudas `creado_en` (incluyendo registros con soft-delete)
  /// cuyo prefijo de fecha `YYYY-MM-DD` cae dentro del rango inclusivo `[startDateIso, endDateIso]`.
  /// Incluir soft-deleted evita que borrar accidentalmente el primer gasto desplace
  /// el inicio de observación del mes.
  Future<List<String>> getCreadoEnCandidatesInRange(
    String startDateIso,
    String endDateIso,
  ) async {
    try {
      final db = await database;
      final rows = await db.query(
        'gastos',
        columns: ['creado_en'],
        where:
            'creado_en IS NOT NULL AND TRIM(creado_en) != ? AND substr(creado_en, 1, 10) >= ? AND substr(creado_en, 1, 10) <= ?',
        whereArgs: ['', startDateIso, endDateIso],
      );
      return rows
          .map((r) => r['creado_en'])
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('DatabaseHelper: Error en getCreadoEnCandidatesInRange: $e');
      return const [];
    }
  }

  /// Indica si existe al menos un gasto activo con `fecha` estrictamente anterior al día 1 de `(anio, mes)`.
  Future<bool> hasActiveExpensesBefore(int anio, int mes) async {
    try {
      final db = await database;
      final startPrefix =
          '${anio.toString().padLeft(4, '0')}-${mes.toString().padLeft(2, '0')}-01';
      final rows = await db.query(
        'gastos',
        columns: ['id'],
        where: 'eliminado_en IS NULL AND fecha < ?',
        whereArgs: [startPrefix],
        limit: 1,
      );
      return rows.isNotEmpty;
    } catch (e) {
      debugPrint('DatabaseHelper: Error en hasActiveExpensesBefore: $e');
      return false;
    }
  }

  /// Devuelve el número total de gastos activos (`eliminado_en IS NULL`) en la base local.
  Future<int> getActiveExpensesCount() async {
    try {
      final db = await database;
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM gastos WHERE eliminado_en IS NULL',
      );
      if (rows.isEmpty) return 0;
      final raw = rows.first['cnt'];
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      return int.tryParse(raw?.toString() ?? '0') ?? 0;
    } catch (e) {
      debugPrint('DatabaseHelper: Error en getActiveExpensesCount: $e');
      return 0;
    }
  }

  /// Obtiene los gastos de un mes y año específicos
  Future<List<GastoModel>> getGastosByMonth(int year, int month) async {
    final db = await instance.database;
    final monthStr = month.toString().padLeft(2, '0');
    final pattern = '$year-$monthStr%';

    final result = await db.query(
      'gastos',
      where: 'fecha LIKE ? AND eliminado_en IS NULL',
      whereArgs: [pattern],
      orderBy: 'fecha DESC, id DESC',
    );
    return _hydrateGastosWithItems(db, result);
  }

  /// Calcula los totales del mes (suma en USD, VES, USDT y EUR) usando el agregador canónico ResumenLenteMonetario (A-16).
  Future<Map<String, double>> getMonthlyTotals(int year, int month) async {
    final gastos = await getGastosByMonth(year, month);
    final resUsd = ResumenLenteMonetario.calcular(monedaLente: 'USD', gastos: gastos);
    final resVes = ResumenLenteMonetario.calcular(monedaLente: 'VES', gastos: gastos);
    final resUsdt = ResumenLenteMonetario.calcular(monedaLente: 'USDT', gastos: gastos);
    final resEur = ResumenLenteMonetario.calcular(monedaLente: 'EUR', gastos: gastos);

    return {
      'USD': resUsd.totalMostradoDisplay,
      'VES': resVes.totalMostradoDisplay,
      'USDT': resUsdt.totalMostradoDisplay,
      'EUR': resEur.totalMostradoDisplay,
    };
  }

  /// Calcula el desglose de gastos agrupado por categoría para el mes.
  /// Si [moneda] es 'VES', devuelve los montos en Bolívares.
  /// Si es 'USDT', devuelve los montos calculados bajo el lente USDT.
  /// Si es 'USD', devuelve los montos en Dólares.
  Future<Map<String, double>> getCategoryTotals(int year, int month, {String moneda = 'USD'}) async {
    final db = await instance.database;
    final monthStr = month.toString().padLeft(2, '0');
    final pattern = '$year-$monthStr%';

    final gastosRows = await db.query(
      'gastos',
      columns: ['id', 'moneda', 'total_original', 'total_usd', 'total_usdt', 'total_eur', 'tasa_cambio', 'tasa_usdt', 'tasa_eur', 'categoria'],
      where: 'fecha LIKE ? AND eliminado_en IS NULL',
      whereArgs: [pattern],
    );

    if (gastosRows.isEmpty) {
      return {};
    }

    final gastoIds = gastosRows.map((g) => g['id'] as int).toList();
    final Map<int, List<Map<String, dynamic>>> itemsMap = {};
    for (var i = 0; i < gastoIds.length; i += 500) {
      final chunk = gastoIds.sublist(i, (i + 500 > gastoIds.length) ? gastoIds.length : i + 500);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final itemsResult = await db.query(
        'items_gasto',
        columns: ['gasto_id', 'categoria', 'total'],
        where: 'gasto_id IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final row in itemsResult) {
        final gId = row['gasto_id'] as int;
        itemsMap.putIfAbsent(gId, () => []).add(row);
      }
    }

    final Map<String, double> categoryMap = {};

    for (final g in gastosRows) {
      final gastoId = g['id'] as int;
      final gastoMoneda = (g['moneda'] as String?) ?? 'VES';
      final totalOrig = ((g['total_original'] as num?)?.toInt() ?? 0) / 100.0;
      final totalUsd = ((g['total_usd'] as num?)?.toInt() ?? 0) / 100.0;
      final totalUsdtInt = (g['total_usdt'] as num?)?.toInt();
      final tasaUsdt = (g['tasa_usdt'] as num?)?.toDouble();
      final totalUsdt = (totalUsdtInt != null)
          ? (totalUsdtInt / 100.0)
          : (gastoMoneda == 'USD'
              ? totalUsd
              : ((tasaUsdt != null && tasaUsdt > 0) ? (gastoMoneda == 'VES' ? totalOrig / tasaUsdt : 0.0) : 0.0));
      final totalEurInt = (g['total_eur'] as num?)?.toInt();
      final tasaEur = (g['tasa_eur'] as num?)?.toDouble();
      final totalEur = (totalEurInt != null)
          ? (totalEurInt / 100.0)
          : ((tasaEur != null && tasaEur > 0) ? (gastoMoneda == 'VES' ? totalOrig / tasaEur : 0.0) : 0.0);
      final tasa = (g['tasa_cambio'] as num?)?.toDouble() ?? 1.0;
      final gastoCat = AppConstants.normalizarCategoria(g['categoria'] as String?);

      final double targetTotal;
      if (moneda == 'VES') {
        targetTotal = (gastoMoneda == 'VES') ? totalOrig : totalUsd * (tasa > 0 ? tasa : 1.0);
      } else if (moneda == 'USDT') {
        targetTotal = totalUsdt;
      } else if (moneda == 'EUR') {
        targetTotal = totalEur;
      } else {
        targetTotal = totalUsd;
      }

      final items = itemsMap[gastoId] ?? const [];

      if (items.isEmpty) {
        categoryMap[gastoCat] = (categoryMap[gastoCat] ?? 0.0) + targetTotal;
      } else {
        double sumItems = 0.0;
        for (final item in items) {
          sumItems += ((item['total'] as num?)?.toInt() ?? 0) / 100.0;
        }

        for (final item in items) {
          final cat = AppConstants.normalizarCategoria((item['categoria'] as String?) ?? gastoCat);
          final itemTotal = ((item['total'] as num?)?.toInt() ?? 0) / 100.0;
          final ratio = sumItems > 0 ? (itemTotal / sumItems) : (1.0 / items.length);
          final allocated = ratio * targetTotal;
          categoryMap[cat] = (categoryMap[cat] ?? 0.0) + allocated;
        }
      }
    }

    return categoryMap;
  }

  static String normalizeProductText(String text) {
    return ItemGastoModel.stripLeadingPosUnitPrefix(text)
        .replaceAll(RegExp(r'\s*\([GERgerExX]+\)\s*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*-(G|E|R)\s*$', caseSensitive: false), '')
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll('ç', 'c')
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static const Set<String> _genericCommercePlaceholders = {
    'compra general',
    'otro comercio',
    'comercio no especificado',
    'comercio desconocido',
    'comercio',
    'varios',
    'gasto general',
    'sin comercio',
    'sin nombre',
  };

  static const Set<String> _commerceNoiseTokens = {
    'ca',
    'sa',
    'srl',
    'rl',
    'cc',
    'compania',
    'anonima',
    'sociedad',
    'rif',
    'sucursal',
    'suc',
    'centro',
    'comercial',
    'inversiones',
    'inv',
    'distribuidora',
    'dist',
    'corporacion',
    'corp',
  };

  static bool _isAsciiDigitCodeUnit(int unit) => unit >= 0x30 && unit <= 0x39;

  /// Normaliza el nombre de un comercio para comparaciones deterministas:
  /// minúsculas, sin acentos, sin RIF, sin sufijos societarios o de centro comercial
  /// (ej. C.A., S.A., C.C.) y colapsando espacios entre palabras alfabéticas
  /// (ej. "New Market" == "Newmarket", "Farma Todo" == "Farmatodo", "E.P.A." == "EPA"),
  /// preservando separación únicamente entre dígitos adyacentes.
  static String normalizeCommerce(String text) {
    var clean = text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll('ç', 'c')
        .replaceAll(RegExp(r"['’]s\b"), '')
        .replaceAll(RegExp(r'\b(?:rif\s*)?[jvgpe]\s*[-.]?\s*\d{5,10}(?:[-.]?\d)?\b'), ' ')
        .replaceAll(RegExp(r'\bc\s*\.\s*a\s*\.?(?=\s|$|,)'), ' ')
        .replaceAll(RegExp(r'\bs\s*\.\s*a\s*\.?(?=\s|$|,)'), ' ')
        .replaceAll(RegExp(r'\bs\s*\.\s*r\s*\.\s*l\s*\.?(?=\s|$|,)'), ' ')
        .replaceAll(RegExp(r'\br\s*\.\s*l\s*\.?(?=\s|$|,)'), ' ')
        .replaceAll(RegExp(r'\bc\s*\.\s*c\s*\.?(?=\s|$|,)'), ' ')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (clean.isEmpty || _genericCommercePlaceholders.contains(clean)) {
      return '';
    }

    final words = clean.split(' ').where((w) => w.isNotEmpty).map((w) {
      if (w == 'automercados') return 'automercado';
      if (w == 'supermercados') return 'supermercado';
      if (w == 'hipermercados') return 'hipermercado';
      if (w == 'farmacias') return 'farmacia';
      if (w == 'plazas') return 'plaza';
      return w;
    }).toList();

    final filtered = words.where((w) => !_commerceNoiseTokens.contains(w)).toList();
    final effectiveWords = filtered.isNotEmpty ? filtered : words;
    final spacedResult = effectiveWords.join(' ').trim();
    if (_genericCommercePlaceholders.contains(spacedResult)) return '';

    final buffer = StringBuffer();
    for (int i = 0; i < effectiveWords.length; i++) {
      final current = effectiveWords[i];
      if (i > 0) {
        final prev = effectiveWords[i - 1];
        final prevEndsDigit = _isAsciiDigitCodeUnit(prev.codeUnitAt(prev.length - 1));
        final currStartsDigit = _isAsciiDigitCodeUnit(current.codeUnitAt(0));
        if (prevEndsDigit && currStartsDigit) {
          buffer.write(' ');
        }
      }
      buffer.write(current);
    }

    final compact = buffer.toString();
    final compactPlaceholders = <String>{
      'comprageneral',
      'otrocomercio',
      'comercionoespecificado',
      'comerciodesconocido',
      'comercio',
      'varios',
      'gastogeneral',
      'sincomercio',
      'sinnombre',
    };
    if (compactPlaceholders.contains(compact)) return '';
    return compact;
  }

  /// Formatea el nombre del comercio para mostrarlo limpio en la interfaz (sin RIF ni sufijos fiscales).
  static String formatCommerceDisplay(String text) {
    var clean = text
        .replaceAll(RegExp(r'\b(?:RIF\s*[:.]?\s*)?[JVGPEjvgpe]\s*[-.]?\s*\d{5,10}(?:[-.]?\d)?\b'), '')
        .replaceAll(RegExp(r',?\s*\b(?:C\.?\s*A\.?|S\.?\s*A\.?|S\.?\s*R\.?\s*L\.?|R\.?\s*L\.?|C\.?\s*C\.?)\s*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (clean.isEmpty || _genericCommercePlaceholders.contains(clean.toLowerCase())) {
      return 'Otro comercio';
    }

    final hasLetters = clean.contains(RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]'));
    final isAllUpper = hasLetters && clean == clean.toUpperCase();
    final isAllLower = hasLetters && clean == clean.toLowerCase();
    if (isAllUpper || isAllLower) {
      clean = clean.split(' ').map((word) {
        if (word.isEmpty) return word;
        final lower = word.toLowerCase();
        return lower[0].toUpperCase() + lower.substring(1);
      }).join(' ');
    }
    return clean;
  }

  /// Formatea una fecha ISO (yyyy-MM-dd) como etiqueta relativa en español:
  /// `hoy`, `ayer`, `hace N días`, `hace N semanas`, `hace N meses`.
  static String formatRelativePriceDate(String fechaIso, {DateTime? referenceDate}) {
    final days = daysBetweenIsoAndReference(fechaIso, referenceDate: referenceDate);
    if (days == null || days <= 0) return 'hoy';
    if (days == 1) return 'ayer';
    if (days < 7) return 'hace $days días';
    if (days < 30) {
      final weeks = days ~/ 7;
      return weeks <= 1 ? 'hace 1 semana' : 'hace $weeks semanas';
    }
    final months = days ~/ 30;
    return months <= 1 ? 'hace 1 mes' : 'hace $months meses';
  }

  /// Calcula la diferencia en días calendario entre una fecha ISO y la fecha de referencia.
  static int? daysBetweenIsoAndReference(String fechaIso, {DateTime? referenceDate}) {
    final raw = fechaIso.trim();
    if (raw.length < 10) return null;
    final parsed = DateTime.tryParse(raw.substring(0, 10));
    if (parsed == null) return null;
    final ref = referenceDate ?? DateTime.now();
    final refUtc = DateTime.utc(ref.year, ref.month, ref.day);
    final parsedUtc = DateTime.utc(parsed.year, parsed.month, parsed.day);
    return refUtc.difference(parsedUtc).inDays;
  }

  static bool isTaxItem(String descripcion) {
    if (ItemGastoModel.isTaxDescription(descripcion)) return true;
    final clean = normalizeProductText(descripcion);
    if (clean.isEmpty) return false;
    final taxKeywords = ['iva', 'iva 16', 'iva 8', 'iva g', 'iva r', 'impuesto', 'tax'];
    return taxKeywords.any((kw) => clean == kw || clean.startsWith('$kw ') || clean.contains('iva 16') || clean.contains('iva 8'));
  }

  /// Calcula el factor de ajuste a precio de anaquel (`1.16`, `1.08` o `1.0`) para un
  /// ítem perteneciente a una factura con renglón separado de IVA (Opción A histórica
  /// o fallback `renglonSeparado`).
  ///
  /// Solo aplica el factor si el ítem conserva marcador fiscal explícito `(G)` o `(R)`
  /// **y** el impuesto registrado en ese `gasto_id` cuadra de forma estricta (en centavos)
  /// con el 16% o el 8% de la base gravada acumulada del mismo gasto.
  ///
  /// Retorna `null` si el ítem está marcado `(G)`/`(R)` pero la proporción fiscal del gasto
  /// es ambigua o inconsistente (ej. tasas mixtas no separables), para que el comparador
  /// omita la muestra en lugar de inventar un precio erróneo.
  static double? shelfPriceTaxFactor({
    required String descripcion,
    required int taxCents,
    required int gravadoBaseCents,
    required int gravadoItemCount,
    int reducidoBaseCents = 0,
    int reducidoItemCount = 0,
  }) {
    final bool isG = ItemGastoModel.hasGravadoSuffix(descripcion);
    final bool isR = ItemGastoModel.hasReducidoSuffix(descripcion);
    if (!isG && !isR) return 1.0;
    if (taxCents <= 0) return 1.0;

    final int totalTaxedCount = gravadoItemCount + reducidoItemCount;
    final int tol = ((totalTaxedCount > 0 ? totalTaxedCount : 1) / 2.0).ceil() + 1;

    // Caso 1: Factura con G (16%) y/o R (8%) comprobable al centavo
    if (gravadoBaseCents > 0 || reducidoBaseCents > 0) {
      final int expectedMixed = (gravadoBaseCents * 16 + reducidoBaseCents * 8 + 50) ~/ 100;
      if ((taxCents - expectedMixed).abs() <= tol) {
        return isR ? 1.08 : 1.16;
      }
      // Caso 2: Factura histórica donde un producto al 8% vino marcado como (G)
      if (isG && reducidoBaseCents == 0 && gravadoBaseCents > 0) {
        final int expected8 = (gravadoBaseCents * 8 + 50) ~/ 100;
        if ((taxCents - expected8).abs() <= tol) {
          return 1.08;
        }
      }
    }

    // Hay marcador fiscal y renglón de IVA en el gasto, pero el monto no cuadra con 16% ni 8%:
    // muestra ambigua -> excluir de la comparación en vez de distorsionar el historial.
    return null;
  }

  /// Calcula el factor de ajuste a precio de anaquel para el ítem actual en revisión o
  /// edición, aplicando exactamente la misma lógica simétrica que el comparador histórico.
  static double shelfPriceFactorForCurrentItems({
    required ItemGastoModel targetItem,
    required List<ItemGastoModel> allItems,
  }) {
    if (targetItem.baseImponibleOriginal != null) return 1.0;
    int taxCents = 0;
    int gBaseCents = 0;
    int gCount = 0;
    int rBaseCents = 0;
    int rCount = 0;
    for (final it in allItems) {
      if (ItemGastoModel.isIvaOnlyDescription(it.descripcion)) {
        taxCents += it.total;
      } else if (ItemGastoModel.hasGravadoSuffix(it.descripcion)) {
        gBaseCents += it.total;
        gCount++;
      } else if (ItemGastoModel.hasReducidoSuffix(it.descripcion)) {
        rBaseCents += it.total;
        rCount++;
      }
    }
    final factor = shelfPriceTaxFactor(
      descripcion: targetItem.descripcion,
      taxCents: taxCents,
      gravadoBaseCents: gBaseCents,
      gravadoItemCount: gCount,
      reducidoBaseCents: rBaseCents,
      reducidoItemCount: rCount,
    );
    return factor ?? 1.0;
  }

  /// Extrae el precio unitario equivalente en USD para una fila de `items_gasto` unida con `gastos`.
  static double _unitPriceUsd(Map<String, dynamic> row) {
    final moneda = row['moneda'] as String? ?? 'USD';
    final tasaRow = (row['tasa_cambio'] as num?)?.toDouble() ?? 1.0;
    final totalOrig = (row['total_original'] as num?)?.toDouble() ?? 0.0;
    final totalUsd = (row['total_usd'] as num?)?.toDouble() ?? 0.0;
    final cant = (row['cantidad'] as num?)?.toDouble() ?? 1.0;
    final totalItem = (row['total'] as num?)?.toDouble() ?? 0.0;
    final precioUnitItem = (row['precio_unitario'] as num?)?.toDouble() ?? 0.0;

    double unitPriceInCurrency;
    if (totalItem > 0 && cant > 0) {
      unitPriceInCurrency = (totalItem / 100.0) / cant;
    } else {
      unitPriceInCurrency = precioUnitItem / 100.0;
    }

    final double itemTotalInCurrency = totalItem > 0
        ? totalItem / 100.0
        : (precioUnitItem / 100.0) * (cant > 0 ? cant : 1.0);

    double tasa = tasaRow > 0 ? tasaRow : 1.0;
    if (tasa == 1.0 && totalOrig > 0 && totalUsd > 0 && (totalOrig / totalUsd) > 2.0) {
      tasa = totalOrig / totalUsd;
    }

    double prevUsd = unitPriceInCurrency;
    if (moneda == 'VES') {
      prevUsd = unitPriceInCurrency / tasa;
    } else {
      // Comparar el total de línea del ítem (no el precio unitario) para no dividir
      // por la tasa BCV cuando un producto pesado tiene cantidad < 0.5 (ej. 0.45 kg).
      if (totalUsd > 0 && itemTotalInCurrency > (totalUsd / 100.0) * 2.0 && tasa > 1.0) {
        prevUsd = unitPriceInCurrency / tasa;
      }
    }
    return prevUsd;
  }

  /// Consulta en un solo lote el historial de precios unitarios en USD dentro de la ventana de días.
  Future<Map<String, PriceHistory>> findPriceHistory(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async {
    final validDescs = <String>{};
    for (final raw in descripcionesNormalizadas) {
      final norm = normalizeProductText(raw);
      if (norm.length > 2 && !isTaxItem(norm)) {
        validDescs.add(norm);
      }
    }
    if (validDescs.isEmpty) return {};

    final db = await instance.database;
    final ref = referenceDate ?? DateTime.now();
    final refUtc = DateTime.utc(ref.year, ref.month, ref.day);
    final cutoffUtc = refUtc.subtract(Duration(days: diasVentana));
    final fechaLimiteIso =
        '${cutoffUtc.year.toString().padLeft(4, '0')}-${cutoffUtc.month.toString().padLeft(2, '0')}-${cutoffUtc.day.toString().padLeft(2, '0')}';

    String comercioActualNorm = normalizeCommerce(comercioActual ?? '');
    if (comercioActualNorm.isEmpty && excludeGastoId != null) {
      final currentRows = await db.query(
        'gastos',
        columns: ['comercio'],
        where: 'id = ?',
        whereArgs: [excludeGastoId],
        limit: 1,
      );
      if (currentRows.isNotEmpty) {
        comercioActualNorm = normalizeCommerce((currentRows.first['comercio'] as String?) ?? '');
      }
    }

    final descList = validDescs.toList();
    final placeholders = List.filled(descList.length, '?').join(',');
    final whereArgs = <Object?>[
      ...descList,
      fechaLimiteIso,
      if (excludeGastoId != null) excludeGastoId,
    ];

    final result = await db.rawQuery('''
      SELECT i.precio_unitario, i.cantidad, i.total, i.descripcion, i.descripcion_norm,
             g.id as gasto_id, g.fecha, g.moneda, g.total_original, g.total_usd, g.comercio, g.tasa_cambio,
             (SELECT COALESCE(SUM(t.total), 0)
                FROM items_gasto t
               WHERE t.gasto_id = g.id
                 AND (t.descripcion_norm = 'iva'
                      OR t.descripcion_norm = 'impuesto'
                      OR t.descripcion_norm = 'impuestos'
                      OR t.descripcion_norm LIKE 'impuesto iva%'
                      OR t.descripcion_norm LIKE 'iva %')
                 AND t.descripcion_norm NOT LIKE '%igtf%') AS tax_cents,
             (SELECT COALESCE(SUM(t.total), 0)
                FROM items_gasto t
               WHERE t.gasto_id = g.id
                 AND UPPER(TRIM(t.descripcion)) LIKE '%(G)'
                 AND t.descripcion_norm != 'iva'
                 AND t.descripcion_norm != 'impuesto'
                 AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                 AND t.descripcion_norm NOT LIKE 'iva %') AS g_cents,
             (SELECT COUNT(1)
                FROM items_gasto t
               WHERE t.gasto_id = g.id
                 AND UPPER(TRIM(t.descripcion)) LIKE '%(G)'
                 AND t.descripcion_norm != 'iva'
                 AND t.descripcion_norm != 'impuesto'
                 AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                 AND t.descripcion_norm NOT LIKE 'iva %') AS g_count,
             (SELECT COALESCE(SUM(t.total), 0)
                FROM items_gasto t
               WHERE t.gasto_id = g.id
                 AND UPPER(TRIM(t.descripcion)) LIKE '%(R)'
                 AND t.descripcion_norm != 'iva'
                 AND t.descripcion_norm != 'impuesto'
                 AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                 AND t.descripcion_norm NOT LIKE 'iva %') AS r_cents,
             (SELECT COUNT(1)
                FROM items_gasto t
               WHERE t.gasto_id = g.id
                 AND UPPER(TRIM(t.descripcion)) LIKE '%(R)'
                 AND t.descripcion_norm != 'iva'
                 AND t.descripcion_norm != 'impuesto'
                 AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                 AND t.descripcion_norm NOT LIKE 'iva %') AS r_count
      FROM items_gasto i
      JOIN gastos g ON i.gasto_id = g.id
      WHERE i.descripcion_norm IN ($placeholders)
        AND g.eliminado_en IS NULL
        AND substr(g.fecha, 1, 10) >= ?
        ${excludeGastoId != null ? 'AND g.id != ?' : ''}
      ORDER BY g.fecha DESC, g.id DESC
      LIMIT 600
    ''', whereArgs);

    final grouped = <String, List<UnitPriceRef>>{};
    for (final row in result) {
      final prevDesc = (row['descripcion'] as String?) ?? '';
      if (isTaxItem(prevDesc)) continue;

      final normDesc = ((row['descripcion_norm'] as String?)?.isNotEmpty == true)
          ? (row['descripcion_norm'] as String)
          : normalizeProductText(prevDesc);
      if (!validDescs.contains(normDesc)) continue;

      final fechaStr = (row['fecha'] as String?) ?? '';
      final ageDays = daysBetweenIsoAndReference(fechaStr, referenceDate: refUtc);
      if (ageDays == null || ageDays > diasVentana) continue;

      final rawPrevUsd = _unitPriceUsd(row);
      if (rawPrevUsd <= 0) continue;

      final int taxCents = (row['tax_cents'] as num?)?.toInt() ?? 0;
      final int gCents = (row['g_cents'] as num?)?.toInt() ?? 0;
      final int gCount = (row['g_count'] as num?)?.toInt() ?? 0;
      final int rCents = (row['r_cents'] as num?)?.toInt() ?? 0;
      final int rCount = (row['r_count'] as num?)?.toInt() ?? 0;

      final double? taxFactor = shelfPriceTaxFactor(
        descripcion: prevDesc,
        taxCents: taxCents,
        gravadoBaseCents: gCents,
        gravadoItemCount: gCount,
        reducidoBaseCents: rCents,
        reducidoItemCount: rCount,
      );
      if (taxFactor == null) continue;
      final prevUsd = rawPrevUsd * taxFactor;

      final cant = (row['cantidad'] as num?)?.toDouble() ?? 1.0;
      final rawComercio = (row['comercio'] as String?) ?? 'Otro comercio';
      final gastoId = (row['gasto_id'] as num?)?.toInt() ?? 0;

      grouped.putIfAbsent(normDesc, () => []).add(
        UnitPriceRef(
          precioUsd: prevUsd,
          fecha: fechaStr,
          comercio: formatCommerceDisplay(rawComercio),
          comercioNorm: normalizeCommerce(rawComercio),
          cantidad: cant,
          gastoId: gastoId,
        ),
      );
    }

    final output = <String, PriceHistory>{};
    for (final entry in grouped.entries) {
      final descNorm = entry.key;
      final refs = entry.value;
      if (refs.isEmpty) continue;

      UnitPriceRef? mismoComercio;
      if (comercioActualNorm.isNotEmpty) {
        for (final r in refs) {
          if (r.comercioNorm == comercioActualNorm) {
            mismoComercio = r;
            break;
          }
        }
      }

      // Mejor precio: prioriza compras vigentes (0..30 días) si existen; si no, menor de la ventana.
      final refsVigentes = refs.where((r) {
        final d = daysBetweenIsoAndReference(r.fecha, referenceDate: refUtc);
        return d != null && d <= 30;
      }).toList();
      final poolMejor = refsVigentes.isNotEmpty ? refsVigentes : refs;
      UnitPriceRef mejorPrecio = poolMejor.first;
      for (final r in poolMejor.skip(1)) {
        if (r.precioUsd < mejorPrecio.precioUsd) {
          mejorPrecio = r;
        }
      }

      output[descNorm] = PriceHistory(
        descripcionNorm: descNorm,
        registros: refs.length,
        mismoComercio: mismoComercio,
        mejorPrecio: mejorPrecio,
        entradas: refs,
      );
    }

    return output;
  }

  /// [RADAR-01] Consulta todas las compras de artículos válidos dentro de la ventana [diasVentana]
  /// (por defecto 60 días; si `<= 0` consulta todo el historial hasta `LIMIT 2000`), calculando su
  /// precio unitario en USD ajustado a precio de anaquel (`shelfPriceTaxFactor`) y extrayendo
  /// medidas físicas (`kg/g/L/ml`) de forma determinista.
  Future<List<PriceRadarEntry>> getPriceRadarEntries({
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async {
    final db = await instance.database;
    final ref = referenceDate ?? DateTime.now();
    final refUtc = DateTime.utc(ref.year, ref.month, ref.day);
    final bool isAllTime = diasVentana <= PriceRadarEngine.allTimeWindowDays;
    final List<Object?> whereArgs = <Object?>[];
    String dateFilterSql = '';
    if (!isAllTime) {
      final cutoffUtc = refUtc.subtract(Duration(days: diasVentana));
      final fechaLimiteIso =
          '${cutoffUtc.year.toString().padLeft(4, '0')}-${cutoffUtc.month.toString().padLeft(2, '0')}-${cutoffUtc.day.toString().padLeft(2, '0')}';
      dateFilterSql = 'AND substr(g.fecha, 1, 10) >= ?';
      whereArgs.add(fechaLimiteIso);
    }

    final result = await db.rawQuery('''
      SELECT i.precio_unitario, i.cantidad, i.total, i.descripcion, i.descripcion_norm,
             g.id as gasto_id, g.fecha, g.moneda, g.total_original, g.total_usd, g.comercio, g.tasa_cambio,
             COALESCE(tax.tax_cents, 0) AS tax_cents,
             COALESCE(tax.g_cents, 0) AS g_cents,
             COALESCE(tax.g_count, 0) AS g_count,
             COALESCE(tax.r_cents, 0) AS r_cents,
             COALESCE(tax.r_count, 0) AS r_count
      FROM items_gasto i
      JOIN gastos g ON i.gasto_id = g.id
      LEFT JOIN (
        SELECT t.gasto_id,
               COALESCE(SUM(CASE
                 WHEN (t.descripcion_norm = 'iva'
                       OR t.descripcion_norm = 'impuesto'
                       OR t.descripcion_norm = 'impuestos'
                       OR t.descripcion_norm LIKE 'impuesto iva%'
                       OR t.descripcion_norm LIKE 'iva %')
                  AND t.descripcion_norm NOT LIKE '%igtf%'
                 THEN t.total ELSE 0 END), 0) AS tax_cents,
               COALESCE(SUM(CASE
                 WHEN UPPER(TRIM(t.descripcion)) LIKE '%(G)'
                  AND t.descripcion_norm != 'iva'
                  AND t.descripcion_norm != 'impuesto'
                  AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                  AND t.descripcion_norm NOT LIKE 'iva %'
                 THEN t.total ELSE 0 END), 0) AS g_cents,
               COALESCE(SUM(CASE
                 WHEN UPPER(TRIM(t.descripcion)) LIKE '%(G)'
                  AND t.descripcion_norm != 'iva'
                  AND t.descripcion_norm != 'impuesto'
                  AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                  AND t.descripcion_norm NOT LIKE 'iva %'
                 THEN 1 ELSE 0 END), 0) AS g_count,
               COALESCE(SUM(CASE
                 WHEN UPPER(TRIM(t.descripcion)) LIKE '%(R)'
                  AND t.descripcion_norm != 'iva'
                  AND t.descripcion_norm != 'impuesto'
                  AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                  AND t.descripcion_norm NOT LIKE 'iva %'
                 THEN t.total ELSE 0 END), 0) AS r_cents,
               COALESCE(SUM(CASE
                 WHEN UPPER(TRIM(t.descripcion)) LIKE '%(R)'
                  AND t.descripcion_norm != 'iva'
                  AND t.descripcion_norm != 'impuesto'
                  AND t.descripcion_norm NOT LIKE 'impuesto iva%'
                  AND t.descripcion_norm NOT LIKE 'iva %'
                 THEN 1 ELSE 0 END), 0) AS r_count
        FROM items_gasto t
        GROUP BY t.gasto_id
      ) tax ON tax.gasto_id = g.id
      WHERE g.eliminado_en IS NULL
        $dateFilterSql
      ORDER BY g.fecha DESC, g.id DESC
      LIMIT 2000
    ''', whereArgs);

    final entries = <PriceRadarEntry>[];
    for (final row in result) {
      final rawDesc = ((row['descripcion'] as String?) ?? '').trim();
      if (rawDesc.isEmpty) continue;
      if (isTaxItem(rawDesc) ||
          ItemGastoModel.isDiscountDescription(rawDesc) ||
          ItemGastoModel.isServiceOrTipDescription(rawDesc) ||
          ItemGastoModel.isSummaryLineDescription(rawDesc) ||
          AppConstants.isOtrosArticulosMarker(rawDesc)) {
        continue;
      }

      final normDesc = ((row['descripcion_norm'] as String?)?.isNotEmpty == true)
          ? (row['descripcion_norm'] as String)
          : normalizeProductText(rawDesc);
      if (normDesc.length <= 2) continue;

      final fechaStr = (row['fecha'] as String?) ?? '';
      final ageDays = daysBetweenIsoAndReference(fechaStr, referenceDate: refUtc);
      if (ageDays == null || ageDays < 0 || (!isAllTime && ageDays > diasVentana)) {
        continue;
      }

      final rawUsd = _unitPriceUsd(row);
      if (rawUsd <= 0) continue;

      final int taxCents = (row['tax_cents'] as num?)?.toInt() ?? 0;
      final int gCents = (row['g_cents'] as num?)?.toInt() ?? 0;
      final int gCount = (row['g_count'] as num?)?.toInt() ?? 0;
      final int rCents = (row['r_cents'] as num?)?.toInt() ?? 0;
      final int rCount = (row['r_count'] as num?)?.toInt() ?? 0;

      final double? taxFactor = shelfPriceTaxFactor(
        descripcion: rawDesc,
        taxCents: taxCents,
        gravadoBaseCents: gCents,
        gravadoItemCount: gCount,
        reducidoBaseCents: rCents,
        reducidoItemCount: rCount,
      );
      if (taxFactor == null) continue;

      final unitUsd = rawUsd * taxFactor;
      if (unitUsd <= 0) continue;

      final cant = (row['cantidad'] as num?)?.toDouble() ?? 1.0;
      final rawComercio = (row['comercio'] as String?) ?? 'Otro comercio';
      final gastoId = (row['gasto_id'] as num?)?.toInt() ?? 0;
      final measure = PriceRadarEngine.parsePackageMeasure(rawDesc);
      final baseKey = PriceRadarEngine.extractBaseProductKey(rawDesc);

      entries.add(
        PriceRadarEntry(
          gastoId: gastoId,
          descripcion: ItemGastoModel.stripFiscalSuffix(rawDesc),
          descripcionNorm: normDesc,
          baseKey: baseKey,
          comercio: formatCommerceDisplay(rawComercio),
          comercioNorm: normalizeCommerce(rawComercio),
          fecha: fechaStr,
          ageDays: ageDays,
          cantidad: cant > 0 ? cant : 1.0,
          unitPriceUsd: unitUsd,
          measure: measure,
          source: RadarEntrySource.purchase,
        ),
      );
    }

    // [RADAR-04] Sumar observaciones de listas de precios (separadas de gastos)
    final List<Object?> obsArgs = <Object?>[];
    String obsDateFilterSql = '';
    if (!isAllTime) {
      final cutoffUtc = refUtc.subtract(Duration(days: diasVentana));
      final fechaLimiteIso =
          '${cutoffUtc.year.toString().padLeft(4, '0')}-${cutoffUtc.month.toString().padLeft(2, '0')}-${cutoffUtc.day.toString().padLeft(2, '0')}';
      obsDateFilterSql = 'AND substr(fecha, 1, 10) >= ?';
      obsArgs.add(fechaLimiteIso);
    }

    final obsRows = await db.rawQuery('''
      SELECT id, descripcion, descripcion_norm, comercio, comercio_norm,
             fecha, precio_usd, unidad_texto, lista_id, ruta_foto_local
      FROM radar_observaciones
      WHERE eliminado_en IS NULL
        $obsDateFilterSql
      ORDER BY fecha DESC, id DESC
      LIMIT 2000
    ''', obsArgs);

    for (final row in obsRows) {
      final rawDesc = ((row['descripcion'] as String?) ?? '').trim();
      if (rawDesc.isEmpty) continue;
      final normDesc = ((row['descripcion_norm'] as String?)?.isNotEmpty == true)
          ? (row['descripcion_norm'] as String)
          : normalizeProductText(rawDesc);
      if (normDesc.length <= 2) continue;

      final fechaStr = (row['fecha'] as String?) ?? '';
      final ageDays = daysBetweenIsoAndReference(fechaStr, referenceDate: refUtc);
      if (ageDays == null || ageDays < 0 || (!isAllTime && ageDays > diasVentana)) {
        continue;
      }

      final unitUsd = (row['precio_usd'] as num?)?.toDouble() ?? 0.0;
      if (unitUsd <= 0) continue;

      final rawUnidad = ((row['unidad_texto'] as String?) ?? '').trim();
      final descForMeasure =
          rawUnidad.isNotEmpty ? '$rawDesc $rawUnidad' : rawDesc;
      final measure = PriceRadarEngine.parsePackageMeasure(descForMeasure) ??
          PriceRadarEngine.parsePackageMeasure(rawDesc);
      final baseKey = PriceRadarEngine.extractBaseProductKey(rawDesc);
      final rawComercio = (row['comercio'] as String?) ?? 'Otro comercio';
      final obsId = (row['id'] as num?)?.toInt();
      final rawListaId = ((row['lista_id'] as String?) ?? '').trim();
      final rawFoto = ((row['ruta_foto_local'] as String?) ?? '').trim();

      entries.add(
        PriceRadarEntry(
          gastoId: 0,
          descripcion: rawDesc,
          descripcionNorm: normDesc,
          baseKey: baseKey,
          comercio: formatCommerceDisplay(rawComercio),
          comercioNorm: ((row['comercio_norm'] as String?)?.isNotEmpty == true)
              ? (row['comercio_norm'] as String)
              : normalizeCommerce(rawComercio),
          fecha: fechaStr,
          ageDays: ageDays,
          cantidad: 1.0,
          unitPriceUsd: unitUsd,
          measure: measure,
          source: RadarEntrySource.priceList,
          observacionId: obsId,
          listaId: rawListaId.isEmpty ? null : rawListaId,
          rutaFotoLocal: rawFoto.isEmpty ? null : rawFoto,
        ),
      );
    }

    entries.sort((a, b) {
      final dateCmp = b.fecha.compareTo(a.fecha);
      if (dateCmp != 0) return dateCmp;
      final idA = a.isPriceList ? (a.observacionId ?? 0) : a.gastoId;
      final idB = b.isPriceList ? (b.observacionId ?? 0) : b.gastoId;
      return idB.compareTo(idA);
    });

    return entries;
  }

  /// [RADAR-04] Inserta un lote de observaciones de lista de precios en una transacción atómica.
  Future<int> insertRadarObservationsBatch(
    List<RadarObservationModel> observations,
  ) async {
    if (observations.isEmpty) return 0;
    final db = await instance.database;
    int inserted = 0;
    await db.transaction((txn) async {
      for (final obs in observations) {
        final desc = obs.descripcion.trim();
        final comercio = obs.comercio.trim();
        if (desc.isEmpty || comercio.isEmpty || obs.precioUsd <= 0) continue;
        final row = obs.copyWith(
          descripcion: desc,
          descripcionNorm: obs.descripcionNorm.isNotEmpty
              ? obs.descripcionNorm
              : normalizeProductText(desc),
          comercio: comercio,
          comercioNorm: obs.comercioNorm.isNotEmpty
              ? obs.comercioNorm
              : normalizeCommerce(comercio),
        ).toMap();
        row.remove('id');
        final id = await txn.insert(
          'radar_observaciones',
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (id > 0) inserted++;
      }
    });
    return inserted;
  }

  /// [RADAR-04] Consulta una observación activa por ID local.
  Future<RadarObservationModel?> getRadarObservationById(int id) async {
    if (id <= 0) return null;
    final db = await instance.database;
    final rows = await db.query(
      'radar_observaciones',
      where: 'id = ? AND eliminado_en IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RadarObservationModel.fromMap(rows.first);
  }

  /// [RADAR-04] Actualiza una observación de precio existente.
  Future<int> updateRadarObservation(RadarObservationModel obs) async {
    if (obs.id == null || obs.id! <= 0) return 0;
    final db = await instance.database;
    final desc = obs.descripcion.trim();
    final comercio = obs.comercio.trim();
    return await db.update(
      'radar_observaciones',
      {
        'descripcion': desc,
        'descripcion_norm': normalizeProductText(desc),
        'comercio': comercio,
        'comercio_norm': normalizeCommerce(comercio),
        'fecha': obs.fecha,
        'precio_original': obs.precioOriginal,
        'moneda_original': obs.monedaOriginal,
        'tasa_bcv': obs.tasaBcv,
        'precio_usd': obs.precioUsd,
        'incluye_iva': obs.incluyeIva ? 1 : 0,
        'unidad_texto': obs.unidadTexto,
      },
      where: 'id = ? AND eliminado_en IS NULL',
      whereArgs: [obs.id],
    );
  }

  /// [RADAR-04] Elimina lógicamente una observación de lista de precios del Radar.
  Future<int> softDeleteRadarObservation(int id) async {
    if (id <= 0) return 0;
    final db = await instance.database;
    return await db.update(
      'radar_observaciones',
      {'eliminado_en': DateTime.now().toIso8601String()},
      where: 'id = ? AND eliminado_en IS NULL',
      whereArgs: [id],
    );
  }

  /// [RADAR-04 v2] Elimina lógicamente todos los artículos de una lista guardada.
  Future<int> softDeleteRadarPriceList({
    String? listaId,
    required String comercioNorm,
    required String fecha,
  }) async {
    final db = await instance.database;
    final nowIso = DateTime.now().toIso8601String();
    final cleanListaId = listaId?.trim() ?? '';
    if (cleanListaId.isNotEmpty) {
      return await db.update(
        'radar_observaciones',
        {'eliminado_en': nowIso},
        where: 'lista_id = ? AND eliminado_en IS NULL',
        whereArgs: [cleanListaId],
      );
    }
    return await db.update(
      'radar_observaciones',
      {'eliminado_en': nowIso},
      where: 'comercio_norm = ? AND fecha = ? AND eliminado_en IS NULL',
      whereArgs: [comercioNorm, fecha],
    );
  }

  /// [RADAR-04 v2] Devuelve comercios frecuentes combinando historial de gastos y listas del Radar.
  Future<List<String>> getFrequentCommercesIncludingRadar({int limit = 10}) async {
    final base = await getFrequentCommerces(limit: limit);
    final db = await instance.database;
    final radarRows = await db.rawQuery('''
      SELECT comercio, comercio_norm, COUNT(*) AS cnt, MAX(fecha) AS last_fecha
      FROM radar_observaciones
      WHERE eliminado_en IS NULL
        AND TRIM(comercio) != ''
      GROUP BY comercio_norm
      ORDER BY cnt DESC, last_fecha DESC
      LIMIT ?
    ''', [limit]);

    final seen = <String>{};
    final merged = <String>[];
    for (final c in base) {
      final norm = normalizeCommerce(c);
      if (norm.isNotEmpty && seen.add(norm)) {
        merged.add(c);
      }
    }
    for (final row in radarRows) {
      final raw = (row['comercio'] as String?)?.trim() ?? '';
      if (raw.isEmpty) continue;
      final norm = normalizeCommerce(raw);
      if (norm.isNotEmpty && seen.add(norm)) {
        merged.add(formatCommerceDisplay(raw));
      }
      if (merged.length >= limit) break;
    }
    return merged;
  }

  /// Obtiene un gasto específico no eliminado junto con sus artículos por ID local.
  Future<GastoModel?> getGastoById(int gastoId) async {
    final db = await instance.database;
    final rows = await db.query(
      'gastos',
      where: 'id = ? AND eliminado_en IS NULL',
      whereArgs: [gastoId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final itemsResult = await db.query(
      'items_gasto',
      where: 'gasto_id = ?',
      whereArgs: [gastoId],
    );
    final items = itemsResult.map(ItemGastoModel.fromMap).toList();
    return GastoModel.fromMap(rows.first, items: items);
  }

  /// Obtiene un gasto activo (no eliminado) junto con sus artículos por UUID.
  Future<GastoModel?> getGastoByUuid(String uuid) async {
    final cleanUuid = uuid.trim();
    if (cleanUuid.isEmpty) return null;
    final db = await instance.database;
    final rows = await db.query(
      'gastos',
      where: 'uuid = ? AND eliminado_en IS NULL',
      whereArgs: [cleanUuid],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final gastoId = row['id'] as int?;
    if (gastoId == null) {
      return GastoModel.fromMap(row);
    }
    final itemsResult = await db.query(
      'items_gasto',
      where: 'gasto_id = ?',
      whereArgs: [gastoId],
    );
    final items = itemsResult.map(ItemGastoModel.fromMap).toList();
    return GastoModel.fromMap(row, items: items);
  }

  /// Obsoleto: usar `findPriceHistory` para comparaciones por lote con ventana temporal.
  Future<Map<String, dynamic>?> findPreviousPrice(String descripcion, {int? excludeGastoId}) async {
    final cleanDesc = normalizeProductText(descripcion);
    if (cleanDesc.length <= 2 || isTaxItem(cleanDesc)) return null;
    final historyMap = await findPriceHistory([cleanDesc], excludeGastoId: excludeGastoId);
    final history = historyMap[cleanDesc];
    final ref = history?.entradas.isNotEmpty == true ? history!.entradas.first : history?.mejorPrecio;
    if (ref == null) return null;
    return {
      'precio_usd': ref.precioUsd,
      'fecha': ref.fecha,
      'comercio': ref.comercio,
      'cantidad': ref.cantidad,
    };
  }

  // --- SHOPPING LIST CRUD ---
  
  Future<List<ShoppingItemModel>> getPendingShoppingItems() async {
    final db = await instance.database;
    final result = await db.query(
      'shopping_items',
      where: 'is_purchased = 0',
      orderBy: 'id DESC',
    );
    return result.map((m) => ShoppingItemModel.fromMap(m)).toList();
  }

  Future<List<ShoppingItemModel>> getAllShoppingItems() async {
    final db = await instance.database;
    final result = await db.query(
      'shopping_items',
      orderBy: 'is_purchased ASC, id DESC',
    );
    return result.map((m) => ShoppingItemModel.fromMap(m)).toList();
  }

  Future<int> insertShoppingItem(ShoppingItemModel item) async {
    final db = await instance.database;
    return await db.insert('shopping_items', item.toMap());
  }

  Future<void> updateShoppingItemStatus(int id, bool isPurchased, {int? gastoId}) async {
    final db = await instance.database;
    await db.update(
      'shopping_items',
      {
        'is_purchased': isPurchased ? 1 : 0,
        'gasto_id': gastoId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateShoppingItemName(int id, String newName) async {
    final db = await instance.database;
    await db.update(
      'shopping_items',
      {'name': newName},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteShoppingItem(int id) async {
    final db = await instance.database;
    await db.delete('shopping_items', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markShoppingItemsAsPurchased(List<int> ids, int gastoId) async {
    if (ids.isEmpty) return;
    final db = await instance.database;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE shopping_items SET is_purchased = 1, gasto_id = ? WHERE id IN ($placeholders)',
      [gastoId, ...ids],
    );
  }

  // ==========================================
  // OPERACIONES PARA SCAN_QUEUE
  // ==========================================

  Future<int> insertScanQueueItem(String imagePath, {String? ocrText, String? imageHash}) async {
    final db = await instance.database;
    final data = <String, dynamic>{
      'image_path': imagePath,
      'status': 'pending',
      'attempt_count': 0,
      'created_at': DateTime.now().toIso8601String(),
    };
    if (ocrText != null) {
      data['ocr_text'] = ocrText;
    }
    if (imageHash != null) {
      data['image_hash'] = imageHash;
    }
    return await db.insert('scan_queue', data);
  }

  /// Verifica si un hash SHA-256 ya existe en la cola de escaneo activa (pending, processing o ready).
  Future<bool> isImageHashInScanQueue(String imageHash) async {
    if (imageHash.isEmpty) return false;
    final db = await instance.database;
    final res = await db.query(
      'scan_queue',
      columns: ['id'],
      where: 'image_hash = ? AND status != ?',
      whereArgs: [imageHash, 'error'],
      limit: 1,
    );
    return res.isNotEmpty;
  }

  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async {
    final db = await instance.database;
    return await db.query(
      'scan_queue',
      where: 'status = ? OR status = ?',
      whereArgs: ['pending', 'error'],
      orderBy: 'id ASC',
    );
  }

  /// Resetea los ítems que quedaron atascados en 'processing' a 'pending' (recuperación al iniciar)
  Future<int> resetStaleProcessingScanQueueItems() async {
    final db = await database;
    return await db.update(
      'scan_queue',
      {'status': 'pending'},
      where: 'status = ?',
      whereArgs: ['processing'],
    );
  }

  /// Resetea los ítems en 'error' a 'pending' con attempt_count en 0 para reintento manual
  Future<int> resetFailedScanQueueItems() async {
    final db = await database;
    return await db.update(
      'scan_queue',
      {
        'status': 'pending',
        'attempt_count': 0,
        'last_error': null,
      },
      where: 'status = ?',
      whereArgs: ['error'],
    );
  }

  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async {
    final db = await instance.database;
    return await db.query(
      'scan_queue',
      where: 'status = ?',
      whereArgs: ['ready'],
    );
  }

  Future<List<Map<String, dynamic>>> getErrorScanQueueItems() async {
    final db = await instance.database;
    return await db.query(
      'scan_queue',
      where: 'status = ?',
      whereArgs: ['error'],
    );
  }

  Future<int> updateScanQueueItem(
    int id,
    String status, {
    String? extractedData,
    String? ocrText,
    int? attemptCount,
    String? lastError,
    String? imagePath,
  }) async {
    final db = await instance.database;
    final data = <String, dynamic>{'status': status};
    if (extractedData != null) {
      data['extracted_data'] = extractedData;
    }
    if (imagePath != null) {
      data['image_path'] = imagePath;
    }
    if (ocrText != null) {
      data['ocr_text'] = ocrText;
    }
    if (attemptCount != null) {
      data['attempt_count'] = attemptCount;
    }
    if (lastError != null) {
      data['last_error'] = lastError;
    }
    return await db.update(
      'scan_queue',
      data,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteScanQueueItem(int id) async {
    final db = await instance.database;
    return await db.delete(
      'scan_queue',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> insertReadyScanQueueItem(String imagePath, String extractedData, {String? ocrText}) async {
    final db = await instance.database;
    final data = <String, dynamic>{
      'image_path': imagePath,
      'status': 'ready',
      'extracted_data': extractedData,
      'created_at': DateTime.now().toIso8601String(),
    };
    if (ocrText != null) {
      data['ocr_text'] = ocrText;
    }
    return await db.insert('scan_queue', data);
  }

  // ==========================================
  // OPERACIONES FTS5 PARA BÚSQUEDA PROFUNDA
  // ==========================================

  /// Sincroniza o indexa el texto OCR y comercio en la tabla virtual FTS5.
  /// Invariante: Es una optimización de búsqueda, nunca bloquea la persistencia del gasto.
  Future<void> syncGastoFts(int gastoId, String comercio, String? ocrText) async {
    if (ocrText == null || ocrText.trim().isEmpty) return;
    try {
      final db = await instance.database;
      await db.delete('gastos_fts', where: 'gasto_id = ?', whereArgs: [gastoId]);
      await db.insert('gastos_fts', {
        'gasto_id': gastoId,
        'comercio': comercio,
        'ocr_text': ocrText,
      });
    } catch (_) {
      // Fallback silencioso si FTS5 no está disponible en este dispositivo
    }
  }

  /// Elimina un registro del índice FTS5
  Future<void> deleteGastoFts(int gastoId) async {
    try {
      final db = await instance.database;
      await db.delete('gastos_fts', where: 'gasto_id = ?', whereArgs: [gastoId]);
    } catch (_) {}
  }

  /// Busca IDs de gastos cuyos productos o texto de factura coincidan con [query].
  /// Invariante: Si FTS5 no está disponible o falla, realiza fallback transparente mediante LIKE.
  Future<List<int>> searchGastosFts(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return [];

    final db = await instance.database;
    try {
      // 1. Intento primario con FTS5 (insensible a acentos y mayúsculas vía unicode61)
      final formattedQuery = cleanQuery
          .replaceAll('"', '""')
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .map((t) => '"$t"*')
          .join(' ');

      final results = await db.rawQuery(
        'SELECT DISTINCT gasto_id FROM gastos_fts WHERE gastos_fts MATCH ?',
        [formattedQuery],
      );
      final ids = results.map((row) => (row['gasto_id'] as num).toInt()).toList();
      if (ids.isNotEmpty) return ids;
    } catch (_) {
      // Fallback a consulta tradicional si FTS5 no existe o arroja error
    }

    // 2. Fallback resiliente con LIKE
    try {
      final likeQuery = '%$cleanQuery%';
      final results = await db.rawQuery('''
        SELECT DISTINCT g.id FROM gastos g
        LEFT JOIN items_gasto i ON g.id = i.gasto_id
        WHERE g.eliminado_en IS NULL AND (
          g.comercio LIKE ? OR 
          g.ocr_text LIKE ? OR 
          i.descripcion LIKE ?
        )
      ''', [likeQuery, likeQuery, likeQuery]);
      return results.map((row) => (row['id'] as num).toInt()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> isImagePathUsedByOtherQueueItems(int currentId, String imagePath) async {
    final db = await instance.database;
    final result = await db.query(
      'scan_queue',
      where: 'image_path = ? AND id != ?',
      whereArgs: [imagePath, currentId],
    );
    return result.isNotEmpty;
  }

  Future<int> clearPendingScanQueueItems() async {
    final db = await instance.database;
    return await db.delete(
      'scan_queue',
      where: 'status = ? OR status = ?',
      whereArgs: ['pending', 'error'],
    );
  }

  /// Retorna todas las rutas de imágenes registradas en scan_queue
  Future<List<String>> getAllScanQueueImagePaths() async {
    final db = await instance.database;
    final res = await db.query('scan_queue', columns: ['image_path']);
    return res
        .map((r) => r['image_path'] as String? ?? '')
        .where((p) => p.isNotEmpty)
        .toList();
  }

  // ==========================================
  // OPERACIONES PARA CATEGORIAS Y PRESUPUESTOS
  // ==========================================

  /// Inserta una nueva categoría o reemplaza en caso de conflicto
  Future<int> insertCategoria(CategoriaModel categoria) async {
    final db = await instance.database;
    return await db.insert(
      'categorias',
      categoria.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Actualiza una categoría existente
  Future<int> updateCategoria(CategoriaModel categoria) async {
    final db = await instance.database;
    return await db.update(
      'categorias',
      categoria.toMap(),
      where: 'id = ?',
      whereArgs: [categoria.id],
    );
  }

  /// Define o actualiza el presupuesto mensual de una categoría (búsqueda insensible a mayúsculas)
  Future<void> setPresupuestoCategoria(String categoriaNombre, double presupuesto) async {
    final db = await instance.database;
    final trimmedName = categoriaNombre.trim();
    final existing = await db.query(
      'categorias',
      where: 'LOWER(nombre) = ?',
      whereArgs: [trimmedName.toLowerCase()],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      await db.update(
        'categorias',
        {'presupuesto_mensual': presupuesto},
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('categorias', {
        'nombre': trimmedName,
        'presupuesto_mensual': presupuesto,
      });
    }
  }

  /// Obtiene todas las categorías registradas
  Future<List<CategoriaModel>> getAllCategorias() async {
    final db = await instance.database;
    final result = await db.query('categorias', orderBy: 'nombre ASC');
    return result.map((m) => CategoriaModel.fromMap(m)).toList();
  }

  /// Obtiene una categoría por su nombre
  Future<CategoriaModel?> getCategoriaPorNombre(String categoriaNombre) async {
    final db = await instance.database;
    final result = await db.query(
      'categorias',
      where: 'LOWER(nombre) = ?',
      whereArgs: [categoriaNombre.trim().toLowerCase()],
      limit: 1,
    );
    if (result.isNotEmpty) {
      return CategoriaModel.fromMap(result.first);
    }
    return null;
  }

  /// Obtiene el presupuesto mensual de una categoría
  Future<double> getPresupuestoPorCategoria(String categoriaNombre) async {
    final cat = await getCategoriaPorNombre(categoriaNombre);
    return cat?.presupuestoMensual ?? 0.0;
  }

  /// Obtiene un mapa con todos los presupuestos asignados (> 0) {categoria: presupuesto}
  Future<Map<String, double>> getAllPresupuestosCategorias() async {
    final db = await instance.database;
    final result = await db.query(
      'categorias',
      where: 'presupuesto_mensual > 0',
    );
    final Map<String, double> presupuestos = {};
    for (final row in result) {
      final name = row['nombre'] as String;
      final budget = (row['presupuesto_mensual'] as num?)?.toDouble() ?? 0.0;
      if (budget > 0) {
        presupuestos[name] = budget;
      }
    }
    return presupuestos;
  }

  // ==========================================
  // OPERACIONES DE PRESUPUESTOS MENSUALES (V10)
  // ==========================================

  /// Obtiene el presupuesto general para un mes y año específico
  Future<double> getPresupuestoGeneral(int anio, int mes) async {
    final db = await instance.database;
    final result = await db.query(
      'presupuestos_mensuales',
      where: 'anio = ? AND mes = ?',
      whereArgs: [anio, mes],
      limit: 1,
    );
    if (result.isNotEmpty) {
      return (result.first['presupuesto_general'] as num?)?.toDouble() ?? 0.0;
    }
    return 0.0;
  }

  /// Obtiene la meta de ahorro para un mes y año específico
  Future<double> getMetaAhorro(int anio, int mes) async {
    final db = await instance.database;
    final result = await db.query(
      'presupuestos_mensuales',
      where: 'anio = ? AND mes = ?',
      whereArgs: [anio, mes],
      limit: 1,
    );
    if (result.isNotEmpty) {
      return (result.first['meta_ahorro'] as num?)?.toDouble() ?? 0.0;
    }
    return 0.0;
  }

  /// Obtiene la moneda del presupuesto general para un mes y año específico
  Future<String> getPresupuestoGeneralMoneda(int anio, int mes) async {
    final db = await instance.database;
    final result = await db.query(
      'presupuestos_mensuales',
      where: 'anio = ? AND mes = ?',
      whereArgs: [anio, mes],
      limit: 1,
    );
    if (result.isNotEmpty) {
      return (result.first['moneda'] as String?) ?? 'USD';
    }
    return 'USD';
  }

  /// Define o actualiza el presupuesto general para un mes y año específico
  Future<void> setPresupuestoGeneral(
    int anio,
    int mes,
    double monto, {
    String moneda = 'USD',
    double metaAhorro = 0.0,
  }) async {
    final db = await instance.database;
    await db.insert(
      'presupuestos_mensuales',
      {
        'anio': anio,
        'mes': mes,
        'presupuesto_general': monto >= 0 ? monto : 0.0,
        'meta_ahorro': metaAhorro >= 0 ? metaAhorro : 0.0,
        'moneda': moneda,
        'actualizado_en': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Obtiene los presupuestos de categorías asignados para un mes y año (> 0)
  Future<Map<String, double>> getPresupuestosCategorias(int anio, int mes) async {
    final db = await instance.database;
    final result = await db.query(
      'presupuestos_categorias_mensuales',
      where: 'anio = ? AND mes = ? AND presupuesto > 0',
      whereArgs: [anio, mes],
    );
    final Map<String, double> presupuestos = {};
    for (final row in result) {
      final name = row['categoria'] as String;
      final budget = (row['presupuesto'] as num?)?.toDouble() ?? 0.0;
      if (budget > 0) {
        presupuestos[name] = budget;
      }
    }
    return presupuestos;
  }

  /// Define o elimina el presupuesto de una categoría para un mes específico
  Future<void> setPresupuestoCategoriaMensual(int anio, int mes, String categoriaNombre, double presupuesto, {String moneda = 'USD'}) async {
    final db = await instance.database;
    final trimmed = categoriaNombre.trim();
    final nowIso = DateTime.now().toIso8601String();
    if (presupuesto <= 0) {
      await db.delete(
        'presupuestos_categorias_mensuales',
        where: 'anio = ? AND mes = ? AND LOWER(categoria) = ?',
        whereArgs: [anio, mes, trimmed.toLowerCase()],
      );
    } else {
      await db.insert(
        'presupuestos_categorias_mensuales',
        {
          'anio': anio,
          'mes': mes,
          'categoria': trimmed,
          'presupuesto': presupuesto,
          'moneda': moneda,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    final existing = await db.query(
      'presupuestos_mensuales',
      where: 'anio = ? AND mes = ?',
      whereArgs: [anio, mes],
    );
    if (existing.isNotEmpty) {
      await db.update(
        'presupuestos_mensuales',
        {'actualizado_en': nowIso},
        where: 'anio = ? AND mes = ?',
        whereArgs: [anio, mes],
      );
    } else {
      await db.insert(
        'presupuestos_mensuales',
        {
          'anio': anio,
          'mes': mes,
          'presupuesto_general': 0.0,
          'moneda': moneda,
          'actualizado_en': nowIso,
        },
      );
    }
  }

  /// Guarda todos los presupuestos de categoría de un mes reemplazando los existentes
  Future<void> setPresupuestosCategorias(int anio, int mes, Map<String, double> presupuestos, {String moneda = 'USD'}) async {
    final db = await instance.database;
    final nowIso = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.delete(
        'presupuestos_categorias_mensuales',
        where: 'anio = ? AND mes = ?',
        whereArgs: [anio, mes],
      );
      for (final entry in presupuestos.entries) {
        if (entry.value > 0) {
          await txn.insert(
            'presupuestos_categorias_mensuales',
            {
              'anio': anio,
              'mes': mes,
              'categoria': entry.key.trim(),
              'presupuesto': entry.value,
              'moneda': moneda,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      final existing = await txn.query(
        'presupuestos_mensuales',
        where: 'anio = ? AND mes = ?',
        whereArgs: [anio, mes],
      );
      if (existing.isNotEmpty) {
        await txn.update(
          'presupuestos_mensuales',
          {'actualizado_en': nowIso},
          where: 'anio = ? AND mes = ?',
          whereArgs: [anio, mes],
        );
      } else {
        await txn.insert(
          'presupuestos_mensuales',
          {
            'anio': anio,
            'mes': mes,
            'presupuesto_general': 0.0,
            'moneda': moneda,
            'actualizado_en': nowIso,
          },
        );
      }
    });
  }

  /// Obtiene todos los presupuestos mensuales con su presupuesto general y desglose por categorías
  Future<List<Map<String, dynamic>>> getAllPresupuestosMensualesCompletos() async {
    final db = await instance.database;
    final generalRows = await db.query('presupuestos_mensuales');
    final catRows = await db.query('presupuestos_categorias_mensuales');

    final Set<String> claves = {};
    for (final row in generalRows) {
      claves.add('${row['anio']}_${row['mes']}');
    }
    for (final row in catRows) {
      claves.add('${row['anio']}_${row['mes']}');
    }

    final List<Map<String, dynamic>> resultado = [];
    for (final clave in claves) {
      final partes = clave.split('_');
      final anio = int.parse(partes[0]);
      final mes = int.parse(partes[1]);

      Map<String, dynamic>? genRow;
      for (final r in generalRows) {
        if (r['anio'] == anio && r['mes'] == mes) {
          genRow = r;
          break;
        }
      }

      final Map<String, double> cats = {};
      for (final r in catRows) {
        if (r['anio'] == anio && r['mes'] == mes) {
          final catName = r['categoria'] as String;
          final budget = (r['presupuesto'] as num?)?.toDouble() ?? 0.0;
          if (budget > 0) {
            cats[catName] = budget;
          }
        }
      }

      final general = (genRow?['presupuesto_general'] as num?)?.toDouble() ?? 0.0;
      final metaAhorro = (genRow?['meta_ahorro'] as num?)?.toDouble() ?? 0.0;
      final moneda = (genRow?['moneda'] as String?) ?? 'USD';
      final actualizadoEn = genRow?['actualizado_en'] as String?;

      resultado.add({
        'anio': anio,
        'mes': mes,
        'presupuesto_general': general,
        'meta_ahorro': metaAhorro,
        'moneda': moneda,
        'categorias': cats,
        'actualizado_en': actualizadoEn,
      });
    }
    return resultado;
  }

  /// Obtiene la configuración de presupuesto más reciente registrada en o antes de un año/mes dado
  Future<Map<String, dynamic>?> getUltimoPresupuestoConfigurado({
    int? antesDeAnio,
    int? antesDeMes,
    bool estrictamenteAnterior = false,
  }) async {
    final db = await instance.database;
    String? whereClause;
    List<dynamic>? whereArgs;

    if (antesDeAnio != null && antesDeMes != null) {
      if (estrictamenteAnterior) {
        whereClause = '(anio < ?) OR (anio = ? AND mes < ?)';
      } else {
        whereClause = '(anio < ?) OR (anio = ? AND mes <= ?)';
      }
      whereArgs = [antesDeAnio, antesDeAnio, antesDeMes];
    }

    final results = await db.query(
      'presupuestos_mensuales',
      where: whereClause != null
          ? '($whereClause) AND (presupuesto_general > 0 OR meta_ahorro > 0)'
          : '(presupuesto_general > 0 OR meta_ahorro > 0)',
      whereArgs: whereArgs,
      orderBy: 'anio DESC, mes DESC',
      limit: 1,
    );

    if (results.isEmpty) {
      final catResults = await db.query(
        'presupuestos_categorias_mensuales',
        where: whereClause != null ? '($whereClause) AND presupuesto > 0' : 'presupuesto > 0',
        whereArgs: whereArgs,
        orderBy: 'anio DESC, mes DESC',
        limit: 1,
      );
      if (catResults.isEmpty) return null;

      final targetAnio = catResults.first['anio'] as int;
      final targetMes = catResults.first['mes'] as int;
      final cats = await getPresupuestosCategorias(targetAnio, targetMes);
      final moneda = (catResults.first['moneda'] as String?) ?? 'USD';

      return {
        'anio': targetAnio,
        'mes': targetMes,
        'presupuesto_general': 0.0,
        'meta_ahorro': 0.0,
        'moneda': moneda,
        'categorias': cats,
      };
    }

    final row = results.first;
    final anio = row['anio'] as int;
    final mes = row['mes'] as int;
    final general = (row['presupuesto_general'] as num?)?.toDouble() ?? 0.0;
    final metaAhorro = (row['meta_ahorro'] as num?)?.toDouble() ?? 0.0;
    final moneda = (row['moneda'] as String?) ?? 'USD';
    final cats = await getPresupuestosCategorias(anio, mes);

    return {
      'anio': anio,
      'mes': mes,
      'presupuesto_general': general,
      'meta_ahorro': metaAhorro,
      'moneda': moneda,
      'categorias': cats,
    };
  }

  /// Guarda un presupuesto mensual completo con sus categorías (usado en sincronización)
  Future<void> guardarPresupuestoMensualCompleto({
    required int anio,
    required int mes,
    required double general,
    required String moneda,
    required Map<String, double> categorias,
    double metaAhorro = 0.0,
    String? actualizadoEn,
  }) async {
    final db = await instance.database;
    final timestamp = actualizadoEn ?? DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.insert(
        'presupuestos_mensuales',
        {
          'anio': anio,
          'mes': mes,
          'presupuesto_general': general >= 0 ? general : 0.0,
          'meta_ahorro': metaAhorro >= 0 ? metaAhorro : 0.0,
          'moneda': moneda,
          'actualizado_en': timestamp,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.delete(
        'presupuestos_categorias_mensuales',
        where: 'anio = ? AND mes = ?',
        whereArgs: [anio, mes],
      );

      for (final entry in categorias.entries) {
        if (entry.value > 0) {
          await txn.insert(
            'presupuestos_categorias_mensuales',
            {
              'anio': anio,
              'mes': mes,
              'categoria': entry.key.trim(),
              'presupuesto': entry.value,
              'moneda': moneda,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  /// Elimina una categoría por su ID
  Future<int> deleteCategoria(int id) async {
    final db = await instance.database;
    return await db.delete('categorias', where: 'id = ?', whereArgs: [id]);
  }

  /// [E0-05a] Repara gastos históricos que tengan tasa_cambio <= 1.0 para que cuadren en Bolívares.
  /// Por defecto [dryRun] es true para neutralizar cualquier mutación automática no supervisada.
  /// Si [dryRun] es true, calcula e identifica los registros afectados SIN modificar SQLite.
  Future<int> repararTasasHistoricasIncompletas({
    double tasaFallback = AppConstants.defaultTasaCambio,
    bool dryRun = true,
  }) async {
    final db = await instance.database;
    final rows = await db.query(
      'gastos',
      columns: ['id', 'moneda', 'total_original', 'total_usd', 'tasa_cambio', 'fecha'],
      where: 'tasa_cambio <= 1.0 AND eliminado_en IS NULL',
    );

    int actualizados = 0;
    for (final row in rows) {
      final id = row['id'] as int;
      final moneda = (row['moneda'] as String?) ?? 'USD';
      final totalOrig = ((row['total_original'] as num?)?.toInt() ?? 0) / 100.0;
      final totalUsd = ((row['total_usd'] as num?)?.toInt() ?? 0) / 100.0;

      double nuevaTasa = 0.0;
      // Caso 1: Tasa implícita existente en los montos (ej: gasto en Bs. con total original y total USD ya calculados)
      if (totalOrig > 0 && totalUsd > 0 && (totalOrig / totalUsd) > 2.0) {
        nuevaTasa = totalOrig / totalUsd;
      } else if (moneda != 'VES' && totalUsd > 0) {
        // Caso 2: Gasto registrado en divisa sin tasa asignada; buscar primero la tasa más cercana en el historial local
        final fechaStr = (row['fecha'] as String?) ?? '';
        if (fechaStr.isNotEmpty) {
          try {
            final closest = await db.rawQuery(
              '''
              SELECT tasa_cambio FROM gastos
              WHERE tasa_cambio > 1.0 AND eliminado_en IS NULL
              ORDER BY ABS(julianday(substr(fecha, 1, 10)) - julianday(substr(?, 1, 10))) ASC, id DESC
              LIMIT 1
              ''',
              [fechaStr],
            );
            if (closest.isNotEmpty) {
              nuevaTasa = (closest.first['tasa_cambio'] as num?)?.toDouble() ?? 0.0;
            }
          } catch (_) {}
        }
        if (!isValidMonetaryRate(nuevaTasa)) {
          nuevaTasa = isValidMonetaryRate(tasaFallback) ? tasaFallback : AppConstants.defaultTasaCambio;
        }
      }

      if (isValidMonetaryRate(nuevaTasa)) {
        if (!dryRun) {
          await db.update(
            'gastos',
            {'tasa_cambio': nuevaTasa},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        actualizados++;
      }
    }
    return actualizados;
  }

  /// Vacía todos los datos financieros y temporales del dispositivo (gastos, ítems, cola, presupuestos)
  Future<void> limpiarBaseDatosLocal() async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.delete('items_gasto');
      await txn.delete('gastos');
      try {
        await txn.delete('gastos_fts');
      } catch (_) {}
      await txn.delete('shopping_items');
      await txn.delete('scan_queue');
      await txn.delete('presupuestos_mensuales');
      await txn.delete('presupuestos_categorias_mensuales');
      try {
        await txn.delete('habito_dias');
        await txn.delete('habito_meta');
      } catch (e) {
        debugPrint('DatabaseHelper: Error al limpiar tablas de hábitos en limpiarBaseDatosLocal: $e');
      }
      try {
        await txn.delete('gastos_fijos_ocurrencias');
        await txn.delete('gastos_fijos');
      } catch (e) {
        debugPrint('DatabaseHelper: Error al limpiar tablas de gastos fijos en limpiarBaseDatosLocal: $e');
      }
      try {
        await txn.update('categorias', {'presupuesto_mensual': 0.0});
      } catch (e) {
        debugPrint('DatabaseHelper: Error al resetear presupuesto_mensual en limpiarBaseDatosLocal: $e');
      }
    });
  }

  /// Marca un gasto como pendiente de sincronización (synced = 0)
  Future<void> marcarComoPendiente(int id) async {
    final db = await instance.database;
    await db.update(
      'gastos',
      {'synced': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Repara el firestore_id de un gasto local sin tocar el flag synced
  Future<void> repararFirestoreId(int id, String firestoreId) async {
    final db = await instance.database;
    await db.update(
      'gastos',
      {'firestore_id': firestoreId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Reemplaza atómicamente todos los datos locales con los descargados de Firestore.
  /// Ejecuta todas las operaciones bajo una única transacción SQLite.
  /// Si ocurre cualquier fallo, SQLite realiza un rollback automático completo.
  Future<void> reemplazarDatosLocales({
    required List<GastoModel> gastos,
    required List<PresupuestoRemotoModel> presupuestos,
  }) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      // 0. Preservar rutas locales de comprobantes existentes por uuid antes de limpiar
      final existingPhotos = await txn.query(
        'gastos',
        columns: ['uuid', 'ruta_foto_local'],
        where: "ruta_foto_local IS NOT NULL AND ruta_foto_local != ''",
      );
      final Map<String, String> photoByUuid = {
        for (final row in existingPhotos)
          if (row['uuid'] is String && row['ruta_foto_local'] is String)
            row['uuid'] as String: row['ruta_foto_local'] as String,
      };

      // 1. Limpieza total de tablas locales
      await txn.delete('items_gasto');
      await txn.delete('gastos');
      try {
        await txn.delete('gastos_fts');
      } catch (_) {
        debugPrint("DatabaseHelper: FTS5 no disponible; se omite limpieza de búsqueda");
      }
      await txn.delete('shopping_items');
      await txn.delete('scan_queue');
      await txn.delete('presupuestos_mensuales');
      await txn.delete('presupuestos_categorias_mensuales');
      try {
        await txn.delete('habito_dias');
        await txn.delete('habito_meta');
      } catch (e) {
        debugPrint('DatabaseHelper: Error al limpiar tablas de hábitos en reemplazarDatosLocales: $e');
      }
      try {
        await txn.delete('gastos_fijos_ocurrencias');
        await txn.delete('gastos_fijos');
      } catch (e) {
        debugPrint('DatabaseHelper: Error al limpiar tablas de gastos fijos en reemplazarDatosLocales: $e');
      }
      try {
        await txn.update('categorias', {'presupuesto_mensual': 0.0});
      } catch (_) {
        debugPrint("DatabaseHelper: No se pudo resetear presupuesto_mensual en categorias");
      }

      // 2. Inserción de gastos e ítems (omitiendo tombstones)
      for (final gasto in gastos) {
        if (gasto.eliminadoEn != null) continue;

        final gMap = gasto.toMap()..remove('id');
        if (gMap['ruta_foto_local'] == null || (gMap['ruta_foto_local'] as String).isEmpty) {
          final preservedPhoto = photoByUuid[gasto.uuid];
          if (preservedPhoto != null && preservedPhoto.isNotEmpty) {
            gMap['ruta_foto_local'] = preservedPhoto;
          }
        }
        final gId = await txn.insert('gastos', gMap);

        for (final item in gasto.items) {
          await txn.insert('items_gasto', _itemRow(item, gId));
        }

        try {
          await txn.insert('gastos_fts', {
            'gasto_id': gId,
            'comercio': gasto.comercio,
            'ocr_text': gasto.ocrText ?? '',
          });
        } catch (_) {
          debugPrint("DatabaseHelper: FTS5 no disponible; se omite índice de búsqueda");
        }
      }

      // 3. Inserción de presupuestos mensuales y categorías
      for (final pres in presupuestos) {
        await txn.insert('presupuestos_mensuales', {
          'anio': pres.anio,
          'mes': pres.mes,
          'presupuesto_general': pres.general,
          'meta_ahorro': pres.metaAhorro,
          'moneda': pres.moneda,
          'actualizado_en': pres.actualizadoEn,
        });

        for (final entry in pres.categorias.entries) {
          await txn.insert('presupuestos_categorias_mensuales', {
            'anio': pres.anio,
            'mes': pres.mes,
            'categoria': entry.key,
            'presupuesto': entry.value,
            'moneda': pres.moneda,
          });
        }
      }
    });
  }

  /// Retorna los comercios más frecuentes ordenados por puntaje (frecuencia × recencia),
  /// agrupando variantes mediante [normalizeCommerce] y descartando nombres genéricos.
  Future<List<String>> getFrequentCommerces({
    int limit = 8,
    int windowDays = 180,
    DateTime? referenceDate,
  }) async {
    if (limit <= 0) return const [];
    final db = await database;
    final ref = referenceDate ?? DateTime.now();
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final cutoff = refDay.subtract(Duration(days: windowDays));
    final cutoffStr =
        '${cutoff.year.toString().padLeft(4, '0')}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

    final rows = await db.rawQuery(
      '''
      SELECT comercio, fecha
      FROM gastos
      WHERE eliminado_en IS NULL
        AND fecha >= ?
        AND TRIM(comercio) != ''
      ORDER BY fecha DESC, id DESC
      ''',
      [cutoffStr],
    );

    if (rows.isEmpty) return const [];

    final Map<String, _CommerceFrequencyAccumulator> groups = {};
    for (final row in rows) {
      final rawComercio = (row['comercio'] as String?)?.trim() ?? '';
      if (rawComercio.isEmpty) continue;
      final norm = normalizeCommerce(rawComercio);
      if (norm.isEmpty) continue;

      final fechaStr = (row['fecha'] as String?) ?? '';
      final daysAgo = daysBetweenIsoAndReference(fechaStr, referenceDate: refDay) ?? 0;
      final clampedDays = daysAgo < 0 ? 0 : daysAgo;
      final recencyWeight = 1.0 / (1.0 + (clampedDays / 90.0));

      final existing = groups[norm];
      if (existing == null) {
        final display = formatCommerceDisplay(rawComercio);
        if (display == 'Otro comercio') continue;
        groups[norm] = _CommerceFrequencyAccumulator(
          displayName: display,
          score: recencyWeight,
          mostRecentFecha: fechaStr,
        );
      } else {
        existing.score += recencyWeight;
      }
    }

    final sorted = groups.values.toList()
      ..sort((a, b) {
        final cmp = b.score.compareTo(a.score);
        if (cmp != 0) return cmp;
        final dateCmp = b.mostRecentFecha.compareTo(a.mostRecentFecha);
        if (dateCmp != 0) return dateCmp;
        return a.displayName.compareTo(b.displayName);
      });

    return sorted.take(limit).map((e) => e.displayName).toList();
  }

  // ==================== HÁBITOS Y RACHAS (RET-01, v20) ====================

  /// Devuelve las columnas mínimas de todos los gastos (incluyendo soft-deleted)
  /// para alimentar el motor puro de hábitos sin cargar ítems ni OCR.
  Future<List<Map<String, dynamic>>> getGastosActividadHabitos() async {
    final db = await database;
    return await db.query(
      'gastos',
      columns: ['fecha', 'creado_en', 'eliminado_en'],
    );
  }

  Future<List<Map<String, dynamic>>> getHabitoDias({bool includeDeleted = false}) async {
    final db = await database;
    return await db.query(
      'habito_dias',
      where: includeDeleted ? null : 'eliminado_en IS NULL',
      orderBy: 'fecha ASC',
    );
  }

  Future<Map<String, dynamic>?> getHabitoDiaByFecha(String fecha) async {
    final db = await database;
    final rows = await db.query(
      'habito_dias',
      where: 'fecha = ?',
      whereArgs: [fecha],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> upsertHabitoDia(Map<String, dynamic> row) async {
    final db = await database;
    await db.insert(
      'habito_dias',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedHabitoDias() async {
    final db = await database;
    return await db.query(
      'habito_dias',
      where: 'synced = 0',
      orderBy: 'fecha ASC',
    );
  }

  Future<void> markHabitoDiaSynced(String fecha) async {
    final db = await database;
    await db.update(
      'habito_dias',
      {'synced': 1},
      where: 'fecha = ?',
      whereArgs: [fecha],
    );
  }

  Future<Map<String, dynamic>?> getHabitoMeta(String clave) async {
    final db = await database;
    final rows = await db.query(
      'habito_meta',
      where: 'clave = ?',
      whereArgs: [clave],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> upsertHabitoMeta({
    required String clave,
    required String valor,
    required String actualizadoEn,
    int synced = 0,
  }) async {
    final db = await database;
    await db.insert(
      'habito_meta',
      {
        'clave': clave,
        'valor': valor,
        'actualizado_en': actualizadoEn,
        'synced': synced,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedHabitoMeta() async {
    final db = await database;
    return await db.query(
      'habito_meta',
      where: 'synced = 0',
    );
  }

  Future<void> markHabitoMetaSynced(String clave) async {
    final db = await database;
    await db.update(
      'habito_meta',
      {'synced': 1},
      where: 'clave = ?',
      whereArgs: [clave],
    );
  }

  Future<void> clearHabitosLocales() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('habito_dias');
      await txn.delete('habito_meta');
    });
  }

  // ===========================================================================
  // GASTOS FIJOS Y COMPROMISOS RECURRENTES (FIN-16, SQLite v21)
  // ===========================================================================

  Future<List<Map<String, dynamic>>> getGastosFijos({bool includeDeleted = false}) async {
    final db = await database;
    return await db.query(
      'gastos_fijos',
      where: includeDeleted ? null : 'eliminado_en IS NULL',
      orderBy: 'activo DESC, comercio COLLATE NOCASE ASC',
    );
  }

  Future<Map<String, dynamic>?> getGastoFijoByUuid(String uuid) async {
    final db = await database;
    final rows = await db.query(
      'gastos_fijos',
      where: 'uuid = ?',
      whereArgs: [uuid],
      limit: 1,
    );
    return rows.isNotEmpty ? rows.first : null;
  }

  Future<void> upsertGastoFijo(Map<String, dynamic> row) async {
    final db = await database;
    await db.insert(
      'gastos_fijos',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedGastosFijos() async {
    final db = await database;
    return await db.query('gastos_fijos', where: 'synced = 0');
  }

  Future<void> markGastoFijoSynced(String uuid) async {
    final db = await database;
    await db.update(
      'gastos_fijos',
      {'synced': 1},
      where: 'uuid = ?',
      whereArgs: [uuid],
    );
  }

  Future<List<Map<String, dynamic>>> getGastoFijoOcurrencias({bool includeDeleted = false}) async {
    final db = await database;
    return await db.query(
      'gastos_fijos_ocurrencias',
      where: includeDeleted ? null : 'eliminado_en IS NULL',
      orderBy: 'fecha_programada DESC',
    );
  }

  Future<Map<String, dynamic>?> getGastoFijoOcurrenciaByClave(String clave) async {
    final db = await database;
    final rows = await db.query(
      'gastos_fijos_ocurrencias',
      where: 'clave = ?',
      whereArgs: [clave],
      limit: 1,
    );
    return rows.isNotEmpty ? rows.first : null;
  }

  Future<void> upsertGastoFijoOcurrencia(Map<String, dynamic> row) async {
    final db = await database;
    await db.insert(
      'gastos_fijos_ocurrencias',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedGastoFijoOcurrencias() async {
    final db = await database;
    return await db.query('gastos_fijos_ocurrencias', where: 'synced = 0');
  }

  Future<void> markGastoFijoOcurrenciaSynced(String clave) async {
    final db = await database;
    await db.update(
      'gastos_fijos_ocurrencias',
      {'synced': 1},
      where: 'clave = ?',
      whereArgs: [clave],
    );
  }

  /// Transacción atómica `FIN-16`: inserta el `GastoModel` real en `gastos` (con sus
  /// ítems si existen) y marca la ocurrencia como `PAGADO` en `gastos_fijos_ocurrencias`
  /// con el mismo `gasto_uuid`. Si la ocurrencia ya tenía `gasto_uuid` activo, es idempotente.
  Future<int> pagarCompromisoAtomico({
    required GastoModel gasto,
    required List<ItemGastoModel> items,
    required String ocurrenciaClave,
    required String plantillaUuid,
    required String fechaProgramada,
    DateTime? now,
  }) async {
    final db = await instance.database;
    final ts = (now ?? DateTime.now()).toIso8601String();

    final int gastoId = await db.transaction((txn) async {
      // Idempotencia: verificar si ya existe gasto activo con este uuid
      final existingGastoRows = await txn.query(
        'gastos',
        columns: ['id', 'eliminado_en'],
        where: 'uuid = ?',
        whereArgs: [gasto.uuid],
        limit: 1,
      );

      int targetGastoId;
      if (existingGastoRows.isNotEmpty &&
          (existingGastoRows.first['eliminado_en'] as String?) == null) {
        targetGastoId = existingGastoRows.first['id'] as int;
      } else {
        final gastoMap = gasto.toMap()..remove('id');
        targetGastoId = await txn.insert('gastos', gastoMap);
        for (final item in items) {
          final itemMap = item.toMap()
            ..remove('id')
            ..['gasto_id'] = targetGastoId
            ..['descripcion_norm'] = normalizeProductText(item.descripcion);
          await txn.insert('items_gasto', itemMap);
        }
      }

      final existingOcc = await txn.query(
        'gastos_fijos_ocurrencias',
        columns: ['creado_en'],
        where: 'clave = ?',
        whereArgs: [ocurrenciaClave],
        limit: 1,
      );
      final creadoEn = existingOcc.isNotEmpty
          ? ((existingOcc.first['creado_en'] as String?) ?? ts)
          : ts;

      await txn.insert(
        'gastos_fijos_ocurrencias',
        {
          'clave': ocurrenciaClave,
          'plantilla_uuid': plantillaUuid,
          'fecha_programada': fechaProgramada,
          'estado': EstadoOcurrencia.pagado.toCode(),
          'gasto_uuid': gasto.uuid,
          'creado_en': creadoEn,
          'actualizado_en': ts,
          'eliminado_en': null,
          'synced': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      return targetGastoId;
    });

    await syncGastoFts(gastoId, gasto.comercio, gasto.ocrText);
    return gastoId;
  }

  /// Reconciliación defensiva (`FIN-16`): si algún gasto vinculado a una ocurrencia
  /// `PAGADO` fue borrado por pull de Firestore, borrado por lote o fusión `.zip`,
  /// revierte la ocurrencia a `PENDIENTE` (`eliminado_en = now`, `gasto_uuid = null`).
  Future<int> reconciliarOcurrenciasConGastosEliminados({DateTime? now}) async {
    final db = await database;
    final ts = (now ?? DateTime.now()).toIso8601String();
    return await db.rawUpdate(
      '''
      UPDATE gastos_fijos_ocurrencias
      SET eliminado_en = ?,
          gasto_uuid = NULL,
          actualizado_en = ?,
          synced = 0
      WHERE eliminado_en IS NULL
        AND estado = 'PAGADO'
        AND gasto_uuid IS NOT NULL
        AND (
          NOT EXISTS (
            SELECT 1 FROM gastos g
            WHERE g.uuid = gastos_fijos_ocurrencias.gasto_uuid
              AND g.eliminado_en IS NULL
          )
        )
      ''',
      [ts, ts],
    );
  }

  Future<void> clearGastosFijosLocales() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('gastos_fijos_ocurrencias');
      await txn.delete('gastos_fijos');
    });
  }

  /// Exporta un snapshot coherente de todas las tablas respaldables en una única
  /// transacción de lectura SQLite (`BACKUP-01`).
  /// Nunca incluye `id`, `synced`, `firestore_id`, `eliminado_en`, `scan_queue` ni `gastos_fts`.
  Future<BackupDocument> exportarSnapshotRespaldo({
    bool includeOcrText = true,
    bool includePhotos = true,
  }) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final versionRows = await txn.rawQuery('PRAGMA user_version');
      final esquemaSqlite = versionRows.isNotEmpty
          ? (versionRows.first.values.first as num?)?.toInt() ?? 21
          : 21;

      // 1. Gastos activos e ítems
      final gastoRows = await txn.query(
        'gastos',
        where: 'eliminado_en IS NULL',
        orderBy: 'fecha ASC, id ASC',
      );
      final idToUuid = <int, String>{};
      for (final row in gastoRows) {
        final id = (row['id'] as num?)?.toInt();
        final uuid = row['uuid']?.toString().trim() ?? '';
        if (id != null && uuid.isNotEmpty) {
          idToUuid[id] = uuid;
        }
      }

      final itemRows = await txn.query('items_gasto', orderBy: 'id ASC');
      final itemsByGastoId = <int, List<BackupItemGasto>>{};
      for (final row in itemRows) {
        final gastoId = (row['gasto_id'] as num?)?.toInt();
        if (gastoId == null || !idToUuid.containsKey(gastoId)) continue;
        itemsByGastoId.putIfAbsent(gastoId, () => []).add(
              BackupItemGasto(
                descripcion: row['descripcion']?.toString() ?? '',
                cantidad: (row['cantidad'] as num?)?.toDouble() ?? 1.0,
                precioUnitario: (row['precio_unitario'] as num?)?.toInt() ?? 0,
                total: (row['total'] as num?)?.toInt() ?? 0,
                categoria: AppConstants.normalizarCategoria(row['categoria']?.toString()),
              ),
            );
      }

      final gastos = <BackupGasto>[];
      for (final row in gastoRows) {
        final id = (row['id'] as num?)?.toInt();
        final uuid = row['uuid']?.toString().trim() ?? '';
        if (id == null || uuid.isEmpty) continue;
        final rawPhoto = row['ruta_foto_local']?.toString().trim();
        final sourcePhoto =
            (includePhotos && rawPhoto != null && rawPhoto.isNotEmpty) ? rawPhoto : null;
        final rawOcr = row['ocr_text']?.toString();
        final ocrText =
            (includeOcrText && rawOcr != null && rawOcr.isNotEmpty) ? rawOcr : null;

        gastos.add(
          BackupGasto(
            uuid: uuid,
            fecha: row['fecha']?.toString() ?? '',
            comercio: row['comercio']?.toString() ?? '',
            moneda: BackupLimits.normalizeMoneda(row['moneda']?.toString()) ?? 'USD',
            totalOriginal: (row['total_original'] as num?)?.toInt() ?? 0,
            totalUsd: (row['total_usd'] as num?)?.toInt() ?? 0,
            totalUsdt: (row['total_usdt'] as num?)?.toInt(),
            totalEur: (row['total_eur'] as num?)?.toInt(),
            tasaCambio: (row['tasa_cambio'] as num?)?.toDouble() ?? 1.0,
            tasaUsdt: (row['tasa_usdt'] as num?)?.toDouble(),
            tasaEur: (row['tasa_eur'] as num?)?.toDouble(),
            fuenteTasaCambio: row['fuente_tasa_cambio']?.toString(),
            fechaTasaCambio: row['fecha_tasa_cambio']?.toString(),
            categoria: AppConstants.normalizarCategoria(row['categoria']?.toString()),
            creadoEn: row['creado_en']?.toString() ?? '',
            actualizadoEn: row['actualizado_en']?.toString(),
            ocrText: ocrText,
            localSourcePhotoPath: sourcePhoto,
            items: itemsByGastoId[id] ?? const [],
          ),
        );
      }

      // 2. Categorías
      final catRows = await txn.query('categorias', orderBy: 'id ASC');
      final categorias = <BackupCategoria>[];
      final seenCats = <String>{};
      for (final row in catRows) {
        final norm = AppConstants.normalizarCategoria(row['nombre']?.toString());
        if (seenCats.add(norm)) {
          categorias.add(
            BackupCategoria(
              nombre: norm,
              presupuestoMensual: (row['presupuesto_mensual'] as num?)?.toDouble() ?? 0.0,
            ),
          );
        }
      }

      // 3. Presupuestos mensuales + categorías agrupados por (anio, mes)
      final presRows = await txn.query(
        'presupuestos_mensuales',
        orderBy: 'anio ASC, mes ASC',
      );
      final presCatRows = await txn.query(
        'presupuestos_categorias_mensuales',
        orderBy: 'anio ASC, mes ASC, categoria ASC',
      );
      final catsByMonth = <String, Map<String, double>>{};
      final monedaCatByMonth = <String, String>{};
      for (final row in presCatRows) {
        final anio = (row['anio'] as num?)?.toInt();
        final mes = (row['mes'] as num?)?.toInt();
        if (anio == null || mes == null) continue;
        final key = '$anio-${mes.toString().padLeft(2, '0')}';
        final cat = AppConstants.normalizarCategoria(row['categoria']?.toString());
        final monto = (row['presupuesto'] as num?)?.toDouble() ?? 0.0;
        final map = catsByMonth.putIfAbsent(key, () => {});
        map[cat] = (map[cat] ?? 0.0) + monto;
        monedaCatByMonth.putIfAbsent(
          key,
          () => BackupLimits.normalizeMoneda(row['moneda']?.toString()) ?? 'USD',
        );
      }

      final presupuestos = <BackupPresupuestoMensual>[];
      final exportedMonths = <String>{};
      for (final row in presRows) {
        final anio = (row['anio'] as num?)?.toInt();
        final mes = (row['mes'] as num?)?.toInt();
        if (anio == null || mes == null) continue;
        final key = '$anio-${mes.toString().padLeft(2, '0')}';
        exportedMonths.add(key);
        presupuestos.add(
          BackupPresupuestoMensual(
            anio: anio,
            mes: mes,
            presupuestoGeneral: (row['presupuesto_general'] as num?)?.toDouble() ?? 0.0,
            metaAhorro: (row['meta_ahorro'] as num?)?.toDouble() ?? 0.0,
            moneda: BackupLimits.normalizeMoneda(row['moneda']?.toString()) ?? 'USD',
            actualizadoEn: row['actualizado_en']?.toString(),
            categorias: catsByMonth[key] ?? const {},
          ),
        );
      }
      for (final entry in catsByMonth.entries) {
        if (exportedMonths.contains(entry.key)) continue;
        final parts = entry.key.split('-');
        final anio = int.parse(parts[0]);
        final mes = int.parse(parts[1]);
        presupuestos.add(
          BackupPresupuestoMensual(
            anio: anio,
            mes: mes,
            presupuestoGeneral: 0.0,
            metaAhorro: 0.0,
            moneda: monedaCatByMonth[entry.key] ?? 'USD',
            categorias: entry.value,
          ),
        );
      }

      // 4. Lista de compras (con gasto_uuid en lugar de gasto_id)
      final shopRows = await txn.query('shopping_items', orderBy: 'id ASC');
      final shoppingItems = <BackupShoppingItem>[];
      for (final row in shopRows) {
        final gastoId = (row['gasto_id'] as num?)?.toInt();
        shoppingItems.add(
          BackupShoppingItem(
            name: row['name']?.toString() ?? '',
            isPurchased: (row['is_purchased'] as num?)?.toInt() ?? 0,
            gastoUuid: gastoId != null ? idToUuid[gastoId] : null,
            createdAt: row['created_at']?.toString() ?? '',
          ),
        );
      }

      // 5. Hábitos activos y metadatos
      final habitoRows = await txn.query(
        'habito_dias',
        where: 'eliminado_en IS NULL',
        orderBy: 'fecha ASC',
      );
      final habitoDias = <BackupHabitoDia>[];
      for (final row in habitoRows) {
        habitoDias.add(
          BackupHabitoDia(
            fecha: row['fecha']?.toString() ?? '',
            sinGasto: (row['sin_gasto'] as num?)?.toInt() ?? 0,
            recuperadoModo: row['recuperado_modo']?.toString(),
            recuperadoEn: row['recuperado_en']?.toString(),
            gastoUuid: row['gasto_uuid']?.toString(),
            creadoEn: row['creado_en']?.toString() ?? '',
            actualizadoEn: row['actualizado_en']?.toString() ?? '',
          ),
        );
      }

      final metaRows = await txn.query('habito_meta', orderBy: 'clave ASC');
      final habitoMeta = <BackupHabitoMeta>[];
      for (final row in metaRows) {
        final clave = row['clave']?.toString() ?? '';
        if (!BackupLimits.validHabitoMetaClaves.contains(clave)) continue;
        habitoMeta.add(
          BackupHabitoMeta(
            clave: clave,
            valor: row['valor']?.toString() ?? '',
            actualizadoEn: row['actualizado_en']?.toString() ?? '',
          ),
        );
      }

      final fijosRows = await txn.query(
        'gastos_fijos',
        where: 'eliminado_en IS NULL',
        orderBy: 'comercio COLLATE NOCASE ASC',
      );
      final gastosFijos = fijosRows.map(GastoFijoModel.fromMap).toList();

      final occRows = await txn.query(
        'gastos_fijos_ocurrencias',
        where: 'eliminado_en IS NULL',
        orderBy: 'fecha_programada ASC',
      );
      final gastosFijosOcurrencias =
          occRows.map(GastoFijoOcurrenciaModel.fromMap).toList();

      final radarObsRows = await txn.query(
        'radar_observaciones',
        where: 'eliminado_en IS NULL',
        orderBy: 'fecha DESC, id DESC',
      );
      final radarObservaciones =
          radarObsRows.map(RadarObservationModel.fromMap).toList();

      return BackupDocument(
        esquemaSqlite: esquemaSqlite,
        gastos: gastos,
        categorias: categorias,
        presupuestos: presupuestos,
        shoppingItems: shoppingItems,
        habitoDias: habitoDias,
        habitoMeta: habitoMeta,
        gastosFijos: gastosFijos,
        gastosFijosOcurrencias: gastosFijosOcurrencias,
        radarObservaciones: radarObservaciones,
      );
    });
  }

  Future<BackupLocalState> _leerEstadoLocalEnTxn(
    Transaction txn, {
    bool Function(String path)? photoExists,
  }) async {
    final activeGastoIdByUuid = <String, int>{};
    final activeGastoUuidsWithoutPhoto = <String>{};
    final deletedGastoIdByUuid = <String, int>{};

    final gastoRows = await txn.query(
      'gastos',
      columns: ['id', 'uuid', 'ruta_foto_local', 'eliminado_en'],
    );
    for (final row in gastoRows) {
      final id = (row['id'] as num?)?.toInt();
      final uuid = row['uuid']?.toString().trim() ?? '';
      if (id == null || uuid.isEmpty) continue;
      final eliminado = row['eliminado_en']?.toString().trim();
      if (eliminado != null && eliminado.isNotEmpty) {
        deletedGastoIdByUuid[uuid] = id;
      } else {
        activeGastoIdByUuid[uuid] = id;
        final rawPhoto = row['ruta_foto_local']?.toString().trim();
        final hasValidPhoto = rawPhoto != null &&
            rawPhoto.isNotEmpty &&
            (photoExists == null || photoExists(rawPhoto));
        if (!hasValidPhoto) {
          activeGastoUuidsWithoutPhoto.add(uuid);
        }
      }
    }

    final existingBudgetMonths = <String>{};
    final presMonths = await txn.query('presupuestos_mensuales', columns: ['anio', 'mes']);
    for (final row in presMonths) {
      final anio = (row['anio'] as num?)?.toInt();
      final mes = (row['mes'] as num?)?.toInt();
      if (anio != null && mes != null) {
        existingBudgetMonths.add('$anio-${mes.toString().padLeft(2, '0')}');
      }
    }
    final presCatMonths = await txn.query(
      'presupuestos_categorias_mensuales',
      columns: ['anio', 'mes'],
      distinct: true,
    );
    for (final row in presCatMonths) {
      final anio = (row['anio'] as num?)?.toInt();
      final mes = (row['mes'] as num?)?.toInt();
      if (anio != null && mes != null) {
        existingBudgetMonths.add('$anio-${mes.toString().padLeft(2, '0')}');
      }
    }

    final existingCategorias = <String>{};
    final catRows = await txn.query('categorias', columns: ['nombre']);
    for (final row in catRows) {
      final nombre = row['nombre']?.toString().trim();
      if (nombre != null && nombre.isNotEmpty) {
        existingCategorias.add(AppConstants.normalizarCategoria(nombre));
      }
    }

    final existingShoppingKeys = <String>{};
    final shopRows = await txn.query('shopping_items', columns: ['name', 'created_at']);
    for (final row in shopRows) {
      final name = (row['name']?.toString() ?? '').trim().toLowerCase();
      final createdAt = (row['created_at']?.toString() ?? '').trim();
      existingShoppingKeys.add('$name|$createdAt');
    }

    final existingHabitoFechas = <String>{};
    final habRows = await txn.query('habito_dias', columns: ['fecha']);
    for (final row in habRows) {
      final fecha = row['fecha']?.toString().trim();
      if (fecha != null && fecha.isNotEmpty) {
        existingHabitoFechas.add(fecha);
      }
    }

    final existingHabitoMetaClaves = <String>{};
    final metaRows = await txn.query('habito_meta', columns: ['clave']);
    for (final row in metaRows) {
      final clave = row['clave']?.toString().trim();
      if (clave != null && clave.isNotEmpty) {
        existingHabitoMetaClaves.add(clave);
      }
    }

    return BackupLocalState(
      activeGastoIdByUuid: activeGastoIdByUuid,
      activeGastoUuidsWithoutPhoto: activeGastoUuidsWithoutPhoto,
      deletedGastoIdByUuid: deletedGastoIdByUuid,
      existingBudgetMonths: existingBudgetMonths,
      existingCategorias: existingCategorias,
      existingShoppingKeys: existingShoppingKeys,
      existingHabitoFechas: existingHabitoFechas,
      existingHabitoMetaClaves: existingHabitoMetaClaves,
    );
  }

  /// Lee el estado actual de claves locales para calcular la vista previa del respaldo.
  Future<BackupLocalState> leerEstadoLocalParaRespaldo({
    bool Function(String path)? photoExists,
  }) async {
    final db = await instance.database;
    return await db.transaction(
      (txn) => _leerEstadoLocalEnTxn(txn, photoExists: photoExists),
    );
  }

  /// Restaura un respaldo de forma aditiva, idempotente y atómica en una sola transacción.
  /// Política de sincronización: toda fila restaurada entra con `synced = 0` y `firestore_id = NULL`.
  Future<BackupRestoreResult> importarRespaldo(
    BackupDocument document, {
    bool reviveDeletedLocal = false,
    Map<String, String> restoredPhotoPathsByUuid = const {},
    bool Function(String path)? photoExists,
  }) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final localState = await _leerEstadoLocalEnTxn(txn, photoExists: photoExists);
      final plan = BackupRestorePlan.compute(
        document: document,
        localState: localState,
        reviveDeletedLocal: reviveDeletedLocal,
      );

      final uuidToLocalId = <String, int>{...localState.activeGastoIdByUuid};
      final registeredPhotos = <String, String>{};
      int photosAttached = 0;

      // 1. Insertar gastos nuevos (synced = 0, firestore_id = NULL)
      for (final g in plan.gastosToInsert) {
        final restoredPhoto = restoredPhotoPathsByUuid[g.uuid];
        final newId = await txn.insert('gastos', {
          'uuid': g.uuid,
          'fecha': g.fecha,
          'comercio': g.comercio,
          'moneda': g.moneda,
          'total_original': g.totalOriginal,
          'total_usd': g.totalUsd,
          'total_usdt': g.totalUsdt,
          'total_eur': g.totalEur,
          'tasa_cambio': g.tasaCambio,
          'tasa_usdt': g.tasaUsdt,
          'tasa_eur': g.tasaEur,
          'fuente_tasa_cambio': g.fuenteTasaCambio,
          'fecha_tasa_cambio': g.fechaTasaCambio,
          'categoria': g.categoria,
          'ruta_foto_local': restoredPhoto,
          'creado_en': g.creadoEn,
          'actualizado_en': g.actualizadoEn,
          'eliminado_en': null,
          'firestore_id': null,
          'synced': 0,
          'ocr_text': g.ocrText,
        });
        uuidToLocalId[g.uuid] = newId;
        if (restoredPhoto != null && restoredPhoto.isNotEmpty) {
          registeredPhotos[g.uuid] = restoredPhoto;
          photosAttached++;
        }

        for (final item in g.items) {
          final itemModel = ItemGastoModel(
            gastoId: newId,
            descripcion: item.descripcion,
            cantidad: item.cantidad,
            precioUnitario: item.precioUnitario,
            total: item.total,
            categoria: item.categoria,
          );
          await txn.insert('items_gasto', _itemRow(itemModel, newId));
        }

        try {
          await txn.insert('gastos_fts', {
            'gasto_id': newId,
            'comercio': g.comercio,
            'ocr_text': g.ocrText ?? '',
          });
        } catch (_) {
          debugPrint('DatabaseHelper: FTS5 no disponible al restaurar gasto ${g.uuid}');
        }
      }

      // 2. Revivir gastos borrados localmente si el usuario lo autorizó explícitamente
      for (final g in plan.gastosToRevive) {
        final existingId = localState.deletedGastoIdByUuid[g.uuid];
        if (existingId == null) continue;
        final restoredPhoto = restoredPhotoPathsByUuid[g.uuid];
        final updateValues = <String, dynamic>{
          'eliminado_en': null,
          'synced': 0,
        };
        if (restoredPhoto != null && restoredPhoto.isNotEmpty) {
          updateValues['ruta_foto_local'] = restoredPhoto;
          registeredPhotos[g.uuid] = restoredPhoto;
          photosAttached++;
        }
        await txn.update(
          'gastos',
          updateValues,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        uuidToLocalId[g.uuid] = existingId;
        try {
          await txn.delete('gastos_fts', where: 'gasto_id = ?', whereArgs: [existingId]);
          await txn.insert('gastos_fts', {
            'gasto_id': existingId,
            'comercio': g.comercio,
            'ocr_text': g.ocrText ?? '',
          });
        } catch (_) {
          debugPrint('DatabaseHelper: FTS5 no disponible al revivir gasto ${g.uuid}');
        }
      }

      // 3. Completar fotos faltantes en gastos activos sin tocar synced ni actualizado_en
      for (final g in plan.photoBackfillsForActiveGastos) {
        final existingId = localState.activeGastoIdByUuid[g.uuid];
        final restoredPhoto = restoredPhotoPathsByUuid[g.uuid];
        if (existingId == null || restoredPhoto == null || restoredPhoto.isEmpty) continue;
        await txn.update(
          'gastos',
          {'ruta_foto_local': restoredPhoto},
          where: 'id = ? AND eliminado_en IS NULL',
          whereArgs: [existingId],
        );
        registeredPhotos[g.uuid] = restoredPhoto;
        photosAttached++;
      }

      // 4. Presupuestos (solo meses completamente ausentes en ambas tablas locales)
      for (final p in plan.presupuestosToInsert) {
        await txn.insert('presupuestos_mensuales', {
          'anio': p.anio,
          'mes': p.mes,
          'presupuesto_general': p.presupuestoGeneral,
          'meta_ahorro': p.metaAhorro,
          'moneda': p.moneda,
          'actualizado_en': p.actualizadoEn,
        });
        for (final entry in p.categorias.entries) {
          await txn.insert('presupuestos_categorias_mensuales', {
            'anio': p.anio,
            'mes': p.mes,
            'categoria': entry.key,
            'presupuesto': entry.value,
            'moneda': p.moneda,
          });
        }
      }

      // 5. Categorías faltantes (nunca replace sobre existentes)
      int categoriasInserted = 0;
      for (final c in plan.categoriasToInsert) {
        final insertedId = await txn.insert(
          'categorias',
          {
            'nombre': c.nombre,
            'presupuesto_mensual': c.presupuestoMensual,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (insertedId > 0) categoriasInserted++;
      }

      // 6. Lista de compras (remapeo gasto_uuid -> id)
      for (final s in plan.shoppingItemsToInsert) {
        final mappedGastoId = s.gastoUuid != null ? uuidToLocalId[s.gastoUuid!] : null;
        await txn.insert('shopping_items', {
          'name': s.name,
          'is_purchased': s.isPurchased,
          'gasto_id': mappedGastoId,
          'created_at': s.createdAt,
        });
      }

      // 7. Hábitos (synced = 0, sin pisar fechas/claves existentes)
      int habitoDiasInserted = 0;
      for (final h in plan.habitoDiasToInsert) {
        final insertedId = await txn.insert(
          'habito_dias',
          {
            'fecha': h.fecha,
            'sin_gasto': h.sinGasto,
            'recuperado_modo': h.recuperadoModo,
            'recuperado_en': h.recuperadoEn,
            'gasto_uuid': h.gastoUuid,
            'creado_en': h.creadoEn,
            'actualizado_en': h.actualizadoEn,
            'eliminado_en': null,
            'synced': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (insertedId > 0) habitoDiasInserted++;
      }

      int habitoMetaInserted = 0;
      for (final m in plan.habitoMetaToInsert) {
        final insertedId = await txn.insert(
          'habito_meta',
          {
            'clave': m.clave,
            'valor': m.valor,
            'actualizado_en': m.actualizadoEn,
            'synced': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (insertedId > 0) habitoMetaInserted++;
      }

      // 9. Observaciones de listas de precios del Radar (RADAR-04, fusión idempotente por uuid)
      for (final r in document.radarObservaciones) {
        final map = r.copyWith(clearEliminadoEn: true).toMap();
        map.remove('id');
        await txn.insert(
          'radar_observaciones',
          map,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      // 8. Gastos fijos y ocurrencias (FIN-16, fusión idempotente sin pisar locales existentes)
      for (final f in document.gastosFijos) {
        await txn.insert(
          'gastos_fijos',
          f.copyWith(synced: 0, eliminadoEn: null).toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final o in document.gastosFijosOcurrencias) {
        await txn.insert(
          'gastos_fijos_ocurrencias',
          o.copyWith(synced: 0, eliminadoEn: null).toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      final nowReconcileIso = DateTime.now().toIso8601String();
      await txn.rawUpdate(
        '''
        UPDATE gastos_fijos_ocurrencias
        SET eliminado_en = ?,
            gasto_uuid = NULL,
            actualizado_en = ?,
            synced = 0
        WHERE eliminado_en IS NULL
          AND estado = 'PAGADO'
          AND gasto_uuid IS NOT NULL
          AND NOT EXISTS (
            SELECT 1 FROM gastos g
            WHERE g.uuid = gastos_fijos_ocurrencias.gasto_uuid
              AND g.eliminado_en IS NULL
          )
        ''',
        [nowReconcileIso, nowReconcileIso],
      );

      return BackupRestoreResult(
        gastosInserted: plan.gastosToInsert.length,
        gastosRevived: plan.gastosToRevive.length,
        gastosSkippedActive: plan.gastosAlreadyActive.length,
        gastosSkippedDeleted: plan.gastosDeletedLocal.length - plan.gastosToRevive.length,
        photosAttached: photosAttached,
        presupuestosInserted: plan.presupuestosToInsert.length,
        presupuestosSkipped: plan.presupuestosSkippedExistingMonth.length,
        categoriasInserted: categoriasInserted,
        shoppingItemsInserted: plan.shoppingItemsToInsert.length,
        habitoDiasInserted: habitoDiasInserted,
        habitoMetaInserted: habitoMetaInserted,
        registeredPhotoPathsByUuid: registeredPhotos,
      );
    });
  }

  /// Inserta un lote de gastos importados por CSV en una única transacción SQLite (`BACKUP-02`).
  /// Idempotente por `uuid`: omite filas cuyo `uuid` ya exista en `gastos`.
  /// Retorna la lista de `uuid` efectivamente insertados en este lote.
  Future<List<String>> insertImportedGastosBatch(List<GastoModel> gastos) async {
    if (gastos.isEmpty) return const [];
    final db = await instance.database;
    return await db.transaction((txn) async {
      final existingRows = await txn.query('gastos', columns: ['uuid']);
      final existingUuids = <String>{
        for (final row in existingRows)
          if (row['uuid'] is String) (row['uuid'] as String).trim(),
      };

      final insertedUuids = <String>[];
      for (final gasto in gastos) {
        final cleanUuid = gasto.uuid.trim();
        if (cleanUuid.isEmpty || existingUuids.contains(cleanUuid)) continue;

        final map = gasto.toMap()..remove('id');
        map['uuid'] = cleanUuid;
        map['firestore_id'] = null;
        map['synced'] = 0;
        map['eliminado_en'] = null;

        final newId = await txn.insert('gastos', map);
        existingUuids.add(cleanUuid);
        insertedUuids.add(cleanUuid);

        for (final item in gasto.items) {
          await txn.insert('items_gasto', _itemRow(item, newId));
        }

        try {
          await txn.insert('gastos_fts', {
            'gasto_id': newId,
            'comercio': gasto.comercio,
            'ocr_text': gasto.ocrText ?? '',
          });
        } catch (_) {
          debugPrint('DatabaseHelper: FTS5 no disponible al importar lote CSV ($cleanUuid)');
        }
      }
      return insertedUuids;
    });
  }

  /// Aplica borrado lógico (`eliminado_en`, `synced = 0`) únicamente a los gastos de [uuids]
  /// que NO fueron editados tras la importación (`actualizado_en == expectedActualizadoEn`).
  Future<({int softDeleted, int skippedEdited, int notFound})> softDeleteUneditedImportedGastos({
    required List<String> uuids,
    required String expectedActualizadoEn,
    required String deletedAtIso,
  }) async {
    if (uuids.isEmpty) {
      return (softDeleted: 0, skippedEdited: 0, notFound: 0);
    }
    final db = await instance.database;
    return await db.transaction((txn) async {
      int softDeleted = 0;
      int skippedEdited = 0;
      int notFound = 0;

      for (final uuid in uuids) {
        final rows = await txn.query(
          'gastos',
          columns: ['id', 'actualizado_en', 'eliminado_en'],
          where: 'uuid = ?',
          whereArgs: [uuid],
        );
        if (rows.isEmpty) {
          notFound++;
          continue;
        }
        final row = rows.first;
        if (row['eliminado_en'] != null) {
          notFound++;
          continue;
        }
        final currentActualizado = row['actualizado_en']?.toString() ?? '';
        if (currentActualizado != expectedActualizadoEn) {
          skippedEdited++;
          continue;
        }
        final id = (row['id'] as num).toInt();
        await txn.update(
          'gastos',
          {
            'eliminado_en': deletedAtIso,
            'actualizado_en': deletedAtIso,
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        try {
          await txn.delete('gastos_fts', where: 'gasto_id = ?', whereArgs: [id]);
        } catch (_) {
          debugPrint('DatabaseHelper: FTS5 no disponible al deshacer gasto importado $uuid');
        }
        softDeleted++;
      }
      return (
        softDeleted: softDeleted,
        skippedEdited: skippedEdited,
        notFound: notFound,
      );
    });
  }

  Future<void> close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }
}

class _CommerceFrequencyAccumulator {
  _CommerceFrequencyAccumulator({
    required this.displayName,
    required this.score,
    required this.mostRecentFecha,
  });

  final String displayName;
  double score;
  final String mostRecentFecha;
}
