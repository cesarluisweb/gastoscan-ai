import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/models/shopping_item_model.dart';
import '../data/repositories/shopping_list_repository.dart';

/// Proveedor de estado para la lista de compras local.
class ShoppingListProvider extends ChangeNotifier {
  final ShoppingListRepository _repository;

  List<ShoppingItemModel> _items = [];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _errorMessage;
  int _revision = 0;
  bool _disposed = false;

  ShoppingListProvider({
    ShoppingListRepository? repository,
    bool autoLoad = true,
  }) : _repository = repository ?? ShoppingListRepository() {
    if (autoLoad) {
      unawaited(loadItems());
    }
  }

  List<ShoppingItemModel> get items => List.unmodifiable(_items);
  int get pendingCount => _items.where((it) => it.isPurchased == 0).length;
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    _safeNotify();
  }

  Future<void> loadItems() async {
    if (_disposed) return;
    final int myRevision = ++_revision;
    _isLoading = true;

    try {
      final fetched = await _repository.getAll();
      if (_disposed || myRevision != _revision) return;
      _items = fetched;
      _errorMessage = null;
      _hasLoaded = true;
    } catch (e) {
      if (_disposed || myRevision != _revision) return;
      debugPrint('ShoppingListProvider: Error cargando lista de compras: $e');
      _errorMessage = 'No se pudo cargar tu lista de compras.';
    } finally {
      if (!_disposed && myRevision == _revision) {
        _isLoading = false;
        _safeNotify();
      }
    }
  }

  Future<bool> addItem(String rawName) async {
    final text = rawName.trim();
    if (text.isEmpty) return false;

    try {
      final newItem = ShoppingItemModel(
        name: text,
        createdAt: DateTime.now().toIso8601String(),
      );
      await _repository.insert(newItem);
      await loadItems();
      return true;
    } catch (e) {
      debugPrint('ShoppingListProvider: Error agregando artículo: $e');
      _errorMessage = 'No se pudo agregar el artículo.';
      _safeNotify();
      return false;
    }
  }

  Future<bool> restoreItem(ShoppingItemModel item) async {
    try {
      await _repository.insert(
        ShoppingItemModel(
          name: item.name,
          isPurchased: item.isPurchased,
          createdAt: DateTime.now().toIso8601String(),
        ),
      );
      await loadItems();
      return true;
    } catch (e) {
      debugPrint('ShoppingListProvider: Error restaurando artículo: $e');
      _errorMessage = 'No se pudo restaurar el artículo.';
      _safeNotify();
      return false;
    }
  }

  Future<bool> toggleItem(ShoppingItemModel item) async {
    final id = item.id;
    if (id == null) return false;

    try {
      await _repository.updateStatus(id, item.isPurchased == 0);
      await loadItems();
      return true;
    } catch (e) {
      debugPrint('ShoppingListProvider: Error actualizando estado: $e');
      _errorMessage = 'No se pudo actualizar el artículo.';
      _safeNotify();
      return false;
    }
  }

  Future<bool> deleteItem(ShoppingItemModel item) async {
    final id = item.id;
    if (id == null) return false;

    try {
      await _repository.delete(id);
      await loadItems();
      return true;
    } catch (e) {
      debugPrint('ShoppingListProvider: Error eliminando artículo: $e');
      _errorMessage = 'No se pudo eliminar el artículo.';
      _safeNotify();
      return false;
    }
  }

  Future<List<String>> addItemsByNames(List<dynamic> rawNames) async {
    final List<String> agregados = [];
    for (final n in rawNames) {
      final nombreStr = n.toString().trim();
      if (nombreStr.isEmpty) continue;
      await _repository.insert(
        ShoppingItemModel(
          name: nombreStr,
          createdAt: DateTime.now().toIso8601String(),
        ),
      );
      agregados.add(nombreStr);
    }
    if (agregados.isNotEmpty) {
      await loadItems();
    }
    return agregados;
  }

  Future<String?> renameItemByMatch(String currentName, String newName) async {
    final target = currentName.trim().toLowerCase();
    final nuevoNombre = newName.trim();
    if (target.isEmpty || nuevoNombre.isEmpty) return null;

    final allItems = await _repository.getAll();
    ShoppingItemModel? match;
    for (final item in allItems) {
      final iname = item.name.toLowerCase();
      if (iname == target || iname.contains(target) || target.contains(iname)) {
        match = item;
        break;
      }
    }
    if (match == null || match.id == null) return null;

    await _repository.updateName(match.id!, nuevoNombre);
    await loadItems();
    return match.name;
  }

  Future<List<String>> deleteItemsByNames(List<dynamic> rawNames) async {
    final allItems = await _repository.getAll();
    final List<String> eliminados = [];
    for (final n in rawNames) {
      final target = n.toString().trim().toLowerCase();
      if (target.isEmpty) continue;
      for (final item in allItems) {
        final iname = item.name.toLowerCase();
        if (iname == target || iname.contains(target) || target.contains(iname)) {
          if (item.id != null && !eliminados.contains(item.name)) {
            await _repository.delete(item.id!);
            eliminados.add(item.name);
            break;
          }
        }
      }
    }
    if (eliminados.isNotEmpty) {
      await loadItems();
    }
    return eliminados;
  }

  Future<List<String>> setItemsPurchasedByNames(
    List<dynamic> rawNames,
    bool purchased,
  ) async {
    final allItems = await _repository.getAll();
    final List<String> modificados = [];
    for (final n in rawNames) {
      final target = n.toString().trim().toLowerCase();
      if (target.isEmpty) continue;
      for (final item in allItems) {
        final iname = item.name.toLowerCase();
        if (iname == target || iname.contains(target) || target.contains(iname)) {
          if (item.id != null && !modificados.contains(item.name)) {
            await _repository.updateStatus(item.id!, purchased);
            modificados.add(item.name);
            break;
          }
        }
      }
    }
    if (modificados.isNotEmpty) {
      await loadItems();
    }
    return modificados;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
