import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/gemini_extraction_result.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/ui/screens/review_expense_screen.dart';
import 'package:gastoscan_ai/ui/widgets/frequent_commerce_chips.dart';

class _FakeDbHelper extends DatabaseHelper {
  _FakeDbHelper() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;
}

class _FakeGastoProvider extends GastoProvider {
  _FakeGastoProvider({required this.mockCommerces}) : super(autoLoad: false);

  final List<String> mockCommerces;
  final List<String?> priceCheckCommerces = [];

  @override
  Future<void> cargarDatos() async {}

  @override
  Future<List<String>> obtenerComerciosFrecuentes({
    int limit = 8,
    int windowDays = 180,
    DateTime? referenceDate,
  }) async {
    return mockCommerces;
  }

  @override
  Future<Map<String, PriceHistory>> buscarHistorialPrecios(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async {
    priceCheckCommerces.add(comercioActual);
    return const {};
  }
}

class _FakeSettingsProvider extends SettingsProvider {
  _FakeSettingsProvider() : super(autoLoad: false);

  @override
  double get tasaCambioVesUsd => 50.0;

  @override
  double get tasaCambioVesEur => 54.0;

  @override
  double get tasaCambioVesUsdt => 52.0;
}

void main() {
  late _FakeDbHelper fakeDb;
  late _FakeSettingsProvider fakeSettings;
  late ScanQueueProvider scanQueueProvider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fakeDb = _FakeDbHelper();
    fakeSettings = _FakeSettingsProvider();
    scanQueueProvider = ScanQueueProvider(
      dbHelper: fakeDb,
      autoProcess: false,
    );
  });

  tearDown(() {
    scanQueueProvider.dispose();
    fakeSettings.dispose();
  });

  Widget buildApp({
    required _FakeGastoProvider gastoProvider,
    GastoModel? existingGasto,
    GeminiExtractionResult? extractedData,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
        ChangeNotifierProvider<SettingsProvider>.value(value: fakeSettings),
        ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
      ],
      child: MaterialApp(
        home: ReviewExpenseScreen(
          existingGasto: existingGasto,
          extractedData: extractedData,
          currentDate: DateTime(2026, 12, 2),
        ),
      ),
    );
  }

  GeminiExtractionResult sampleExtractionWithoutCommerce() {
    return GeminiExtractionResult(
      comercio: '',
      fecha: '2026-12-02',
      moneda: 'USD',
      totalOriginal: 2.50,
      impuestoIva: 0.0,
      items: [
        ItemGastoModel(
          descripcion: 'Harina PAN 1kg',
          cantidad: 1.0,
          precioUnitario: 250,
          total: 250,
          categoria: 'Alimentación',
        ),
      ],
    );
  }

  group('UX-15 Autocompletado de comercios frecuentes en ReviewExpenseScreen', () {
    testWidgets('1. Ocultos sin foco, visibles al enfocar (max 6) y filtran al escribir disparando comparador', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gastoProvider = _FakeGastoProvider(
        mockCommerces: const [
          'Farmatodo',
          'Automercado Plaza',
          'Excelsior Gama',
          'Panadería La Esquina',
          'Kromi Market',
          'Locatel',
          'Beco',
        ],
      );
      addTearDown(gastoProvider.dispose);

      await tester.pumpWidget(
        buildApp(
          gastoProvider: gastoProvider,
          extractedData: sampleExtractionWithoutCommerce(),
        ),
      );
      await tester.pumpAndSettle();

      // Sin foco: no muestra chips
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsNothing);

      // Enfocar el campo de comercio
      final comercioField = find.byKey(const Key('comercio_text_field'));
      await tester.tap(comercioField);
      await tester.pumpAndSettle();

      // Muestra maximo 6 chips
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsOneWidget);
      expect(find.byKey(const Key('frequent_commerce_chip_5')), findsOneWidget);
      expect(find.byKey(const Key('frequent_commerce_chip_6')), findsNothing);

      // Escribir texto parcial: filtra por coincidencia y dispara _schedulePriceComparisonCheck
      gastoProvider.priceCheckCommerces.clear();
      await tester.enterText(comercioField, 'plaza');
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsOneWidget);
      expect(find.byKey(const Key('frequent_commerce_chip_1')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('frequent_commerce_chip_0')),
          matching: find.textContaining('Automercado', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(gastoProvider.priceCheckCommerces, contains('plaza'));
    });

    testWidgets('2. Tocar chip llena el campo, oculta chips, conserva EditableTextState y dispara comparador', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gastoProvider = _FakeGastoProvider(
        mockCommerces: const ['Farmatodo', 'Excelsior Gama'],
      );
      addTearDown(gastoProvider.dispose);

      await tester.pumpWidget(
        buildApp(
          gastoProvider: gastoProvider,
          extractedData: sampleExtractionWithoutCommerce(),
        ),
      );
      await tester.pumpAndSettle();

      final comercioField = find.byKey(const Key('comercio_text_field'));
      await tester.tap(comercioField);
      await tester.pumpAndSettle();

      final editableFinder = find.descendant(
        of: comercioField,
        matching: find.byType(EditableText),
      );
      final stateBefore = tester.state<EditableTextState>(editableFinder);

      gastoProvider.priceCheckCommerces.clear();
      await tester.tap(find.byKey(const Key('frequent_commerce_chip_0')));
      await tester.pump(const Duration(milliseconds: 450));

      final textField = tester.widget<TextField>(
        find.descendant(of: comercioField, matching: find.byType(TextField)),
      );
      expect(textField.controller?.text, equals('Farmatodo'));
      // Coincidencia exacta oculta chips
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsNothing);
      // EditableTextState sobrevive intacto
      final stateAfter = tester.state<EditableTextState>(editableFinder);
      expect(identical(stateBefore, stateAfter), isTrue);
      // Comparador disparado con el comercio seleccionado
      expect(gastoProvider.priceCheckCommerces, contains('Farmatodo'));
    });

    testWidgets('3. Al editar gasto existente con comercio frecuente, oculta chips hasta modificar el texto', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gastoProvider = _FakeGastoProvider(
        mockCommerces: const ['Farmatodo', 'Locatel'],
      );
      addTearDown(gastoProvider.dispose);

      final existing = GastoModel(
        id: 42,
        uuid: 'g-edit-42',
        fecha: '2026-12-01',
        comercio: 'Farmatodo',
        moneda: 'USD',
        totalOriginal: 1200,
        totalUsd: 1200,
        tasaCambio: 50.0,
        categoria: 'Salud',
        creadoEn: '2026-12-01T10:00:00',
        items: [
          ItemGastoModel(
            descripcion: 'Vitamina C',
            cantidad: 1,
            precioUnitario: 1200,
            total: 1200,
            categoria: 'Salud',
          ),
        ],
      );

      await tester.pumpWidget(
        buildApp(gastoProvider: gastoProvider, existingGasto: existing),
      );
      await tester.pumpAndSettle();

      final comercioField = find.byKey(const Key('comercio_text_field'));
      await tester.tap(comercioField);
      await tester.pumpAndSettle();

      // Campo lleno con coincidencia exacta -> chips ocultos
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsNothing);

      // Al limpiar el texto, reaparecen los chips frecuentes
      await tester.enterText(comercioField, '');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsOneWidget);
    });

    testWidgets('4. Sin historial de comercios, nunca muestra chips al enfocar', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gastoProvider = _FakeGastoProvider(mockCommerces: const []);
      addTearDown(gastoProvider.dispose);

      await tester.pumpWidget(buildApp(gastoProvider: gastoProvider));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('comercio_text_field')));
      await tester.pumpAndSettle();

      expect(find.byType(FrequentCommerceChips), findsOneWidget);
      expect(find.byKey(const Key('frequent_commerce_chip_0')), findsNothing);
    });
  });
}
