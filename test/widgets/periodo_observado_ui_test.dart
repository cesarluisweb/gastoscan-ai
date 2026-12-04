import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/core/utils/currency_formatter.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/domain/finance/periodo_observado.dart';
import 'package:gastoscan_ai/domain/finance/savings_health_calculator.dart';
import 'package:gastoscan_ai/domain/finance/savings_health_models.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/services/ai_insight_service.dart';
import 'package:gastoscan_ai/ui/screens/analysis_screen.dart';
import 'package:gastoscan_ai/ui/screens/dashboard_screen.dart';
import 'package:gastoscan_ai/ui/widgets/daily_evolution_card.dart';

class _StubDb extends DatabaseHelper {
  List<GastoModel> prevMonthGastos = const [];
  _StubDb() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<List<GastoModel>> getGastosByMonth(int year, int month) async => prevMonthGastos;

  @override
  Future<Map<String, PriceHistory>> findPriceHistory(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async => const {};
}

class _FakeAnalysisGastoProvider extends GastoProvider {
  List<GastoModel> _items = const [];
  PeriodoObservado? _periodo;
  PresupuestoPropuesto? _propuesta;
  double _budget = 0.0;
  double _meta = 0.0;
  int _year = 2026;
  int _month = 11;
  bool confirmedCalled = false;
  bool dismissedCalled = false;

  _FakeAnalysisGastoProvider() : super(autoLoad: false);

  void configure({
    required List<GastoModel> gastos,
    required PeriodoObservado periodo,
    required double budget,
    required double meta,
    required int year,
    required int month,
    PresupuestoPropuesto? propuesta,
  }) {
    _items = gastos;
    _periodo = periodo;
    _budget = budget;
    _meta = meta;
    _year = year;
    _month = month;
    _propuesta = propuesta;
    notifyListeners();
  }

  @override
  List<GastoModel> get gastos => _items;

  @override
  PeriodoObservado? get periodoObservado => _periodo;

  @override
  PresupuestoPropuesto? get presupuestoPropuesto => _propuesta;

  @override
  double get presupuestoGeneral => _budget;

  @override
  double get metaAhorro => _meta;

  @override
  int get selectedYear => _year;

  @override
  int get selectedMonth => _month;

  @override
  double get totalMesUsd => _items.fold(0.0, (s, g) => s + g.totalUsdDisplay);

  @override
  Map<String, double> get totalesPorCategoria {
    final map = <String, double>{};
    for (final g in _items) {
      map[g.categoria] = (map[g.categoria] ?? 0.0) + g.totalUsdDisplay;
    }
    return map;
  }

  @override
  double calcularGastoEnVentanaParaLente(
    String monedaLente, {
    required double totalMesEnLente,
    double? tasaUsd,
    double? tasaEur,
  }) {
    final p = _periodo;
    if (p == null || p.esNormal) return totalMesEnLente;
    return p.calcularGastoEnVentana(_items, moneda: monedaLente, tasaUsd: tasaUsd ?? 50.0);
  }

  @override
  Future<bool> confirmarPresupuestoPropuesto() async {
    confirmedCalled = true;
    final p = _propuesta;
    if (p != null) {
      _budget = p.general;
      _meta = p.metaAhorro;
      _propuesta = null;
      notifyListeners();
    }
    return true;
  }

  @override
  Future<void> descartarPresupuestoPropuesto() async {
    dismissedCalled = true;
    _propuesta = null;
    notifyListeners();
  }

  @override
  Future<void> cargarDatos() async {}
}

class _FakeSettings extends SettingsProvider {
  _FakeSettings() : super(autoLoad: false);

  @override
  String get monedaPrincipal => 'USD';

  @override
  double get tasaCambioVesUsd => 50.0;

  @override
  double get tasaCambioVesEur => 55.0;

  @override
  double get tasaCambioVesUsdt => 50.0;

  @override
  Future<void> loadSettings() async {}
}

GastoModel _mkGasto(String uuid, String fecha, int cents, String creadoEn) {
  return GastoModel(
    uuid: uuid,
    fecha: fecha,
    comercio: 'Super',
    moneda: 'USD',
    totalOriginal: cents,
    totalUsd: cents,
    tasaCambio: 50.0,
    categoria: 'Alimentación',
    creadoEn: creadoEn,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PeriodoObservado — UI (AnalysisScreen, DailyEvolutionCard y Banner de Inicio)', () {
    late _StubDb db;
    late ScanQueueProvider scanQueue;
    late _FakeAnalysisGastoProvider gastoProvider;
    late _FakeSettings settings;

    setUp(() {
      db = _StubDb();
      scanQueue = ScanQueueProvider(dbHelper: db, autoProcess: false);
      gastoProvider = _FakeAnalysisGastoProvider();
      settings = _FakeSettings();
    });

    tearDown(() {
      scanQueue.dispose();
      gastoProvider.dispose();
      settings.dispose();
    });

    testWidgets('AnalysisScreen usa diasObservados en mes parcial y oculta fila de proyeccion', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      final totalDays = DateTime(now.year, now.month + 1, 0).day;
      final ym = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

      final gastos = [
        _mkGasto('retro', '$ym-01', 10000, '$ym-24T10:00:00'),
        _mkGasto('w1', '$ym-24', 2000, '$ym-24T11:00:00'),
        _mkGasto('w2', '$ym-25', 2000, '$ym-25T11:00:00'),
        _mkGasto('w3', '$ym-26', 2000, '$ym-26T11:00:00'),
      ];

      final periodoParcial = PeriodoObservado(
        anio: now.year,
        mes: now.month,
        estado: EstadoPeriodoObservado.parcial,
        inicioObservacion: DateTime(now.year, now.month, 24),
        diasObservados: 5,
        diasTotalesMes: totalDays,
        diasRestantesFuturos: 2,
        comprasEnVentana: 3,
        esMesActual: true,
        esMesPasado: false,
        esMesFuturo: false,
        tieneGastosActivosPrevios: false,
        mesSinGastosActivos: false,
      );

      gastoProvider.configure(
        gastos: gastos,
        periodo: periodoParcial,
        budget: 500.0,
        meta: 100.0,
        year: now.year,
        month: now.month,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueue),
            ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ],
          child: const MaterialApp(home: AnalysisScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Promedio: solo $60 de la ventana / 5 dias = $12,00 / dia (no $160 / 28)
      expect(find.byKey(const Key('analysis_daily_average_row')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('analysis_daily_average_row')),
          matching: find.textContaining(CurrencyFormatter.formatUsd(12.0)),
        ),
        findsOneWidget,
      );

      // Fila de proyeccion oculta en mes parcial fuerte
      expect(find.byKey(const Key('analysis_projection_row')), findsNothing);
      expect(find.textContaining('Si sigues a este ritmo'), findsNothing);
    });

    testWidgets('DailyEvolutionCard en mes parcial arranca en dia 24 sin d1 ni diagonal ideal', (tester) async {
      final gastos = [
        _mkGasto('p1', '2026-11-24', 2000, '2026-11-24T10:00:00'),
        _mkGasto('p2', '2026-11-26', 3000, '2026-11-26T10:00:00'),
      ];
      final periodo = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastos,
        creadoEnCandidatosMes: gastos.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 11, 26),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DailyEvolutionCard(
              gastosMes: gastos,
              totalGastadoMes: 50.0,
              limitePresupuesto: 400.0,
              anio: 2026,
              mes: 11,
              periodoObservado: periodo,
              currentDate: DateTime(2026, 11, 26),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('d24'), findsOneWidget);
      expect(find.text('d30'), findsOneWidget);
      expect(find.text('d1'), findsNothing);
      expect(find.text('Ritmo límite permitido'), findsNothing);
      expect(find.text('Gasto acumulado día a día'), findsOneWidget);
    });

    testWidgets('DashboardScreen muestra banner superior descartable y permite Mantener o Descartar', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final periodo = PeriodoObservado.calcular(
        anio: 2026,
        mes: 12,
        gastosMes: const [],
        currentDate: DateTime(2026, 12, 2),
      );
      const propuesta = PresupuestoPropuesto(
        anioOrigen: 2026,
        mesOrigen: 11,
        general: 80.0,
        metaAhorro: 15.0,
        moneda: 'USD',
        categorias: {'Alimentación': 50.0},
      );

      gastoProvider.configure(
        gastos: const [],
        periodo: periodo,
        budget: 0.0,
        meta: 0.0,
        year: 2026,
        month: 12,
        propuesta: propuesta,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueue),
            ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ],
          child: MaterialApp(
            home: DashboardScreen(
              currentDate: DateTime(2026, 12, 2),
              dbHelper: db,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('budget_proposal_banner')), findsOneWidget);
      expect(find.textContaining('¿Mantienes tu presupuesto de noviembre'), findsOneWidget);
      expect(find.byKey(const Key('budget_proposal_adjust_btn')), findsOneWidget);
      expect(find.byKey(const Key('budget_proposal_keep_btn')), findsOneWidget);

      // Tocar Mantener confirma y oculta el banner
      await tester.tap(find.byKey(const Key('budget_proposal_keep_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(gastoProvider.confirmedCalled, isTrue);
      expect(find.byKey(const Key('budget_proposal_banner')), findsNothing);
      await tester.pumpAndSettle();

      // Re-mostrar propuesta y probar descarte con X
      gastoProvider.configure(
        gastos: const [],
        periodo: periodo,
        budget: 0.0,
        meta: 0.0,
        year: 2026,
        month: 12,
        propuesta: propuesta,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('budget_proposal_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('budget_proposal_dismiss_btn')));
      await tester.pumpAndSettle();
      expect(gastoProvider.dismissedCalled, isTrue);
      expect(find.byKey(const Key('budget_proposal_banner')), findsNothing);
    });
  });

  group('PeriodoObservado — AiInsightService', () {
    test('bienvenida sin gastos adapta texto sin mencionar dia 1', () {
      final w5 = AiInsightService.resolveInsight(
        gastos: const [],
        presupuestoGeneral: 0,
        totalesPorCategoria: const {},
        totalGastadoMes: 0,
        mes: 11,
        anio: 2026,
        currentDate: DateTime(2026, 11, 5),
      );
      expect(w5.text, contains('primera compra'));

      final w15 = AiInsightService.resolveInsight(
        gastos: const [],
        presupuestoGeneral: 0,
        totalesPorCategoria: const {},
        totalGastadoMes: 0,
        mes: 11,
        anio: 2026,
        currentDate: DateTime(2026, 11, 15),
      );
      expect(w15.text, contains('estos días'));
      expect(w15.text, isNot(contains('1.°')));

      final w24 = AiInsightService.resolveInsight(
        gastos: const [],
        presupuestoGeneral: 0,
        totalesPorCategoria: const {},
        totalGastadoMes: 0,
        mes: 11,
        anio: 2026,
        currentDate: DateTime(2026, 11, 24),
      );
      expect(w24.text, contains('esta semana'));
      expect(w24.text, isNot(contains('1.°')));
    });

    test('mes parcial bloquea ritmo diario, enRiesgo y falsa celebracion al cierre', () {
      final gastos = [
        _mkGasto('g1', '2026-11-24', 6000, '2026-11-24T10:00:00'),
      ];
      final periodoActual = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastos,
        creadoEnCandidatosMes: gastos.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 11, 25),
      );

      final snap = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 60,
        diaActual: 25,
        diasTotalesMes: 30,
        periodoObservado: periodoActual,
        gastoEnVentana: 60,
      );
      expect(snap.status, SavingsGoalStatus.indeterminado);

      final insightActual = AiInsightService.resolveInsight(
        gastos: gastos,
        presupuestoGeneral: 500,
        metaAhorro: 100,
        totalesPorCategoria: const {'Alimentación': 60},
        totalGastadoMes: 60,
        mes: 11,
        anio: 2026,
        currentDate: DateTime(2026, 11, 25),
        periodoObservado: periodoActual,
        savingsSnapshot: snap,
      );
      expect(insightActual.source, isNot('daily_pace'));
      expect(insightActual.text, isNot(contains('Puedes gastar hasta')));

      // Mes pasado parcial cerrado -> aclaracion calmada, no "Mes cerrado con exito"
      final periodoPasado = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastos,
        creadoEnCandidatosMes: gastos.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 12, 3),
      );
      final insightCerrado = AiInsightService.resolveInsight(
        gastos: gastos,
        presupuestoGeneral: 500,
        metaAhorro: 100,
        totalesPorCategoria: const {'Alimentación': 60},
        totalGastadoMes: 60,
        mes: 11,
        anio: 2026,
        currentDate: DateTime(2026, 12, 3),
        periodoObservado: periodoPasado,
      );
      expect(insightCerrado.source, 'partial_month_closed');
      expect(insightCerrado.text, isNot(contains('Mes cerrado con éxito')));
      expect(insightCerrado.text, contains('registro parcial'));
    });

    test('computeHiddenSignals omite comparativa contra mes anterior parcial', () async {
      final db = _StubDb()
        ..prevMonthGastos = [
          _mkGasto('nov1', '2026-11-24', 2000, '2026-11-24T10:00:00'),
        ];

      final periodoNovParcial = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: db.prevMonthGastos,
        creadoEnCandidatosMes: db.prevMonthGastos.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 12, 24),
      );
      expect(periodoNovParcial.esComparableComoMesAnterior, isFalse);

      final gastosDic = [
        _mkGasto('dic1', '2026-12-05', 20000, '2026-12-05T10:00:00'),
        _mkGasto('dic2', '2026-12-15', 20000, '2026-12-15T10:00:00'),
      ];

      final signals = await AiInsightService.computeHiddenSignals(
        gastos: gastosDic,
        selectedYear: 2026,
        selectedMonth: 12,
        totalMesUsd: 400,
        totalMesUsdt: 400,
        currentDate: DateTime(2026, 12, 24),
        dbHelper: db,
        periodoObservadoMesAnterior: periodoNovParcial,
      );
      expect(signals.prevMonthComparison, isNull);
    });
  });
}
