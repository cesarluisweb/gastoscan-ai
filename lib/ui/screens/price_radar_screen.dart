import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/datasources/remote/gemini_service.dart';
import '../../data/models/gasto_model.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../domain/radar/price_radar_models.dart';
import '../../providers/gasto_provider.dart';
import '../../services/connectivity_service.dart';
import '../../services/image_service.dart';
import '../../services/price_radar_override_store.dart';
import '../widgets/price_radar_measure_sheet.dart';
import '../widgets/voice_price_list_sheet.dart';
import 'price_list_detail_screen.dart';
import 'review_expense_screen.dart';
import 'review_price_list_screen.dart';

typedef PriceRadarEntriesLoader = Future<List<PriceRadarEntry>> Function({
  required int diasVentana,
  DateTime? referenceDate,
});

typedef PriceRadarGastoLoader = Future<GastoModel?> Function(int gastoId);

typedef PriceListScannerCallback = Future<PriceListExtractionResult?> Function(
  ImageSource source,
);

typedef RadarObservationDeleter = Future<int> Function(int observacionId);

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

  /// Inyección opcional para pruebas de escaneo de listas de precios (RADAR-04).
  final PriceListScannerCallback? priceListScanner;

  /// Inyección opcional para pruebas de guardado en lote (RADAR-04).
  final RadarObservationsBatchSaver? onSavePriceListBatch;

  /// Inyección opcional para pruebas de borrado de observación de lista (RADAR-04).
  final RadarObservationDeleter? onDeleteObservation;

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
    this.priceListScanner,
    this.onSavePriceListBatch,
    this.onDeleteObservation,
  });

  @override
  State<PriceRadarScreen> createState() => PriceRadarScreenState();
}

class PriceRadarScreenState extends State<PriceRadarScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  int _windowDays = 60;
  bool _isLoading = true;
  bool _isLoadingAll = false;
  String? _loadError;
  List<PriceRadarEntry> _allEntries60 = const [];
  List<PriceRadarEntry>? _allEntriesAll;
  Map<String, RadarMeasureOverride> _measureOverrides = const {};
  String _searchQuery = '';
  String? _selectedProductBaseKey;
  bool _openedDirectlyToProduct = false;
  RadarSortMode _sortMode = RadarSortMode.lowestPrice;
  String? _selectedCommerceNorm;
  RadarSourceFilter _sourceFilter = RadarSourceFilter.all;
  bool _isScanningPriceList = false;
  int _loadGeneration = 0;

  bool get _isAllTime => _windowDays <= PriceRadarEngine.allTimeWindowDays;

  List<PriceRadarEntry> get _activeEntries =>
      _isAllTime ? (_allEntriesAll ?? _allEntries60) : _allEntries60;

  bool get _hasAnyPriceListEntries =>
      _activeEntries.any((e) => e.isPriceList);

  List<RadarPriceListSummary> get _priceListSummaries =>
      PriceRadarEngine.buildPriceListSummaries(
        _activeEntries,
        windowDays: _windowDays,
      );

  List<PriceRadarEntry> get _filteredActiveEntries =>
      PriceRadarEngine.filterBySource(_activeEntries, _sourceFilter);

  PriceRadarEntriesLoader get _entriesLoader =>
      widget.entriesLoader ??
      ({required int diasVentana, DateTime? referenceDate}) =>
          DatabaseHelper.instance.getPriceRadarEntries(
            diasVentana: diasVentana,
            referenceDate: referenceDate,
          );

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
        _isLoadingAll = false;
        _loadError = null;
      });
    }
    try {
      final loader = _entriesLoader;
      final store = widget.overrideStore ?? const PriceRadarOverrideStore();
      final entries60 = await loader(
        diasVentana: 60,
        referenceDate: widget.currentDate,
      );
      List<PriceRadarEntry>? entriesAll;
      if (_isAllTime) {
        entriesAll = await loader(
          diasVentana: PriceRadarEngine.allTimeWindowDays,
          referenceDate: widget.currentDate,
        );
      }
      final loadedOverrides = await store.loadOverrides();
      if (!mounted || gen != _loadGeneration) return;

      final activeList = _isAllTime ? (entriesAll ?? entries60) : entries60;
      String? resolvedSelectedKey = _selectedProductBaseKey;
      RadarSortMode resolvedSort = _sortMode;

      if (resolvedSelectedKey != null) {
        final groups = PriceRadarEngine.buildProductGroups(
          activeList,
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
        _allEntries60 = entries60;
        _allEntriesAll = entriesAll;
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
        _isLoadingAll = false;
        _loadError = 'No pudimos cargar tu historial de precios.';
      });
    }
  }

  Future<void> _selectWindow(int days) async {
    if (_windowDays == days && !_isLoadingAll) return;

    final bool wantsAll = days <= PriceRadarEngine.allTimeWindowDays;
    if (wantsAll && _allEntriesAll == null) {
      final gen = ++_loadGeneration;
      setState(() {
        _windowDays = days;
        _isLoadingAll = true;
        _loadError = null;
        _selectedCommerceNorm = null;
      });
      try {
        final loadedAll = await _entriesLoader(
          diasVentana: PriceRadarEngine.allTimeWindowDays,
          referenceDate: widget.currentDate,
        );
        if (!mounted || gen != _loadGeneration) return;

        String? nextSelectedKey = _selectedProductBaseKey;
        bool nextOpenedDirectly = _openedDirectlyToProduct;
        RadarSortMode nextSort = _sortMode;
        if (nextSelectedKey != null) {
          final nextGroups = PriceRadarEngine.buildProductGroups(
            loadedAll,
            windowDays: days,
            measureOverrides: _measureOverrides,
          );
          final match = nextGroups.cast<PriceRadarProductGroup?>().firstWhere(
                (g) => g!.baseKey == nextSelectedKey,
                orElse: () => null,
              );
          if (match != null) {
            nextSort = match.defaultSortMode;
          } else {
            nextSelectedKey = null;
            nextOpenedDirectly = false;
          }
        }

        setState(() {
          _allEntriesAll = loadedAll;
          _isLoadingAll = false;
          _selectedProductBaseKey = nextSelectedKey;
          _openedDirectlyToProduct = nextOpenedDirectly;
          _sortMode = nextSort;
        });
      } catch (e, stackTrace) {
        debugPrint('Error en PriceRadarScreen._selectWindow(Todo): $e\n$stackTrace');
        if (!mounted || gen != _loadGeneration) return;
        setState(() {
          _isLoadingAll = false;
          _windowDays = 60;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No pudimos cargar todo el historial.',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    final List<PriceRadarEntry> nextSource =
        wantsAll ? (_allEntriesAll ?? _allEntries60) : _allEntries60;
    String? nextSelectedKey = _selectedProductBaseKey;
    bool nextOpenedDirectly = _openedDirectlyToProduct;
    RadarSortMode nextSort = _sortMode;
    if (nextSelectedKey != null) {
      final nextGroups = PriceRadarEngine.buildProductGroups(
        nextSource,
        windowDays: days,
        measureOverrides: _measureOverrides,
      );
      final match = nextGroups.cast<PriceRadarProductGroup?>().firstWhere(
            (g) => g!.baseKey == nextSelectedKey,
            orElse: () => null,
          );
      if (match != null) {
        nextSort = match.defaultSortMode;
      } else {
        nextSelectedKey = null;
        nextOpenedDirectly = false;
      }
    }
    setState(() {
      _windowDays = days;
      _isLoadingAll = false;
      _selectedCommerceNorm = null;
      _selectedProductBaseKey = nextSelectedKey;
      _openedDirectlyToProduct = nextOpenedDirectly;
      _sortMode = nextSort;
    });
  }

  void _openProductDetail(PriceRadarProductGroup group) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selectedProductBaseKey = group.baseKey;
      _sortMode = group.defaultSortMode;
      _selectedCommerceNorm = null;
    });
  }

  /// Maneja una pulsación de retroceso interna (ej. desde `MoreScreenState.handleSubViewBack`).
  /// Retorna `true` si cerró un nivel interno (vista detalle → tablero del Radar)
  /// y `false` si ya está en la raíz del Radar y corresponde salir a la pantalla anterior.
  bool handleBackPress() {
    FocusScope.of(context).unfocus();
    if (_selectedProductBaseKey != null && !_openedDirectlyToProduct) {
      setState(() {
        _selectedProductBaseKey = null;
        _selectedCommerceNorm = null;
      });
      return true;
    }
    return false;
  }

  void _handleBack() {
    if (handleBackPress()) return;
    if (widget.onBack != null) {
      widget.onBack!();
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  Future<void> _openObservationSheet(PriceRadarEntry entry) async {
    final obsId = entry.observacionId;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.descripcion,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _buildListSourceBadge(),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetCtx),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: AppColors.textSecondary,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      _obsDetailRow('Comercio', entry.comercio),
                      const SizedBox(height: 6),
                      _obsDetailRow(
                        'Precio observado',
                        '${_formatUsd(entry.unitPriceUsd)} (${entry.packLabel})',
                      ),
                      const SizedBox(height: 6),
                      _obsDetailRow('Fecha', '${_formatAge(entry.ageDays)} · ${entry.fecha}'),
                      const SizedBox(height: 6),
                      _obsDetailRow('Origen', 'Lista de precios (no es un gasto)'),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (obsId != null && obsId > 0)
                        TextButton(
                          key: const Key('price_radar_delete_obs_btn'),
                          onPressed: () async {
                            Navigator.pop(sheetCtx);
                            await _deleteObservation(obsId);
                          },
                          child: const Text(
                            'Eliminar del Radar',
                            style: TextStyle(
                              color: AppColors.error,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(sheetCtx),
                        child: const Text(
                          'Cerrar',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _obsDetailRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _deleteObservation(int obsId) async {
    try {
      final deleter = widget.onDeleteObservation ??
          DatabaseHelper.instance.softDeleteRadarObservation;
      await deleter(obsId);
      if (!mounted) return;
      await _loadEntries();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Precio eliminado del Radar.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('Error eliminando observación en PriceRadarScreen: $e\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos eliminar este precio.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  double _resolveCurrentBcvRate() {
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      if (gastoProvider.tasaUsd > 0) return gastoProvider.tasaUsd;
    } on ProviderNotFoundException {
      // Tests sin GastoProvider en el árbol
    }
    return 0.0;
  }

  Future<void> _openScanPriceListSheet() async {
    if (_isScanningPriceList) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Registrar precios en Radar',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetCtx),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: AppColors.textSecondary,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const Text(
                  'Se guardan solo en tu Radar, sin afectar tu presupuesto ni crear gastos.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                _buildSourceOptionTile(
                  keyName: 'price_radar_scan_camera_opt',
                  icon: Icons.photo_camera_outlined,
                  title: 'Tomar foto',
                  subtitle: 'Pizarra, cartel o hablador del comercio',
                  onTap: () => Navigator.pop(sheetCtx, 'camera'),
                ),
                const SizedBox(height: 8),
                _buildSourceOptionTile(
                  keyName: 'price_radar_scan_gallery_opt',
                  icon: Icons.photo_library_outlined,
                  title: 'Elegir de galería',
                  subtitle: 'Lista de WhatsApp o captura de catálogo',
                  onTap: () => Navigator.pop(sheetCtx, 'gallery'),
                ),
                const SizedBox(height: 8),
                _buildSourceOptionTile(
                  keyName: 'price_radar_voice_opt',
                  icon: Icons.mic_none_outlined,
                  title: 'Dictar precios',
                  subtitle: 'Habla o pega una lista de texto',
                  onTap: () => Navigator.pop(sheetCtx, 'voice'),
                ),
                const SizedBox(height: 8),
                _buildSourceOptionTile(
                  keyName: 'price_radar_manual_opt',
                  icon: Icons.edit_outlined,
                  title: 'Agregar manual',
                  subtitle: 'Escribe producto, precio y comercio sin internet',
                  onTap: () => Navigator.pop(sheetCtx, 'manual'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted) return;
    if (action == 'camera') {
      await _runPriceListScan(ImageSource.camera);
    } else if (action == 'gallery') {
      await _runPriceListScan(ImageSource.gallery);
    } else if (action == 'voice') {
      await _runVoicePriceList();
    } else if (action == 'manual') {
      await _openManualPriceList();
    }
  }

  Future<void> _openManualPriceList() async {
    final savedCount = await Navigator.push<int>(
      context,
      MaterialPageRoute<int>(
        builder: (_) => ReviewPriceListScreen(
          extraction: const PriceListExtractionResult(items: []),
          bcvRate: _resolveCurrentBcvRate(),
          currentDate: widget.currentDate,
          onSaveBatch: widget.onSavePriceListBatch,
        ),
      ),
    );
    if (!mounted) return;
    if (savedCount != null && savedCount > 0) {
      await _loadEntries();
      if (!mounted) return;
      final msg = savedCount == 1
          ? '1 precio guardado en tu Radar.'
          : '$savedCount precios guardados en tu Radar.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(color: Colors.black)),
          backgroundColor: AppColors.primaryDark,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _runVoicePriceList() async {
    final spoken = await VoicePriceListSheet.show(context);
    if (spoken == null || spoken.trim().isEmpty || !mounted) return;
    setState(() => _isScanningPriceList = true);
    try {
      final connected = await ConnectivityService.instance.isConnected();
      if (!connected) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Necesitas internet para interpretar precios dictados.',
                style: TextStyle(color: Colors.black),
              ),
              backgroundColor: AppColors.primaryDark,
              duration: Duration(seconds: 2),
            ),
          );
        }
        return;
      }
      final gemini = GeminiService();
      PriceListExtractionResult extraction;
      try {
        extraction = await gemini.analyzePriceListText(text: spoken);
      } finally {
        gemini.close();
      }
      if (!mounted) return;
      if (extraction.items.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No detectamos precios claros. Puedes agregarlos manualmente.',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: Duration(seconds: 3),
          ),
        );
        return;
      }
      final savedCount = await Navigator.push<int>(
        context,
        MaterialPageRoute<int>(
          builder: (_) => ReviewPriceListScreen(
            extraction: extraction,
            bcvRate: _resolveCurrentBcvRate(),
            currentDate: widget.currentDate,
            onSaveBatch: widget.onSavePriceListBatch,
          ),
        ),
      );
      if (!mounted) return;
      if (savedCount != null && savedCount > 0) {
        await _loadEntries();
        if (!mounted) return;
        final msg = savedCount == 1
            ? '1 precio guardado en tu Radar.'
            : '$savedCount precios guardados en tu Radar.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg, style: const TextStyle(color: Colors.black)),
            backgroundColor: AppColors.primaryDark,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Error interpretando dictado de precios: $e\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos interpretar los precios dictados. Intenta nuevamente.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 3),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isScanningPriceList = false);
      }
    }
  }

  Future<void> _openPriceListSummary(RadarPriceListSummary summary) async {
    final result = await Navigator.push<PriceListDetailResult>(
      context,
      MaterialPageRoute<PriceListDetailResult>(
        builder: (_) => PriceListDetailScreen(
          summary: summary,
          bcvRate: _resolveCurrentBcvRate(),
          currentDate: widget.currentDate,
          onSaveBatch: widget.onSavePriceListBatch,
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result.modified) {
      await _loadEntries();
    }
    final targetKey = result.compareProductBaseKey;
    if (targetKey != null && targetKey.isNotEmpty && mounted) {
      final groups = PriceRadarEngine.buildProductGroups(
        _activeEntries,
        windowDays: _windowDays,
        measureOverrides: _measureOverrides,
      );
      final match = groups.cast<PriceRadarProductGroup?>().firstWhere(
            (g) => g!.baseKey == targetKey,
            orElse: () => null,
          );
      if (match != null) {
        setState(() {
          _sourceFilter = RadarSourceFilter.all;
          _selectedProductBaseKey = match.baseKey;
          _sortMode = match.defaultSortMode;
          _selectedCommerceNorm = null;
        });
      }
    }
  }

  Widget _buildSourceOptionTile({
    required String keyName,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key(keyName),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.primaryDark),
                ),
                child: Icon(icon, size: 20, color: AppColors.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _runPriceListScan(ImageSource source) async {
    setState(() => _isScanningPriceList = true);
    File? pickedTempFile;
    try {
      PriceListExtractionResult? extraction;
      if (widget.priceListScanner != null) {
        extraction = await widget.priceListScanner!(source);
      } else {
        final connected = await ConnectivityService.instance.isConnected();
        if (!connected) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Necesitas internet para leer una lista de precios.',
                  style: TextStyle(color: Colors.black),
                ),
                backgroundColor: AppColors.primaryDark,
                duration: Duration(seconds: 2),
              ),
            );
          }
          return;
        }
        final picker = ImagePicker();
        final xfile = await picker.pickImage(source: source);
        if (xfile == null) return;
        pickedTempFile = File(xfile.path);
        final bytes = await ImageService.compressImage(pickedTempFile);
        final gemini = GeminiService();
        try {
          extraction = await gemini.analyzePriceListImage(imageBytes: bytes);
        } finally {
          gemini.close();
        }
      }

      if (!mounted || extraction == null) return;
      if (extraction.items.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No detectamos precios en esa imagen. Intenta con una foto más clara.',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: Duration(seconds: 3),
          ),
        );
        return;
      }

      final resolvedExtraction = extraction;
      final bcvRate = _resolveCurrentBcvRate();
      final savedCount = await Navigator.push<int>(
        context,
        MaterialPageRoute<int>(
          builder: (_) => ReviewPriceListScreen(
            extraction: resolvedExtraction,
            bcvRate: bcvRate,
            imageFile: pickedTempFile,
            currentDate: widget.currentDate,
            onSaveBatch: widget.onSavePriceListBatch,
          ),
        ),
      );
      if (!mounted) return;
      if (savedCount != null && savedCount > 0) {
        await _loadEntries();
        if (!mounted) return;
        final msg = savedCount == 1
            ? '1 precio guardado en tu Radar.'
            : '$savedCount precios guardados en tu Radar.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              msg,
              style: const TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Error escaneando lista de precios en PriceRadarScreen: $e\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos leer la lista de precios. Intenta nuevamente.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 3),
        ),
      );
    } finally {
      if (source == ImageSource.camera && pickedTempFile != null) {
        await ImageService.deleteTempFile(pickedTempFile);
      }
      if (mounted) {
        setState(() => _isScanningPriceList = false);
      }
    }
  }

  Widget _buildListSourceBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.cardLighter,
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Text(
        'Lista',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: AppColors.textSpent,
        ),
      ),
    );
  }

  Future<void> _openGasto(PriceRadarEntry entry) async {
    if (entry.isPriceList) {
      await _openObservationSheet(entry);
      return;
    }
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
      _activeEntries,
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
    if (days < 60) return 'Hace $days días';
    if (days < 365) {
      final int months = math.max(2, days ~/ 30);
      return 'Hace $months meses';
    }
    final int years = days ~/ 365;
    return years == 1 ? 'Hace 1 año' : 'Hace $years años';
  }

  @override
  Widget build(BuildContext context) {
    final allGroups = PriceRadarEngine.buildProductGroups(
      _filteredActiveEntries,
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
    // Si está embebido dentro de MainScreen/MoreScreen (widget.onBack != null),
    // el único PopScope de esa ModalRoute es el de MainScreen, que delega a
    // MoreScreenState.handleSubViewBack() -> PriceRadarScreenState.handleBackPress().
    // Declarar un segundo PopScope en la misma ModalRoute dispara ambos callbacks en el mismo Back.
    final bool interceptPop =
        widget.onBack == null && inDetail && !_openedDirectlyToProduct;

    return PopScope(
      canPop: !interceptPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (interceptPop) {
          handleBackPress();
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
    final bool hasLeading = widget.showBackButton || activeProduct != null;

    return AppBar(
      titleSpacing: hasLeading ? 0 : null,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.bold,
        ),
      ),
      leading: hasLeading
          ? IconButton(
              key: const Key('price_radar_back_btn'),
              icon: const Icon(Icons.arrow_back),
              onPressed: _handleBack,
            )
          : null,
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Center(
            child: activeProduct != null
                ? (activeProduct.canEditManualMeasure
                    ? _buildMeasureButton(activeProduct)
                    : _buildWindowDropdown())
                : _buildAddPricesAppBarButton(),
          ),
        ),
      ],
    );
  }

  Widget _buildAddPricesAppBarButton() {
    return Material(
      color: AppColors.primary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: AppColors.primaryDark),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('price_radar_scan_list_btn'),
        onTap: _isScanningPriceList ? null : _openScanPriceListSheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isScanningPriceList)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.black,
                  ),
                )
              else
                const Icon(
                  Icons.add_rounded,
                  size: 16,
                  color: Colors.black,
                ),
              const SizedBox(width: 4),
              Text(
                _isScanningPriceList ? 'Leyendo...' : 'Precios',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _windowShortLabel {
    if (_isAllTime) return 'Todo';
    return '$_windowDays d';
  }

  Widget _buildWindowDropdown() {
    return PopupMenuButton<int>(
      key: const Key('price_radar_window_toggle'),
      tooltip: 'Cambiar período',
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      onSelected: _selectWindow,
      itemBuilder: (_) => [
        _buildWindowMenuItem(30, 'Últimos 30 días', 'price_radar_window_30d'),
        _buildWindowMenuItem(60, 'Últimos 60 días', 'price_radar_window_60d'),
        _buildWindowMenuItem(
          PriceRadarEngine.allTimeWindowDays,
          'Todo el historial',
          'price_radar_window_all',
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 12.5,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              _windowShortLabel,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(
              Icons.arrow_drop_down_rounded,
              size: 16,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<int> _buildWindowMenuItem(
    int days,
    String label,
    String keyName,
  ) {
    final bool selected = _windowDays == days;
    return PopupMenuItem<int>(
      key: Key(keyName),
      value: days,
      child: Row(
        children: [
          Icon(
            selected ? Icons.check_rounded : Icons.circle_outlined,
            size: 16,
            color: selected ? AppColors.textPrimary : AppColors.textMuted,
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              color: AppColors.textPrimary,
            ),
          ),
        ],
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

  Widget _buildPriceListsByStoreSection(
    List<RadarPriceListSummary> summaries,
  ) {
    if (summaries.isEmpty) {
      return _buildEmptyGlobalState();
    }
    return Column(
      key: const Key('price_radar_lists_by_store'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          'LISTAS POR COMERCIO (${summaries.length})',
          trailing: 'Toca para ver completa',
        ),
        const SizedBox(height: 8),
        ...summaries.map((summary) {
          final photoPath = summary.rutaFotoLocal?.trim();
          final hasPhoto = photoPath != null &&
              photoPath.isNotEmpty &&
              File(photoPath).existsSync();
          final parts = summary.fecha.split('-');
          final dateLabel = parts.length == 3
              ? '${parts[2]}/${parts[1]}/${parts[0]}'
              : summary.fecha;

          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: AppColors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('price_radar_list_card_${summary.listaKey}'),
                onTap: () => _openPriceListSummary(summary),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 44,
                          height: 44,
                          color: hasPhoto
                              ? Colors.black
                              : AppColors.primaryLight,
                          child: hasPhoto
                              ? Image.file(
                                  File(photoPath),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Icon(
                                    Icons.receipt_long_outlined,
                                    size: 20,
                                    color: AppColors.textPrimary,
                                  ),
                                )
                              : const Icon(
                                  Icons.list_alt_rounded,
                                  size: 20,
                                  color: AppColors.textPrimary,
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              summary.comercio,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_formatAge(summary.ageDays)} · $dateLabel · ${summary.itemCount} ${summary.itemCount == 1 ? 'producto' : 'productos'}',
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
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: AppColors.textMuted,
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
    final bool hasQuery = _searchQuery.trim().isNotEmpty;
    final List<PriceRadarProductGroup> rawFilteredGroups = !hasQuery
        ? allGroups
        : PriceRadarEngine.buildProductGroups(
            _filteredActiveEntries,
            windowDays: _windowDays,
            query: _searchQuery,
            measureOverrides: _measureOverrides,
          );

    // En vista general sin búsqueda (filtro Todos), priorizar compras habituales sobre productos solo de lista
    final List<PriceRadarProductGroup> filteredGroups;
    if (!hasQuery && _sourceFilter == RadarSourceFilter.all) {
      final purchaseBacked =
          rawFilteredGroups.where((g) => !g.isOnlyPriceList).toList();
      final listOnly =
          rawFilteredGroups.where((g) => g.isOnlyPriceList).toList();
      filteredGroups = [...purchaseBacked, ...listOnly];
    } else {
      filteredGroups = rawFilteredGroups;
    }

    final changes = !hasQuery
        ? PriceRadarEngine.recentChanges(allGroups, limit: 3)
        : const <PriceRadarProductGroup>[];

    final quickChips = allGroups.take(6).map((g) => g.displayName).toList();

    final String sectionTitle = hasQuery
        ? 'RESULTADOS (${filteredGroups.length})'
        : (_isAllTime ? 'TODO TU HISTORIAL' : 'TUS PRODUCTOS FRECUENTES');
    final String sectionTrailing = hasQuery
        ? 'Toca para comparar'
        : (_isAllTime ? 'Más recientes primero' : 'Toca para comparar');

    return CustomScrollView(
      key: const Key('price_radar_board_list'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (_isLoadingAll)
          const SliverToBoxAdapter(
            child: LinearProgressIndicator(
              key: Key('price_radar_loading_all_bar'),
              minHeight: 2,
              backgroundColor: AppColors.primaryLight,
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryDark),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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

                const SizedBox(height: 10),
                // [RADAR-04 v2 · Opción A] 1 fila compacta: Origen a la izquierda + Período 60 d ▾ a la derecha
                if (!_isLoadingAll)
                  Row(
                    key: const Key('price_radar_filters_bar'),
                    children: [
                      Expanded(
                        child: _hasAnyPriceListEntries
                            ? SizedBox(
                                key: const Key('price_radar_source_filter_row'),
                                height: 30,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  children: [
                                    _buildSourceFilterChip(
                                      filter: RadarSourceFilter.all,
                                      label: 'Todos',
                                    ),
                                    const SizedBox(width: 6),
                                    _buildSourceFilterChip(
                                      filter: RadarSourceFilter.purchases,
                                      label: 'Compras',
                                    ),
                                    const SizedBox(width: 6),
                                    _buildSourceFilterChip(
                                      filter: RadarSourceFilter.priceLists,
                                      label: 'Listas (${_priceListSummaries.length})',
                                    ),
                                  ],
                                ),
                              )
                            : const Text(
                                'Período de comparación',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      _buildWindowDropdown(),
                    ],
                  ),

                if (quickChips.isNotEmpty &&
                    !_isLoadingAll &&
                    _sourceFilter != RadarSourceFilter.priceLists) ...[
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
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Center(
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
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
        if (_isLoadingAll)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            sliver: SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'Consultando todo el historial...',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (_sourceFilter == RadarSourceFilter.priceLists && !hasQuery)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            sliver: SliverToBoxAdapter(
              child: _buildPriceListsByStoreSection(_priceListSummaries),
            ),
          )
        else if (allGroups.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            sliver: SliverToBoxAdapter(child: _buildEmptyGlobalState()),
          )
        else if (filteredGroups.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            sliver: SliverToBoxAdapter(child: _buildEmptySearchState()),
          )
        else ...[
          if (changes.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSectionHeader(sectionTitle, trailing: sectionTrailing),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            sliver: SliverList.builder(
              itemCount: filteredGroups.length,
              itemBuilder: (context, index) {
                final g = filteredGroups[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildBoardProductCard(g, keyPrefix: 'freq'),
                );
              },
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
    final bool hasBest = group.hasRecentBestPrice;
    final PriceRadarEntry best = hasBest
        ? (useNorm ? group.bestByNormalizedPrice : group.bestByUnitPrice)
        : group.latestEntry;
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
                              TextSpan(text: hasBest ? 'Mejor: ' : 'Última: '),
                              TextSpan(
                                text: best.comercio,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: hasBest
                                      ? AppColors.textPrimary
                                      : AppColors.textSecondary,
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
                        ] else if (!hasBest) ...[
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.cardLighter,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'Ref. vieja',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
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

    final bool hasRecentBest = group.hasRecentBestPrice;
    final PriceRadarEntry bestGlobal =
        hasRecentBest ? group.bestForSort(activeSort) : group.latestEntry;
    final double bestGlobalVal = hasRecentBest
        ? group.bestValueForSort(activeSort)
        : (useNorm &&
                bestGlobal.measure?.kind == group.unitKind &&
                bestGlobal.hasNormalizedPrice
            ? bestGlobal.normalizedPriceUsd
            : bestGlobal.unitPriceUsd);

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
        // Tarjeta destacada: Mejor precio registrado (<= 60 d) o Última referencia (> 60 d)
        Container(
          key: const Key('price_radar_best_price_card'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: hasRecentBest ? const Color(0xFFFFFDF5) : AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: hasRecentBest ? AppColors.primaryDark : AppColors.border,
              width: hasRecentBest ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: hasRecentBest
                          ? AppColors.primaryLight
                          : AppColors.cardLighter,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      hasRecentBest
                          ? '★ Mejor precio registrado'
                          : 'Última referencia',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: hasRecentBest
                            ? AppColors.textPrimary
                            : AppColors.markerNeutral,
                      ),
                    ),
                  ),
                  if (bestGlobal.isPriceList) _buildListSourceBadge(),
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
              if (!hasRecentBest) ...[
                const SizedBox(height: 6),
                const Text(
                  'Sin compras en los últimos 60 días. Mostramos la más reciente para no comparar contra precios desactualizados.',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ] else if (bestGlobal.ageDays > 30) ...[
                const SizedBox(height: 6),
                const Text(
                  'Sin compras en los últimos 30 días. Referencia vigente (≤ 60 días).',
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
          final bool isWinner = hasRecentBest && identical(entry, bestGlobal);
          final bool isLatestOld = !hasRecentBest && identical(entry, group.latestEntry);
          final double diffFromBest = displayPrice - bestGlobalVal;
          final bool showDiff = hasRecentBest &&
              !isWinner &&
              entrySuffix == suffix &&
              diffFromBest >= 0.01;
          final bool isOlder60 = entry.ageDays > PriceRadarEngine.maxRecentReferenceDays;
          final bool isOlder30 = entry.ageDays > 30;
          final String ageSuffix = isOlder60 ? ' · Hist.' : (isOlder30 ? ' · Ref.' : '');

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
                                    if (isLatestOld)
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
                                          'Más reciente',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.markerNeutral,
                                          ),
                                        ),
                                      ),
                                    if (entry.isPriceList)
                                      _buildListSourceBadge(),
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
                              '${_formatAge(entry.ageDays)}$ageSuffix',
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
                          Text(
                            entry.isPriceList ? 'Ver detalle ›' : 'Ver gasto ›',
                            style: const TextStyle(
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

  Widget _buildSourceFilterChip({
    required RadarSourceFilter filter,
    required String label,
  }) {
    final bool selected = _sourceFilter == filter;
    return Material(
      color: selected ? AppColors.primary : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected ? AppColors.primaryDark : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('price_radar_source_${filter.name}'),
        onTap: () => setState(() => _sourceFilter = filter),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.bold : FontWeight.w600,
                color: selected ? Colors.black : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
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
            _isAllTime
                ? 'Escanea tus facturas o registra compras con artículos para detectar el mejor precio y variaciones.'
                : 'Escanea tus facturas o registra compras con artículos en los últimos $_windowDays días para detectar el mejor precio y variaciones.',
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
    final bool canExpandTo60 = _windowDays == 30;
    final bool canExpandToAll = _windowDays == 60;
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
            canExpandTo60
                ? 'Prueba con otro término o amplía la ventana a 60 días.'
                : canExpandToAll
                    ? 'No aparece en los últimos 60 días. Puedes revisar todo tu historial.'
                    : 'Prueba con otro nombre de producto o comercio.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          if (canExpandTo60) ...[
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
              onPressed: () => _selectWindow(60),
              child: const Text(
                'Buscar en últimos 60 días',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ] else if (canExpandToAll) ...[
            const SizedBox(height: 12),
            ElevatedButton(
              key: const Key('price_radar_empty_search_expand_all'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => _selectWindow(PriceRadarEngine.allTimeWindowDays),
              child: const Text(
                'Buscar en todo el historial',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
