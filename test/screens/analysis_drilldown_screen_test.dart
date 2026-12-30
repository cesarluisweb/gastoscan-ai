import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:gastoscan_ai/core/utils/currency_formatter.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/ui/screens/analysis_drilldown_screen.dart';
import 'package:gastoscan_ai/ui/widgets/purchase_radiography_card.dart';

class _FakeGastoProvider extends GastoProvider {
  List<GastoModel> _gastos = const [];
  int _month = 12;
  int _year = 2026;

  @override
  List<GastoModel> get gastos => _gastos;

  @override
  int get selectedMonth => _month;

  @override
  int get selectedYear => _year;

  void setGastos(List<GastoModel> list) {
    _gastos = list;
    notifyListeners();
  }

  void setDate(int month, int year) {
    _month = month;
    _year = year;
    notifyListeners();
  }

  @override
  Future<void> cargarDatos() async {}
}

class _FakeSettingsProvider extends SettingsProvider {
  String _moneda = 'USD';
  bool _privacy = false;

  @override
  String get monedaPrincipal => _moneda;

  @override
  bool get modoPrivacidad => _privacy;

  @override
  double get tasaCambioVesUsd => 50.0;

  @override
  double get tasaCambioVesEur => 55.0;

  @override
  double get tasaCambioVesUsdt => 50.0;

  void setPrivacy(bool value) {
    _privacy = value;
    notifyListeners();
  }

  @override
  Future<void> loadSettings() async {}
}

void main() {
  late _FakeGastoProvider gastoProvider;
  late _FakeSettingsProvider settingsProvider;

  final gastoHormiga1 = GastoModel(
    id: 1,
    uuid: 'u-hormiga-1',
    fecha: '2026-12-20',
    comercio: 'Panadería Danubio',
    moneda: 'VES',
    totalOriginal: 17000, // 170 Bs. = $3.40
    totalUsd: 340,
    tasaCambio: 50.0,
    categoria: 'Entretenimiento',
    creadoEn: '2026-12-20T10:00:00',
  );

  final gastoHormiga2 = GastoModel(
    id: 2,
    uuid: 'u-hormiga-2',
    fecha: '2026-12-22',
    comercio: 'Pasaje Chacaíto',
    moneda: 'VES',
    totalOriginal: 5000, // 50 Bs. = $1.00
    totalUsd: 100,
    tasaCambio: 50.0,
    categoria: 'Transporte',
    creadoEn: '2026-12-22T08:00:00',
  );

  final gastoMedio = GastoModel(
    id: 3,
    uuid: 'u-medio-1',
    fecha: '2026-12-18',
    comercio: 'Abasto Mi Bodega',
    moneda: 'USD',
    totalOriginal: 450, // $4.50 -> entra en Medias ($4 a $25)
    totalUsd: 450,
    tasaCambio: 50.0,
    categoria: 'Alimentación',
    creadoEn: '2026-12-18T12:00:00',
  );

  final gastoFuerteMixto = GastoModel(
    id: 4,
    uuid: 'u-fuerte-1',
    fecha: '2026-12-14',
    comercio: 'Automercado Gama',
    moneda: 'USD',
    totalOriginal: 6000, // $60.00
    totalUsd: 6000,
    tasaCambio: 50.0,
    categoria: 'Alimentación',
    creadoEn: '2026-12-14T16:00:00',
    items: [
      ItemGastoModel(
        descripcion: 'Harina y pollo',
        cantidad: 1,
        precioUnitario: 5000,
        total: 5000,
        categoria: 'Alimentación',
      ),
      ItemGastoModel(
        descripcion: 'Helado y café',
        cantidad: 1,
        precioUnitario: 1000,
        total: 1000,
        categoria: 'Entretenimiento',
      ),
    ],
  );

  setUp(() {
    gastoProvider = _FakeGastoProvider()
      ..setDate(12, 2026)
      ..setGastos([gastoHormiga1, gastoHormiga2, gastoMedio, gastoFuerteMixto]);
    settingsProvider = _FakeSettingsProvider();
  });

  Widget wrapScreen(Widget child) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
        ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
      ],
      child: MaterialApp(home: child),
    );
  }

  testWidgets('1. Modo purchaseSize filtra hormiga (< \$4), cambia chips y ordena', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      wrapScreen(
        const AnalysisDrilldownScreen(
          mode: AnalysisDrilldownMode.purchaseSize,
          initialSizeBucket: PurchaseSizeBucket.hormiga,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Hormiga (< $4): Panadería Danubio ($3.40) y Pasaje Chacaíto ($1.00) = $4.40
    expect(find.text('Radiografía de compras'), findsOneWidget);
    expect(find.text('Panadería Danubio'), findsOneWidget);
    expect(find.text('Pasaje Chacaíto'), findsOneWidget);
    expect(find.text('Abasto Mi Bodega'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('drilldown_summary_card')),
        matching: find.text(CurrencyFormatter.formatUsd(4.40)),
      ),
      findsOneWidget,
    );

    // Cambiar al chip Medias ($4-$25) -> solo Abasto Mi Bodega ($4.50)
    final mediasChip = find.byKey(const Key('drilldown_chip_size_medias'));
    await tester.ensureVisible(mediasChip);
    await tester.pumpAndSettle();
    await tester.tap(mediasChip);
    await tester.pumpAndSettle();
    expect(find.text('Abasto Mi Bodega'), findsOneWidget);
    expect(find.text('Panadería Danubio'), findsNothing);

    // Cambiar al chip Fuertes (> $25) -> solo Automercado Gama ($60.00)
    final fuertesChip = find.byKey(const Key('drilldown_chip_size_fuertes'));
    await tester.ensureVisible(fuertesChip);
    await tester.pumpAndSettle();
    await tester.tap(fuertesChip);
    await tester.pumpAndSettle();
    expect(find.text('Automercado Gama'), findsOneWidget);
  });

  testWidgets('2. Modo category prorratea facturas mixtas y muestra badge de aporte parcial', (tester) async {
    await tester.pumpWidget(
      wrapScreen(
        const AnalysisDrilldownScreen(
          mode: AnalysisDrilldownMode.category,
          initialFilterValue: 'Entretenimiento',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Panadería Danubio ($3.40) + aporte Entretenimiento en Gama ($10.00 de $60.00) = $13.40
    expect(find.text('Gastos por categoría'), findsOneWidget);
    expect(find.text('Panadería Danubio'), findsOneWidget);
    expect(find.text('Automercado Gama'), findsOneWidget);
    expect(find.textContaining('Aporte en Entretenimiento:'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('drilldown_summary_card')),
        matching: find.text(CurrencyFormatter.formatUsd(13.40)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('3. Botón Analizar con IA abre Chat con prompt contextual y vuelve con Atrás', (tester) async {
    String? capturedPrompt;
    await tester.pumpWidget(
      wrapScreen(
        AnalysisDrilldownScreen(
          mode: AnalysisDrilldownMode.purchaseSize,
          initialSizeBucket: PurchaseSizeBucket.hormiga,
          chatScreenBuilder: (_, prompt) {
            capturedPrompt = prompt;
            return Scaffold(
              appBar: AppBar(title: const Text('Chat Mock')),
              body: Text(prompt),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('drilldown_analyze_ai_button')));
    await tester.pumpAndSettle();

    expect(find.text('Chat Mock'), findsOneWidget);
    expect(capturedPrompt, isNotNull);
    expect(capturedPrompt, contains('gastos hormiga'));
    expect(capturedPrompt, contains('2 compras'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Radiografía de compras'), findsOneWidget);
  });

  testWidgets('4. Modo Privacidad oculta montos en la tarjeta resumen del desglose', (tester) async {
    settingsProvider.setPrivacy(true);

    await tester.pumpWidget(
      wrapScreen(
        const AnalysisDrilldownScreen(
          mode: AnalysisDrilldownMode.currency,
          initialFilterValue: 'VES',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final totalWidget = tester.widget<Text>(find.byKey(const Key('drilldown_total_amount')));
    expect(totalWidget.data, CurrencyFormatter.formatMasked('USD'));
    expect(find.text('Panadería Danubio'), findsOneWidget);
    expect(find.text('Automercado Gama'), findsNothing);
  });
}
