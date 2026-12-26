import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/ui/widgets/budget_bottom_sheet.dart';

class TestGastoProvider extends GastoProvider {
  double _general = 100.0;
  double _meta = 20.0;
  String _moneda = 'USD';
  final Map<String, double> _cats = {'Alimentación': 50.0};

  @override
  double get presupuestoGeneral => _general;

  @override
  double get metaAhorro => _meta;

  @override
  String get monedaPresupuesto => _moneda;

  @override
  double getPresupuestoCategoria(String categoria) => _cats[categoria] ?? 0.0;

  @override
  Future<bool> guardarTodoElPresupuesto(
    double general,
    Map<String, double> categorias, {
    String moneda = 'USD',
    double metaAhorro = 0.0,
  }) async {
    _general = general;
    _cats.clear();
    _cats.addAll(categorias);
    _moneda = moneda;
    _meta = metaAhorro;
    notifyListeners();
    return true;
  }
}

class TestSettingsProvider extends SettingsProvider {
  @override
  double get tasaCambioVesUsd => 40.0;

  @override
  double get tasaCambioVesEur => 44.0;

  @override
  double get tasaCambioVesUsdt => 40.0;
}

void main() {
  testWidgets('BudgetBottomSheet renders all 4 currency buttons and converts values', (tester) async {
    final gastoProvider = TestGastoProvider();
    final settingsProvider = TestSettingsProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: BudgetBottomSheet(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify 4 currency toggle buttons exist
    expect(find.byKey(const Key('budget_currency_usd_btn')), findsOneWidget);
    expect(find.byKey(const Key('budget_currency_ves_btn')), findsOneWidget);
    expect(find.byKey(const Key('budget_currency_eur_btn')), findsOneWidget);
    expect(find.byKey(const Key('budget_currency_usdt_btn')), findsOneWidget);

    // Initial value in USD is 100
    expect(find.text('100'), findsOneWidget);

    // Switch to VES (100 * 40 = 4000)
    await tester.tap(find.byKey(const Key('budget_currency_ves_btn')));
    await tester.pumpAndSettle();

    expect(find.text('4000'), findsOneWidget);

    // Switch to EUR (4000 / 44 = ~90.91)
    await tester.tap(find.byKey(const Key('budget_currency_eur_btn')));
    await tester.pumpAndSettle();

    expect(find.text('90.91'), findsOneWidget);

    // Switch to USDT (4000 / 40 = 100)
    await tester.tap(find.byKey(const Key('budget_currency_usdt_btn')));
    await tester.pumpAndSettle();

    expect(find.text('100'), findsOneWidget);
  });

  testWidgets('BudgetBottomSheet preserves 2 decimals on non-integer amounts >= 100 ([F1-I01])', (tester) async {
    final gastoProvider = TestGastoProvider();
    await gastoProvider.guardarTodoElPresupuesto(125.50, {'Alimentación': 50.0}, moneda: 'USD', metaAhorro: 20.0);
    final settingsProvider = TestSettingsProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: BudgetBottomSheet(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('125.50'), findsOneWidget);

    // Switch to USDT (1:1 parity with USD -> must preserve 125.50, not round to 126)
    await tester.tap(find.byKey(const Key('budget_currency_usdt_btn')));
    await tester.pumpAndSettle();

    expect(find.text('125.50'), findsOneWidget);
  });

  testWidgets('Barra de asignado/disponible y alerta de exceso se muestran bajo el subtítulo de categorías', (tester) async {
    final gastoProvider = TestGastoProvider();
    final settingsProvider = TestSettingsProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: BudgetBottomSheet(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final subtitleFinder = find.text('Define un límite mensual para las categorías que quieras controlar.');
    expect(subtitleFinder, findsOneWidget);
    expect(find.textContaining('Opcional: define'), findsNothing);

    final barFinder = find.byKey(const Key('budget_categories_progress_bar'));
    final firstCategoryFinder = find.byKey(const Key('input_presupuesto_categoria_Alimentación'));
    expect(barFinder, findsOneWidget);
    expect(find.textContaining('Asignado:'), findsOneWidget);
    expect(find.textContaining('Disponible:'), findsOneWidget);

    expect(tester.getTopLeft(barFinder).dy, greaterThan(tester.getBottomLeft(subtitleFinder).dy));
    expect(tester.getBottomLeft(barFinder).dy, lessThan(tester.getTopLeft(firstCategoryFinder).dy));

    // Sobrepasar el límite para gastar (general 100 - meta 20 = 80; ponemos 100 en Alimentación)
    await tester.enterText(firstCategoryFinder, '100');
    await tester.pumpAndSettle();

    final alertFinder = find.byKey(const Key('alert_presupuesto_excedido'));
    expect(find.textContaining('Exceso:'), findsOneWidget);
    expect(alertFinder, findsOneWidget);
    expect(tester.getTopLeft(alertFinder).dy, greaterThan(tester.getBottomLeft(barFinder).dy));
    expect(tester.getBottomLeft(alertFinder).dy, lessThan(tester.getTopLeft(firstCategoryFinder).dy));
  });
}
