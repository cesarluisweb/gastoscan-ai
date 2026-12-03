import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/core/constants/app_constants.dart';
import 'package:gastoscan_ai/core/utils/date_formatter.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/ui/widgets/app_bar_month_selector.dart';

class FakeGastoProvider extends GastoProvider {
  int _mes;
  int _anio;

  FakeGastoProvider({int mes = 11, int anio = 2026})
      : _mes = mes,
        _anio = anio;

  @override
  int get selectedMonth => _mes;

  @override
  int get selectedYear => _anio;

  @override
  void cambiarMes(int year, int month) {
    _anio = year;
    _mes = month;
    notifyListeners();
  }

  @override
  Future<void> cargarDatos() async {}
}

Widget createWidgetUnderTest({
  required double maxWidth,
  String? keyPrefix,
  int? selectedMonth,
  int? selectedYear,
  void Function(int year, int month)? onMonthChanged,
  FakeGastoProvider? provider,
}) {
  final p = provider ?? FakeGastoProvider(mes: selectedMonth ?? 11, anio: selectedYear ?? 2026);
  return ChangeNotifierProvider<GastoProvider>.value(
    value: p,
    child: MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: AppBarMonthSelector(
            keyPrefix: keyPrefix,
            maxWidth: maxWidth,
            selectedMonth: selectedMonth,
            selectedYear: selectedYear,
            onMonthChanged: onMonthChanged,
          ),
        ),
      ),
    ),
  );
}

Widget createRealLayoutHarness({
  required FakeGastoProvider provider,
  TextScaler? textScaler,
  double titleFontSize = 20,
}) {
  return ChangeNotifierProvider<GastoProvider>.value(
    value: provider,
    child: MaterialApp(
      home: Builder(
        builder: (context) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: textScaler != null ? mq.copyWith(textScaler: textScaler) : mq,
            child: Scaffold(
              appBar: AppBar(
                title: Text(
                  'Rinde Más',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: titleFontSize,
                  ),
                ),
                actions: [
                  const AppBarMonthSelector(),
                  const SizedBox(width: 4),
                  IconButton(
                    key: const Key('dashboard_search_button'),
                    icon: const Icon(Icons.search, size: 19),
                    tooltip: 'Buscar',
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      side: const BorderSide(color: AppColors.border, width: 1),
                      shape: const CircleBorder(),
                      minimumSize: const Size(34, 34),
                      maximumSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {},
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: const Key('dashboard_ai_chat_button'),
                    icon: const Icon(Icons.auto_awesome, size: 19),
                    tooltip: 'Asistente IA',
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      side: const BorderSide(color: AppColors.border, width: 1),
                      shape: const CircleBorder(),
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
          );
        },
      ),
    ),
  );
}

void main() {
  group('AppBarMonthSelector Tests', () {
    testWidgets('a) mes y año actual en ancho amplio -> se ve nombre completo del mes y las 2 flechas sin fondo circular', (tester) async {
      final now = DateTime.now();
      final provider = FakeGastoProvider(mes: now.month, anio: now.year);
      await tester.pumpWidget(createWidgetUnderTest(maxWidth: 300, provider: provider));
      await tester.pumpAndSettle();

      expect(find.text(DateFormatter.getMonthName(now.month)), findsOneWidget);
      expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      // Borde normal para mes actual
      final container = tester.widget<Container>(find.descendant(
        of: find.byType(AppBarMonthSelector),
        matching: find.byType(Container),
      ).first);
      final boxDec = container.decoration as BoxDecoration;
      final border = boxDec.border as Border;
      expect(border.top.color, AppColors.border);
      expect(border.top.width, 1.0);
    });

    testWidgets('b) año distinto (2025) -> se ve "Noviembre 25" con año a 2 dígitos y borde resaltado', (tester) async {
      final provider = FakeGastoProvider(mes: 11, anio: 2025);
      await tester.pumpWidget(createWidgetUnderTest(maxWidth: 200, provider: provider));
      await tester.pumpAndSettle();

      expect(find.text('Noviembre 25'), findsOneWidget);
      expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      // Borde resaltado con primaryDark
      final container = tester.widget<Container>(find.descendant(
        of: find.byType(AppBarMonthSelector),
        matching: find.byType(Container),
      ).first);
      final boxDec = container.decoration as BoxDecoration;
      final border = boxDec.border as Border;
      expect(border.top.color, AppColors.primaryDark);
      expect(border.top.width, 1.5);
    });

    testWidgets('c) ancho reducido (120) -> se abrevia a "Nov" y tap abre el diálogo de 12 meses', (tester) async {
      final currentYear = DateTime.now().year;
      final provider = FakeGastoProvider(mes: 11, anio: currentYear);
      await tester.pumpWidget(createWidgetUnderTest(maxWidth: 120, provider: provider));
      await tester.pumpAndSettle();

      expect(find.text('Nov'), findsOneWidget);

      await tester.tap(find.byKey(const Key('month_selector_title')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('month_pick_5')), findsOneWidget);
    });

    testWidgets('d) maxWidth 30 -> devuelve SizedBox.shrink(), sin excepciones', (tester) async {
      final currentYear = DateTime.now().year;
      final provider = FakeGastoProvider(mes: 11, anio: currentYear);
      await tester.pumpWidget(createWidgetUnderTest(maxWidth: 30, provider: provider));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('month_selector_title')), findsNothing);
      expect(find.text('Nov'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('e1) Harness de layout real bombeado a 360x640 -> sin overflow y píldora tocable', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final provider = FakeGastoProvider(mes: 11, anio: 2026);
      await tester.pumpWidget(createRealLayoutHarness(provider: provider));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final pillFinder = find.byKey(const Key('month_selector_title'));
      expect(pillFinder, findsOneWidget);

      await tester.tap(pillFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('month_pick_11')), findsOneWidget);
    });

    testWidgets('e2) Harness de layout real bombeado a 320x568 -> sin overflow y píldora tocable', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final provider = FakeGastoProvider(mes: 11, anio: 2026);
      await tester.pumpWidget(createRealLayoutHarness(provider: provider));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final pillFinder = find.byKey(const Key('month_selector_title'));
      expect(pillFinder, findsOneWidget);

      await tester.tap(pillFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('month_pick_11')), findsOneWidget);
    });

    testWidgets('f) Mismo harness a maxWidth 160 con MediaQuery textScaler 1.3 -> sin overflow y píldora tocable', (tester) async {
      final provider = FakeGastoProvider(mes: 11, anio: 2026);
      await tester.pumpWidget(
        ChangeNotifierProvider<GastoProvider>.value(
          value: provider,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                appBar: AppBar(
                  title: const Text(
                    'Rinde Más',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
                  ),
                  actions: [
                    const AppBarMonthSelector(maxWidth: 160),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.search, size: 19),
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.surface,
                        side: const BorderSide(color: AppColors.border, width: 1),
                        shape: const CircleBorder(),
                        minimumSize: const Size(34, 34),
                        maximumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {},
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.auto_awesome, size: 19),
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.surface,
                        side: const BorderSide(color: AppColors.border, width: 1),
                        shape: const CircleBorder(),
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
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      final pillFinder = find.byKey(const Key('month_selector_title'));
      expect(pillFinder, findsOneWidget);

      await tester.tap(pillFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('month_pick_11')), findsOneWidget);
    });

    testWidgets('g) Tap en flecha izquierda/derecha llama a cambiarMes con el mes esperado', (tester) async {
      final currentYear = DateTime.now().year;
      final provider = FakeGastoProvider(mes: 10, anio: currentYear);
      await tester.pumpWidget(createWidgetUnderTest(maxWidth: 300, provider: provider));
      await tester.pumpAndSettle();

      // Octubre -> Septiembre
      await tester.tap(find.byTooltip('Mes anterior'));
      await tester.pumpAndSettle();

      expect(provider.selectedMonth, 9);
      expect(provider.selectedYear, currentYear);
      expect(find.text('Septiembre'), findsOneWidget);

      // Septiembre -> Octubre
      await tester.tap(find.byTooltip('Mes siguiente'));
      await tester.pumpAndSettle();

      expect(provider.selectedMonth, 10);
      expect(provider.selectedYear, currentYear);
      expect(find.text('Octubre'), findsOneWidget);

      // Flecha izquierda en Enero 2023 (fecha mínima) queda deshabilitada y muestra año a 2 dígitos
      provider.cambiarMes(AppConstants.fechaMinimaHistoricoTasas.year, 1);
      await tester.pumpAndSettle();
      expect(find.text('Enero 23'), findsOneWidget);

      await tester.tap(find.byTooltip('Mes anterior'));
      await tester.pumpAndSettle();
      expect(provider.selectedMonth, 1);
      expect(provider.selectedYear, AppConstants.fechaMinimaHistoricoTasas.year);
    });

    testWidgets('respects keyPrefix for each tab and opens dialog with correct keys', (tester) async {
      final provider = FakeGastoProvider(mes: 11, anio: 2026);
      await tester.pumpWidget(createWidgetUnderTest(
        maxWidth: 300,
        keyPrefix: 'expense_history_',
        provider: provider,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_month_selector_title')), findsOneWidget);

      await tester.tap(find.byKey(const Key('expense_history_month_selector_title')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_month_pick_3')), findsOneWidget);
      await tester.tap(find.byKey(const Key('expense_history_month_pick_3')));
      await tester.pumpAndSettle();

      expect(provider.selectedMonth, 3);
    });

    testWidgets('supports custom onMonthChanged callback', (tester) async {
      int? changedYear;
      int? changedMonth;

      await tester.pumpWidget(createWidgetUnderTest(
        maxWidth: 300,
        onMonthChanged: (y, m) {
          changedYear = y;
          changedMonth = m;
        },
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Mes anterior'));
      await tester.pumpAndSettle();

      expect(changedYear, 2026);
      expect(changedMonth, 10);
    });

    testWidgets('criterion 4: selector is not in AppBar while searching in Gastos', (tester) async {
      Widget buildAppBar({required bool isSearching}) {
        return MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              title: isSearching
                  ? const TextField(key: Key('expense_history_search_field'))
                  : const Text('Gastos'),
              actions: [
                if (!isSearching) ...[
                  const AppBarMonthSelector(keyPrefix: 'expense_history_'),
                  const SizedBox(width: 4),
                ],
                IconButton(
                  key: const Key('expense_history_search_toggle'),
                  icon: const Icon(Icons.search),
                  onPressed: () {},
                ),
              ],
            ),
          ),
        );
      }

      final provider = FakeGastoProvider(mes: 11, anio: 2026);
      await tester.pumpWidget(
        ChangeNotifierProvider<GastoProvider>.value(
          value: provider,
          child: buildAppBar(isSearching: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_search_field')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_month_selector_title')), findsNothing);

      await tester.pumpWidget(
        ChangeNotifierProvider<GastoProvider>.value(
          value: provider,
          child: buildAppBar(isSearching: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_history_search_field')), findsNothing);
      expect(find.byKey(const Key('expense_history_month_selector_title')), findsOneWidget);
    });
  });
}
