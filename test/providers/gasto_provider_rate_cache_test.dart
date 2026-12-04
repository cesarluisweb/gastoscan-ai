import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/core/constants/app_constants.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/services/exchange_rate_service.dart';
import '../services/exchange_rate_service_cache_purge_test.dart';

class FakeGastoRepositoryForProvider extends Fake implements GastoRepository {
  bool obtenerGastosCalled = false;

  @override
  Future<List<GastoModel>> obtenerGastosPorMes(int anio, int mes) async {
    obtenerGastosCalled = true;
    return [];
  }

  @override
  Future<List<GastoModel>> obtenerGastos() async => [];

  @override
  Future<int> actualizarRutaFotoLocal(int gastoId, String rutaFotoLocal) async => 1;

  @override
  Future<Map<String, double>> obtenerTotalesMes(int anio, int mes) async => {
    'USD': 100.0,
    'VES': 4000.0,
    'USDT': 100.0,
    'EUR': 0.0,
  };

  @override
  Future<Map<String, double>> obtenerTotalesPorCategoria(int anio, int mes, {String moneda = 'USD'}) async {
    if (moneda == 'VES') return {'Alimentos': 4000.0};
    return {'Alimentos': 100.0};
  }

  @override
  Future<double> obtenerPresupuestoGeneralMes(int anio, int mes) async => 0.0;

  @override
  Future<double> obtenerMetaAhorroMes(int anio, int mes) async => 0.0;

  @override
  Future<String> obtenerMonedaPresupuestoGeneralMes(int anio, int mes) async => 'USD';

  @override
  Future<Map<String, double>> obtenerPresupuestosCategoriasMes(int anio, int mes) async => {};

  @override
  Future<Map<String, dynamic>?> obtenerUltimoPresupuestoConfigurado({
    int? antesDeAnio,
    int? antesDeMes,
    bool estrictamenteAnterior = false,
  }) async => null;

  @override
  Future<Map<String, int>?> obtenerUltimoMesConGastos() async => null;

  @override
  Future<List<String>> obtenerCreadoEnEnRango(String startDateIso, String endDateIso) async => const [];

  @override
  Future<bool> tieneGastosActivosAntesDe(int anio, int mes) async => false;

  @override
  Future<int> obtenerConteoGastosActivos() async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GastoProvider - Protecciones B2 de Caché de Tasas y Dominio Numérico', () {
    late FakeGastoRepositoryForProvider fakeRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ExchangeRateService.resetPendingPurgeOperationsForTesting();
      fakeRepo = FakeGastoRepositoryForProvider();
    });

    tearDown(() {
      ExchangeRateService.resetPendingPurgeOperationsForTesting();
    });

    test('Escenario 13: Purga fallida (-1) en GastoProvider -> no consume cache local no verificada', () async {
      // Store donde la purga falla (remove retorna false al purgar una clave corrupta)
      final failingStore = TestSharedPreferences({
        'cached_rate_usdt': 0.0, // Provoca purga y fallo
        'cached_rate_usd': 88.0, // Tasa local que no debe consumirse
        'cached_rate_eur': 95.0,
        AppConstants.prefTasaCambio: 88.0,
      });
      failingStore.returnFalseOnRemove = true;

      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = failingStore;
      await provider.cargarDatos();

      // Los datos generales de gastos se cargan a pesar de la omisión de caché
      expect(fakeRepo.obtenerGastosCalled, isTrue);

      // Verificación directa y observable de estado interno (B4 / NEW-4 / NEW-5):
      // Al fallar la purga (-1), las tasas se resetean a 0.0 y no consumen semillas ni 850.0
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Verificamos getSpentForCategory: al omitir la tasa EUR no verificada (95.0),
      // effEur permanece en 0.0 y el cálculo recurre a los totales en USD (100.0)
      // en vez de aplicar 4000.0 / 95.0 = 42.105...
      expect(provider.errorMessage, isNull);
      expect(provider.getSpentForCategory('Alimentos', moneda: 'EUR'), equals(100.0));
    });

    test('NEW-5: GastoProvider resetea tasas a 0.0 ante purga fallida posterior sin retener estado previo', () async {
      // 1. Carga inicial con purga exitosa y tasas válidas
      final initialValidStore = TestSharedPreferences({
        ExchangeRateService.prefKeyCacheHistoricaPurgada: true,
        'cached_rate_usd': 60.0,
        'cached_rate_eur': 65.0,
      });

      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = initialValidStore;
      await provider.cargarDatos();

      expect(provider.tasaUsd, equals(60.0));
      expect(provider.tasaEur, equals(65.0));

      // 2. Recarga posterior donde la purga falla (-1)
      final subsequentFailingStore = TestSharedPreferences({
        'cached_rate_usdt': -10.0, // Inválida
        'cached_rate_usd': 70.0,
        'cached_rate_eur': 75.0,
      });
      subsequentFailingStore.returnFalseOnRemove = true;

      provider.prefsInstance = subsequentFailingStore;
      await provider.cargarDatos();

      // NEW-5: Debe limpiarse a 0.0 deterministamente, nunca retener 60.0 / 65.0 previos
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));
    });

    test('Escenario 14: GastoProvider no asigna Infinity proveniente de cache local', () async {
      final storeWithInfinity = TestSharedPreferences({
        ExchangeRateService.prefKeyCacheHistoricaPurgada: true,
        'cached_rate_usd': double.infinity,
        'cached_rate_eur': double.infinity,
        AppConstants.prefTasaCambio: double.infinity,
      });

      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = storeWithInfinity;
      await provider.cargarDatos();

      // Verificación directa de estado interno: descartado Infinity, asignado 0.0
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Intentar calcular gasto para categoría con EUR: al descartarse Infinity,
      // effEur permanece en 0.0 y devuelve el monto base USD (100.0), nunca 0.0 ni NaN
      final spent = provider.getSpentForCategory('Alimentos', moneda: 'EUR');
      expect(spent.isFinite, isTrue);
      expect(spent, equals(100.0));
    });

    test('B-05: setTasasReferencia rechaza Infinity, NaN, 0.5, 1.0 y valores negativos', () async {
      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = TestSharedPreferences({
        ExchangeRateService.prefKeyCacheHistoricaPurgada: true,
      });
      await provider.cargarDatos();

      // Intentar pasar Infinity
      provider.setTasasReferencia(tasaUsd: double.infinity, tasaEur: double.infinity);
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Intentar pasar NaN
      provider.setTasasReferencia(tasaUsd: double.nan, tasaEur: double.nan);
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Intentar pasar 0.5 o 1.0
      provider.setTasasReferencia(tasaUsd: 0.5, tasaEur: 1.0);
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Intentar pasar negativo
      provider.setTasasReferencia(tasaUsd: -10.0, tasaEur: -5.0);
      expect(provider.tasaUsd, equals(0.0));
      expect(provider.tasaEur, equals(0.0));

      // Pasar tasa válida > 1.0
      provider.setTasasReferencia(tasaUsd: 45.0, tasaEur: 50.0);
      expect(provider.tasaUsd, equals(45.0));
      expect(provider.tasaEur, equals(50.0));

      // Con effEur = 50.0 y 4000.0 VES: 4000 / 50 = 80.0
      final spent = provider.getSpentForCategory('Alimentos', moneda: 'EUR');
      expect(spent.isFinite, isTrue);
      expect(spent, equals(80.0));
    });

    test('Purga exitosa en GastoProvider consume tasas locales validas (> 1.0 y finitas)', () async {
      final validStore = TestSharedPreferences({
        ExchangeRateService.prefKeyCacheHistoricaPurgada: true,
        'cached_rate_usd': 52.0,
        'cached_rate_eur': 50.0,
      });

      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = validStore;
      await provider.cargarDatos();

      expect(fakeRepo.obtenerGastosCalled, isTrue);
      expect(provider.errorMessage, isNull);
      expect(provider.tasaUsd, equals(52.0));
      expect(provider.tasaEur, equals(50.0));

      // 4000.0 VES / 50.0 EUR = 80.0 EUR
      final spent = provider.getSpentForCategory('Alimentos', moneda: 'EUR');
      expect(spent, equals(80.0));
    });

    test('NEW-3b / D-05: GastoProvider prefiere tasa manual global sobre cache automatica antigua al reiniciar', () async {
      final storeWithManualAndAuto = TestSharedPreferences({
        ExchangeRateService.prefKeyCacheHistoricaPurgada: true,
        'cached_rate_usd': 48.0, // Tasa automática antigua
        'pref_es_tasa_manual_usd': true,
        AppConstants.prefTasaCambio: 55.0, // Tasa manual global
        'cached_rate_eur': 50.0,
      });

      final provider = GastoProvider(repository: fakeRepo, autoLoad: false);
      provider.prefsInstance = storeWithManualAndAuto;
      await provider.cargarDatos();

      // Debe prevalecer 55.0 sobre 48.0 conforme a D-05
      expect(provider.tasaUsd, equals(55.0));
      expect(provider.tasaEur, equals(50.0));
    });
  });
}
