import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/core/constants/app_constants.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/ui/widgets/expense_card.dart';

void main() {
  group('AppConstants.getCategoryIcon Canonical Tests', () {
    test('returns canonical icons for all standard categories', () {
      expect(AppConstants.getCategoryIcon('Alimentación'), Icons.restaurant);
      expect(AppConstants.getCategoryIcon('Educación'), Icons.school_outlined);
      expect(AppConstants.getCategoryIcon('Salud'), Icons.favorite_border);
      expect(AppConstants.getCategoryIcon('Hogar'), Icons.home_outlined);
      expect(AppConstants.getCategoryIcon('Higiene'), Icons.clean_hands_outlined);
      expect(AppConstants.getCategoryIcon('Servicios'), Icons.bolt);
      expect(AppConstants.getCategoryIcon('Transporte'), Icons.directions_car_outlined);
      expect(AppConstants.getCategoryIcon('Otros'), Icons.more_horiz);
    });

    test('normalizes synonyms to canonical icons', () {
      expect(AppConstants.getCategoryIcon('alimentos'), Icons.restaurant);
      expect(AppConstants.getCategoryIcon('aseo'), Icons.clean_hands_outlined);
      expect(AppConstants.getCategoryIcon('farmacia'), Icons.favorite_border);
      expect(AppConstants.getCategoryIcon('casa'), Icons.home_outlined);
      expect(AppConstants.getCategoryIcon('gasolina'), Icons.directions_car_outlined);
    });
  });

  group('ExpenseCard Widget Tests (UX-07 & Refinements)', () {
    final baseGastoConItems = GastoModel(
      id: 1,
      uuid: 'test-uuid-plaza-1',
      comercio: 'AUTOMERCADO PLAZA',
      fecha: '2026-10-14',
      moneda: 'USD',
      totalOriginal: 2500, // $25.00
      totalUsd: 2500,
      tasaCambio: 45.0,
      categoria: 'Alimentación',
      creadoEn: '2026-10-14T10:00:00',
      items: [
        ItemGastoModel(descripcion: 'Arroz (G)', cantidad: 2.0, precioUnitario: 150, total: 300, categoria: 'Alimentación'),
        ItemGastoModel(descripcion: 'Jabón', cantidad: 1.0, precioUnitario: 200, total: 200, categoria: 'Higiene'),
        ItemGastoModel(descripcion: 'Leche', cantidad: 2.0, precioUnitario: 250, total: 500, categoria: 'Alimentación'),
        ItemGastoModel(descripcion: 'Pan', cantidad: 1.0, precioUnitario: 100, total: 100, categoria: 'Alimentación'),
        ItemGastoModel(descripcion: 'Café (E)', cantidad: 1.0, precioUnitario: 400, total: 400, categoria: 'Alimentación'),
        ItemGastoModel(descripcion: 'Pasta', cantidad: 2.0, precioUnitario: 200, total: 400, categoria: 'Alimentación'),
      ],
    );

    testWidgets('compact mode (showDirectItemBreakdown=false) hides breakdown initially and shows item count in subtitle', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: baseGastoConItems,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Normalizes to Title Case
      expect(find.text('Automercado Plaza'), findsOneWidget);
      expect(find.textContaining('6 artículos'), findsOneWidget);
      // Items not visible initially in compact mode
      expect(find.text('2x Arroz'), findsNothing);

      // Tap header to expand
      await tester.tap(find.text('Automercado Plaza'));
      await tester.pumpAndSettle();

      // Now items are visible
      expect(find.text('2x Arroz'), findsOneWidget);
    });

    testWidgets('direct breakdown mode (showDirectItemBreakdown=true) displays top 4 items, cleans (G) suffixes and shows unit price', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: baseGastoConItems,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title Case applied
      expect(find.text('Automercado Plaza'), findsOneWidget);

      // Fiscal suffix (G) is cleaned from 'Arroz (G)' -> '2x Arroz'
      expect(find.text('2x Arroz'), findsOneWidget);
      expect(find.textContaining('Arroz (G)'), findsNothing);

      // Unit price subtitle shown for multi-quantity item with primary and secondary equivalent
      expect(find.textContaining('2x a \$ 1,50 (Bs. 67,50) c/u'), findsOneWidget);

      expect(find.text('1x Jabón'), findsOneWidget);
      expect(find.text('2x Leche'), findsOneWidget);
      expect(find.text('1x Pan'), findsOneWidget);

      // Item 5 is hidden behind expander
      expect(find.text('1x Café'), findsNothing);

      // Expander button visible
      expect(find.text('Ver 2 artículos más'), findsOneWidget);

      // Tap expander button
      await tester.tap(find.text('Ver 2 artículos más'));
      await tester.pumpAndSettle();

      // Fiscal suffix (E) is cleaned from 'Café (E)' -> '1x Café'
      expect(find.text('1x Café'), findsOneWidget);
      expect(find.text('2x Pasta'), findsOneWidget);
      expect(find.text('Ver menos'), findsOneWidget);

      // Tap collapse
      await tester.tap(find.text('Ver menos'));
      await tester.pumpAndSettle();

      expect(find.text('1x Café'), findsNothing);
      expect(find.text('Ver 2 artículos más'), findsOneWidget);
    });

    testWidgets('single item purchase shows item row with category icon, quantity and price consistently', (tester) async {
      final singleItemGasto = GastoModel(
        id: 2,
        uuid: 'test-uuid-farmatodo-1',
        comercio: 'FARMATODO SAAS C.A.',
        fecha: '2026-10-14',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
        tasaCambio: 45.0,
        categoria: 'Salud',
        creadoEn: '2026-10-14T11:00:00',
        items: [
          ItemGastoModel(descripcion: 'Acetaminofén (G)', cantidad: 1.0, precioUnitario: 500, total: 500, categoria: 'Salud'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: singleItemGasto,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title Case preserves C.A.
      expect(find.text('Farmatodo Saas C.A.'), findsOneWidget);
      // Header subtitle displays item count and rate
      expect(find.textContaining('1 artículo • Tasa 45,00'), findsOneWidget);
      // Divider and item row are present
      expect(find.byType(Divider), findsOneWidget);
      expect(find.text('1x Acetaminofén'), findsOneWidget);
      // Category mini-icon is present
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
    });

    testWidgets('compact mode allows expanding 1-item purchase on tap', (tester) async {
      final singleItemGasto = GastoModel(
        id: 2,
        uuid: 'test-uuid-farmatodo-compact',
        comercio: 'FARMATODO SAAS C.A.',
        fecha: '2026-10-14',
        moneda: 'USD',
        totalOriginal: 500,
        totalUsd: 500,
        tasaCambio: 45.0,
        categoria: 'Salud',
        creadoEn: '2026-10-14T11:00:00',
        items: [
          ItemGastoModel(descripcion: 'Acetaminofén', cantidad: 1.0, precioUnitario: 500, total: 500, categoria: 'Salud'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: singleItemGasto,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially collapsed in compact mode
      expect(find.text('1x Acetaminofén'), findsNothing);

      // Tap card to expand
      await tester.tap(find.text('Farmatodo Saas C.A.'));
      await tester.pumpAndSettle();

      // Now item is visible
      expect(find.text('1x Acetaminofén'), findsOneWidget);
    });

    testWidgets('proportional currency calculation aligns EUR expense items with USD header', (tester) async {
      // 7.00 EUR totalOriginal, 7.84 USD totalUsd (tasa 45)
      final eurGasto = GastoModel(
        id: 3,
        uuid: 'test-uuid-eur-1',
        comercio: 'Pescadería',
        fecha: '2026-10-14',
        moneda: 'EUR',
        totalOriginal: 700, // 7.00 EUR
        totalUsd: 784, // $7.84 USD
        tasaCambio: 45.0,
        categoria: 'Alimentación',
        creadoEn: '2026-10-14T12:00:00',
        items: [
          ItemGastoModel(descripcion: 'Camarones', cantidad: 1.0, precioUnitario: 700, total: 700, categoria: 'Alimentación'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: eurGasto,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: true,
              monedaPrincipal: 'USD',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both card header and item row display $ 7,84 proportionally
      expect(find.text(r'$ 7,84'), findsNWidgets(2));
      // Secondary equivalent in Bolívares is also shown in header and item row
      expect(find.text('Bs. 352,80'), findsNWidgets(2));
    });

    testWidgets('bimonetary item breakdown shows primary in VES and secondary in USD when lens is VES', (tester) async {
      final vesGasto = GastoModel(
        id: 4,
        uuid: 'test-uuid-ves-bimonetary',
        comercio: 'Panadería Central',
        fecha: '2026-10-14',
        moneda: 'VES',
        totalOriginal: 9000, // Bs. 90,00
        totalUsd: 200, // $2.00
        tasaCambio: 45.0,
        categoria: 'Alimentación',
        creadoEn: '2026-10-14T12:00:00',
        items: [
          ItemGastoModel(descripcion: 'Canilla', cantidad: 2.0, precioUnitario: 4500, total: 9000, categoria: 'Alimentación'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: vesGasto,
              onDelete: () {},
              onEdit: () {},
              showDirectItemBreakdown: true,
              monedaPrincipal: 'VES',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Primary in VES: header and item row both show Bs. 90,00
      expect(find.text('Bs. 90,00'), findsNWidgets(2));
      // Secondary in USD: header and item row both show $ 2,00
      expect(find.text(r'$ 2,00'), findsNWidgets(2));
      // Unit subtitle shows primary in Bs and secondary in USD
      expect(find.textContaining('2x a Bs. 45,00 (\$ 1,00) c/u'), findsOneWidget);
    });

    testWidgets('highlights and underlines matching item and store name when searchQuery is provided', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ExpenseCard(
                gasto: baseGastoConItems,
                onDelete: () {},
                onEdit: () {},
                showDirectItemBreakdown: true,
                initiallyExpanded: true,
                searchQuery: 'cafe',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // El ítem 5 ('1x Café') debe ser visible y resaltado aunque haya más de 4 ítems
      expect(find.text('1x Café'), findsOneWidget);

      final highlightedText = tester.widget<Text>(find.text('1x Café'));
      final rootSpan = highlightedText.textSpan as TextSpan;
      final children = rootSpan.children!.cast<TextSpan>();

      final matchSpan = children.firstWhere((s) => s.text == 'Café');
      expect(matchSpan.style?.backgroundColor, AppColors.primaryLight);
      expect(matchSpan.style?.color, AppColors.textPrimary);
      expect(matchSpan.style?.decoration, TextDecoration.underline);
      expect(matchSpan.style?.fontWeight, FontWeight.bold);

      // El prefijo '1x ' no debe estar resaltado
      final prefixSpan = children.firstWhere((s) => s.text == '1x ');
      expect(prefixSpan.style?.backgroundColor, isNull);
    });

    testWidgets('does not highlight quantity prefix when searchQuery is numeric', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ExpenseCard(
                gasto: baseGastoConItems,
                onDelete: () {},
                onEdit: () {},
                showDirectItemBreakdown: true,
                initiallyExpanded: true,
                searchQuery: '1',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // '1x Jabón' tiene '1x ' como prefijo, pero 'Jabón' no contiene '1', así que no usa TextSpan resaltado
      final jabonText = tester.widget<Text>(find.text('1x Jabón'));
      expect(jabonText.textSpan, isNull);
    });

    testWidgets('all-unpriced purchase with Otros artículos hides 0.00/c/u and shows clean note', (tester) async {
      final unpricedGasto = GastoModel(
        id: 10,
        uuid: 'test-uuid-la-colonial',
        comercio: 'La Colonial',
        fecha: '2026-12-09',
        moneda: 'USD',
        totalOriginal: 2240,
        totalUsd: 2240,
        tasaCambio: 937.35,
        categoria: 'Alimentación',
        creadoEn: '2026-12-09T11:30:00',
        items: [
          ItemGastoModel(descripcion: 'Tomate', cantidad: 1.0, precioUnitario: 0, total: 0, categoria: 'Alimentación'),
          ItemGastoModel(descripcion: 'Naranjas', cantidad: 3.0, precioUnitario: 0, total: 0, categoria: 'Alimentación'),
          ItemGastoModel(descripcion: 'Otros artículos', cantidad: 1.0, precioUnitario: 0, total: 0, categoria: 'Alimentación'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ExpenseCard(
                gasto: unpricedGasto,
                onDelete: () {},
                onEdit: () {},
                showDirectItemBreakdown: false,
                initiallyExpanded: true,
                monedaPrincipal: 'USD',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Contador de cabecera: 2 artículos nombrados + otros
      expect(find.textContaining('2 artículos + otros'), findsOneWidget);
      // Nota superior única
      expect(find.text('Solo se registró el total general'), findsOneWidget);
      // No muestra $ 0,00 ni c/u ni "Sin precio" repetido por fila
      expect(find.text(r'$ 0,00'), findsNothing);
      expect(find.textContaining('c/u'), findsNothing);
      expect(find.text('Sin precio'), findsNothing);
      // Marcador "Otros artículos" sin prefijo 1x y con ícono neutro
      expect(find.text('Otros artículos'), findsOneWidget);
      expect(find.text('1x Otros artículos'), findsNothing);
      expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
    });

    testWidgets('mixed priced and unpriced purchase shows Sin precio only on unpriced rows', (tester) async {
      final mixedGasto = GastoModel(
        id: 11,
        uuid: 'test-uuid-mixed',
        comercio: 'Automercado Luz',
        fecha: '2026-12-10',
        moneda: 'USD',
        totalOriginal: 1500,
        totalUsd: 1500,
        tasaCambio: 937.35,
        categoria: 'Alimentación',
        creadoEn: '2026-12-10T10:00:00',
        items: [
          ItemGastoModel(descripcion: 'Harina P.A.N.', cantidad: 2.0, precioUnitario: 140, total: 280, categoria: 'Alimentación'),
          ItemGastoModel(descripcion: 'Naranjas', cantidad: 3.0, precioUnitario: 0, total: 0, categoria: 'Alimentación'),
          ItemGastoModel(descripcion: 'Otros artículos', cantidad: 1.0, precioUnitario: 0, total: 0, categoria: 'Alimentación'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ExpenseCard(
                gasto: mixedGasto,
                onDelete: () {},
                onEdit: () {},
                showDirectItemBreakdown: true,
                initiallyExpanded: true,
                monedaPrincipal: 'USD',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Algunos artículos sin precio individual'), findsOneWidget);
      expect(find.text(r'$ 2,80'), findsOneWidget);
      expect(find.textContaining('2x a \$ 1,40'), findsOneWidget);
      expect(find.text('Sin precio'), findsNWidgets(2));
      expect(find.text(r'$ 0,00'), findsNothing);
    });
  });
}
