import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:gastoscan_ai/ui/screens/review_price_list_screen.dart';

void main() {
  PriceListExtractionResult buildSampleExtraction() {
    return const PriceListExtractionResult(
      comercioSugerido: 'Carniceria El Llano',
      monedaPredominante: 'USD',
      preciosIncluyenIva: true,
      items: [
        PriceListDraftItem(
          descripcion: 'Pollo entero',
          precio: 3.80,
          moneda: 'USD',
          unidad: '1 kg',
        ),
        PriceListDraftItem(
          descripcion: 'Queso blanco duro',
          precio: 540.00,
          moneda: 'VES',
          unidad: '1 kg',
        ),
      ],
    );
  }

  testWidgets('ReviewPriceListScreen calcula USD BCV, aplica +16% IVA, edita y guarda seleccion',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    List<RadarObservationModel>? savedBatch;

    await tester.pumpWidget(
      MaterialApp(
        home: ReviewPriceListScreen(
          extraction: buildSampleExtraction(),
          bcvRate: 86.40,
          currentDate: DateTime(2026, 12, 29),
          frequentCommercesLoader: () async => const [
            'Carniceria El Llano',
            'Automercado Plaza',
          ],
          onSaveBatch: (obs) async {
            savedBatch = obs;
            return obs.length;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verifica conversion VES -> USD (540 / 86.40 = $6.25) y contador inicial
    expect(find.text('\$3.80'), findsOneWidget);
    expect(find.text('\$6.25'), findsOneWidget);
    expect(find.text('Guardar 2 precios en Radar'), findsOneWidget);

    // Activar +16% IVA: 3.80 * 1.16 = $4.41
    await tester.tap(find.byKey(const Key('price_list_iva_extra')));
    await tester.pumpAndSettle();
    expect(find.text('\$4.41'), findsOneWidget);

    // Volver a Precio final
    await tester.tap(find.byKey(const Key('price_list_iva_included')));
    await tester.pumpAndSettle();
    expect(find.text('\$3.80'), findsOneWidget);

    // Editar primer articulo
    await tester.tap(find.byKey(const ValueKey('price_list_row_0')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('price_list_edit_price_field')),
      '4.00',
    );
    await tester.tap(find.byKey(const Key('price_list_edit_apply_btn')));
    await tester.pumpAndSettle();
    expect(find.text('\$4.00'), findsOneWidget);

    // Desmarcar segundo articulo
    await tester.tap(find.byKey(const ValueKey('price_list_check_1')));
    await tester.pumpAndSettle();
    expect(find.text('Guardar 1 precio en Radar'), findsOneWidget);

    // Guardar
    await tester.tap(find.byKey(const Key('price_list_save_btn')));
    await tester.pumpAndSettle();

    expect(savedBatch, isNotNull);
    expect(savedBatch, hasLength(1));
    expect(savedBatch!.single.descripcion, equals('Pollo entero'));
    expect(savedBatch!.single.precioUsd, closeTo(4.00, 0.001));
    expect(savedBatch!.single.comercio, equals('Carniceria El Llano'));
  });

  testWidgets('ReviewPriceListScreen exige comercio antes de guardar', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool saveCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: ReviewPriceListScreen(
          extraction: const PriceListExtractionResult(
            comercioSugerido: '',
            items: [
              PriceListDraftItem(
                descripcion: 'Pollo entero',
                precio: 3.80,
                moneda: 'USD',
              ),
            ],
          ),
          bcvRate: 86.40,
          currentDate: DateTime(2026, 12, 29),
          frequentCommercesLoader: () async => const [],
          onSaveBatch: (obs) async {
            saveCalled = true;
            return obs.length;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('price_list_save_btn')));
    await tester.pumpAndSettle();

    expect(saveCalled, isFalse);
    expect(find.text('Indica el nombre del comercio para guardar.'), findsOneWidget);
  });

  testWidgets('ReviewPriceListScreen permite agregar articulo manual desde lista vacia',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    List<RadarObservationModel>? savedBatch;

    await tester.pumpWidget(
      MaterialApp(
        home: ReviewPriceListScreen(
          extraction: const PriceListExtractionResult(items: []),
          bcvRate: 86.40,
          currentDate: DateTime(2026, 12, 30),
          frequentCommercesLoader: () async => const ['Bodegon La Esquina'],
          onSaveBatch: (obs) async {
            savedBatch = obs;
            return obs.length;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('price_list_attach_photo_btn')), findsOneWidget);
    expect(find.byKey(const Key('price_list_date_btn')), findsOneWidget);

    // Elegir comercio frecuente y agregar articulo manual
    await tester.enterText(
      find.byKey(const Key('price_list_commerce_field')),
      'Bodegon La Esquina',
    );
    await tester.tap(find.byKey(const Key('price_list_add_item_btn')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('price_list_edit_name_field')),
      'Huevos 30 ud',
    );
    await tester.enterText(
      find.byKey(const Key('price_list_edit_price_field')),
      '4.20',
    );
    await tester.tap(find.byKey(const Key('price_list_edit_apply_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('price_list_save_btn')));
    await tester.pumpAndSettle();

    expect(savedBatch, isNotNull);
    expect(savedBatch, hasLength(1));
    expect(savedBatch!.single.descripcion, equals('Huevos 30 ud'));
    expect(savedBatch!.single.listaId, isNotNull);
  });

  testWidgets('ReviewPriceListScreen pide confirmacion al presionar atras con articulos sin guardar',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: ReviewPriceListScreen(
          extraction: buildSampleExtraction(),
          bcvRate: 86.40,
          currentDate: DateTime(2026, 12, 31),
          frequentCommercesLoader: () async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('price_list_back_btn')));
    await tester.pumpAndSettle();

    expect(find.text('¿Guardar como borrador?'), findsOneWidget);
    expect(find.byKey(const Key('price_list_back_continue_btn')), findsOneWidget);
    expect(find.byKey(const Key('price_list_back_discard_btn')), findsOneWidget);
  });
}
