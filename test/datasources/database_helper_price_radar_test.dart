import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_engine.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/test_database_harness.dart';

void main() {
  group('DatabaseHelper.getPriceRadarEntries y getGastoById', () {
    final harness = SqliteTestHarness();
    final refDate = DateTime(2026, 12, 22);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await harness.setUp();
    });

    tearDown(() async {
      await harness.tearDown();
    });

    test('excluye impuestos, descuentos, Otros articulos, precio 0, eliminados y >60 dias', () async {
      // 1. Gasto valido en USD hace 5 dias con IVA separado (G) 16% cuadrado + Otros articulos + precio 0
      final validId = await harness.insertGastoFixture(
        uuid: 'radar-1',
        fecha: '2026-12-17',
        comercio: 'Farmatodo, C.A.',
        moneda: 'USD',
        totalOriginal: 1160,
        totalUsd: 1160,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Cafe Molido 500g (G)',
            cantidad: 1.0,
            precioUnitario: 1000,
            total: 1000,
            categoria: 'Alimentación',
          ),
          ItemGastoModel(
            descripcion: 'Impuesto IVA',
            cantidad: 1.0,
            precioUnitario: 160,
            total: 160,
            categoria: 'Alimentación',
          ),
          ItemGastoModel(
            descripcion: 'Otros artículos',
            cantidad: 1.0,
            precioUnitario: 200,
            total: 200,
            categoria: 'Otros',
          ),
          ItemGastoModel(
            descripcion: 'Item sin precio',
            cantidad: 1.0,
            precioUnitario: 0,
            total: 0,
            categoria: 'Otros',
          ),
          ItemGastoModel(
            descripcion: 'Descuento promocion',
            cantidad: 1.0,
            precioUnitario: 100,
            total: 100,
            categoria: 'Otros',
          ),
        ],
      );

      // 2. Gasto valido en VES hace 10 dias (Bs. 75.00 a tasa 50 => $1.50)
      await harness.insertGastoFixture(
        uuid: 'radar-2',
        fecha: '2026-12-12',
        comercio: 'Automercado Plaza',
        moneda: 'VES',
        totalOriginal: 7500,
        totalUsd: 150,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Harina PAN 1kg',
            cantidad: 1.0,
            precioUnitario: 7500,
            total: 7500,
            categoria: 'Alimentación',
          ),
        ],
      );

      // 3. Gasto antiguo (>60 dias)
      await harness.insertGastoFixture(
        uuid: 'radar-old',
        fecha: '2026-10-01',
        comercio: 'Unicasa',
        moneda: 'USD',
        totalOriginal: 200,
        totalUsd: 200,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Harina PAN 1kg',
            cantidad: 1.0,
            precioUnitario: 200,
            total: 200,
            categoria: 'Alimentación',
          ),
        ],
      );

      // 4. Gasto eliminado logicamente
      final deletedId = await harness.insertGastoFixture(
        uuid: 'radar-del',
        fecha: '2026-12-20',
        comercio: 'Unicasa',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Aceite Mazeite 1L',
            cantidad: 1.0,
            precioUnitario: 500,
            total: 500,
            categoria: 'Alimentación',
          ),
        ],
      );
      await harness.db.update(
        'gastos',
        {'eliminado_en': '2026-12-21T10:00:00'},
        where: 'id = ?',
        whereArgs: [deletedId],
      );

      final entries = await DatabaseHelper.instance.getPriceRadarEntries(
        diasVentana: 60,
        referenceDate: refDate,
      );

      expect(entries.length, 2);

      final cafe = entries.firstWhere((e) => e.gastoId == validId);
      // $10.00 base * 1.16 shelfPriceTaxFactor = $11.60 por envase de 500g => $23.20/kg
      expect(cafe.unitPriceUsd, closeTo(11.60, 0.01));
      expect(cafe.measure?.kind, RadarUnitKind.mass);
      expect(cafe.normalizedPriceUsd, closeTo(23.20, 0.02));
      expect(cafe.comercio, 'Farmatodo');

      final harina = entries.firstWhere((e) => e.baseKey == 'harina pan');
      expect(harina.unitPriceUsd, closeTo(1.50, 0.01));
      expect(harina.ageDays, 10);

      // Verificar getGastoById
      final loaded = await DatabaseHelper.instance.getGastoById(validId);
      expect(loaded, isNotNull);
      expect(loaded!.items.length, 5);

      final deletedLoaded = await DatabaseHelper.instance.getGastoById(deletedId);
      expect(deletedLoaded, isNull);
    });

    test('no divide por tasa BCV en gastos USD con cantidad fraccionaria < 0.5 (ej. 0.45 kg)', () async {
      await harness.insertGastoFixture(
        uuid: 'radar-queso-usd',
        fecha: '2026-12-22',
        comercio: 'Prueba',
        moneda: 'USD',
        totalOriginal: 338,
        totalUsd: 338,
        tasaCambio: 500.0,
        items: [
          ItemGastoModel(
            descripcion: 'Queso blanco',
            cantidad: 0.45,
            precioUnitario: 750,
            total: 338,
            categoria: 'Alimentación',
          ),
        ],
      );

      final entries = await DatabaseHelper.instance.getPriceRadarEntries(
        diasVentana: 60,
        referenceDate: refDate,
      );

      expect(entries.length, 1);
      final queso = entries.first;
      expect(queso.cantidad, closeTo(0.45, 0.001));
      // 3.38 / 0.45 = 7.5111 USD/kg (nunca 7.51 / 500 = 0.01)
      expect(queso.unitPriceUsd, closeTo(7.51, 0.02));
    });

    test('diasVentana=0 (Todo) incluye compras > 60 dias y mantiene filtro de eliminados e IVA', () async {
      await harness.insertGastoFixture(
        uuid: 'radar-all-recent',
        fecha: '2026-12-17',
        comercio: 'Farmatodo',
        moneda: 'USD',
        totalOriginal: 1160,
        totalUsd: 1160,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Cafe Molido 500g (G)',
            cantidad: 1.0,
            precioUnitario: 1000,
            total: 1000,
            categoria: 'Alimentación',
          ),
          ItemGastoModel(
            descripcion: 'Impuesto IVA',
            cantidad: 1.0,
            precioUnitario: 160,
            total: 160,
            categoria: 'Alimentación',
          ),
        ],
      );

      await harness.insertGastoFixture(
        uuid: 'radar-all-old',
        fecha: '2026-03-10',
        comercio: 'Unicasa',
        moneda: 'USD',
        totalOriginal: 890,
        totalUsd: 890,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Detergente Liquido 2L',
            cantidad: 1.0,
            precioUnitario: 890,
            total: 890,
            categoria: 'Higiene',
          ),
        ],
      );

      final deletedId = await harness.insertGastoFixture(
        uuid: 'radar-all-del',
        fecha: '2026-02-01',
        comercio: 'Unicasa',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
        tasaCambio: 50.0,
        items: [
          ItemGastoModel(
            descripcion: 'Jabon 1kg',
            cantidad: 1.0,
            precioUnitario: 500,
            total: 500,
            categoria: 'Higiene',
          ),
        ],
      );
      await harness.db.update(
        'gastos',
        {'eliminado_en': '2026-02-02T10:00:00'},
        where: 'id = ?',
        whereArgs: [deletedId],
      );

      final entries60 = await DatabaseHelper.instance.getPriceRadarEntries(
        diasVentana: 60,
        referenceDate: refDate,
      );
      expect(entries60.length, 1);

      final entriesAll = await DatabaseHelper.instance.getPriceRadarEntries(
        diasVentana: PriceRadarEngine.allTimeWindowDays,
        referenceDate: refDate,
      );
      expect(entriesAll.length, 2);

      final cafe = entriesAll.firstWhere((e) => e.baseKey == 'cafe molido');
      expect(cafe.unitPriceUsd, closeTo(11.60, 0.01));

      final det = entriesAll.firstWhere((e) => e.baseKey == 'detergente liquido');
      expect(det.unitPriceUsd, closeTo(8.90, 0.01));
      expect(det.ageDays, greaterThan(200));
    });
  });
}
