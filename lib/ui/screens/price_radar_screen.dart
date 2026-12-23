import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/models/gasto_model.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../domain/radar/price_radar_models.dart';
import '../../services/price_radar_override_store.dart';
import '../widgets/price_radar_measure_sheet.dart';
import 'review_expense_screen.dart';

typedef PriceRadarEntriesLoader = Future<List<PriceRadarEntry>> Function({
  required int diasVentana,
  DateTime? referenceDate,
});

typedef PriceRadarGastoLoader = Future<GastoModel?> Function(int gastoId);

class PriceRadarScreen extends StatefulWidget {
  final bool showBackButton;
  final VoidCallback? onBack;

  /// Si se indica, abre el Radar pre-filtrado en el tablero o enfocado en el producto.
  final String? initialQuery;

  /// Si se indica, abre directamente la vista enfocada de ese producto base.
  final String? initialProductBaseKey;

  /// Fecha de referencia inyectable para determinismo en pruebas.
  final DateTime? currentDate;

  /// Inyección opcional de carga de entradas (tests de widgets sin SQLite).
  final PriceRadarEntriesLoader? entriesLoader;

  /// Inyección opcional de carga de gasto por ID (tests de widgets sin SQLite).
  final PriceRadarGastoLoader? gastoLoader;

  /// Inyección opcional del almacén de ajustes manuales de medida (RADAR-02).
  final PriceRadarOverrideStore? overrideStore;

  const PriceRadarScreen({
    super.key,
    this.showBackButton = true,
    this.onBack,
    this.initialQuery,
    this.initialProductBaseKey,
    this.currentDate,
    this.entriesLoader,
    this.gastoLoader,
    this.overrideStore,
  });

  @override
  State<PriceRadarScreen> createState() => _PriceRadarScreenState();
}

class _PriceRadarScreenState extends State<PriceRadarScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  int _windowDays = 60;
  bool _isLoading = true;
  String? _loadError;
  List<PriceRadarEntry> _allEntries60 = const [];
  Map<String, RadarMeasureOverride> _measureOverrides = const {};
  String _searchQuery = '';
  String? _selectedProductBaseKey;
  bool _openedDirectlyToProduct = false;
  RadarSortMode _sortMode = RadarSortMode.lowestPrice;
  String? _selectedCommerceNorm;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    final initialQ = widget.initialQuery?.trim() ?? '';
    if (initialQ.isNotEmpty) {
      _searchCtrl.text = initialQ;
      _searchQuery = initialQ;
    }
    final initialBase = widget.initialProductBaseKey?.trim() ?? '';
    if (initialBase.isNotEmpty) {
      _selectedProductBaseKey = initialBase;
      _openedDirectlyToProduct = true;
    }
    _loadEntries();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadEntries() async {
    final gen = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      final loader = widget.entriesLoader ??
          ({required int diasVentana, DateTime? referenceDate}) =>
              DatabaseHelper.instance.getPriceRadarEntries(
                diasVentana: diasVentana,
                referenceDate: referenceDate,
              );
      final store = widget.overrideStore ?? const PriceRadarOverrideStore();
      final entries = await loader(
        diasVentana: 60,
        referenceDate: widget.currentDate,
      );
      final loadedOverrides = await store.loadOverrides();
      if (!mounted || gen != _loadGeneration) return;

      String? resolvedSelectedKey = _selectedProductBaseKey;
      RadarSortMode resolvedSort = _sortMode;

      if (resolvedSelectedKey != null) {
        final groups = PriceRadarEngine.buildProductGroups(
          entries,
          windowDays: _windowDays,
          measureOverrides: loadedOverrides,
        );
        final match = groups.cast<PriceRadarProductGroup?>().firstWhere(
              (g) => g!.baseKey == resolvedSelectedKey,
              orElse: () => null,
            );
        if (match != null) {
          resolvedSort = match.defaultSortMode;
        } else {
          resolvedSelectedKey = null;
          _openedDirectlyToProduct = false;
        }
      }

      setState(() {
        _allEntries60 = entries;
        _measureOverrides = loadedOverrides;
        _selectedProductBaseKey = resolvedSelectedKey;
        _sortMode = resolvedSort;
        _isLoading = false;
      });
    } catch (e, stackTrace) {
      debugPrint('Error en PriceRadarScreen._loadEntries: $e\n$stackTrace');
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _isLoading = false;
        _loadError = 'No pudimos cargar tu historial de precios.';
      });
    }
  }

  void _openProductDetail(PriceRadarProductGroup group) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selectedProductBaseKey = group.baseKey;
      _sortMode = group.defaultSortMode;
      _selectedCommerceNorm = null;
    });
  }

  void _handleBack() {
    FocusScope.of(context).unfocus();
    if (_selectedProductBaseKey != null && !_openedDirectlyToProduct) {
      setState(() {
        _selectedProductBaseKey = null;
        _selectedCommerceNorm = null;
      });
      return;
    }
    if (widget.onBack != null) {
      widget.onBack!();
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  Future<void> _openGasto(PriceRadarEntry entry) async {
    if (entry.gastoId <= 0) return;
    try {
      final loader =
          widget.gastoLoader ?? DatabaseHelper.instance.getGastoById;
      final gasto = await loader(entry.gastoId);
      if (!mounted) return;
      if (gasto == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Este gasto ya no está disponible.',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: Duration(seconds: 2),
          ),
        );
        await _loadEntries();
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ReviewExpenseScreen(existingGasto: gasto),
        ),
      );
      if (!mounted) return;
      await _loadEntries();
    } catch (e, stackTrace) {
      debugPrint('Error en PriceRadarScreen._openGasto: $e\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos abrir el gasto seleccionado.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openMeasureSheet(PriceRadarProductGroup group) async {
    final currentOverride = _measureOverrides[group.baseKey];
    final result = await PriceRadarMeasureSheet.show(
      context,
      group: group,
      currentOverride: currentOverride,
    );
    if (result == null || !mounted) return;

    final store = widget.overrideStore ?? const PriceRadarOverrideStore();
    final updated = await store.saveOverride(
      group.baseKey,
      result.clearOverride ? null : result.override,
    );
    if (!mounted) return;

    final refreshedGroups = PriceRadarEngine.buildProductGroups(
      _allEntries60,
      windowDays: _windowDays,
      measureOverrides: updated,
    );
    final updatedGroup = refreshedGroups.cast<PriceRadarProductGroup?>().firstWhere(
          (g) => g!.baseKey == group.baseKey,
          orElse: () => null,
        );

    setState(() {
      _measureOverrides = updated;
      if (updatedGroup != null) {
        _sortMode = updatedGroup.defaultSortMode;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.clearOverride
              ? 'Ajuste eliminado (modo automático).'
              : 'Medida guardada para ${group.displayName}.',
          style: const TextStyle(color: Colors.black),
        ),
        backgroundColor: AppColors.primaryDark,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _formatUsd(double amount) => '\$${amount.toStringAsFixed(2)}';

  String _formatAge(int days) {
    if (days <= 0) return 'Hoy';
    if (days == 1) return 'Hace 1 día';
    return 'Hace $days días';
  }

  @override
  Widget build(BuildContext context) {
    final allGroups = PriceRadarEngine.buildProductGroups(
      _allEntries60,
      windowDays: _windowDays,
      measureOverrides: _measureOverrides,
    );

    PriceRadarProductGroup? activeProduct;
    if (_selectedProductBaseKey != null) {
      for (final g in allGroups) {
        if (g.baseKey == _selectedProductBaseKey) {
          activeProduct = g;
          break;
        }
      }
    }

    final bool inDetail = activeProduct != null;
    final bool interceptPop =
        (inDetail && !_openedDirectlyToProduct) || widget.onBack != null;

    return PopScope(
      canPop: !interceptPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (interceptPop) {
          _handleBack();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: _buildAppBar(activeProduct),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: AppColors.primaryDark,
                ),
              )
            : _loadError != null
                ? _buildErrorState()
                : activeProduct != null
                    ? _buildDetailView(activeProduct)
                    : _buildBoardView(allGroups),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(PriceRadarProductGroup? activeProduct) {
    final String title =
        activeProduct != null ? activeProduct.displayName : 'Radar de Precios';
    final String subtitle = activeProduct != null
        ? '${activeProduct.entries.length} ${activeProduct.entries.length == 1 ? 'compra' : 'compras'} · últimos $_windowDays días'
        : 'Precios en USD · últimos $_windowDays días';

    return AppBar(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      leading: (widget.showBackButton || activeProduct != null)
          ? IconButton(
              key: const Key('price_radar_back_btn'),
              icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
              onPressed: _handleBack,
            )
          : null,
      titleSpacing: (widget.showBackButton || activeProduct != null) ? 0 : 16,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Center(
            child: (activeProduct != null && activeProduct.canEditManualMeasure)
                ? _buildMeasureButton(activeProduct)
                : _buildWindowToggle(),
          ),
        ),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: AppColors.border),
      ),
    );
  }

  Widget _buildMeasureButton(PriceRadarProductGroup group) {
    final override = _measureOverrides[group.baseKey];
    final bool hasOverride = override != null;
    final String label =
        hasOverride ? 'Medida: ${override.shortChipLabel} ▾' : 'Medida ▾';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 136),
      child: Material(
        color: hasOverride ? AppColors.primaryLight : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: hasOverride ? AppColors.primaryDark : AppColors.border,
            width: hasOverride ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('price_radar_measure_btn'),
          onTap: () => _openMeasureSheet(group),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWindowToggle() {
    return Container(
      key: const Key('price_radar_window_toggle'),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppColors.cardLighter,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildWindowChip(30, '30 d'),
          _buildWindowChip(60, '60 d'),
        ],
      ),
    );
  }

  Widget _buildWindowChip(int days, String label) {
    final bool selected = _windowDays == days;
    return Material(
      color: selected ? AppColors.primaryLight : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: selected
            ? const BorderSide(color: AppColors.primaryDark, width: 1)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('price_radar_window_${days}d'),
        onTap: () {
          if (_windowDays == days) return;
          String? nextSelectedKey = _selectedProductBaseKey;
          bool nextOpenedDirectly = _openedDirectlyToProduct;
          if (nextSelectedKey != null) {
            final nextGroups = PriceRadarEngine.buildProductGroups(
              _allEntries60,
              windowDays: days,
              measureOverrides: _measureOverrides,
            );
            final stillExists = nextGroups.any((g) => g.baseKey == nextSelectedKey);
            if (!stillExists) {
              nextSelectedKey = null;
              nextOpenedDirectly = false;
            }
          }
          setState(() {
            _windowDays = days;
            _selectedCommerceNorm = null;
            _selectedProductBaseKey = nextSelectedKey;
            _openedDirectlyToProduct = nextOpenedDirectly;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.trending_up_rounded,
              size: 40,
              color: AppColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              _loadError ?? 'No pudimos cargar tu historial de precios.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _loadEntries,
              child: const Text(
                'Reintentar',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBoardView(List<PriceRadarProductGroup> allGroups) {
    final filteredGroups = _searchQuery.trim().isEmpty
        ? allGroups
        : PriceRadarEngine.buildProductGroups(
            _allEntries60,
            windowDays: _windowDays,
            query: _searchQuery,
            measureOverrides: _measureOverrides,
          );

    final changes = _searchQuery.trim().isEmpty
        ? PriceRadarEngine.recentChanges(allGroups, limit: 3)
        : const <PriceRadarProductGroup>[];

    final quickChips = allGroups.take(6).map((g) => g.displayName).toList();

    return ListView(
      key: const Key('price_radar_board_list'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Barra de filtro rápido (Key explícita para proteger EditableTextState)
        Container(
          key: const Key('price_radar_search_bar_container'),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _searchQuery.isNotEmpty
                  ? AppColors.primaryDark
                  : AppColors.border,
              width: _searchQuery.isNotEmpty ? 1.5 : 1,
            ),
          ),
          child: TextField(
            key: const Key('price_radar_search_field'),
            controller: _searchCtrl,
            focusNode: _searchFocusNode,
            textCapitalization: TextCapitalization.sentences,
            cursorColor: AppColors.textPrimary,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textPrimary,
            ),
            onChanged: (value) {
              setState(() => _searchQuery = value);
            },
            decoration: InputDecoration(
              hintText: 'Consultar producto (ej. harina, aceite)...',
              hintStyle: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textMuted,
              ),
              prefixIcon: const Icon(
                Icons.search,
                size: 20,
                color: AppColors.textSecondary,
              ),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      key: const Key('price_radar_clear_search'),
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
            ),
          ),
        ),

        if (quickChips.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            key: const Key('price_radar_quick_chips_row'),
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: quickChips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final label = quickChips[index];
                return Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      _searchCtrl.text = label;
                      _searchCtrl.selection = TextSelection.collapsed(
                        offset: label.length,
                      );
                      setState(() => _searchQuery = label);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        const SizedBox(height: 16),

        if (allGroups.isEmpty)
          _buildEmptyGlobalState()
        else if (filteredGroups.isEmpty)
          _buildEmptySearchState()
        else ...[
          if (changes.isNotEmpty) ...[
            _buildSectionHeader(
              'CAMBIOS RECIENTES',
              trailing: 'Última vs. anterior',
            ),
            const SizedBox(height: 8),
            ...changes.map(
              (g) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildBoardProductCard(g, keyPrefix: 'change'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          _buildSectionHeader(
            _searchQuery.trim().isNotEmpty
                ? 'RESULTADOS (${filteredGroups.length})'
                : 'TUS PRODUCTOS FRECUENTES',
            trailing: 'Toca para comparar',
          ),
          const SizedBox(height: 8),
          ...filteredGroups.map(
            (g) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _buildBoardProductCard(g, keyPrefix: 'freq'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSectionHeader(String title, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textMuted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBoardProductCard(
    PriceRadarProductGroup group, {
    required String keyPrefix,
  }) {
    final bool useNorm = group.canNormalize;
    final PriceRadarEntry best =
        useNorm ? group.bestByNormalizedPrice : group.bestByUnitPrice;
    final double bestVal =
        useNorm ? best.normalizedPriceUsd : best.unitPriceUsd;
    final String suffix = useNorm ? group.unitSuffix : '/ud';
    final PriceRadarVariation? delta = group.temporalVariation;

    final String packsSummary = group.packLabels.length > 1
        ? ' · ${group.packLabels.take(3).join(' / ')}'
        : '';

    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('radar_${keyPrefix}_${group.baseKey}'),
        onTap: () => _openProductDetail(group),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                            children: [
                              const TextSpan(text: 'Mejor: '),
                              TextSpan(
                                text: best.comercio,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              TextSpan(text: ' · ${_formatAge(best.ageDays)}'),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: _formatUsd(bestVal),
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                TextSpan(
                                  text: suffix,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                          ),
                        ),
                        if (delta != null) ...[
                          const SizedBox(height: 4),
                          _buildVariationPill(
                            isIncrease: delta.isIncrease,
                            amountUsd: delta.absDiffUsd,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1, thickness: 1, color: AppColors.divider),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${group.entries.length} ${group.entries.length == 1 ? 'compra' : 'compras'}$packsSummary',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Comparar ›',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVariationPill({
    required bool isIncrease,
    required double amountUsd,
    String suffix = '',
  }) {
    final Color bg =
        isIncrease ? AppColors.errorTint : const Color(0xFFDCFCE7);
    final Color fg =
        isIncrease ? AppColors.errorStrong : AppColors.balancePositive;
    final String arrow = isIncrease ? '▲' : '▼';

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          '$arrow ${_formatUsd(amountUsd)}$suffix',
          maxLines: 1,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: fg,
          ),
        ),
      ),
    );
  }

  Widget _buildDetailView(PriceRadarProductGroup group) {
    final RadarSortMode activeSort =
        (!group.canNormalize && _sortMode == RadarSortMode.perUnit)
            ? RadarSortMode.lowestPrice
            : _sortMode;
    final bool useNorm = group.usesNormalizedDisplay(activeSort);
    final String suffix = useNorm ? group.unitSuffix : '/ud';

    final PriceRadarEntry bestGlobal = group.bestForSort(activeSort);
    final double bestGlobalVal = group.bestValueForSort(activeSort);

    final List<PriceRadarEntry> filtered = _selectedCommerceNorm == null
        ? group.entries
        : group.entries
            .where((e) => e.comercioNorm == _selectedCommerceNorm)
            .toList();

    final List<PriceRadarEntry> sorted = PriceRadarEngine.sortEntries(
      filtered,
      activeSort,
      group.unitKind,
    );

    // Comercios únicos con su clave normalizada para el filtro dinámico
    final commercePairs = <({String norm, String display})>[];
    final seenNorms = <String>{};
    for (final e in group.entries) {
      if (e.comercio.isNotEmpty && seenNorms.add(e.comercioNorm)) {
        commercePairs.add((norm: e.comercioNorm, display: e.comercio));
      }
    }

    return ListView(
      key: const Key('price_radar_detail_list'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Tarjeta destacada: Mejor precio registrado
        Container(
          key: const Key('price_radar_best_price_card'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFDF5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.primaryDark, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        '★ Mejor precio registrado',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatAge(bestGlobal.ageDays),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bestGlobal.comercio,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          useNorm && !(bestGlobal.measure?.isWeighedPos ?? false)
                              ? '${bestGlobal.descripcion} · ${_formatUsd(bestGlobal.unitPriceUsd)} envase'
                              : bestGlobal.descripcion,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: _formatUsd(bestGlobalVal),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            TextSpan(
                              text: suffix,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                      ),
                    ),
                  ),
                ],
              ),
              if (bestGlobal.ageDays > 30) ...[
                const SizedBox(height: 6),
                const Text(
                  'Referencia histórica (> 30 días, sin compras más recientes).',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Fila 1 de chips: Orden
        SizedBox(
          key: const Key('price_radar_sort_chips_row'),
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _buildSortChip(
                mode: RadarSortMode.lowestPrice,
                label: 'Menor precio',
                selected: activeSort == RadarSortMode.lowestPrice,
              ),
              const SizedBox(width: 8),
              _buildSortChip(
                mode: RadarSortMode.perUnit,
                label: group.canNormalize
                    ? 'Por ${group.unitKind == RadarUnitKind.mass ? 'kg' : 'L'}'
                    : 'Por ud',
                selected: activeSort == RadarSortMode.perUnit,
              ),
              const SizedBox(width: 8),
              _buildSortChip(
                mode: RadarSortMode.recent,
                label: 'Recientes',
                selected: activeSort == RadarSortMode.recent,
              ),
            ],
          ),
        ),

        const SizedBox(height: 8),

        // Fila 2 de chips: Filtro dinámico por comercio
        SizedBox(
          key: const Key('price_radar_commerce_chips_row'),
          height: 30,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _buildCommerceChip(
                norm: null,
                label: 'Todos',
                selected: _selectedCommerceNorm == null,
              ),
              ...commercePairs.map(
                (pair) => Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: _buildCommerceChip(
                    norm: pair.norm,
                    label: pair.display,
                    selected: _selectedCommerceNorm == pair.norm,
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Lista histórica de compras
        ...sorted.asMap().entries.map((indexed) {
          final int entryIdx = indexed.key;
          final PriceRadarEntry entry = indexed.value;
          final bool entryUseNorm =
              useNorm && entry.measure?.kind == group.unitKind && entry.hasNormalizedPrice;
          final double displayPrice =
              entryUseNorm ? entry.normalizedPriceUsd : entry.unitPriceUsd;
          final String entrySuffix = entryUseNorm ? group.unitSuffix : '/ud';
          final bool isWinner = identical(entry, bestGlobal);
          final double diffFromBest = displayPrice - bestGlobalVal;
          final bool showDiff = !isWinner &&
              entrySuffix == suffix &&
              diffFromBest >= 0.01;
          final bool isOlder30 = entry.ageDays > 30;

          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: AppColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: isWinner ? AppColors.primaryDark : AppColors.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('radar_entry_${entry.gastoId}_${entry.fecha}_$entryIdx'),
                onTap: () => _openGasto(entry),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      entry.comercio,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (isWinner)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryLight,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          'Mejor precio',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    if (entry.measureFromOverride)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.cardLighter,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          'Ajustada',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${entry.descripcion} · ${entry.packLabel}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 120),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: _formatUsd(displayPrice),
                                          style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        TextSpan(
                                          text: entrySuffix,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                  ),
                                ),
                                if (entryUseNorm &&
                                    entry.measure != null &&
                                    !entry.measure!.isWeighedPos &&
                                    entry.measure!.normalizedQuantity != 1.0)
                                  Text(
                                    '${_formatUsd(entry.unitPriceUsd)} / envase',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Divider(
                        height: 1,
                        thickness: 1,
                        color: AppColors.divider,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_formatAge(entry.ageDays)}${isOlder30 ? ' · Ref.' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: isOlder30
                                    ? AppColors.textMuted
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                          if (showDiff) ...[
                            _buildVariationPill(
                              isIncrease: true,
                              amountUsd: diffFromBest,
                              suffix: suffix,
                            ),
                            const SizedBox(width: 8),
                          ],
                          const Text(
                            'Ver gasto ›',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildSortChip({
    required RadarSortMode mode,
    required String label,
    required bool selected,
  }) {
    return Material(
      color: selected ? AppColors.primaryLight : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected ? AppColors.primaryDark : AppColors.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('price_radar_sort_${mode.name}'),
        onTap: () => setState(() => _sortMode = mode),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommerceChip({
    required String? norm,
    required String label,
    required bool selected,
  }) {
    return Material(
      color: selected ? AppColors.textPrimary : AppColors.cardLighter,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected ? AppColors.textPrimary : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('price_radar_commerce_${norm ?? 'all'}'),
        onTap: () => setState(() => _selectedCommerceNorm = norm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyGlobalState() {
    return Container(
      key: const Key('price_radar_empty_state'),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.primaryDark),
            ),
            child: const Icon(
              Icons.trending_up_rounded,
              color: AppColors.textPrimary,
              size: 24,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Aún no hay productos para comparar',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Escanea tus facturas o registra compras con artículos en los últimos $_windowDays días para detectar el mejor precio y variaciones.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptySearchState() {
    return Container(
      key: const Key('price_radar_empty_search'),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Text(
            'Sin compras para "${_searchQuery.trim()}"',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _windowDays == 30
                ? 'Prueba con otro término o amplía la ventana a 60 días.'
                : 'Prueba con otro nombre de producto o comercio.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          if (_windowDays == 30) ...[
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => setState(() => _windowDays = 60),
              child: const Text(
                'Buscar en últimos 60 días',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
