import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/models/shopping_item_model.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../domain/radar/price_radar_models.dart';
import '../../providers/shopping_list_provider.dart';
import '../../services/feature_discovery_service.dart';
import '../../services/price_radar_override_store.dart';
import 'price_radar_screen.dart';

class ShoppingListScreen extends StatefulWidget {
  final bool showBackButton;
  final VoidCallback? onBack;
  final ShoppingListProvider? provider;
  final PriceRadarEntriesLoader? radarEntriesLoader;
  final PriceRadarOverrideStore? radarOverrideStore;
  final DateTime? currentDate;

  const ShoppingListScreen({
    Key? key,
    this.showBackButton = false,
    this.onBack,
    this.provider,
    this.radarEntriesLoader,
    this.radarOverrideStore,
    this.currentDate,
  }) : super(key: key);

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  ShoppingListProvider? _provider;
  bool _initialized = false;
  List<PriceRadarProductGroup> _radarGroups = const [];
  int _radarGeneration = 0;

  @override
  void initState() {
    super.initState();
    FeatureDiscoveryService.markUsed(FeatureDiscoveryService.idShoppingList);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final resolved = widget.provider ?? Provider.of<ShoppingListProvider>(context, listen: false);
    if (!_initialized || _provider != resolved) {
      _provider = resolved;
      _initialized = true;
      unawaited(resolved.loadItems());
      unawaited(_loadRadarReferences());
    }
  }

  Future<void> _loadRadarReferences() async {
    final gen = ++_radarGeneration;
    try {
      final loader = widget.radarEntriesLoader ??
          ({required int diasVentana, DateTime? referenceDate}) =>
              DatabaseHelper.instance.getPriceRadarEntries(
                diasVentana: diasVentana,
                referenceDate: referenceDate,
              );
      final store = widget.radarOverrideStore ?? const PriceRadarOverrideStore();
      final entries = await loader(
        diasVentana: 60,
        referenceDate: widget.currentDate,
      );
      if (!mounted || gen != _radarGeneration) return;
      if (entries.isEmpty) {
        if (_radarGroups.isNotEmpty) {
          setState(() => _radarGroups = const []);
        }
        return;
      }
      final overrides = await store.loadOverrides();
      if (!mounted || gen != _radarGeneration) return;
      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: 60,
        measureOverrides: overrides,
      );
      setState(() {
        _radarGroups = groups;
      });
    } catch (e, stackTrace) {
      debugPrint('Error en ShoppingListScreen._loadRadarReferences: $e\n$stackTrace');
    }
  }

  Future<void> _openRadarForGroup(PriceRadarProductGroup group) async {
    FocusScope.of(context).unfocus();
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PriceRadarScreen(
          showBackButton: true,
          initialProductBaseKey: group.baseKey,
          initialQuery: group.displayName,
          currentDate: widget.currentDate,
          entriesLoader: widget.radarEntriesLoader,
          overrideStore: widget.radarOverrideStore,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_loadRadarReferences());
  }

  String _formatAgeShort(int days) {
    if (days <= 0) return 'hoy';
    if (days == 1) return 'hace 1d';
    return 'hace ${days}d';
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
                    Tooltip(
                      message: 'Agregar a la lista',
                      child: Material(
                        color: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppColors.primaryDark, width: 1),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const Key('shopping_add_item_button'),
                          onTap: _add,
                          child: const SizedBox(
                            width: 48,
                            height: 48,
                            child: Icon(
                              Icons.add_rounded,
                              size: 24,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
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
                        final PriceRadarProductGroup? radarMatch =
                            (!isPurchased && _radarGroups.isNotEmpty)
                                ? PriceRadarEngine.findBestMatchForShoppingItem(
                                    item.name,
                                    _radarGroups,
                                  )
                                : null;

                        Widget? radarSubtitle;
                        if (radarMatch != null) {
                          final bool useNorm = radarMatch.canNormalize;
                          final PriceRadarEntry best = useNorm
                              ? radarMatch.bestByNormalizedPrice
                              : radarMatch.bestByUnitPrice;
                          final double bestVal = useNorm
                              ? best.normalizedPriceUsd
                              : best.unitPriceUsd;
                          final String suffix =
                              useNorm ? radarMatch.unitSuffix : '/ud';
                          radarSubtitle = Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: InkWell(
                              key: ValueKey('shopping_item_radar_${item.id ?? index}'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _openRadarForGroup(radarMatch),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Mejor: \$${bestVal.toStringAsFixed(2)}$suffix · ${best.comercio} (${_formatAgeShort(best.ageDays)})',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w500,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryLight,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'Radar ›',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }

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
                          subtitle: radarSubtitle,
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

