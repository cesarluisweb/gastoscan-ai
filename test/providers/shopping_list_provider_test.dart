import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/shopping_item_model.dart';
import 'package:gastoscan_ai/data/repositories/shopping_list_repository.dart';
import 'package:gastoscan_ai/providers/shopping_list_provider.dart';

class _FakeShoppingListRepository extends ShoppingListRepository {
  final List<ShoppingItemModel> items = [];
  int _nextId = 1;
  bool throwOnGetAll = false;
  bool throwOnInsert = false;

  @override
  Future<List<ShoppingItemModel>> getAll() async {
    if (throwOnGetAll) throw Exception('getAll failed');
    return List.of(items);
  }

  @override
  Future<int> insert(ShoppingItemModel item) async {
    if (throwOnInsert) throw Exception('insert failed');
    final id = item.id ?? _nextId++;
    items.add(item.copyWith(id: id));
    return id;
  }

  @override
  Future<void> updateStatus(int id, bool isPurchased, {int? gastoId}) async {
    final idx = items.indexWhere((it) => it.id == id);
    if (idx != -1) {
      items[idx] = items[idx].copyWith(isPurchased: isPurchased ? 1 : 0);
    }
  }

  @override
  Future<void> updateName(int id, String newName) async {
    final idx = items.indexWhere((it) => it.id == id);
    if (idx != -1) {
      items[idx] = items[idx].copyWith(name: newName);
    }
  }

  @override
  Future<void> delete(int id) async {
    items.removeWhere((it) => it.id == id);
  }
}

void main() {
  late _FakeShoppingListRepository repo;
  late ShoppingListProvider provider;

  setUp(() {
    repo = _FakeShoppingListRepository();
    provider = ShoppingListProvider(repository: repo, autoLoad: false);
  });

  tearDown(() {
    provider.dispose();
  });

  test('addItem trims input, ignores blank, and updates pendingCount', () async {
    expect(await provider.addItem('   '), isFalse);
    expect(provider.items, isEmpty);

    expect(await provider.addItem('  Leche  '), isTrue);
    expect(provider.items.length, 1);
    expect(provider.items.first.name, 'Leche');
    expect(provider.pendingCount, 1);
  });

  test('toggleItem, deleteItem and restoreItem update state properly', () async {
    await provider.addItem('Café');
    final item = provider.items.first;

    expect(await provider.toggleItem(item), isTrue);
    expect(provider.items.first.isPurchased, 1);
    expect(provider.pendingCount, 0);

    expect(await provider.deleteItem(provider.items.first), isTrue);
    expect(provider.items, isEmpty);

    expect(await provider.restoreItem(item), isTrue);
    expect(provider.items.length, 1);
    expect(provider.items.first.name, 'Café');
  });

  test('chat helpers add, rename, mark and delete by name match', () async {
    final added = await provider.addItemsByNames(['Harina Pan', '  ', 'Queso']);
    expect(added, ['Harina Pan', 'Queso']);
    expect(provider.items.length, 2);

    final renamedFrom = await provider.renameItemByMatch('harina', 'Harina de maíz');
    expect(renamedFrom, 'Harina Pan');
    expect(provider.items.any((it) => it.name == 'Harina de maíz'), isTrue);

    final marked = await provider.setItemsPurchasedByNames(['queso'], true);
    expect(marked, ['Queso']);
    expect(provider.pendingCount, 1);

    final deleted = await provider.deleteItemsByNames(['harina de maíz']);
    expect(deleted, ['Harina de maíz']);
    expect(provider.items.length, 1);
  });

  test('loadItems and addItem surface friendly error messages', () async {
    repo.throwOnGetAll = true;
    await provider.loadItems();
    expect(provider.errorMessage, 'No se pudo cargar tu lista de compras.');
    expect(provider.hasLoaded, isFalse);

    repo.throwOnGetAll = false;
    repo.throwOnInsert = true;
    expect(await provider.addItem('Pan'), isFalse);
    expect(provider.errorMessage, 'No se pudo agregar el artículo.');

    provider.clearError();
    expect(provider.errorMessage, isNull);
  });
}
