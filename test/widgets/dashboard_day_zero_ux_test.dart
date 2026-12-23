import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/data/repositories/habito_repository.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/habitos_provider.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/services/ai_insight_service.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/notification_service.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:gastoscan_ai/ui/screens/dashboard_screen.dart';
import 'package:gastoscan_ai/ui/screens/main_screen.dart';
import 'package:gastoscan_ai/ui/widgets/ai_insight_card.dart';
import 'package:gastoscan_ai/ui/widgets/summary_card.dart';

class _FakeGastoProviderDayZero extends GastoProvider {
  final int _mes = DateTime.now().month;
  final int _anio = DateTime.now().year;
  final List<GastoModel> _listaGastos;
  Map<String, int>? _fakeUltimoMes;

  _FakeGastoProviderDayZero({
    List<GastoModel>? gastos,
    Map<String, int>? ultimoMes,
  })  : _listaGastos = gastos ?? const [],
        _fakeUltimoMes = ultimoMes,
        super(autoLoad: false);

  @override
  int get selectedMonth => _mes;

  @override
  int get selectedYear => _anio;

  @override
  List<GastoModel> get gastos => _listaGastos;

  @override
  Map<String, int>? get ultimoMesConGastos => _fakeUltimoMes;

  void setUltimoMes(Map<String, int>? u) {
    _fakeUltimoMes = u;
    notifyListeners();
  }

  @override
  Future<void> cargarDatos() async {}

  @override
  Future<void> sincronizarConFirestore() async {}

  @override
  void verificarReanudacionMesActual() {}
}

class _FakeDbDayZero extends DatabaseHelper {
  _FakeDbDayZero() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;

  @override
  Future<List<GastoModel>> getAllGastos() async => [];
}

class _InMemoryHabitoRepositoryDayZero extends HabitoRepository {
  String? freezeDesde;

  @override
  Future<List<HabitoGastoInput>> obtenerInputsGastos() async => [];

  @override
  Future<List<HabitoDiaRecord>> obtenerRegistrosHabito({bool includeDeleted = false}) async => [];

  @override
  Future<HabitoDiaRecord?> obtenerRegistroPorFecha(String fechaIso) async => null;

  @override
  Future<String?> obtenerFreezeActivoDesde() async => freezeDesde;

  @override
  Future<String> obtenerOInicializarFreezeActivoDesde({DateTime? currentDate}) async {
    if (freezeDesde != null) return freezeDesde!;
    final now = currentDate ?? DateTime.now();
    freezeDesde = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));
    return freezeDesde!;
  }

  @override
  Future<void> guardarFreezeActivoDesde(
    String fechaIso, {
    required String actualizadoEn,
    int synced = 0,
  }) async {
    freezeDesde = fechaIso;
  }
}

class _FakeSyncServiceDayZero extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _FakeGastoRepositoryDayZero extends Fake implements GastoRepository {}

void main() {
  group('Inicio Dia 0 (0 gastos historicos)', () {
    late _FakeDbDayZero fakeDb;
    late _FakeGastoProviderDayZero fakeGastoProvider;
    late ScanQueueProvider scanQueueProvider;
    late SettingsProvider settingsProvider;
    late HabitosProvider habitosProvider;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      NotificationService.instance = NotificationService.test();
      SyncCoordinator.instance = SyncCoordinator(
        syncService: _FakeSyncServiceDayZero(),
        repository: _FakeGastoRepositoryDayZero(),
        connectivityService: ConnectivityService(testConnected: false),
      );
      fakeDb = _FakeDbDayZero();
      fakeGastoProvider = _FakeGastoProviderDayZero(
        gastos: [],
        ultimoMes: null,
      );
      scanQueueProvider = ScanQueueProvider(dbHelper: fakeDb, autoProcess: false);
      settingsProvider = SettingsProvider(
        autoLoad: false,
        connectivityService: ConnectivityService(testConnected: false),
        enableConnectivityListener: false,
      );
      habitosProvider = HabitosProvider(
        repository: _InMemoryHabitoRepositoryDayZero(),
      );
      await habitosProvider.cargarDatos();
    });

    tearDown(() {
      scanQueueProvider.dispose();
      settingsProvider.dispose();
      fakeGastoProvider.dispose();
      habitosProvider.dispose();
      NotificationService.instance = NotificationService.test();
      SyncCoordinator.instance = SyncCoordinator();
    });

    test('AiInsightService.resolveInsight en Dia 0 entrega bienvenida de 3 pasos', () {
      final insight = AiInsightService.resolveInsight(
        gastos: const [],
        presupuestoGeneral: 0.0,
        totalesPorCategoria: const {},
        totalGastadoMes: 0.0,
        currentDate: DateTime(2026, 12, 22),
        isFirstTimeEmpty: true,
      );

      expect(insight.source, equals('welcome'));
      expect(insight.text, contains('foto, voz o texto'));
      expect(insight.text, contains('tasa BCV'));
      expect(insight.text, contains('presupuesto'));
    });

    testWidgets('SummaryCard en Dia 0 muestra tasa BCV hoy y boton secundario sin overflow en 360dp',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: SummaryCard(
                totalUsd: 0.0,
                totalVes: 0.0,
                periodo: 'Diciembre 2026',
                monedaPrincipal: 'USD',
                tasaCambio: 52.10,
                presupuestoGeneral: 0.0,
                isFirstTimeEmpty: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('summary_card_bcv_rate_pill')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('summary_card_bcv_rate_pill')),
          matching: find.textContaining('Tasa BCV hoy:', findRichText: true),
        ),
        findsOneWidget,
      );

      final btnContainer = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const Key('summary_card_set_budget_btn')),
          matching: find.byType(Container),
        ),
      );
      final deco = btnContainer.decoration! as BoxDecoration;
      expect(deco.color, equals(AppColors.background));
      expect(tester.takeException(), isNull);
    });

    testWidgets('AiInsightCard en Dia 0 conserva boton copiar y Consultar originales', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiInsightCard(
              gastos: const [],
              presupuestoGeneral: 0.0,
              totalesPorCategoria: const {},
              totalGastadoMes: 0.0,
              currentDate: DateTime(2026, 12, 22),
              isFirstTimeEmpty: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_insight_card_copy_btn')), findsOneWidget);
      expect(find.byKey(const Key('ai_insight_card_consultar_btn')), findsOneWidget);
      expect(find.textContaining('foto, voz o texto', findRichText: true), findsOneWidget);
    });

    testWidgets('DashboardScreen en Dia 0 oculta HabitStreakCard y muestra 3 accesos rapidos funcionales',
        (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int photoTaps = 0;
      int voiceTaps = 0;
      int manualTaps = 0;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
            ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
            ChangeNotifierProvider<HabitosProvider>.value(value: habitosProvider),
          ],
          child: MaterialApp(
            home: DashboardScreen(
              dbHelper: fakeDb,
              insightDebounceDuration: Duration.zero,
              onQuickPhotoExpense: () => photoTaps++,
              onQuickVoiceExpense: () => voiceTaps++,
              onQuickManualExpense: () => manualTaps++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('habit_streak_card')), findsNothing);
      expect(find.text('Gastos recientes'), findsNothing);
      expect(find.byKey(const Key('dashboard_day_zero_empty_card')), findsOneWidget);
      expect(find.byKey(const Key('ai_insight_card_copy_btn')), findsOneWidget);
      expect(find.byKey(const Key('ai_insight_card_consultar_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('day_zero_quick_photo_btn')));
      await tester.tap(find.byKey(const Key('day_zero_quick_voice_btn')));
      await tester.tap(find.byKey(const Key('day_zero_quick_manual_btn')));
      await tester.pump();

      expect(photoTaps, equals(1));
      expect(voiceTaps, equals(1));
      expect(manualTaps, equals(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('DashboardScreen con historial previo muestra HabitStreakCard y empty state estandar',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      final prevYear = now.month == 1 ? now.year - 1 : now.year;
      final prevMonth = now.month == 1 ? 12 : now.month - 1;
      fakeGastoProvider.setUltimoMes({'year': prevYear, 'month': prevMonth});

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
            ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
            ChangeNotifierProvider<HabitosProvider>.value(value: habitosProvider),
          ],
          child: MaterialApp(
            home: DashboardScreen(
              dbHelper: fakeDb,
              insightDebounceDuration: Duration.zero,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('habit_streak_card')), findsOneWidget);
      expect(find.text('Gastos recientes'), findsOneWidget);
      expect(find.byKey(const Key('dashboard_day_zero_empty_card')), findsNothing);
      expect(find.text('Sin gastos este mes'), findsOneWidget);
    });

    testWidgets('MainScreen muestra etiqueta flotante sobre + en Dia 0 y la oculta al tocar +',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
            ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
            ChangeNotifierProvider<HabitosProvider>.value(value: habitosProvider),
          ],
          child: const MaterialApp(
            home: MainScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('main_fab_day_zero_hint')), findsOneWidget);
      final fab = tester.widget<FloatingActionButton>(find.byType(FloatingActionButton));
      expect(fab.backgroundColor, equals(AppColors.primary));

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('main_fab_day_zero_hint')), findsNothing);
      expect(find.byKey(const Key('sheet_surface_add_menu')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
