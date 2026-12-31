import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:gastoscan_ai/ui/screens/price_radar_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  PriceRadarEntry buildPurchaseEntry() {
    return const PriceRadarEntry(
      gastoId: 101,
      descripcion: 'Pollo entero 1kg',
      descripcionNorm: 'pollo entero 1kg',
      baseKey: 'pollo entero',
      comercio: 'Automercado Plaza',
      comercioNorm: 'automercado plaza',
      fecha: '2026-12-25',
      ageDays: 4,
      cantidad: 1.0,
      unitPriceUsd: 4.25,
      measure: ParsedPackageMeasure(
        kind: RadarUnitKind.mass,
        normalizedQuantity: 1.0,
        displayLabel: '1 kg',
      ),
      source: RadarEntrySource.purchase,
    );
  }

  PriceRadarEntry buildPriceListEntry() {
    return const PriceRadarEntry(
      gastoId: 0,
      descripcion: 'Pollo entero',
      descripcionNorm: 'pollo entero',
      baseKey: 'pollo entero',
      comercio: 'Carniceria El Llano',
      comercioNorm: 'carniceria el llano',
      fecha: '2026-12-29',
      ageDays: 0,
      cantidad: 1.0,
      unitPriceUsd: 3.80,
      measure: ParsedPackageMeasure(
        kind: RadarUnitKind.mass,
        normalizedQuantity: 1.0,
        displayLabel: '1 kg',
      ),
      source: RadarEntrySource.priceList,
      observacionId: 55,
    );
  }

  testWidgets('PriceRadarScreen muestra filtro Lista/Compra, badge Lista y permite borrar observacion',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    int? deletedObsId;
    var currentEntries = [buildPriceListEntry(), buildPurchaseEntry()];

    await tester.pumpWidget(
      MaterialApp(
        home: PriceRadarScreen(
          currentDate: DateTime(2026, 12, 29),
          entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async =>
              currentEntries,
          onDeleteObservation: (id) async {
            deletedObsId = id;
            currentEntries = currentEntries.where((e) => e.observacionId != id).toList();
            return 1;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Existe boton + Precios en AppBar y 2 desplegables a la izquierda (sin chips de busqueda)
    expect(find.byKey(const Key('price_radar_scan_list_btn')), findsOneWidget);
    expect(find.byKey(const Key('price_radar_filters_bar')), findsOneWidget);
    expect(find.byKey(const Key('price_radar_source_filter_row')), findsOneWidget);
    expect(find.byKey(const Key('price_radar_window_toggle')), findsOneWidget);
    expect(find.byKey(const Key('price_radar_quick_chips_row')), findsNothing);

    // Abrir desplegable de origen y elegir Listas (1)
    await tester.tap(find.byKey(const Key('price_radar_source_filter_row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('price_radar_source_priceLists')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('price_radar_lists_by_store')), findsOneWidget);
    await tester.tap(find.text('Carniceria El Llano'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('price_list_detail_search_field')), findsOneWidget);

    // Tocar producto dentro de la lista salta directo al comparador del Radar
    await tester.tap(find.text('Pollo entero'));
    await tester.pumpAndSettle();

    // Aparece badge Lista y texto Ver detalle
    expect(find.text('Lista'), findsWidgets);
    expect(find.text('Ver detalle ›'), findsOneWidget);

    // Tocar fila de lista abre hoja de observacion y permite eliminar
    await tester.tap(find.text('Ver detalle ›'));
    await tester.pumpAndSettle();

    expect(find.text('Lista de precios (no es un gasto)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('price_radar_delete_obs_btn')));
    await tester.pumpAndSettle();

    expect(deletedObsId, equals(55));
    expect(find.text('Precio eliminado del Radar.'), findsOneWidget);
  });

  testWidgets('PriceRadarScreen abre hoja Camara/Galeria y navega a ReviewPriceListScreen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: PriceRadarScreen(
          currentDate: DateTime(2026, 12, 29),
          entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async =>
              const [],
          priceListScanner: (source) async => const PriceListExtractionResult(
            comercioSugerido: 'Carniceria El Llano',
            items: [
              PriceListDraftItem(
                descripcion: 'Pollo entero',
                precio: 3.80,
                moneda: 'USD',
                unidad: '1 kg',
              ),
            ],
          ),
          onSavePriceListBatch: (obs) async => obs.length,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('price_radar_scan_list_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('price_radar_scan_gallery_opt')), findsOneWidget);
    await tester.tap(find.byKey(const Key('price_radar_scan_gallery_opt')));
    await tester.pumpAndSettle();

    // Llega a ReviewPriceListScreen
    expect(find.text('Revisar lista de precios'), findsOneWidget);
    await tester.tap(find.byKey(const Key('price_list_save_btn')));
    await tester.pumpAndSettle();

    expect(find.text('1 precio guardado en tu Radar.'), findsOneWidget);
  });
}
