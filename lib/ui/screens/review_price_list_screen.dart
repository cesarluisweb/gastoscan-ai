import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/uuid_generator.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/radar/price_radar_models.dart';
import '../widgets/frequent_commerce_chips.dart';

typedef RadarObservationsBatchSaver = Future<int> Function(
  List<RadarObservationModel> observations,
);

typedef FrequentCommercesLoader = Future<List<String>> Function();

/// Pantalla de revisión rápida en lote de una lista de precios escaneada (`RADAR-04`).
/// Registra observaciones exclusivamente en `radar_observaciones`, sin crear gastos.
class ReviewPriceListScreen extends StatefulWidget {
  final PriceListExtractionResult extraction;
  final double bcvRate;
  final DateTime? currentDate;
  final RadarObservationsBatchSaver? onSaveBatch;
  final FrequentCommercesLoader? frequentCommercesLoader;

  const ReviewPriceListScreen({
    super.key,
    required this.extraction,
    required this.bcvRate,
    this.currentDate,
    this.onSaveBatch,
    this.frequentCommercesLoader,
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
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _commerceCtrl = TextEditingController(
      text: widget.extraction.comercioSugerido ?? '',
    );
    _items = List<PriceListDraftItem>.from(widget.extraction.items);
    _pricesIncludeIva = widget.extraction.preciosIncluyenIva;
    _selectedDate = _resolveInitialDate(widget.currentDate);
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

  void _onCommerceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFrequentCommerces() async {
    try {
      final loader = widget.frequentCommercesLoader ??
          () => DatabaseHelper.instance.getFrequentCommerces(limit: 8);
      final list = await loader();
      if (!mounted) return;
      setState(() => _frequentCommerces = list);
    } catch (e, stackTrace) {
      debugPrint('Error cargando comercios frecuentes en ReviewPriceListScreen: $e\n$stackTrace');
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

  Future<void> _editItem(int index) async {
    final current = _items[index];
    final nameCtrl = TextEditingController(text: current.descripcion);
    final priceCtrl = TextEditingController(
      text: current.precio.toStringAsFixed(2),
    );
    final unitCtrl = TextEditingController(text: current.unidad ?? '');
    String moneda = current.moneda;

    final updated = await showModalBottomSheet<PriceListDraftItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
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
                        const Expanded(
                          child: Text(
                            'Editar artículo',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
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
                      controller: nameCtrl,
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
                                controller: priceCtrl,
                                cursorColor: AppColors.textPrimary,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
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
                                        selected: moneda == 'USD',
                                        onTap: () =>
                                            setModalState(() => moneda = 'USD'),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: _currencyChoiceChip(
                                        label: 'Bs.',
                                        selected: moneda == 'VES',
                                        onTap: () =>
                                            setModalState(() => moneda = 'VES'),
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
                      controller: unitCtrl,
                      cursorColor: AppColors.textPrimary,
                      decoration:
                          _inputDecoration('Ej. 1 kg, 500 g, 1 L, 1 ud'),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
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
                            final nextName = nameCtrl.text.trim();
                            final nextPrice = double.tryParse(
                              priceCtrl.text.trim().replaceAll(',', '.'),
                            );
                            if (nextName.isEmpty ||
                                nextPrice == null ||
                                nextPrice <= 0) {
                              return;
                            }
                            final nextUnit = unitCtrl.text.trim();
                            Navigator.pop(
                              ctx,
                              current.copyWith(
                                descripcion: nextName,
                                precio: nextPrice,
                                moneda: moneda,
                                unidad: nextUnit.isEmpty ? null : nextUnit,
                                clearUnidad: nextUnit.isEmpty,
                              ),
                            );
                          },
                          child: const Text(
                            'Aplicar',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    nameCtrl.dispose();
    priceCtrl.dispose();
    unitCtrl.dispose();

    if (updated != null && mounted) {
      setState(() {
        _items[index] = updated;
      });
    }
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
      _showSnack('Selecciona al menos un producto.');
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
      if (!mounted) return;
      Navigator.pop<int>(context, savedCount);
    } catch (e, stackTrace) {
      debugPrint('Error guardando lote en ReviewPriceListScreen: $e\n$stackTrace');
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

  @override
  Widget build(BuildContext context) {
    final int selectedCount = _selectedCount;
    final String buttonLabel = selectedCount == 1
        ? 'Guardar 1 precio en Radar'
        : 'Guardar $selectedCount precios en Radar';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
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
                // Tarjeta de comercio + fecha + IVA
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
                      const SizedBox(height: 10),
                      const Divider(height: 1, color: AppColors.border),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            InkWell(
                              key: const Key('price_list_date_btn'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: _pickDate,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 4,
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
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: AppColors.cardLighter,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildIvaChip(
                                    keyName: 'price_list_iva_included',
                                    label: 'Precio final',
                                    selected: _pricesIncludeIva,
                                    onTap: () =>
                                        setState(() => _pricesIncludeIva = true),
                                  ),
                                  _buildIvaChip(
                                    keyName: 'price_list_iva_extra',
                                    label: '+16 % IVA',
                                    selected: !_pricesIncludeIva,
                                    onTap: () =>
                                        setState(() => _pricesIncludeIva = false),
                                  ),
                                ],
                              ),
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
                        'Artículos detectados ($selectedCount/${_items.length})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('price_list_toggle_all_btn'),
                      onPressed: _items.isEmpty ? null : _toggleAll,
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
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Text(
                      'No detectamos precios válidos en esta imagen. Intenta con una foto más nítida o mejor iluminada.',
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
                if (_items.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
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
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        key: Key(keyName),
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
