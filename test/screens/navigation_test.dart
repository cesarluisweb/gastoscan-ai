import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/ui/screens/main_screen.dart';

class FakeDatabaseHelper extends DatabaseHelper {
  FakeDatabaseHelper() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];
}

class FakeGastoProvider extends GastoProvider {
  @override
  Future<void> cargarDatos() async {}

  @override
  Future<void> sincronizarConFirestore() async {}
}

class FakeSettingsProvider extends SettingsProvider {
  FakeSettingsProvider() : super(autoLoad: false);

  @override
  Future<void> loadSettings() async {}

  @override
  Future<bool> refrescarTasasSiDesactualizadas({
    http.Client? client,
    bool bypassCooldown = false,
  }) async =>
      false;

  @override
  Future<bool> actualizarTasaAutomatica({http.Client? client}) async => false;
}

void main() {
  group('MainScreen Navigation Tests', () {
    late FakeDatabaseHelper fakeDb;
    late ScanQueueProvider scanQueueProvider;
    late FakeGastoProvider gastoProvider;
    late FakeSettingsProvider settingsProvider;

    setUp(() {
      fakeDb = FakeDatabaseHelper();
      scanQueueProvider = ScanQueueProvider(dbHelper: fakeDb, autoProcess: false);
      gastoProvider = FakeGastoProvider();
      settingsProvider = FakeSettingsProvider();
    });

    Widget createWidgetUnderTest() {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: MainScreen(),
        ),
      );
    }

    testWidgets('renders 4 navigation destinations and center FAB', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Inicio'), findsOneWidget);
      expect(find.text('Gastos'), findsOneWidget);
      expect(find.text('Análisis'), findsOneWidget);
      expect(find.text('Más'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.descendant(of: find.byType(FloatingActionButton), matching: find.byIcon(Icons.add)), findsOneWidget);
    });

    testWidgets('switching tabs changes current active screen', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Initial tab is Inicio
      expect(find.text('Rinde Más'), findsOneWidget);

      // Tap Gastos tab
      await tester.tap(find.text('Gastos'));
      await tester.pumpAndSettle();
      expect(find.text('Gastos'), findsWidgets);

      // Tap Análisis tab
      await tester.tap(find.text('Análisis'));
      await tester.pumpAndSettle();
      expect(find.text('Análisis'), findsWidgets);

      // Tap Más tab
      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();
      expect(find.text('Más'), findsWidgets);
      expect(find.text('HERRAMIENTAS'), findsOneWidget);
      expect(find.text('Lista de Compras'), findsOneWidget);
      expect(find.text('Asistente IA'), findsWidgets);
    });

    testWidgets('tapping center FAB opens bottom sheet with 4 redesigned add options', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final sheet = find.byKey(const Key('sheet_surface_add_menu'));
      expect(sheet, findsOneWidget);
      expect(find.byKey(const Key('add_menu_drag_handle')), findsOneWidget);

      expect(find.text('¿Cómo quieres registrar el gasto?'), findsOneWidget);
      expect(find.text('Escribir gasto'), findsOneWidget);
      expect(find.text('Ingresa los datos de tu compra'), findsOneWidget);
      expect(find.text('Tomar foto de factura'), findsOneWidget);
      expect(find.text('Extrae los productos y precios'), findsOneWidget);
      expect(find.text('Elegir imagen'), findsOneWidget);
      expect(find.text('Usa una foto o captura de tu galería'), findsOneWidget);
      expect(find.text('Dictar gasto'), findsOneWidget);
      expect(find.text('Describe tu compra con tu voz'), findsOneWidget);

      expect(
        find.descendant(of: sheet, matching: find.byIcon(Icons.chevron_right_rounded)),
        findsNWidgets(4),
      );
      expect(
        find.descendant(of: sheet, matching: find.byIcon(Icons.close)),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.textContaining('IA')),
        findsNothing,
      );
    });

    testWidgets('tapping AI chat button on Inicio navigates to Chat keeping bottom navigation and back returns to Inicio', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dashboard_ai_chat_button')));
      await tester.pumpAndSettle();

      // Bottom bar is visible
      expect(find.text('Inicio'), findsOneWidget);
      expect(find.text('Gastos'), findsOneWidget);
      expect(find.text('Análisis'), findsOneWidget);
      expect(find.text('Más'), findsOneWidget);

      // We are in ChatScreen with placeholder
      expect(find.text('Pregunta o pídeme algo...'), findsOneWidget);
      expect(find.text('Asistente IA'), findsOneWidget);

      // Tapping back returns directly to Inicio
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(find.text('Rinde Más'), findsOneWidget);
      expect(find.text('Inicio'), findsOneWidget);
    });

    testWidgets('tapping Asistente IA in Mas and pressing back returns to Mas hub', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Navigate to Mas tab
      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();

      // Tap Asistente IA
      await tester.tap(find.byKey(const Key('more_menu_chat_ai')));
      await tester.pumpAndSettle();

      expect(find.text('Asistente IA'), findsOneWidget);

      // Tapping back returns to Mas hub
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(find.text('Más'), findsWidgets);
      expect(find.text('HERRAMIENTAS'), findsOneWidget);
    });

    testWidgets('system back on non-home tab returns to Inicio', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Navigate to Gastos tab
      await tester.tap(find.text('Gastos'));
      await tester.pumpAndSettle();

      // Press system back
      final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
      await widgetsAppState.didPopRoute();
      await tester.pumpAndSettle();

      // Should return to Inicio
      expect(find.text('Rinde Más'), findsOneWidget);
    });

    testWidgets('system back on Inicio tab shows exit confirmation snackbar', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Press system back on Inicio
      final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
      await widgetsAppState.didPopRoute();
      await tester.pump();

      // Expect snackbar
      expect(find.text('Presiona de nuevo para salir'), findsOneWidget);
    });

    testWidgets('tapping search button on Inicio navigates to Gastos and activates search', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dashboard_search_button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dashboard_search_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_search_field')), findsOneWidget);
    });

    testWidgets('tapping search button on Analisis navigates to Gastos and activates search', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Análisis'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('analysis_search_button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('analysis_search_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_search_field')), findsOneWidget);
    });

    testWidgets('system back while searching on Gastos cancels search and stays on Gastos', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Gastos'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('expense_history_search_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('expense_history_search_field')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_clear_search')), findsOneWidget);

      final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
      await widgetsAppState.didPopRoute();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_clear_search')), findsNothing);
      expect(find.text('Gastos'), findsWidgets);
    });

    testWidgets('all 4 screens render persistent AI chat button and search button', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Inicio
      expect(find.byKey(const Key('dashboard_search_button')), findsOneWidget);
      expect(find.byKey(const Key('dashboard_ai_chat_button')), findsOneWidget);

      // Gastos
      await tester.tap(find.text('Gastos'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('expense_history_search_toggle')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_ai_chat_button')), findsOneWidget);

      // Análisis
      await tester.tap(find.text('Análisis'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analysis_search_button')), findsOneWidget);
      expect(find.byKey(const Key('analysis_ai_chat_button')), findsOneWidget);

      // Más
      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('more_search_button')), findsOneWidget);
      expect(find.byKey(const Key('more_ai_chat_button')), findsOneWidget);
    });
  });
}
