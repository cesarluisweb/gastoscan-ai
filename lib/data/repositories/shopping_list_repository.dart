import '../datasources/local/database_helper.dart';
import '../models/shopping_item_model.dart';

/// Repositorio local para la lista de compras (`shopping_items`).
class ShoppingListRepository {
  final DatabaseHelper _dbHelper;

  ShoppingListRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<List<ShoppingItemModel>> getAll() {
    return _dbHelper.getAllShoppingItems();
  }

  Future<int> insert(ShoppingItemModel item) {
    return _dbHelper.insertShoppingItem(item);
  }

  Future<void> updateStatus(int id, bool isPurchased, {int? gastoId}) {
    return _dbHelper.updateShoppingItemStatus(id, isPurchased, gastoId: gastoId);
  }

  Future<void> updateName(int id, String newName) {
    return _dbHelper.updateShoppingItemName(id, newName);
  }

  Future<void> delete(int id) {
    return _dbHelper.deleteShoppingItem(id);
  }

  Future<void> markAsPurchased(List<int> ids, int gastoId) {
    return _dbHelper.markShoppingItemsAsPurchased(ids, gastoId);
  }
}
