import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/core/utils/currency_formatter.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/ui/widgets/ai_insight_card.dart';
import 'package:gastoscan_ai/ui/widgets/app_bar_month_selector.dart';
import 'package:gastoscan_ai/ui/widgets/app_bar_privacy_button.dart';
import 'package:gastoscan_ai/ui/widgets/category_chart.dart';
import 'package:gastoscan_ai/ui/widgets/currency_radiography_card.dart';
import 'package:gastoscan_ai/ui/widgets/daily_evolution_card.dart';
import 'package:gastoscan_ai/ui/widgets/expense_card.dart';
import 'package:gastoscan_ai/ui/widgets/pending_expense_card.dart';
import 'package:gastoscan_ai/ui/widgets/purchase_radiography_card.dart';
import 'package:gastoscan_ai/ui/widgets/summary_card.dart';

class _FakeSecureStorageForPrivacy extends Fake implements FlutterSecureStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #read) {
      return Future<String?>.value(null);
    }
    return super.noSuchMethod(invocation);
  }
}

class _TestableSettingsProviderForPrivacy extends SettingsProvider {
  _TestableSettingsProviderForPrivacy({
    super.prefsInstance,
    super.secureStorage,
  }) : super(
          autoLoad: false,
          enableConnectivityListener: false,
        );

  @override
  Future<bool> actualizarTasaAutomatica({http.Client? client}) async => false;

  @override
  Future<void> sincronizarRecordatoriosRemotos({dynamic firestore}) async {}
}

class _FakeGastoProviderForPrivacy extends GastoProvider {
  @override
  int get selectedMonth => 12;

  @override
  int get selectedYear => 2026;

  @override
  Future<void> cargarDatos() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UX-22 Modo Privacidad - CurrencyFormatter y SettingsProvider', () {
    test('formatMasked devuelve mascara correcta por moneda', () {
      expect(CurrencyFormatter.formatMasked('USD'), '\$ ••••');
      expect(CurrencyFormatter.formatMasked('VES'), 'Bs. ••••');
      expect(CurrencyFormatter.formatMasked('EUR'), '€ ••••');
      expect(CurrencyFormatter.formatMasked('USDT'), '•••• USDT');
      expect(CurrencyFormatter.formatMasked('COP'), 'COP ••••');
    });

    test('formatAmountMaybeMasked respeta hideAmounts', () {
      expect(
        CurrencyFormatter.formatAmountMaybeMasked(42.5, 'USD', hideAmounts: false),
        CurrencyFormatter.formatAmount(42.5, 'USD'),
      );
      expect(
        CurrencyFormatter.formatAmountMaybeMasked(42.5, 'USD', hideAmounts: true),
        '\$ ••••',
      );
      expect(
        CurrencyFormatter.formatAmountMaybeMasked(1500.0, 'VES', hideAmounts: true),
        'Bs. ••••',
      );
    });

    test('SettingsProvider persiste modoPrivacidad en SharedPreferences', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsProvider(
        autoLoad: false,
        prefsInstance: prefs,
        enableConnectivityListener: false,
      );
      addTearDown(settings.dispose);

      expect(settings.modoPrivacidad, isFalse);

      await settings.toggleModoPrivacidad();
      expect(settings.modoPrivacidad, isTrue);
      expect(prefs.getBool('modo_privacidad'), isTrue);

      await settings.setModoPrivacidad(false);
      expect(settings.modoPrivacidad, isFalse);
      expect(prefs.getBool('modo_privacidad'), isFalse);
    });

    test('SettingsProvider restaura modoPrivacidad al llamar loadSettings', () async {
      SharedPreferences.setMockInitialValues({'modo_privacidad': true});
      final prefs = await SharedPreferences.getInstance();
      final settings = _TestableSettingsProviderForPrivacy(
        prefsInstance: prefs,
        secureStorage: _FakeSecureStorageForPrivacy(),
      );
      addTearDown(settings.dispose);

      await settings.loadSettings();
      expect(settings.modoPrivacidad, isTrue);
    });
  });

  group('UX-22 Modo Privacidad - AppBarPrivacyButton y 360dp', () {
    testWidgets('alterna icono, tooltip y estado sin overflow a 360x640', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsProvider(
        autoLoad: false,
        prefsInstance: prefs,
        enableConnectivityListener: false,
      );
      final gastoProvider = _FakeGastoProviderForPrivacy();
      addTearDown(() {
        settings.dispose();
        gastoProvider.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
            ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                title: const Text(
                  'Rinde Más',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
                ),
                actions: [
                  const AppBarMonthSelector(),
                  const SizedBox(width: 4),
                  const AppBarPrivacyButton(keyPrefix: 'dashboard_'),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.search, size: 19, color: AppColors.textPrimary),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(34, 34),
                      maximumSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {},
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.auto_awesome, size: 19, color: AppColors.textPrimary),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(34, 34),
                      maximumSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {},
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              body: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('dashboard_privacy_button')), findsOneWidget);
      expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
      expect(find.byTooltip('Ocultar montos'), findsOneWidget);

      await tester.tap(find.byKey(const Key('dashboard_privacy_button')));
      await tester.pumpAndSettle();

      expect(settings.modoPrivacidad, isTrue);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(find.byTooltip('Mostrar montos'), findsOneWidget);
      expect(find.text('Modo privacidad activado'), findsOneWidget);
    });
  });

  group('UX-22 Modo Privacidad - Enmascarado en tarjetas principales', () {
    final sampleGasto = GastoModel(
      id: 1,
      uuid: 'gasto-priv-1',
      fecha: '2026-12-10',
      comercio: 'Farmatodo',
      moneda: 'USD',
      totalOriginal: 1840,
      totalUsd: 1840,
      tasaCambio: 50.0,
      categoria: 'Salud',
      creadoEn: '2026-12-10T10:00:00',
      items: [
        ItemGastoModel(
          gastoId: 1,
          descripcion: 'Vitamina C',
          cantidad: 2,
          precioUnitario: 920,
          total: 1840,
          categoria: 'Salud',
        ),
      ],
    );

    testWidgets('SummaryCard oculta montos y conserva porcentaje', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SummaryCard(
                totalUsd: 285.5,
                totalVes: 14275.0,
                periodo: 'Diciembre 2026',
                monedaPrincipal: 'USD',
                tasaCambio: 50.0,
                presupuestoGeneral: 500.0,
                monedaPresupuesto: 'USD',
                hideAmounts: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('285'), findsNothing);
      expect(find.textContaining('500'), findsNothing);
      expect(find.textContaining('214'), findsNothing);
      expect(find.textContaining('\$ ••••'), findsWidgets);
    });

    testWidgets('ExpenseCard y PendingExpenseCard ocultan totales e items', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ExpenseCard(
                    gasto: sampleGasto,
                    monedaPrincipal: 'USD',
                    tasaCambio: 50.0,
                    initiallyExpanded: true,
                    hideAmounts: true,
                    onDelete: () {},
                    onEdit: () {},
                  ),
                  PendingExpenseCard(
                    gasto: sampleGasto,
                    monedaPrincipal: 'USD',
                    tasaCambio: 50.0,
                    hideAmounts: true,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('18,40'), findsNothing);
      expect(find.textContaining('920,00'), findsNothing);
      expect(find.textContaining('\$ ••••'), findsWidgets);
      expect(find.textContaining('Bs. ••••'), findsWidgets);
    });

    testWidgets('AiInsightCard oculta el texto del consejo y el boton copiar', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiInsightCard(
              gastos: [sampleGasto],
              presupuestoGeneral: 100.0,
              totalesPorCategoria: const {'Salud': 18.4},
              totalGastadoMes: 18.4,
              currentDate: DateTime(2026, 12, 15),
              mes: 12,
              anio: 2026,
              hideAmounts: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_insight_card_privacy_placeholder')), findsOneWidget);
      expect(find.byKey(const Key('ai_insight_card_copy_btn')), findsNothing);
      expect(find.textContaining('18,40'), findsNothing);
    });

    testWidgets('CategoryChart, DailyEvolutionCard, CurrencyRadiographyCard y PurchaseRadiographyCard ocultan montos', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                CategoryChart(
                  categoryTotals: const {'Salud': 18.4},
                  categoryBudgets: const {'Salud': 50.0},
                  presupuestoGeneral: 100.0,
                  totalGastadoMes: 18.4,
                  gastosMes: [sampleGasto],
                  monedaPrincipal: 'USD',
                  tasaCambio: 50.0,
                  hideAmounts: true,
                ),
                DailyEvolutionCard(
                  gastosMes: [sampleGasto],
                  totalGastadoMes: 18.4,
                  limitePresupuesto: 100.0,
                  monedaPrincipal: 'USD',
                  anio: 2026,
                  mes: 12,
                  tasaCambio: 50.0,
                  currentDate: DateTime(2026, 12, 15),
                  hideAmounts: true,
                ),
                CurrencyRadiographyCard(
                  gastosMes: [sampleGasto],
                  monedaPrincipal: 'USD',
                  tasaCambio: 50.0,
                  hideAmounts: true,
                ),
                PurchaseRadiographyCard(
                  gastosMes: [sampleGasto],
                  monedaPrincipal: 'USD',
                  tasaCambio: 50.0,
                  hideAmounts: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('18,40'), findsNothing);
      expect(find.textContaining('50,00'), findsNothing);
      expect(find.textContaining('\$ ••••'), findsWidgets);
    });
  });
}
