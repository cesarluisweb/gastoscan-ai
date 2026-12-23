import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/shopping_item_model.dart';
import 'package:gastoscan_ai/data/repositories/shopping_list_repository.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_engine.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:gastoscan_ai/providers/shopping_list_provider.dart';
import 'package:gastoscan_ai/ui/screens/shopping_list_screen.dart';
import 'package:gastoscan_ai/ui/widgets/price_radar_highlights_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryShoppingRepo extends ShoppingListRepository {
  final List<ShoppingItemModel> _items;
  int _nextId = 100;

  _InMemoryShoppingRepo(List<ShoppingItemModel> initial)
      : _items = List<ShoppingItemModel>.from(initial);

  @override
  Future<List<ShoppingItemModel>> getAll() async =>
      List<ShoppingItemModel>.from(_items);

  @override
  Future<int> insert(ShoppingItemModel item) async {
    final id = item.id ?? _nextId++;
    _items.add(
      ShoppingItemModel(
        id: id,
        name: item.name,
        isPurchased: item.isPurchased,
        createdAt: item.createdAt,
      ),
    );
    return id;
  }

  @override
  Future<void> updateStatus(int id, bool isPurchased, {int? gastoId}) async {
    final idx = _items.indexWhere((i) => i.id == id);
    if (idx == -1) return;
    final old = _items[idx];
    _items[idx] = ShoppingItemModel(
      id: old.id,
      name: old.name,
      isPurchased: isPurchased ? 1 : 0,
      createdAt: old.createdAt,
    );
  }

  @override
  Future<void> updateName(int id, String newName) async {
    final idx = _items.indexWhere((i) => i.id == id);
    if (idx == -1) return;
    final old = _items[idx];
    _items[idx] = ShoppingItemModel(
      id: old.id,
      name: newName,
      isPurchased: old.isPurchased,
      createdAt: old.createdAt,
    );
  }

  @override
  Future<void> delete(int id) async {
    _items.removeWhere((i) => i.id == id);
  }

  @override
  Future<void> markAsPurchased(List<int> ids, int gastoId) async {
    for (final id in ids) {
      await updateStatus(id, true, gastoId: gastoId);
    }
  }
}

List<PriceRadarEntry> _radarFixture() {
  PriceRadarEntry make({
    required int gastoId,
    required String desc,
    required String commerce,
    required String commerceNorm,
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
      fecha: '2026-12-20',
      ageDays: ageDays,
      cantidad: 1.0,
      unitPriceUsd: unitPriceUsd,
      measure: PriceRadarEngine.parsePackageMeasure(desc),
    );
  }

  return [
    make(
      gastoId: 1,
      desc: 'Harina PAN 1kg',
      commerce: 'Excelsior Gama',
      commerceNorm: 'excelsiorgama',
      ageDays: 2,
      unitPriceUsd: 1.50,
    ),
    make(
      gastoId: 2,
      desc: 'Harina PAN 1kg',
      commerce: 'Automercado Plaza',
      commerceNorm: 'automercadoplaza',
      ageDays: 14,
      unitPriceUsd: 1.25,
    ),
  ];
}

void main() {
  group('RADAR-03: Integraciones de Radar de Precios', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('PriceRadarHighlightsCard muestra cambios, oculta en modo privacidad y abre Radar', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final entries = _radarFixture();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: PriceRadarHighlightsCard(
                currentDate: DateTime(2026, 12, 22),
                entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => entries,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('analysis_radar_highlights_card')), findsOneWidget);
      expect(find.text('Radar de Precios'), findsOneWidget);
      expect(find.byKey(const ValueKey('analysis_radar_item_harina pan')), findsOneWidget);
      expect(find.textContaining('\$1.25/kg'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tocar producto abre PriceRadarScreen en detalle
      await tester.tap(find.byKey(const ValueKey('analysis_radar_item_harina pan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('price_radar_best_price_card')), findsOneWidget);
    });

    testWidgets('PriceRadarHighlightsCard oculta montos con hideAmounts y se esconde sin datos', (tester) async {
      final entries = _radarFixture();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PriceRadarHighlightsCard(
              hideAmounts: true,
              currentDate: DateTime(2026, 12, 22),
              entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => entries,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('\$••••'), findsWidgets);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PriceRadarHighlightsCard(
              key: const Key('empty_radar_card'),
              currentDate: DateTime(2026, 12, 22),
              entriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('analysis_radar_highlights_card')), findsNothing);
    });

    testWidgets('ShoppingListScreen muestra referencia de mejor precio solo en items pendientes y abre Radar', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final repo = _InMemoryShoppingRepo([
        ShoppingItemModel(
          id: 1,
          name: 'Harina Pan',
          isPurchased: 0,
          createdAt: '2026-12-22',
        ),
        ShoppingItemModel(
          id: 2,
          name: 'Harina Pan',
          isPurchased: 1,
          createdAt: '2026-12-20',
        ),
        ShoppingItemModel(
          id: 3,
          name: 'Servilletas',
          isPurchased: 0,
          createdAt: '2026-12-22',
        ),
      ]);
      final provider = ShoppingListProvider(repository: repo, autoLoad: false);
      addTearDown(provider.dispose);
      final entries = _radarFixture();

      await tester.pumpWidget(
        MaterialApp(
          home: ShoppingListScreen(
            provider: provider,
            currentDate: DateTime(2026, 12, 22),
            radarEntriesLoader: ({required int diasVentana, DateTime? referenceDate}) async => entries,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo el item pendiente con coincidencia muestra referencia Radar
      expect(find.byKey(const ValueKey('shopping_item_radar_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('shopping_item_radar_2')), findsNothing);
      expect(find.byKey(const ValueKey('shopping_item_radar_3')), findsNothing);
      expect(find.textContaining('Automercado Plaza'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tocar la referencia abre PriceRadarScreen en Harina PAN
      await tester.tap(find.byKey(const ValueKey('shopping_item_radar_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('price_radar_best_price_card')), findsOneWidget);
    });
  });
}
