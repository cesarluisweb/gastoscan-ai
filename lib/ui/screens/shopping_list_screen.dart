import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../data/models/shopping_item_model.dart';
import '../../providers/shopping_list_provider.dart';

class ShoppingListScreen extends StatefulWidget {
  final bool showBackButton;
  final VoidCallback? onBack;
  final ShoppingListProvider? provider;

  const ShoppingListScreen({
    Key? key,
    this.showBackButton = false,
    this.onBack,
    this.provider,
  }) : super(key: key);

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  ShoppingListProvider? _provider;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final resolved = widget.provider ?? Provider.of<ShoppingListProvider>(context, listen: false);
    if (!_initialized || _provider != resolved) {
      _provider = resolved;
      _initialized = true;
      unawaited(resolved.loadItems());
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  ShoppingListProvider get _listProvider => _provider!;

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.error,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _add() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    final ok = await _listProvider.addItem(text);
    if (!mounted) return;
    if (ok) {
      _ctrl.clear();
    } else if (_listProvider.errorMessage != null) {
      _showErrorSnackBar(_listProvider.errorMessage!);
    }
    _focusNode.requestFocus();
  }

  Future<void> _toggle(ShoppingItemModel item) async {
    final ok = await _listProvider.toggleItem(item);
    if (!mounted) return;
    if (!ok && _listProvider.errorMessage != null) {
      _showErrorSnackBar(_listProvider.errorMessage!);
    }
  }

  Future<void> _delete(ShoppingItemModel item) async {
    if (item.id == null) return;
    final ok = await _listProvider.deleteItem(item);
    if (!mounted) return;
    if (!ok) {
      if (_listProvider.errorMessage != null) {
        _showErrorSnackBar(_listProvider.errorMessage!);
      }
      return;
    }
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Expanded(
              child: Text(
                '"${item.name}" eliminado',
                style: const TextStyle(color: Colors.black),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              key: const Key('shopping_undo_delete_button'),
              borderRadius: BorderRadius.circular(6),
              onTap: () async {
                ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
                final restored = await _listProvider.restoreItem(item);
                if (mounted && !restored && _listProvider.errorMessage != null) {
                  _showErrorSnackBar(_listProvider.errorMessage!);
                }
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.undo_rounded,
                      size: 15,
                      color: Colors.black87,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Deshacer',
                      style: TextStyle(
                        color: Colors.black87,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.primaryDark,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = _listProvider;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lista de Compras'),
        automaticallyImplyLeading: widget.showBackButton && widget.onBack == null,
        leading: (widget.showBackButton && widget.onBack != null)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
                  widget.onBack!();
                },
              )
            : null,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focusNode,
                        textCapitalization: TextCapitalization.sentences,
                        onEditingComplete: _add,
                        decoration: const InputDecoration(
                          hintText: 'Ej. Harina Pan',
                          prefixIcon: Icon(Icons.shopping_cart_checkout),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.add_circle, size: 40, color: AppColors.primaryDark),
                      onPressed: _add,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: provider,
                  builder: (context, _) {
                    final items = provider.items;
                    if (provider.isLoading && !provider.hasLoaded) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (provider.errorMessage != null && items.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                provider.errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppColors.textSecondary),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => unawaited(provider.loadItems()),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Reintentar'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (items.isEmpty) {
                      return const Center(
                        child: Text(
                          'Tu lista está vacía.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.only(bottom: 80),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final isPurchased = item.isPurchased == 1;
                        return ListTile(
                          leading: Checkbox(
                            value: isPurchased,
                            onChanged: (_) => _toggle(item),
                            activeColor: AppColors.primaryDark,
                          ),
                          title: Text(
                            item.name,
                            style: TextStyle(
                              color: isPurchased ? AppColors.textSecondary : AppColors.textPrimary,
                              decoration: isPurchased ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: AppColors.error),
                            onPressed: () => _delete(item),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

