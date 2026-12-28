import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/currency_formatter.dart';
import '../../providers/commitments_provider.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/scan_queue_provider.dart';
import '../../data/models/gasto_model.dart';
import '../../data/models/gemini_extraction_result.dart';
import '../widgets/app_bar_month_selector.dart';
import '../widgets/app_bar_privacy_button.dart';
import '../widgets/expense_card.dart';
import '../widgets/commitment_template_sheet.dart';
import '../widgets/pending_expense_card.dart';
import '../widgets/global_scan_queue_banner.dart';
import 'commitments_screen.dart';
import 'price_radar_screen.dart';
import 'review_expense_screen.dart';

class ExpenseHistoryScreen extends StatefulWidget {
  final VoidCallback? onNavigateToChat;
  final VoidCallback? onNavigateToCommitments;

  const ExpenseHistoryScreen({
    Key? key,
    this.onNavigateToChat,
    this.onNavigateToCommitments,
  }) : super(key: key);

  @override
  State<ExpenseHistoryScreen> createState() => ExpenseHistoryScreenState();
}

class ExpenseHistoryScreenState extends State<ExpenseHistoryScreen> {
  bool _isSearching = false;
  bool get isSearching => _isSearching;

  void activateSearch() {
    if (!_isSearching) {
      setState(() {
        _isSearching = true;
        _cargarTodosLosGastos();
      });
    }
  }

  void closeSearch() {
    if (_isSearching) {
      setState(() {
        _isSearching = false;
        _searchCtrl.clear();
        _searchQuery = '';
        _allGastos = null;
      });
    }
  }
  bool _onlyWithReceipt = false;
  bool _onlyFixed = false;
  String? _selectedCategory;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  List<GastoModel>? _allGastos;
  bool _isLoadingAll = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargarTodosLosGastos() async {
    if (_allGastos != null || _isLoadingAll) return;
    setState(() => _isLoadingAll = true);
    final provider = Provider.of<GastoProvider>(context, listen: false);
    final results = await provider.obtenerTodosLosGastos();
    if (mounted) {
      setState(() {
        _allGastos = results;
        _isLoadingAll = false;
      });
    }
  }

  String _normalizeText(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u');
  }

  String _getGroupHeader(String fechaStr) {
    try {
      final parsed = DateTime.parse(fechaStr);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));
      final expenseDate = DateTime(parsed.year, parsed.month, parsed.day);

      final monthName = DateFormatter.getMonthName(parsed.month);
      final shortMonth = monthName.length > 3 ? monthName.substring(0, 3) : monthName;

      if (expenseDate == today) {
        return 'Hoy, ${parsed.day} $shortMonth';
      } else if (expenseDate == yesterday) {
        return 'Ayer, ${parsed.day} $shortMonth';
      } else if (parsed.year == now.year) {
        return '${parsed.day} $shortMonth';
      } else {
        return '${parsed.day} $shortMonth ${parsed.year}';
      }
    } catch (_) {
      return fechaStr;
    }
  }

  @override
  Widget build(BuildContext context) {
    final gastoProvider = Provider.of<GastoProvider>(context);
    final settings = Provider.of<SettingsProvider>(context);
    final scanQueue = Provider.of<ScanQueueProvider>(context);
    CommitmentsProvider? commitmentsProvider;
    try {
      commitmentsProvider = Provider.of<CommitmentsProvider>(context);
    } on ProviderNotFoundException {
      commitmentsProvider = null;
    }
    final Set<String> fixedUuids =
        commitmentsProvider?.fixedExpenseUuids ?? const <String>{};

    // Filtrar gastos por búsqueda, comprobante, fijos y categoría seleccionada
    final query = _normalizeText(_searchQuery.trim());
    final isSearchingGlobal = _isSearching && query.isNotEmpty;
    final baseGastos = (isSearchingGlobal && _allGastos != null)
        ? _allGastos!
        : gastoProvider.gastos;

    final filteredGastos = baseGastos.where((gasto) {
      if (_onlyWithReceipt && (gasto.rutaFotoLocal == null || gasto.rutaFotoLocal!.isEmpty)) {
        return false;
      }
      if (_onlyFixed && !fixedUuids.contains(gasto.uuid)) {
        return false;
      }
      if (_selectedCategory != null && gasto.categoria != _selectedCategory) {
        return false;
      }
      if (query.isEmpty) return true;
      final matchComercio = _normalizeText(gasto.comercio).contains(query);
      final matchItems = gasto.items.any((item) => _normalizeText(item.descripcion).contains(query));
      return matchComercio || matchItems;
    }).toList();

    // Crear borradores pendientes si no hay búsqueda activa (o si coinciden con los filtros)
    final List<GastoModel> pendingGastos = [];
    final Map<int, GeminiExtractionResult> readyItemResults = {};
    final Map<int, File?> readyItemFiles = {};

    for (final item in scanQueue.readyItems) {
      final queueId = item['id'] as int?;
      if (queueId == null) continue;

      final imagePath = item['image_path'] as String?;
      if (_onlyWithReceipt && (imagePath == null || imagePath.isEmpty)) {
        continue;
      }

      final result = GeminiExtractionResult.fromQueueJson(item['extracted_data']);
      readyItemResults[queueId] = result;
      if (imagePath != null && imagePath.isNotEmpty) {
        final f = File(imagePath);
        readyItemFiles[queueId] = f.existsSync() ? f : null;
      }

      if (_selectedCategory != null && !result.items.any((it) => it.categoria == _selectedCategory)) {
        continue;
      }

      final double totalOrig = result.totalOriginal;
      final double tasa = (result.moneda == 'VES' && result.tasaCambioDetectada != null && result.tasaCambioDetectada! > 0)
          ? result.tasaCambioDetectada!
          : (settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0);
      final double totalUsd = CurrencyFormatter.convertAmount(
        totalOrig,
        result.moneda,
        'USD',
        settings.tasaCambioVesUsd,
        tasaEur: settings.tasaCambioVesEur,
        tasaUsdt: settings.tasaCambioVesUsdt,
      );

      final dummyGasto = GastoModel(
        uuid: 'pending_${item['id']}',
        fecha: result.fecha,
        comercio: result.comercio,
        moneda: result.moneda,
        totalOriginal: (totalOrig * 100).round(),
        totalUsd: (totalUsd * 100).round(),
        tasaCambio: tasa,
        categoria: 'Pendiente',
        creadoEn: DateTime.now().toIso8601String(),
        items: result.items,
        rutaFotoLocal: imagePath,
      );

      if (query.isEmpty) {
        pendingGastos.add(dummyGasto);
      } else {
        final matchComercio = _normalizeText(dummyGasto.comercio).contains(query);
        final matchItems = dummyGasto.items.any((it) => _normalizeText(it.descripcion).contains(query));
        if (matchComercio || matchItems) pendingGastos.add(dummyGasto);
      }
    }

    // Ordenar descendente y agrupar por fecha
    final allGastos = [...pendingGastos, ...filteredGastos];
    final sortedGastos = List<GastoModel>.from(allGastos)
      ..sort((a, b) => b.fecha.compareTo(a.fecha));

    final Map<String, List<GastoModel>> groupedGastos = {};
    for (final gasto in sortedGastos) {
      final header = _getGroupHeader(gasto.fecha);
      groupedGastos.putIfAbsent(header, () => []).add(gasto);
    }

    final List<_HistoryRowItem> flatHistoryItems = [];
    for (final entry in groupedGastos.entries) {
      flatHistoryItems.add(_HistoryHeaderRow(entry.key));
      for (final gasto in entry.value) {
        flatHistoryItems.add(_HistoryGastoRow(gasto));
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                key: const Key('expense_history_search_field'),
                controller: _searchCtrl,
                autofocus: true,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 16),
                decoration: const InputDecoration(
                  hintText: 'Buscar por comercio o producto...',
                  hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 14),
                  border: InputBorder.none,
                ),
                onChanged: (val) {
                  if (_allGastos == null) {
                    _cargarTodosLosGastos();
                  }
                  setState(() {
                    _searchQuery = val;
                  });
                },
              )
            : const Text('Gastos'),
        actions: [
          if (!_isSearching) ...[
            const AppBarMonthSelector(keyPrefix: 'expense_history_'),
            const SizedBox(width: 4),
            const AppBarPrivacyButton(keyPrefix: 'expense_history_'),
            const SizedBox(width: 4),
          ],
          IconButton(
            key: const Key('expense_history_search_toggle'),
            icon: Icon(
              _isSearching ? Icons.close : Icons.search,
              size: 19,
              color: AppColors.textPrimary,
            ),
            tooltip: _isSearching ? 'Cerrar búsqueda' : 'Buscar',
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.border, width: 1),
              shape: const CircleBorder(),
              minimumSize: const Size(34, 34),
              maximumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () {
              if (_isSearching) {
                closeSearch();
              } else {
                activateSearch();
              }
            },
          ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('expense_history_ai_chat_button'),
            icon: const Icon(
              Icons.auto_awesome,
              size: 19,
              color: AppColors.textPrimary,
            ),
            tooltip: 'Asistente IA',
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.border, width: 1),
              shape: const CircleBorder(),
              minimumSize: const Size(34, 34),
              maximumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: widget.onNavigateToChat,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          const GlobalScanQueueBanner(),
          // Selector de Mes o indicador de búsqueda global
          if (!isSearchingGlobal) ...[
            _buildMonthlySummaryStrip(gastoProvider, settings, filteredGastos),
            _buildFilterChipsRow(),
            if (commitmentsProvider != null &&
                commitmentsProvider.resumen.tienePendientes) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Material(
                  key: const Key('expense_history_commitments_strip'),
                  color: AppColors.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      if (widget.onNavigateToCommitments != null) {
                        widget.onNavigateToCommitments!();
                        return;
                      }
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CommitmentsScreen()),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: AppColors.primaryDark,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Por pagar en ${DateFormatter.getMonthName(gastoProvider.selectedMonth)}: '
                              '${CurrencyFormatter.formatAmountMaybeMasked(commitmentsProvider.resumen.totalEnLente(settings.monedaPrincipal), settings.monedaPrincipal, hideAmounts: settings.modoPrivacidad)} '
                              '(${commitmentsProvider.resumen.cantidadPendientes})',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'Ver',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
          ] else ...[
            Padding(
              key: const Key('expense_history_search_status_padding'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  const Icon(Icons.travel_explore, size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Búsqueda en todo el historial (${filteredGastos.length} ${filteredGastos.length == 1 ? 'resultado' : 'resultados'})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_searchQuery.trim().length >= 2)
              Padding(
                key: const Key('expense_history_radar_shortcut_padding'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Material(
                  color: const Color(0xFFFFFDF5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.primaryDark, width: 1.2),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('expense_history_radar_shortcut'),
                    onTap: () {
                      final term = _searchQuery.trim();
                      FocusScope.of(context).unfocus();
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => PriceRadarScreen(
                            showBackButton: true,
                            initialQuery: term,
                          ),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      child: Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: AppColors.primaryLight,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.primaryDark),
                            ),
                            child: const Icon(
                              Icons.trending_up_rounded,
                              size: 15,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Comparar "${_searchQuery.trim()}" en Radar de Precios',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: AppColors.textPrimary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            KeyedSubtree(
              key: const Key('expense_history_filter_chips_box'),
              child: _buildFilterChipsRow(),
            ),
            const SizedBox(height: 6),
          ],

          // Lista de Gastos agrupada por fecha
          Expanded(
            child: gastoProvider.isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  )
                : sortedGastos.isEmpty
                    ? _buildEmptyState(query.isNotEmpty || _onlyWithReceipt || _onlyFixed || _selectedCategory != null)
                    : ListView.builder(
                        padding: const EdgeInsets.only(left: 16, right: 16, top: 4, bottom: 80),
                        itemCount: flatHistoryItems.length,
                        itemBuilder: (context, index) {
                          final rowItem = flatHistoryItems[index];
                          if (rowItem is _HistoryHeaderRow) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 14, bottom: 6),
                              child: Text(
                                rowItem.title,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            );
                          }
                          final gasto = (rowItem as _HistoryGastoRow).gasto;
                          if (gasto.categoria == 'Pendiente' && gasto.uuid.startsWith('pending_')) {
                            final queueItemId = int.parse(gasto.uuid.split('_')[1]);
                            final result = readyItemResults[queueItemId];
                            if (result == null) return const SizedBox.shrink();
                            final file = readyItemFiles[queueItemId];

                            return PendingExpenseCard(
                              key: ValueKey('history_${gasto.uuid}'),
                              gasto: gasto,
                              monedaPrincipal: settings.monedaPrincipal,
                              tasaCambio: settings.tasaCambioVesUsd,
                              tasaEur: settings.tasaCambioVesEur,
                              tasaUsdt: settings.tasaCambioVesUsdt,
                              hideAmounts: settings.modoPrivacidad,
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => ReviewExpenseScreen(
                                      imageFile: file,
                                      extractedData: result,
                                      queueItemId: queueItemId,
                                    ),
                                  ),
                                ).then((_) {
                                  scanQueue.loadReadyItems();
                                });
                              },
                            );
                          }

                          final bool isFixed = fixedUuids.contains(gasto.uuid);
                          return ExpenseCard(
                            key: ValueKey('history_${gasto.id ?? gasto.comercio}_${gasto.uuid}'),
                            gasto: gasto,
                            monedaPrincipal: settings.monedaPrincipal,
                            tasaCambio: settings.tasaCambioVesUsd,
                            tasaEur: settings.tasaCambioVesEur,
                            tasaUsdt: settings.tasaCambioVesUsdt,
                            showDirectItemBreakdown: true,
                            initiallyExpanded: query.isNotEmpty && gasto.items.any((item) => _normalizeText(item.descripcion).contains(query)),
                            searchQuery: query,
                            hideAmounts: settings.modoPrivacidad,
                            isFixedExpense: isFixed,
                            onEdit: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => ReviewExpenseScreen(
                                    existingGasto: gasto,
                                    hideItemsSection: isFixed && gasto.items.isEmpty,
                                  ),
                                ),
                              ).then((_) {
                                if (_isSearching) {
                                  _allGastos = null;
                                  _cargarTodosLosGastos();
                                }
                              });
                            },
                            onDuplicate: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => ReviewExpenseScreen(
                                    templateGasto: gasto,
                                    hideItemsSection: isFixed && gasto.items.isEmpty,
                                  ),
                                ),
                              ).then((_) {
                                if (_isSearching) {
                                  _allGastos = null;
                                  _cargarTodosLosGastos();
                                }
                              });
                            },
                            onMakeFixed: () async {
                              final created = await CommitmentTemplateSheet.show(
                                context,
                                fromExpense: gasto,
                              );
                              if (created != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppColors.primaryDark,
                                    duration: const Duration(seconds: 2),
                                    content: Text(
                                      'Gasto fijo "${created.comercio}" guardado',
                                      style: const TextStyle(
                                        color: Colors.black,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                );
                              }
                            },
                            onDelete: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  backgroundColor: AppColors.card,
                                  title: const Text('Eliminar Factura',
                                      style: TextStyle(color: AppColors.textPrimary)),
                                  content: Text(
                                    '¿Deseas eliminar el gasto de "${gasto.comercio}"?',
                                    style: const TextStyle(color: AppColors.textSecondary),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, false),
                                      child: const Text('Cancelar',
                                          style: TextStyle(color: AppColors.textSecondary)),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Eliminar',
                                          style: TextStyle(color: AppColors.error)),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true && gasto.id != null) {
                                await gastoProvider.eliminarGasto(gasto.id!);
                                if (_isSearching) {
                                  _allGastos = null;
                                  _cargarTodosLosGastos();
                                }
                              }
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildMonthlySummaryStrip(GastoProvider gastoProvider, SettingsProvider settings, List<GastoModel> currentGastos) {
    final double tasa = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 1.0;

    final double sumUsd;
    final double sumVes;
    final double sumUsdt;
    if (_selectedCategory == null && !_onlyWithReceipt && !_onlyFixed) {
      sumUsd = gastoProvider.totalMesUsd;
      sumVes = gastoProvider.totalMesVes;
      sumUsdt = gastoProvider.totalMesUsdt;
    } else {
      sumUsd = currentGastos.fold(0.0, (acc, g) => acc + g.totalUsdDisplay);
      sumUsdt = currentGastos.fold(0.0, (acc, g) => acc + (g.totalUsdtDisplay ?? (g.moneda == 'USD' ? g.totalUsdDisplay : 0.0)));
      sumVes = currentGastos.fold(0.0, (acc, g) {
        final double t = g.tasaCambio > 0 ? g.tasaCambio : tasa;
        return acc + (g.moneda == 'VES' ? g.totalOriginalDisplay : g.totalUsdDisplay * t);
      });
    }

    final String primaryFormatted = settings.modoPrivacidad
        ? CurrencyFormatter.formatMasked(settings.monedaPrincipal)
        : CurrencyFormatter.formatPreferido(
            sumUsd,
            sumVes,
            tasa,
            settings.monedaPrincipal,
            tasaEur: settings.tasaCambioVesEur,
            tasaUsdt: settings.tasaCambioVesUsdt,
            totalUsdt: sumUsdt,
          );

    final int count = currentGastos.length;
    final String countStr = count == 1 ? '1 compra' : '$count compras';

    return Center(
      child: Container(
        key: const Key('expense_history_monthly_summary_strip'),
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.cardLighter,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long_outlined, size: 16, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Text(
                'Total gastado ($countStr): ',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                primaryFormatted,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChipsRow() {
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _buildChipItem(
            key: const Key('expense_filter_chip_all'),
            label: 'Todos',
            isSelected: _selectedCategory == null && !_onlyWithReceipt && !_onlyFixed,
            onTap: () {
              setState(() {
                _selectedCategory = null;
                _onlyWithReceipt = false;
                _onlyFixed = false;
              });
            },
          ),
          const SizedBox(width: 8),
          _buildChipItem(
            key: const Key('expense_history_receipt_filter_toggle'),
            label: '🧾 Con comprobante',
            isSelected: _onlyWithReceipt,
            onTap: () {
              setState(() {
                _onlyWithReceipt = !_onlyWithReceipt;
              });
            },
          ),
          const SizedBox(width: 8),
          _buildChipItem(
            key: const Key('expense_filter_chip_fixed'),
            label: 'Fijos',
            icon: Icons.event_repeat_rounded,
            isSelected: _onlyFixed,
            onTap: () {
              setState(() {
                _onlyFixed = !_onlyFixed;
              });
            },
          ),
          const SizedBox(width: 8),
          for (final cat in AppConstants.categorias) ...[
            _buildChipItem(
              key: Key('expense_filter_chip_${cat.toLowerCase()}'),
              label: cat,
              icon: AppConstants.getCategoryIcon(cat),
              isSelected: _selectedCategory == cat,
              onTap: () {
                setState(() {
                  _selectedCategory = (_selectedCategory == cat) ? null : cat;
                });
              },
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildChipItem({
    required Key key,
    required String label,
    IconData? icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : AppColors.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? AppColors.primaryDark : AppColors.border,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: isSelected ? Colors.black : AppColors.textSecondary,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? Colors.black : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isFiltered) {
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final now = DateTime.now();
    final isCurrentMonth = (now.year == gastoProvider.selectedYear && now.month == gastoProvider.selectedMonth);
    final mesActualNombre = DateFormatter.getMonthName(now.month);
    final mesSeleccionadoNombre = DateFormatter.getMonthName(gastoProvider.selectedMonth);

    final ultimo = gastoProvider.ultimoMesConGastos;
    final int? ultimoAnio = ultimo?['year'];
    final int? ultimoMes = ultimo?['month'];

    final bool ultimoEsMesActual = ultimo != null &&
        ultimoAnio == now.year &&
        ultimoMes == now.month;

    final int selectedYm = gastoProvider.selectedYear * 12 + gastoProvider.selectedMonth;
    final int currentYm = now.year * 12 + now.month;
    final int? ultimoYm = (ultimoAnio != null && ultimoMes != null)
        ? (ultimoAnio * 12 + ultimoMes)
        : null;

    final bool tieneGastosEnOtroMes = !isFiltered &&
        !isCurrentMonth &&
        ultimo != null &&
        ultimoAnio != null &&
        ultimoMes != null &&
        (ultimoAnio != gastoProvider.selectedYear || ultimoMes != gastoProvider.selectedMonth);
    final String? ultimoMesNombre = tieneGastosEnOtroMes ? DateFormatter.getMonthName(ultimoMes) : null;

    final String titulo = isFiltered
        ? 'No se encontraron gastos'
        : (isCurrentMonth
            ? 'Sin facturas este mes'
            : 'Sin facturas en $mesSeleccionadoNombre ${gastoProvider.selectedYear}');

    final String subtitulo = isFiltered
        ? 'Intenta con otro término o filtro de categoría.'
        : (isCurrentMonth
            ? 'Registra tu primera compra del mes con el botón "+" o escanea un recibo para empezar.'
            : (tieneGastosEnOtroMes
                ? 'Tienes compras registradas en $ultimoMesNombre $ultimoAnio.'
                : 'Estás consultando un período sin compras.'));

    return Center(
      child: Container(
        padding: const EdgeInsets.all(28),
        margin: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isFiltered
                  ? Icons.search_off_rounded
                  : (tieneGastosEnOtroMes ? Icons.calendar_today_outlined : Icons.receipt_long_outlined),
              size: 44,
              color: tieneGastosEnOtroMes ? AppColors.primaryDark : AppColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              titulo,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitulo,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
            if (!isCurrentMonth && !isFiltered && ultimoEsMesActual) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('empty_state_return_to_current_month_btn'),
                  onPressed: () => gastoProvider.resetearAMesActual(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    elevation: 0,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: currentYm < selectedYm
                        ? [
                            const Icon(Icons.arrow_back, size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Volver al mes actual ($mesActualNombre ${now.year})',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ]
                        : [
                            Text(
                              'Volver al mes actual ($mesActualNombre ${now.year})',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward, size: 16),
                          ],
                  ),
                ),
              ),
            ],
            if (tieneGastosEnOtroMes && !ultimoEsMesActual) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('empty_state_jump_to_latest_btn'),
                  onPressed: () => gastoProvider.cambiarMes(ultimoAnio, ultimoMes),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    elevation: 0,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: (ultimoYm != null && ultimoYm < selectedYm)
                        ? [
                            const Icon(Icons.arrow_back, size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Ver gastos de $ultimoMesNombre $ultimoAnio',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ]
                        : [
                            Text(
                              'Ver gastos de $ultimoMesNombre $ultimoAnio',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward, size: 16),
                          ],
                  ),
                ),
              ),
            ],
            if (!isCurrentMonth && !isFiltered && !ultimoEsMesActual) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('empty_state_return_to_current_month_btn'),
                  onPressed: () => gastoProvider.resetearAMesActual(),
                  icon: const Icon(Icons.today, size: 16, color: AppColors.textSecondary),
                  label: Text(
                    'Volver a $mesActualNombre ${now.year} (Mes actual)',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD1D5DB), width: 1.2),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

abstract class _HistoryRowItem {
  const _HistoryRowItem();
}

class _HistoryHeaderRow extends _HistoryRowItem {
  final String title;
  const _HistoryHeaderRow(this.title);
}

class _HistoryGastoRow extends _HistoryRowItem {
  final GastoModel gasto;
  const _HistoryGastoRow(this.gasto);
}
