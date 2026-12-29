import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/domain/backup/backup_format.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_engine.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/test_database_harness.dart';

void main() {
  group('RADAR-04 — radar_observaciones (SQLite v22 + respaldo)', () {
    final harness = SqliteTestHarness();
    final refDate = DateTime(2026, 12, 29);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await harness.setUp();
    });

    tearDown(() async {
      await harness.tearDown();
    });

    test('inserta lote de observaciones, las combina con compras en Radar y permite borrado logico', () async {
      // 1. Compra real de Pollo entero en Automercado Plaza a $4.25/kg
      await harness.insertGastoFixture(
        uuid: 'gasto-pollo-1',
        fecha: '2026-12-24',
        comercio: 'Automercado Plaza',
        moneda: 'USD',
        totalOriginal: 425,
        totalUsd: 425,
        tasaCambio: 86.4,
        items: [
          ItemGastoModel(
            descripcion: 'Pollo entero 1kg',
            cantidad: 1.0,
            precioUnitario: 425,
            total: 425,
            categoria: 'Alimentación',
          ),
        ],
      );

      // 2. Observaciones de lista de precios en Carniceria El Llano (sin crear gasto)
      final inserted = await harness.dbHelper.insertRadarObservationsBatch([
        const RadarObservationModel(
          uuid: 'obs-pollo-1',
          descripcion: 'Pollo entero',
          descripcionNorm: 'pollo entero',
          comercio: 'Carniceria El Llano',
          comercioNorm: 'carniceria el llano',
          fecha: '2026-12-29',
          precioOriginal: 3.80,
          monedaOriginal: 'USD',
          tasaBcv: 86.4,
          precioUsd: 3.80,
          incluyeIva: true,
          unidadTexto: '1 kg',
          creadoEn: '2026-12-29T10:00:00.000Z',
        ),
        const RadarObservationModel(
          uuid: 'obs-queso-1',
          descripcion: 'Queso blanco duro',
          descripcionNorm: 'queso blanco duro',
          comercio: 'Carniceria El Llano',
          comercioNorm: 'carniceria el llano',
          fecha: '2026-12-29',
          precioOriginal: 540.0,
          monedaOriginal: 'VES',
          tasaBcv: 86.4,
          precioUsd: 6.25,
          incluyeIva: true,
          unidadTexto: '1 kg',
          creadoEn: '2026-12-29T10:00:00.000Z',
        ),
      ]);

      expect(inserted, equals(2));

      // Verificar que NO se creo ningun gasto adicional
      final gastosCount = await harness.db.rawQuery('SELECT COUNT(*) AS c FROM gastos;');
      expect((gastosCount.first['c'] as num).toInt(), equals(1));

      // Consultar Radar combinado
      final entries = await harness.dbHelper.getPriceRadarEntries(
        diasVentana: 60,
        referenceDate: refDate,
      );
      expect(entries, hasLength(3));

      final listEntries = PriceRadarEngine.filterBySource(
        entries,
        RadarSourceFilter.priceLists,
      );
      expect(listEntries, hasLength(2));
      expect(listEntries.every((e) => e.isPriceList && e.gastoId == 0), isTrue);

      final purchaseEntries = PriceRadarEngine.filterBySource(
        entries,
        RadarSourceFilter.purchases,
      );
      expect(purchaseEntries, hasLength(1));

      // Agrupacion: Pollo entero combina lista ($3.80/kg) y compra ($4.25/kg)
      final groups = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);
      final polloGroup = groups.firstWhere((g) => g.baseKey.contains('pollo'));
      expect(polloGroup.entries, hasLength(2));
      expect(polloGroup.bestByNormalizedPrice.isPriceList, isTrue);
      expect(polloGroup.bestByNormalizedPrice.unitPriceUsd, closeTo(3.80, 0.001));

      // Soft delete de una observacion
      final obsId = listEntries.first.observacionId!;
      final deleted = await harness.dbHelper.softDeleteRadarObservation(obsId);
      expect(deleted, equals(1));

      final afterDelete = await harness.dbHelper.getPriceRadarEntries(
        diasVentana: 60,
        referenceDate: refDate,
      );
      expect(afterDelete, hasLength(2));
    });

    test('respaldo zip exporta e importa radar_observaciones de forma idempotente', () async {
      await harness.dbHelper.insertRadarObservationsBatch([
        const RadarObservationModel(
          uuid: 'obs-backup-1',
          descripcion: 'Carne molida',
          descripcionNorm: 'carne molida',
          comercio: 'Carniceria Central',
          comercioNorm: 'carniceria central',
          fecha: '2026-12-28',
          precioOriginal: 7.50,
          monedaOriginal: 'USD',
          tasaBcv: 86.4,
          precioUsd: 7.50,
          incluyeIva: true,
          unidadTexto: '1 kg',
          creadoEn: '2026-12-28T10:00:00.000Z',
        ),
      ]);

      final snapshot = await harness.dbHelper.exportarSnapshotRespaldo();
      expect(snapshot.radarObservaciones, hasLength(1));
      expect(snapshot.radarObservaciones.single.uuid, equals('obs-backup-1'));

      final parsed = BackupDocument.fromJson(
        jsonDecode(jsonEncode(snapshot.toJson())) as Map<String, dynamic>,
      );
      expect(parsed.radarObservaciones, hasLength(1));

      // Reimportar en base limpia y luego repetir para validar idempotencia por uuid
      await withIsolatedSqlite((target) async {
        await target.dbHelper.importarRespaldo(parsed);
        await target.dbHelper.importarRespaldo(parsed);

        final rows = await target.db.query('radar_observaciones');
        expect(rows, hasLength(1));
        expect(rows.first['uuid'], equals('obs-backup-1'));
      });
    });
  });
}
