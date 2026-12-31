import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/uuid_generator.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/radar/price_radar_models.dart';
import '../../providers/scan_queue_provider.dart';
import '../../services/image_service.dart';
import '../widgets/frequent_commerce_chips.dart';
import '../widgets/receipt_viewer_dialog.dart';

typedef RadarObservationsBatchSaver = Future<int> Function(
  List<RadarObservationModel> observations,
);

typedef FrequentCommercesLoader = Future<List<String>> Function();

typedef RadarPhotoPersister = Future<String?> Function(File file);

/// Pantalla de revisión y carga en lote de precios para el Radar (`RADAR-04`).
/// Soporta entrada desde foto/galería, dictado por voz o ingreso manual.
/// Registra observaciones exclusivamente en `radar_observaciones`, sin crear gastos.
class ReviewPriceListScreen extends StatefulWidget {
  final PriceListExtractionResult extraction;
  final double bcvRate;
  final File? imageFile;
  final String? existingListaId;
  final String? existingPhotoPath;
  final DateTime? initialDate;
  final DateTime? currentDate;
  final int? queueItemId;
  final RadarObservationsBatchSaver? onSaveBatch;
  final FrequentCommercesLoader? frequentCommercesLoader;
  final RadarPhotoPersister? photoPersister;

  const ReviewPriceListScreen({
    super.key,
    required this.extraction,
    required this.bcvRate,
    this.imageFile,
    this.existingListaId,
    this.existingPhotoPath,
    this.initialDate,
    this.currentDate,
    this.queueItemId,
    this.onSaveBatch,
    this.frequentCommercesLoader,
    this.photoPersister,
  });

  @override
  State<ReviewPriceListScreen> createState() => _ReviewPriceListScreenState();
}

class _ReviewPriceListScreenState extends State<ReviewPriceListScreen> {
  late final TextEditingController _commerceCtrl;
  final FocusNode _commerceFocusNode = FocusNode();
  late List<PriceListDraftItem> _items;
  late bool _pricesIncludeIva;
  late DateTime _selectedDate;
  List<String> _frequentCommerces = const [];
  File? _pickedImage;
  bool _imageDeleted = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _commerceCtrl = TextEditingController(
      text: widget.extraction.comercioSugerido ?? '',
    );
    _items = List<PriceListDraftItem>.from(widget.extraction.items);
    _pricesIncludeIva = widget.extraction.preciosIncluyenIva;
    _selectedDate = _resolveInitialDate(widget.initialDate ?? widget.currentDate);
    _commerceCtrl.addListener(_onCommerceChanged);
    _commerceFocusNode.addListener(_onCommerceChanged);
    _loadFrequentCommerces();
  }

  DateTime _resolveInitialDate(DateTime? override) {
    if (override != null) {
      return DateTime(override.year, override.month, override.day);
    }
    final vet = DateTime.now().toUtc().subtract(const Duration(hours: 4));
    return DateTime(vet.year, vet.month, vet.day);
  }

  File? get _activeImageFile {
    if (_imageDeleted) return null;
    if (_pickedImage != null) return _pickedImage;
    if (widget.imageFile != null) return widget.imageFile;
    final existing = widget.existingPhotoPath?.trim();
    if (existing != null && existing.isNotEmpty) {
      final f = File(existing);
      if (f.existsSync()) return f;
    }
    return null;
  }

  void _onCommerceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFrequentCommerces() async {
    try {
      final loader = widget.frequentCommercesLoader ??
          () => DatabaseHelper.instance.getFrequentCommercesIncludingRadar(
                limit: 10,
              );
      final list = await loader();
      if (!mounted) return;
      setState(() => _frequentCommerces = list);
    } catch (e, stackTrace) {
      debugPrint(
        'Error cargando comercios frecuentes en ReviewPriceListScreen: $e\n$stackTrace',
      );
    }
  }

  @override
  void dispose() {
    _commerceCtrl.removeListener(_onCommerceChanged);
    _commerceFocusNode.removeListener(_onCommerceChanged);
    _commerceCtrl.dispose();
    _commerceFocusNode.dispose();
    super.dispose();
  }

  int get _selectedCount => _items.where((i) => i.selected).length;

  bool get _allSelected => _items.isNotEmpty && _selectedCount == _items.length;

  String get _selectedDateIso =>
      '${_selectedDate.year.toString().padLeft(4, '0')}-'
      '${_selectedDate.month.toString().padLeft(2, '0')}-'
      '${_selectedDate.day.toString().padLeft(2, '0')}';

  String get _selectedDateDisplay =>
      '${_selectedDate.day.toString().padLeft(2, '0')}/'
      '${_selectedDate.month.toString().padLeft(2, '0')}/'
      '${_selectedDate.year}';

  void _toggleAll() {
    final target = !_allSelected;
    setState(() {
      _items = _items.map((item) => item.copyWith(selected: target)).toList();
    });
  }

  Future<void> _pickDate() async {
    final now = _resolveInitialDate(widget.currentDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDate = DateTime(picked.year, picked.month, picked.day);
      });
    }
  }

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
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
                const Text(
                  'Foto de la lista de precios',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.photo_camera_outlined,
                    color: AppColors.textPrimary,
                  ),
                  title: const Text(
                    'Tomar foto',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  onTap: () => Navigator.pop(sheetCtx, ImageSource.camera),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.photo_library_outlined,
                    color: AppColors.textPrimary,
                  ),
                  title: const Text(
                    'Elegir de galería',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  onTap: () => Navigator.pop(sheetCtx, ImageSource.gallery),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (source == null || !mounted) return;
    try {
      final picker = ImagePicker();
      final xfile = await picker.pickImage(source: source);
      if (xfile == null || !mounted) return;
      setState(() {
        _pickedImage = File(xfile.path);
        _imageDeleted = false;
      });
    } catch (e, stackTrace) {
      debugPrint('Error seleccionando foto de lista: $e\n$stackTrace');
    }
  }

  Future<void> _confirmDeletePhoto() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          '¿Eliminar foto?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        content: const Text(
          'La foto dejará de mostrarse en esta lista. Los precios detectados se conservan.',
          style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            key: const Key('price_list_confirm_delete_photo_btn'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Eliminar',
              style: TextStyle(
                color: AppColors.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      setState(() {
        _pickedImage = null;
        _imageDeleted = true;
      });
    }
  }

  void _openFullImage(File file) {
    final comercio = _commerceCtrl.text.trim();
    ReceiptViewerDialog.show(
      context,
      imagePath: file.path,
      title: comercio.isNotEmpty ? comercio : 'Lista de precios',
      subtitle: 'Lista del $_selectedDateDisplay',
    );
  }

  Future<void> _editItem(int index) async {
    final current = _items[index];
    final updated = await showModalBottomSheet<PriceListDraftItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _EditPriceListItemSheet(
        item: current,
        isNew: false,
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _items[index] = updated;
      });
    }
  }

  Future<void> _addManualItem() async {
    final created = await showModalBottomSheet<PriceListDraftItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _EditPriceListItemSheet(
        item: PriceListDraftItem(
          descripcion: '',
          precio: 0,
          moneda: widget.extraction.monedaPredominante,
        ),
        isNew: true,
      ),
    );

    if (created != null && mounted) {
      setState(() {
        _items.add(created);
      });
    }
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.primaryDark, width: 1.5),
      ),
    );
  }

  Future<String?> _persistPhotoIfNeeded() async {
    final file = _activeImageFile;
    if (file == null) return null;
    if (widget.photoPersister != null) {
      return await widget.photoPersister!(file);
    }
    // Si ya es una ruta guardada previamente y no se cambió, conservarla
    if (_pickedImage == null &&
        widget.imageFile == null &&
        widget.existingPhotoPath != null) {
      return widget.existingPhotoPath;
    }
    try {
      return await ImageService.saveImagePermanently(file);
    } catch (e, stackTrace) {
      debugPrint(
        'Aviso guardando foto de lista de precios permanentemente: $e\n$stackTrace',
      );
      return file.path;
    }
  }

  ScanQueueProvider? _tryReadScanQueue() {
    try {
      return Provider.of<ScanQueueProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _handleBackRequest() async {
    if (_isSaving) return;
    final hasWork =
        _items.isNotEmpty || _commerceCtrl.text.trim().isNotEmpty;
    if (!hasWork) {
      Navigator.pop(context);
      return;
    }

    final scanQueue = _tryReadScanQueue();
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          '¿Guardar como borrador?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        content: Text(
          scanQueue != null
              ? 'Puedes dejar esta lista pendiente en la barra superior para revisarla después, o descartarla ahora.'
              : 'Si sales ahora se perderán los precios sin guardar.',
          style: const TextStyle(
            fontSize: 13.5,
            color: AppColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('price_list_back_continue_btn'),
            onPressed: () => Navigator.pop(ctx, 'continue'),
            child: const Text(
              'Seguir editando',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            key: const Key('price_list_back_discard_btn'),
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text(
              'Descartar',
              style: TextStyle(
                color: AppColors.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (scanQueue != null)
            ElevatedButton(
              key: const Key('price_list_back_draft_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, 'draft'),
              child: const Text(
                'Guardar borrador',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'continue') return;

    if (action == 'discard') {
      final qid = widget.queueItemId;
      if (qid != null && scanQueue != null) {
        try {
          await scanQueue.removeItem(qid);
        } catch (e) {
          debugPrint('Error descartando borrador de lista $qid: $e');
        }
      }
      if (mounted) Navigator.pop(context);
      return;
    }

    if (action == 'draft' && scanQueue != null) {
      try {
        final draftResult = PriceListExtractionResult(
          comercioSugerido: _commerceCtrl.text.trim().isEmpty
              ? null
              : _commerceCtrl.text.trim(),
          monedaPredominante: widget.extraction.monedaPredominante,
          preciosIncluyenIva: _pricesIncludeIva,
          items: List<PriceListDraftItem>.from(_items),
          modoProcesamiento: widget.extraction.modoProcesamiento,
        );
        await scanQueue.savePriceListDraft(
          queueItemId: widget.queueItemId,
          imagePath: _activeImageFile?.path ?? '',
          result: draftResult,
          fechaIso: _selectedDateIso,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Lista guardada como borrador en la barra superior.',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primaryDark,
            duration: Duration(seconds: 2),
          ),
        );
        Navigator.pop(context);
      } catch (e, stackTrace) {
        debugPrint('Error guardando borrador de lista: $e\n$stackTrace');
        if (mounted) {
          _showSnack('No pudimos guardar el borrador. Intenta nuevamente.');
        }
      }
    }
  }

  Future<void> _saveSelected() async {
    if (_isSaving) return;
    final commerce = _commerceCtrl.text.trim();
    if (commerce.isEmpty) {
      _showSnack('Indica el nombre del comercio para guardar.');
      _commerceFocusNode.requestFocus();
      return;
    }

    final selectedItems = _items.where((i) => i.selected).toList();
    if (selectedItems.isEmpty) {
      _showSnack('Agrega o selecciona al menos un producto.');
      return;
    }

    final hasVesWithoutRate =
        selectedItems.any((i) => i.moneda == 'VES') && widget.bcvRate <= 0;
    if (hasVesWithoutRate) {
      _showSnack(
        'Sin tasa BCV disponible para convertir precios en Bs. Edita la moneda a USD o actualiza las tasas.',
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final nowIso = DateTime.now().toIso8601String();
      final comercioNorm = DatabaseHelper.normalizeCommerce(commerce);
      final listaId = (widget.existingListaId?.trim().isNotEmpty == true)
          ? widget.existingListaId!.trim()
          : UuidGenerator.generate();
      final savedPhotoPath = await _persistPhotoIfNeeded();
      final observations = <RadarObservationModel>[];

      for (final item in selectedItems) {
        final unitUsd = item.computeUnitPriceUsd(
          bcvRate: widget.bcvRate,
          pricesIncludeIva: _pricesIncludeIva,
        );
        if (unitUsd <= 0) continue;
        final desc = item.descripcion.trim();
        observations.add(
          RadarObservationModel(
            uuid: UuidGenerator.generate(),
            descripcion: desc,
            descripcionNorm: DatabaseHelper.normalizeProductText(desc),
            comercio: commerce,
            comercioNorm: comercioNorm,
            fecha: _selectedDateIso,
            precioOriginal: item.precio,
            monedaOriginal: item.moneda,
            tasaBcv: widget.bcvRate > 0 ? widget.bcvRate : 1.0,
            precioUsd: unitUsd,
            incluyeIva: _pricesIncludeIva,
            unidadTexto: item.unidad,
            listaId: listaId,
            rutaFotoLocal: savedPhotoPath,
            creadoEn: nowIso,
          ),
        );
      }

      if (observations.isEmpty) {
        if (mounted) {
          setState(() => _isSaving = false);
          _showSnack('No hay precios válidos seleccionados.');
        }
        return;
      }

      final saver = widget.onSaveBatch ??
          DatabaseHelper.instance.insertRadarObservationsBatch;
      final savedCount = await saver(observations);
      final qid = widget.queueItemId;
      if (qid != null && savedCount > 0) {
        final scanQueue = _tryReadScanQueue();
        if (scanQueue != null) {
          try {
            await scanQueue.removeItem(qid);
          } catch (e) {
            debugPrint('Error limpiando lista $qid de scan_queue tras guardar: $e');
          }
        }
      }
      if (!mounted) return;
      Navigator.pop<int>(context, savedCount);
    } catch (e, stackTrace) {
      debugPrint(
        'Error guardando lote en ReviewPriceListScreen: $e\n$stackTrace',
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showSnack('No pudimos guardar los precios. Intenta nuevamente.');
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(color: Colors.black),
        ),
        backgroundColor: AppColors.primaryDark,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildImageHeader() {
    final fileToShow = _activeImageFile;
    if (fileToShow == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          key: const Key('price_list_attach_photo_btn'),
          onPressed: _pickPhoto,
          icon: const Icon(
            Icons.add_a_photo_outlined,
            size: 18,
            color: AppColors.textSecondary,
          ),
          label: const Text(
            'Adjuntar foto de la lista (Opcional)',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          style: OutlinedButton.styleFrom(
            backgroundColor: AppColors.surface,
            side: const BorderSide(color: AppColors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
            minimumSize: const Size(double.infinity, 46),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            key: const Key('price_list_photo_preview'),
            onTap: () => _openFullImage(fileToShow),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Container(
                height: 140,
                width: double.infinity,
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.file(
                      fileToShow,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 36,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.zoom_in, color: Colors.white, size: 16),
                            SizedBox(width: 4),
                            Text(
                              'Tocar para ampliar',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                key: const Key('price_list_change_photo_btn'),
                onPressed: _pickPhoto,
                icon: const Icon(
                  Icons.edit,
                  size: 16,
                  color: AppColors.textPrimary,
                ),
                label: const Text(
                  'Cambiar foto',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('price_list_delete_photo_btn'),
                onPressed: _confirmDeletePhoto,
                icon: const Icon(
                  Icons.delete_outline,
                  size: 16,
                  color: AppColors.error,
                ),
                label: const Text(
                  'Eliminar foto',
                  style: TextStyle(fontSize: 12.5, color: AppColors.error),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int selectedCount = _selectedCount;
    final String buttonLabel = selectedCount == 1
        ? 'Guardar 1 precio en Radar'
        : 'Guardar $selectedCount precios en Radar';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackRequest();
      },
      child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leading: IconButton(
          key: const Key('price_list_back_btn'),
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: _handleBackRequest,
        ),
        title: const Text(
          'Revisar lista de precios',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.primaryDark),
                ),
                child: const Text(
                  'Sin gasto',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              children: [
                // Comprobante / Foto de la lista arriba (igual que ReviewExpenseScreen)
                _buildImageHeader(),

                // Tarjeta de comercio + fecha editable + IVA
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'COMERCIO',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('price_list_commerce_field'),
                        controller: _commerceCtrl,
                        focusNode: _commerceFocusNode,
                        cursorColor: AppColors.textPrimary,
                        textCapitalization: TextCapitalization.words,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        decoration: _inputDecoration(
                          'Ej. Carnicería El Llano, Automercado Plaza...',
                        ),
                      ),
                      FrequentCommerceChips(
                        commerces: _frequentCommerces,
                        query: _commerceCtrl.text,
                        isVisible: _commerceFocusNode.hasFocus ||
                            _commerceCtrl.text.trim().isEmpty,
                        onSelected: (selected) {
                          _commerceCtrl.text = selected;
                          _commerceCtrl.selection = TextSelection.collapsed(
                            offset: selected.length,
                          );
                          _commerceFocusNode.unfocus();
                        },
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: AppColors.border),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            // Campo Fecha con apariencia claramente editable
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'FECHA DE LA LISTA',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Material(
                                  color: AppColors.background,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: const BorderSide(
                                      color: AppColors.border,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    key: const Key('price_list_date_btn'),
                                    onTap: _pickDate,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.calendar_today_outlined,
                                            size: 14,
                                            color: AppColors.textSecondary,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            _selectedDateDisplay,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          const Icon(
                                            Icons.arrow_drop_down_rounded,
                                            size: 18,
                                            color: AppColors.textSecondary,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            // Selector IVA
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'IMPUESTO',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: AppColors.cardLighter,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildIvaChip(
                                        keyName: 'price_list_iva_included',
                                        label: 'Precio final',
                                        selected: _pricesIncludeIva,
                                        onTap: () => setState(
                                          () => _pricesIncludeIva = true,
                                        ),
                                      ),
                                      _buildIvaChip(
                                        keyName: 'price_list_iva_extra',
                                        label: '+16 % IVA',
                                        selected: !_pricesIncludeIva,
                                        onTap: () => setState(
                                          () => _pricesIncludeIva = false,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Cabecera de artículos + marcar/desmarcar todos
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Artículos (${selectedCount}/${_items.length})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (_items.isNotEmpty)
                      TextButton(
                        key: const Key('price_list_toggle_all_btn'),
                        onPressed: _toggleAll,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _allSelected ? 'Desmarcar todos' : 'Marcar todos',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_items.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Text(
                      'Aún no hay artículos en esta lista. Toca "Agregar artículo" para añadir precios manualmente.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  )
                else
                  ...List<Widget>.generate(_items.length, (idx) {
                    final item = _items[idx];
                    final usd = item.computeUnitPriceUsd(
                      bcvRate: widget.bcvRate,
                      pricesIncludeIva: _pricesIncludeIva,
                    );
                    final subtitleParts = <String>[
                      if (item.unidad != null && item.unidad!.isNotEmpty)
                        item.unidad!,
                      if (item.moneda == 'VES')
                        'Bs. ${item.precio.toStringAsFixed(2)}',
                      if (!_pricesIncludeIva) '+IVA',
                    ];

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Opacity(
                        opacity: item.selected ? 1.0 : 0.55,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Checkbox(
                                key: ValueKey('price_list_check_$idx'),
                                value: item.selected,
                                activeColor: AppColors.textPrimary,
                                checkColor: Colors.white,
                                onChanged: (val) {
                                  setState(() {
                                    _items[idx] = item.copyWith(
                                      selected: val ?? false,
                                    );
                                  });
                                },
                              ),
                              Expanded(
                                child: InkWell(
                                  key: ValueKey('price_list_row_$idx'),
                                  borderRadius: const BorderRadius.horizontal(
                                    right: Radius.circular(12),
                                  ),
                                  onTap: () => _editItem(idx),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      0,
                                      10,
                                      12,
                                      10,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.descripcion,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.textPrimary,
                                                ),
                                              ),
                                              if (subtitleParts.isNotEmpty)
                                                Text(
                                                  subtitleParts.join(' · '),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color:
                                                        AppColors.textSecondary,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              usd > 0
                                                  ? '\$${usd.toStringAsFixed(2)}'
                                                  : 'Sin tasa',
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            const Text(
                                              'Editar ›',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),

                // Botón + Agregar artículo (útil en modo manual y tras escanear)
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  key: const Key('price_list_add_item_btn'),
                  onPressed: _addManualItem,
                  icon: const Icon(
                    Icons.add_rounded,
                    size: 18,
                    color: AppColors.textPrimary,
                  ),
                  label: const Text(
                    'Agregar artículo',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),

                if (_items.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      widget.bcvRate > 0
                          ? 'Conversión calculada con tasa BCV (${widget.bcvRate.toStringAsFixed(2)} Bs./USD). Toca un artículo para editarlo.'
                          : 'Toca un artículo para editar su nombre, precio o unidad.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Barra inferior fija
          Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    key: const Key('price_list_save_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor: AppColors.cardLighter,
                      disabledForegroundColor: AppColors.textMuted,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed:
                        (_isSaving || selectedCount == 0) ? null : _saveSelected,
                    child: _isSaving
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : Text(
                            buttonLabel,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildIvaChip({
    required String keyName,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppColors.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        key: Key(keyName),
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: selected ? Colors.black : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _EditPriceListItemSheet extends StatefulWidget {
  final PriceListDraftItem item;
  final bool isNew;

  const _EditPriceListItemSheet({
    required this.item,
    required this.isNew,
  });

  @override
  State<_EditPriceListItemSheet> createState() =>
      _EditPriceListItemSheetState();
}

class _EditPriceListItemSheetState extends State<_EditPriceListItemSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _unitCtrl;
  late String _moneda;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.item.descripcion);
    _priceCtrl = TextEditingController(
      text: widget.item.precio > 0 ? widget.item.precio.toStringAsFixed(2) : '',
    );
    _unitCtrl = TextEditingController(text: widget.item.unidad ?? '');
    _moneda = widget.item.moneda;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _unitCtrl.dispose();
    super.dispose();
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.primaryDark, width: 1.5),
      ),
    );
  }

  Widget _currencyChoiceChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppColors.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: selected ? Colors.black : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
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
                  child: Text(
                    widget.isNew ? 'Agregar artículo' : 'Editar artículo',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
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
            const Text(
              'Producto',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              key: const Key('price_list_edit_name_field'),
              controller: _nameCtrl,
              cursorColor: AppColors.textPrimary,
              textCapitalization: TextCapitalization.sentences,
              decoration: _inputDecoration('Ej. Pollo entero'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Precio',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        key: const Key('price_list_edit_price_field'),
                        controller: _priceCtrl,
                        cursorColor: AppColors.textPrimary,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _inputDecoration('0.00'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Moneda',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: AppColors.cardLighter,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _currencyChoiceChip(
                                label: 'USD',
                                selected: _moneda == 'USD',
                                onTap: () => setState(() => _moneda = 'USD'),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: _currencyChoiceChip(
                                label: 'Bs.',
                                selected: _moneda == 'VES',
                                onTap: () => setState(() => _moneda = 'VES'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Medida o unidad (opcional)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              key: const Key('price_list_edit_unit_field'),
              controller: _unitCtrl,
              cursorColor: AppColors.textPrimary,
              decoration: _inputDecoration('Ej. 1 kg, 500 g, 1 L, 1 ud'),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    'Cancelar',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  key: const Key('price_list_edit_apply_btn'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    final nextName = _nameCtrl.text.trim();
                    final nextPrice = double.tryParse(
                      _priceCtrl.text.trim().replaceAll(',', '.'),
                    );
                    if (nextName.isEmpty ||
                        nextPrice == null ||
                        nextPrice <= 0) {
                      return;
                    }
                    final nextUnit = _unitCtrl.text.trim();
                    Navigator.pop(
                      context,
                      widget.item.copyWith(
                        descripcion: nextName,
                        precio: nextPrice,
                        moneda: _moneda,
                        unidad: nextUnit.isEmpty ? null : nextUnit,
                        clearUnidad: nextUnit.isEmpty,
                        selected: true,
                      ),
                    );
                  },
                  child: Text(
                    widget.isNew ? 'Agregar' : 'Aplicar',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
