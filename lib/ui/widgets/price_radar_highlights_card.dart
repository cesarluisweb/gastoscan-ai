import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../domain/radar/price_radar_models.dart';
import '../../services/price_radar_override_store.dart';
import '../screens/price_radar_screen.dart';

/// Tarjeta compacta de Radar de Precios para `AnalysisScreen` (RADAR-03).
///
/// Muestra hasta 3 productos con variación reciente de precio (últimos 60 días)
/// o un resumen compacto si hay productos sin variación. Si no hay datos, se oculta
/// para mantener limpia la pantalla de Análisis en Día 0.
class PriceRadarHighlightsCard extends StatefulWidget {
  final bool hideAmounts;
  final DateTime? currentDate;
  final PriceRadarEntriesLoader? entriesLoader;
  final PriceRadarOverrideStore? overrideStore;
  final int refreshToken;

  const PriceRadarHighlightsCard({
    super.key,
    this.hideAmounts = false,
    this.currentDate,
    this.entriesLoader,
    this.overrideStore,
    this.refreshToken = 0,
  });

  @override
  State<PriceRadarHighlightsCard> createState() => _PriceRadarHighlightsCardState();
}

class _PriceRadarHighlightsCardState extends State<PriceRadarHighlightsCard> {
  List<PriceRadarProductGroup> _groups = const [];
  bool _loaded = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant PriceRadarHighlightsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    final gen = ++_generation;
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
      if (!mounted || gen != _generation) return;
      if (entries.isEmpty) {
        setState(() {
          _groups = const [];
          _loaded = true;
        });
        return;
      }
      final overrides = await store.loadOverrides();
      if (!mounted || gen != _generation) return;

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: 60,
        measureOverrides: overrides,
      );
      setState(() {
        _groups = groups;
        _loaded = true;
      });
    } catch (e, stackTrace) {
      debugPrint('Error en PriceRadarHighlightsCard._loadData: $e\n$stackTrace');
      if (!mounted || gen != _generation) return;
      setState(() {
        _groups = const [];
        _loaded = true;
      });
    }
  }

  Future<void> _openRadar({PriceRadarProductGroup? group}) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PriceRadarScreen(
          showBackButton: true,
          initialProductBaseKey: group?.baseKey,
          initialQuery: group?.displayName,
          currentDate: widget.currentDate,
          entriesLoader: widget.entriesLoader,
          overrideStore: widget.overrideStore,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  String _formatUsd(double amount) =>
      widget.hideAmounts ? '\$••••' : '\$${amount.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _groups.isEmpty) {
      return const SizedBox.shrink();
    }

    final changes = PriceRadarEngine.recentChanges(_groups, limit: 3);

    return Container(
      key: const Key('analysis_radar_highlights_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: AppColors.primaryDark),
                ),
                child: const Icon(
                  Icons.trending_up_rounded,
                  size: 17,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Radar de Precios',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      changes.isNotEmpty
                          ? 'Cambios recientes (últimos 60 días)'
                          : '${_groups.length} ${_groups.length == 1 ? 'producto monitoreado' : 'productos monitoreados'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('analysis_radar_view_all_btn'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _openRadar(),
                child: const Text(
                  'Ver todo ›',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (changes.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...changes.asMap().entries.map((indexed) {
              final idx = indexed.key;
              final group = indexed.value;
              final delta = group.temporalVariation!;
              final useNorm = group.canNormalize;
              final best =
                  useNorm ? group.bestByNormalizedPrice : group.bestByUnitPrice;
              final bestVal =
                  useNorm ? best.normalizedPriceUsd : best.unitPriceUsd;
              final suffix = useNorm ? group.unitSuffix : '/ud';
              final Color pillBg =
                  delta.isIncrease ? AppColors.errorTint : const Color(0xFFDCFCE7);
              final Color pillFg = delta.isIncrease
                  ? AppColors.errorStrong
                  : AppColors.balancePositive;
              final String arrow = delta.isIncrease ? '▲' : '▼';

              return Column(
                children: [
                  if (idx > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: AppColors.divider,
                    ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey('analysis_radar_item_${group.baseKey}'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _openRadar(group: group),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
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
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    'Mejor: ${best.comercio}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 120),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      '${_formatUsd(bestVal)}$suffix',
                                      maxLines: 1,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: pillBg,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        '$arrow ${_formatUsd(delta.absDiffUsd)}',
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                          color: pillFg,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }),
          ],
        ],
      ),
    );
  }
}
