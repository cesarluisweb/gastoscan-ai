import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/test_database_harness.dart';

class _CountingGastoRepository extends GastoRepository {
  _CountingGastoRepository({required super.dbHelper});

  int frequentCalls = 0;

  @override
  Future<List<String>> obtenerComerciosFrecuentes({
    int limit = 8,
    int windowDays = 180,
    DateTime? referenceDate,
  }) {
    frequentCalls++;
    return super.obtenerComerciosFrecuentes(
      limit: limit,
      windowDays: windowDays,
      referenceDate: referenceDate,
    );
  }
}

void main() {
  group('DatabaseHelper.getFrequentCommerces y cache en GastoProvider', () {
    final harness = SqliteTestHarness();
    final refDate = DateTime(2026, 12, 2);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await harness.setUp();
    });

    tearDown(() async {
      await harness.tearDown();
    });

    test('1. Agrupa variantes del mismo comercio y conserva la mas reciente formateada', () async {
      await harness.insertGastoFixture(
        uuid: 'fc-1',
        fecha: '2026-11-10',
        comercio: 'FARMATODO, C.A. J-00020200-1',
        moneda: 'USD',
        totalOriginal: 1000,
        totalUsd: 1000,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-2',
        fecha: '2026-11-28',
        comercio: 'Farmatodo C.C.',
        moneda: 'USD',
        totalOriginal: 1500,
        totalUsd: 1500,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-3',
        fecha: '2026-11-20',
        comercio: 'Excelsior Gama',
        moneda: 'USD',
        totalOriginal: 2000,
        totalUsd: 2000,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-4',
        fecha: '2026-11-12',
        comercio: 'Newmarket',
        moneda: 'USD',
        totalOriginal: 1200,
        totalUsd: 1200,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-5',
        fecha: '2026-11-29',
        comercio: 'New Market',
        moneda: 'USD',
        totalOriginal: 1800,
        totalUsd: 1800,
      );

      final result = await harness.dbHelper.getFrequentCommerces(
        referenceDate: refDate,
      );

      expect(result, equals(['New Market', 'Farmatodo', 'Excelsior Gama']));
    });

    test('2. Excluye nombres genericos, vacios y gastos eliminados logicamente', () async {
      await harness.insertGastoFixture(
        uuid: 'fc-gen-1',
        fecha: '2026-12-01',
        comercio: 'Compra general',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-gen-2',
        fecha: '2026-12-01',
        comercio: 'Comercio no especificado',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-gen-3',
        fecha: '2026-12-01',
        comercio: '   ',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
      );
      final deletedId = await harness.insertGastoFixture(
        uuid: 'fc-del-1',
        fecha: '2026-12-01',
        comercio: 'Makro',
        moneda: 'USD',
        totalOriginal: 1200,
        totalUsd: 1200,
      );
      await harness.dbHelper.softDeleteGasto(deletedId);

      await harness.insertGastoFixture(
        uuid: 'fc-ok-1',
        fecha: '2026-11-29',
        comercio: 'Locatel',
        moneda: 'USD',
        totalOriginal: 800,
        totalUsd: 800,
      );

      final result = await harness.dbHelper.getFrequentCommerces(
        referenceDate: refDate,
      );

      expect(result, equals(['Locatel']));
    });

    test('3. Ordena por frecuencia y recencia respetando windowDays y limit', () async {
      // Fuera de ventana (>180 dias antes de 2026-12-02)
      await harness.insertGastoFixture(
        uuid: 'fc-old-1',
        fecha: '2026-01-10',
        comercio: 'Comercio Muy Viejo',
        moneda: 'USD',
        totalOriginal: 1000,
        totalUsd: 1000,
      );

      // 3 compras recientes en Automercado Plaza -> mayor puntaje
      for (int i = 0; i < 3; i++) {
        await harness.insertGastoFixture(
          uuid: 'fc-plaza-$i',
          fecha: '2026-11-${20 + i}',
          comercio: 'Automercado Plaza',
          moneda: 'USD',
          totalOriginal: 1000,
          totalUsd: 1000,
        );
      }

      // 1 compra hoy en Kromi -> puntaje 1.0
      await harness.insertGastoFixture(
        uuid: 'fc-kromi-1',
        fecha: '2026-12-02',
        comercio: 'Kromi Market',
        moneda: 'USD',
        totalOriginal: 900,
        totalUsd: 900,
      );

      // 1 compra hace 120 dias en Beco -> puntaje ~0.43
      await harness.insertGastoFixture(
        uuid: 'fc-beco-1',
        fecha: '2026-08-04',
        comercio: 'Beco',
        moneda: 'USD',
        totalOriginal: 700,
        totalUsd: 700,
      );

      final top2 = await harness.dbHelper.getFrequentCommerces(
        limit: 2,
        windowDays: 180,
        referenceDate: refDate,
      );

      expect(top2, equals(['Automercado Plaza', 'Kromi Market']));
    });

    test('4. GastoProvider cachea comercios frecuentes e invalida al recargar', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));
      String isoDay(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      await harness.insertGastoFixture(
        uuid: 'fc-cache-1',
        fecha: isoDay(yesterday),
        comercio: 'Farmatodo',
        moneda: 'USD',
        totalOriginal: 1000,
        totalUsd: 1000,
        items: [
          ItemGastoModel(
            descripcion: 'Agua',
            cantidad: 1,
            precioUnitario: 1000,
            total: 1000,
            categoria: 'Alimentación',
          ),
        ],
      );

      final repo = _CountingGastoRepository(dbHelper: harness.dbHelper);
      final provider = GastoProvider(repository: repo, autoLoad: false);
      addTearDown(provider.dispose);

      final first = await provider.obtenerComerciosFrecuentes();
      final second = await provider.obtenerComerciosFrecuentes();

      expect(first, equals(['Farmatodo']));
      expect(second, equals(['Farmatodo']));
      expect(repo.frequentCalls, equals(1));

      await harness.insertGastoFixture(
        uuid: 'fc-cache-2',
        fecha: isoDay(today),
        comercio: 'Locatel',
        moneda: 'USD',
        totalOriginal: 1000,
        totalUsd: 1000,
      );
      await harness.insertGastoFixture(
        uuid: 'fc-cache-3',
        fecha: isoDay(today),
        comercio: 'Locatel',
        moneda: 'USD',
        totalOriginal: 1000,
        totalUsd: 1000,
      );

      provider.invalidarComerciosFrecuentesCache();
      final afterInvalidate = await provider.obtenerComerciosFrecuentes();
      expect(repo.frequentCalls, equals(2));
      expect(afterInvalidate.first, equals('Locatel'));
    });
  });
}
