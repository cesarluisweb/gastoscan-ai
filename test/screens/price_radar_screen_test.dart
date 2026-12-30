import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_engine.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:gastoscan_ai/ui/screens/price_radar_screen.dart';
import 'package:gastoscan_ai/ui/widgets/more/more_tools_grid.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<PriceRadarEntry> _sampleEntries() {
  PriceRadarEntry make({
    required int gastoId,
    required String desc,
    required String commerce,
    required String commerceNorm,
    required String fecha,
    required int ageDays,
    required double unitPriceUsd,
  }) {
    return PriceRadarEntry(
      gastoId: gastoId,
      descripcion: desc,
      descripcionNorm: PriceRadarEngine.normalizeSearchText(desc),
      baseKey: PriceRadarEngine.extractBaseProductKey(desc),
      comercio: commerce,
      comercioNorm: commerceNorm,
      fecha: fecha,
      ageDays: ageDays,
      cantidad: 1.0,
      unitPriceUsd: unitPriceUsd,
      measure: PriceRadarEngine.parsePackageMeasure(desc),
    );
  }

  return [
    make(
      gastoId: 101,
      desc: 'Harina PAN 1kg',
      commerce: 'Excelsior Gama',
      commerceNorm: 'excelsiorgama',
      fecha: '2026-12-20',
      ageDays: 2,
      unitPriceUsd: 1.35,
    ),
    make(
      gastoId: 102,
      desc: 'Harina PAN 500g',
      commerce: 'Farmatodo',
      commerceNorm: 'farmatodo',
      fecha: '2026-12-16',
      ageDays: 6,
      unitPriceUsd: 0.85,
    ),
    make(
      gastoId: 103,
      desc: 'Harina PAN 1kg',
      commerce: 'Automercado Plaza',
      commerceNorm: 'automercadoplaza',
      fecha: '2026-12-08',
      ageDays: 14,
      unitPriceUsd: 1.25,
    ),
    make(
      gastoId: 104,
      desc: 'Aceite Mazeite 1L',
      commerce: 'Unicasa',
      commerceNorm: 'unicasa',
      fecha: '2026-11-05',
      ageDays: 47,
      unitPriceUsd: 2.95,
    ),
  ];
}

void main() {
  group('PriceRadarScreen Widget Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('muestra tablero, filtro rapido, ventana 30/60d y navega a detalle', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final entries = _sampleEntries();

      await tester.pumpWidget(
        MaterialApp(
          home: PriceRadarScreen(
            currentDate: DateTime(2026, 12, 22),
            entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => entries,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verifica encabezado y secciones del tablero
      expect(find.text('Radar de Precios'), findsOneWidget);
      expect(find.text('CAMBIOS RECIENTES'), findsOneWidget);
      expect(find.text('TUS PRODUCTOS FRECUENTES'), findsOneWidget);

      // Verifica TextCapitalization.sentences en buscador
      final searchField = tester.widget<TextField>(
        find.byKey(const Key('price_radar_search_field')),
      );
      expect(searchField.textCapitalization, TextCapitalization.sentences);

      // Verifica escritura en buscador y supervivencia de EditableTextState
      await tester.tap(find.byKey(const Key('price_radar_search_field')));
      await tester.pump();
      final editableBefore = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      await tester.enterText(
        find.byKey(const Key('price_radar_search_field')),
        'Harina',
      );
      await tester.pumpAndSettle();
      final editableAfter = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      expect(identical(editableBefore, editableAfter), isTrue);
      expect(find.text('RESULTADOS (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('price_radar_clear_search')));
      await tester.pumpAndSettle();
      expect(find.text('CAMBIOS RECIENTES'), findsOneWidget);

      // Aceite Mazeite (47 dias) visible en 60 d, oculto al cambiar a 30 d
      expect(
        find.byKey(const ValueKey('radar_freq_aceite mazeite')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('price_radar_window_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_window_30d')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('radar_freq_aceite mazeite')),
        findsNothing,
      );

      // Volver a 60 d y abrir detalle de Harina PAN
      await tester.tap(find.byKey(const Key('price_radar_window_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_window_60d')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radar_freq_harina pan')));
      await tester.pumpAndSettle();

      // Vista enfocada: tarjeta Mejor precio registrado y doble fila de chips
      expect(find.byKey(const Key('price_radar_best_price_card')), findsOneWidget);
      expect(find.text('★ Mejor precio registrado'), findsOneWidget);
      expect(find.byKey(const Key('price_radar_sort_perUnit')), findsOneWidget);
      expect(find.byKey(const Key('price_radar_sort_lowestPrice')), findsOneWidget);
      expect(find.byKey(const Key('price_radar_sort_recent')), findsOneWidget);

      // Filtrar por comercio Farmatodo
      await tester.tap(find.byKey(const Key('price_radar_commerce_farmatodo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radar_entry_102_2026-12-16_0')), findsOneWidget);
      expect(find.byKey(const ValueKey('radar_entry_101_2026-12-20_0')), findsNothing);

      // Volver al tablero con boton atras
      await tester.tap(find.byKey(const Key('price_radar_back_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Radar de Precios'), findsOneWidget);
    });

    testWidgets('renderiza limpio en 360dp sin overflow y muestra estado vacio', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: PriceRadarScreen(
            currentDate: DateTime(2026, 12, 22),
            entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => const [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('price_radar_empty_state')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MoreToolsGrid muestra Radar de Precios y dispara callback', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MoreToolsGrid(
                shoppingListPendingCount: 2,
                receiptCountMonth: 4,
                monthName: 'diciembre',
                onOpenShoppingList: () {},
                onOpenCalculator: () {},
                onOpenReceipts: () {},
                onOpenChat: () {},
                onOpenPriceRadar: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('more_menu_price_radar')), findsOneWidget);
      expect(find.text('Radar de Precios'), findsOneWidget);

      await tester.tap(find.byKey(const Key('more_menu_price_radar')));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('RADAR-02: hoja Medida ajusta Queso blanco a Pesado (/kg) y permite quitar ajuste', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final quesoEntries = [
        PriceRadarEntry(
          gastoId: 201,
          descripcion: 'Queso blanco',
          descripcionNorm: 'queso blanco',
          baseKey: 'queso blanco',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          fecha: '2026-12-20',
          ageDays: 2,
          cantidad: 0.45,
          unitPriceUsd: 7.50,
          measure: null,
        ),
        PriceRadarEntry(
          gastoId: 202,
          descripcion: 'Queso blanco',
          descripcionNorm: 'queso blanco',
          baseKey: 'queso blanco',
          comercio: 'Unicasa',
          comercioNorm: 'unicasa',
          fecha: '2026-12-10',
          ageDays: 12,
          cantidad: 0.60,
          unitPriceUsd: 8.10,
          measure: null,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: PriceRadarScreen(
            currentDate: DateTime(2026, 12, 22),
            initialProductBaseKey: 'queso blanco',
            entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => quesoEntries,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inicialmente sin medida -> boton Medida visible
      expect(find.byKey(const Key('price_radar_measure_btn')), findsOneWidget);
      expect(find.text('Medida ▾'), findsOneWidget);

      // Abrir hoja Medida
      await tester.tap(find.byKey(const Key('price_radar_measure_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sheet_surface_radar_measure')), findsOneWidget);
      expect(find.byKey(const Key('radar_measure_fractional_hint')), findsOneWidget);

      // Guardar como Pesado (/kg) (preseleccionado por cantidades decimales)
      await tester.tap(find.byKey(const Key('radar_measure_save_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Medida guardada'), findsOneWidget);
      await tester.pumpAndSettle();

      // Verifica boton actualizado, sufijo /kg y etiqueta Ajustada
      expect(find.text('Medida: kg ▾'), findsOneWidget);
      expect(find.text('Ajustada'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byKey(const Key('price_radar_best_price_card')),
          matching: find.textContaining('/kg', findRichText: true),
        ),
        findsOneWidget,
      );

      // Reabrir y quitar ajuste (modo automatico)
      await tester.tap(find.byKey(const Key('price_radar_measure_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('radar_measure_clear_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Medida ▾'), findsOneWidget);
      expect(find.text('Ajustada'), findsNothing);
    });

    testWidgets('RADAR-02: producto 100% pesado con prefijo KG muestra /kg incluso en Menor precio', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tomateEntries = [
        PriceRadarEntry(
          gastoId: 301,
          descripcion: 'KG Tomate',
          descripcionNorm: 'tomate',
          baseKey: 'tomate',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          fecha: '2026-12-21',
          ageDays: 1,
          cantidad: 0.85,
          unitPriceUsd: 1.80,
          measure: PriceRadarEngine.parsePackageMeasure('KG Tomate'),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: PriceRadarScreen(
            currentDate: DateTime(2026, 12, 22),
            initialProductBaseKey: 'tomate',
            entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => tomateEntries,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tocar Menor precio y verificar que sigue mostrando /kg (nunca /ud)
      await tester.tap(find.byKey(const Key('price_radar_sort_lowestPrice')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const Key('price_radar_best_price_card')),
          matching: find.textContaining('/kg', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('price_radar_best_price_card')),
          matching: find.textContaining('/ud', findRichText: true),
        ),
        findsNothing,
      );
    });

    testWidgets('ventana Todo carga bajo demanda con cache, muestra Ultima referencia y rescata busqueda', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final recentEntries = _sampleEntries();
      final oldEntries = [
        ...recentEntries,
        PriceRadarEntry(
          gastoId: 501,
          descripcion: 'Detergente Liquido 2L',
          descripcionNorm: 'detergente liquido 2l',
          baseKey: 'detergente liquido',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          fecha: '2026-04-26',
          ageDays: 240,
          cantidad: 1.0,
          unitPriceUsd: 8.90,
          measure: PriceRadarEngine.parsePackageMeasure('Detergente Liquido 2L'),
        ),
        PriceRadarEntry(
          gastoId: 502,
          descripcion: 'Detergente Liquido 2L',
          descripcionNorm: 'detergente liquido 2l',
          baseKey: 'detergente liquido',
          comercio: 'Gama Plus',
          comercioNorm: 'gamaplus',
          fecha: '2025-11-07',
          ageDays: 410,
          cantidad: 1.0,
          unitPriceUsd: 7.20,
          measure: PriceRadarEngine.parsePackageMeasure('Detergente Liquido 2L'),
        ),
      ];

      final calledWindows = <int>[];

      await tester.pumpWidget(
        MaterialApp(
          home: PriceRadarScreen(
            currentDate: DateTime(2026, 12, 22),
            entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async {
              calledWindows.add(diasVentana);
              return diasVentana <= PriceRadarEngine.allTimeWindowDays
                  ? oldEntries
                  : recentEntries;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo cargo 60 d inicialmente y sin overflow en 360 dp
      expect(calledWindows, [60]);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('price_radar_window_toggle')), findsOneWidget);

      // Buscar producto antiguo en 60 d -> boton de rescate "Buscar en todo el historial"
      await tester.enterText(
        find.byKey(const Key('price_radar_search_field')),
        'detergente',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('price_radar_empty_search_expand_all')), findsOneWidget);

      await tester.tap(find.byKey(const Key('price_radar_empty_search_expand_all')));
      await tester.pumpAndSettle();

      // Cargo Todo bajo demanda (diasVentana == 0) y ahora aparece el producto
      expect(calledWindows, [60, 0]);
      expect(find.byKey(const ValueKey('radar_freq_detergente liquido')), findsOneWidget);
      expect(find.text('Ref. vieja'), findsOneWidget);
      expect(find.textContaining('Hace 8 meses', findRichText: true), findsOneWidget);

      // Abrir detalle del producto antiguo (> 60 d): Ultima referencia sin estrella ni ▲
      await tester.tap(find.byKey(const ValueKey('radar_freq_detergente liquido')));
      await tester.pumpAndSettle();

      expect(find.text('Última referencia'), findsOneWidget);
      expect(find.text('★ Mejor precio registrado'), findsNothing);
      expect(find.text('Más reciente'), findsOneWidget);
      expect(find.text('Mejor precio'), findsNothing);
      expect(find.textContaining('▲'), findsNothing);
      expect(find.textContaining('Hace 1 año'), findsOneWidget);

      // Volver al tablero, limpiar busqueda y verificar cache de Todo (no vuelve a consultar)
      await tester.tap(find.byKey(const Key('price_radar_back_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_clear_search')));
      await tester.pumpAndSettle();
      expect(find.text('TODO TU HISTORIAL'), findsOneWidget);

      await tester.tap(find.byKey(const Key('price_radar_window_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_window_60d')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_window_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('price_radar_window_all')));
      await tester.pumpAndSettle();
      expect(calledWindows, [60, 0]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('boton atras Android desde detalle vuelve al tablero del Radar y no salta a Mas', (tester) async {
      final radarKey = GlobalKey<PriceRadarScreenState>();
      int exitedToMoreCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              if (radarKey.currentState?.handleBackPress() ?? false) {
                return;
              }
              exitedToMoreCount++;
            },
            child: PriceRadarScreen(
              key: radarKey,
              currentDate: DateTime(2026, 12, 22),
              onBack: () => exitedToMoreCount++,
              entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async =>
                  _sampleEntries(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir detalle de Harina PAN
      await tester.tap(find.byKey(const ValueKey('radar_freq_harina pan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('price_radar_detail_list')), findsOneWidget);

      // 1er Back de Android: debe volver al tablero del Radar (exitedToMoreCount sigue en 0)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('price_radar_board_list')), findsOneWidget);
      expect(find.byKey(const Key('price_radar_detail_list')), findsNothing);
      expect(exitedToMoreCount, 0);

      // 2do Back de Android estando en el tablero: ahora si sale a Mas
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exitedToMoreCount, 1);
    });
  });
}
