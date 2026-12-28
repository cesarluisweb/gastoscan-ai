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

class _ShoppingAutocompleteSuggestion {
  final String displayName;
  final String normalizedName;
  final int purchaseCount;
  final int latestAgeDays;
  final String? priceLabel;

  const _ShoppingAutocompleteSuggestion({
    required this.displayName,
    required this.normalizedName,
    required this.purchaseCount,
    required this.latestAgeDays,
    this.priceLabel,
  });
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  static const int _minQueryLength = 2;
  static const int _maxSuggestions = 4;

  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  ShoppingListProvider? _provider;
  bool _initialized = false;
  List<PriceRadarProductGroup> _radarGroups = const [];
  List<PriceRadarProductGroup> _allHistoryGroups = const [];
  String _normalizedQuery = '';
  int _radarGeneration = 0;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onQueryChanged);
    FeatureDiscoveryService.markUsed(FeatureDiscoveryService.idShoppingList);
  }

  void _onQueryChanged() {
    final nextNorm = PriceRadarEngine.normalizeSearchText(_ctrl.text);
    if (nextNorm == _normalizedQuery) return;
    setState(() {
      _normalizedQuery = nextNorm;
    });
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
        diasVentana: PriceRadarEngine.allTimeWindowDays,
        referenceDate: widget.currentDate,
      );
      if (!mounted || gen != _radarGeneration) return;
      if (entries.isEmpty) {
        if (_radarGroups.isNotEmpty || _allHistoryGroups.isNotEmpty) {
          setState(() {
            _radarGroups = const [];
            _allHistoryGroups = const [];
          });
        }
        return;
      }
      final overrides = await store.loadOverrides();
      if (!mounted || gen != _radarGeneration) return;
      final recentEntries = entries
          .where((e) => e.ageDays <= PriceRadarEngine.maxRecentReferenceDays)
          .toList(growable: false);
      final recentGroups = recentEntries.isEmpty
          ? const <PriceRadarProductGroup>[]
          : PriceRadarEngine.buildProductGroups(
              recentEntries,
              windowDays: PriceRadarEngine.maxRecentReferenceDays,
              measureOverrides: overrides,
            );
      final allGroups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: PriceRadarEngine.allTimeWindowDays,
        measureOverrides: overrides,
      );
      setState(() {
        _radarGroups = recentGroups;
        _allHistoryGroups = allGroups;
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
    _ctrl.removeListener(_onQueryChanged);
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  ShoppingListProvider get _listProvider => _provider!;

  List<_ShoppingAutocompleteSuggestion> _computeSuggestions(
    List<ShoppingItemModel> currentItems,
  ) {
    final query = _normalizedQuery;
    if (query.length < _minQueryLength) return const [];

    final queryTokens = query.split(' ').where((t) => t.isNotEmpty).toList(growable: false);
    if (queryTokens.isEmpty) return const [];

    final pendingNorms = <String>{
      for (final item in currentItems)
        if (item.isPurchased == 0) PriceRadarEngine.normalizeSearchText(item.name),
    };

    final candidatesByNorm = <String, _ShoppingAutocompleteSuggestion>{};

    for (final group in _allHistoryGroups) {
      final norm = PriceRadarEngine.normalizeSearchText(group.displayName);
      if (norm.isEmpty || pendingNorms.contains(norm)) continue;
      if (!queryTokens.every((t) => norm.contains(t))) continue;

      String? priceLabel;
      if (group.hasRecentBestPrice) {
        final useNorm = group.canNormalize;
        final best = useNorm ? group.bestByNormalizedPrice : group.bestByUnitPrice;
        final val = useNorm ? best.normalizedPriceUsd : best.unitPriceUsd;
        final suffix = useNorm ? group.unitSuffix : '/ud';
        priceLabel = '\$${val.toStringAsFixed(2)}$suffix';
      }

      candidatesByNorm[norm] = _ShoppingAutocompleteSuggestion(
        displayName: group.displayName,
        normalizedName: norm,
        purchaseCount: group.entries.length,
        latestAgeDays: group.latestEntry.ageDays,
        priceLabel: priceLabel,
      );
    }

    for (final item in currentItems) {
      if (item.isPurchased != 1) continue;
      final display = item.name.trim();
      final norm = PriceRadarEngine.normalizeSearchText(display);
      if (norm.isEmpty || pendingNorms.contains(norm) || candidatesByNorm.containsKey(norm)) {
        continue;
      }
      if (!queryTokens.every((t) => norm.contains(t))) continue;

      candidatesByNorm[norm] = _ShoppingAutocompleteSuggestion(
        displayName: display,
        normalizedName: norm,
        purchaseCount: 1,
        latestAgeDays: 9999,
      );
    }

    if (candidatesByNorm.isEmpty) return const [];

    int matchTier(String norm) {
      if (norm.startsWith(query)) return 0;
      final words = norm.split(' ');
      if (words.any((w) => w.startsWith(query))) return 1;
      return 2;
    }

    final sorted = candidatesByNorm.values.toList()
      ..sort((a, b) {
        final tierCmp = matchTier(a.normalizedName).compareTo(matchTier(b.normalizedName));
        if (tierCmp != 0) return tierCmp;
        final freqCmp = b.purchaseCount.compareTo(a.purchaseCount);
        if (freqCmp != 0) return freqCmp;
        final ageCmp = a.latestAgeDays.compareTo(b.latestAgeDays);
        if (ageCmp != 0) return ageCmp;
        return a.normalizedName.compareTo(b.normalizedName);
      });

    return sorted.length <= _maxSuggestions
        ? sorted
        : sorted.sublist(0, _maxSuggestions);
  }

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

  Future<void> _addText(String rawText) async {
    final text = rawText.trim();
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

  Future<void> _add() => _addText(_ctrl.text);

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

  Widget _buildSuggestionsPanel(List<_ShoppingAutocompleteSuggestion> suggestions) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Material(
        key: const Key('shopping_autocomplete_list'),
        color: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 188),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < suggestions.length; i++) ...[
                  if (i > 0) const Divider(height: 1, color: AppColors.border),
                  InkWell(
                    key: ValueKey('shopping_suggestion_$i'),
                    onTap: () => _addText(suggestions[i].displayName),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            size: 16,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              suggestions[i].displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          if (suggestions[i].priceLabel != null) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                suggestions[i].priceLabel!,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.add_rounded,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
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
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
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
                    final suggestions = _computeSuggestions(items);

                    Widget listBody;
                    if (provider.isLoading && !provider.hasLoaded) {
                      listBody = const Center(child: CircularProgressIndicator());
                    } else if (provider.errorMessage != null && items.isEmpty) {
                      listBody = Center(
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
                    } else if (items.isEmpty) {
                      listBody = const Center(
                        child: Text(
                          'Tu lista está vacía.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      );
                    } else {
                      listBody = ListView.builder(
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
                    }

                    return Column(
                      children: [
                        if (suggestions.isNotEmpty) _buildSuggestionsPanel(suggestions),
                        Expanded(child: listBody),
                      ],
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

