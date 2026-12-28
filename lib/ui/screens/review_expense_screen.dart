import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/amount_parser.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/models/gasto_model.dart';
import '../../data/models/gemini_extraction_result.dart';
import '../../data/models/item_gasto_model.dart';
import '../../domain/finance/fiscal_reconciliation_helper.dart';
import '../../domain/monetary/rate_market.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/chat_provider.dart';
import '../../services/image_service.dart';
import '../../services/exchange_rate_service.dart';
import '../../services/category_classifier_service.dart';
import '../../services/review_prompt_service.dart';
import '../../providers/scan_queue_provider.dart';
import '../../core/utils/uuid_generator.dart';
import '../widgets/receipt_viewer_dialog.dart';
import '../widgets/auth_modal_sheet.dart';
import '../widgets/frequent_commerce_chips.dart';
import 'price_radar_screen.dart';

enum MetodoLiquidacionUsd {
  pagadoEnBsBcv,
  pagadoEnBsUsdt,
  pagadoEnDivisa,
}

class ReviewExpenseScreen extends StatefulWidget {
  final File? imageFile;
  final GeminiExtractionResult? extractedData;
  final GastoModel? existingGasto;
  final GastoModel? templateGasto;
  final int? queueItemId;
  final DateTime? currentDate;
  final String? initialFecha;
  final Future<void> Function(GastoModel savedGasto)? onExpenseSaved;
  final Future<int> Function(GastoModel gasto, List<ItemGastoModel> items)? onCustomSave;
  final String? customTitle;
  final bool hideItemsSection;

  const ReviewExpenseScreen({
    Key? key,
    this.imageFile,
    this.extractedData,
    this.existingGasto,
    this.templateGasto,
    this.queueItemId,
    this.currentDate,
    this.initialFecha,
    this.onExpenseSaved,
    this.onCustomSave,
    this.customTitle,
    this.hideItemsSection = false,
  }) : super(key: key);

  static void showImagePickerOptions(
    BuildContext context, {
    required void Function(ImageSource) onPickImage,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Material(
            key: const Key('sheet_surface_picker'),
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Adjuntar comprobante',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      leading: const Icon(Icons.camera_alt, color: AppColors.textPrimary),
                      title: const Text('Tomar foto con la cámara'),
                      onTap: () {
                        Navigator.pop(ctx);
                        onPickImage(ImageSource.camera);
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.photo_library, color: AppColors.textPrimary),
                      title: const Text('Elegir de la galería'),
                      onTap: () {
                        Navigator.pop(ctx);
                        onPickImage(ImageSource.gallery);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  State<ReviewExpenseScreen> createState() => _ReviewExpenseScreenState();
}

class _ReviewExpenseScreenState extends State<ReviewExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  int _tasaRequestId = 0;

  late TextEditingController _comercioCtrl;
  final FocusNode _comercioFocusNode = FocusNode();
  List<String> _frequentCommerces = const [];
  late TextEditingController _totalOriginalCtrl;
  late TextEditingController _tasaCambioCtrl;
  late TextEditingController _tasaEurCtrl;
  late TextEditingController _totalUsdCtrl;
  late TextEditingController _tasaUsdtCtrl;
  late TextEditingController _totalBsManualCtrl;
  String _monedaTasaSeleccionadaVes = 'USD';
  double? _tasaOficialUsd;
  double? _tasaOficialEur;
  double? _tasaOficialUsdt;
  bool _bolivaresAjustadosManualmente = false;
  bool _mostrarAjusteTasasVes = false;
  bool _mostrarAjusteTasaLiquidacion = false;
  MetodoLiquidacionUsd _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;

  late String _selectedFecha;
  late String _selectedMoneda;
  String _monedaItems = 'USD';
  bool _userTouchedCurrency = false;
  SettingsProvider? _settingsProvider;

  File? _pickedImage;
  bool _imageDeleted = false;

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final pickedFile = await picker.pickImage(source: source, imageQuality: 85);
      if (pickedFile != null) {
        setState(() {
          _pickedImage = File(pickedFile.path);
          _imageDeleted = false;
        });
      }
    } catch (e) {
      debugPrint('Error picking image: $e');
    }
  }

  String _formatDouble(double value) {
    if (value == 0) return '';
    final rounded = (value * 100).round() / 100.0;
    return rounded.truncateToDouble() == rounded ? rounded.toInt().toString() : rounded.toString();
  }

  String _formatDisplayMonto(double value) {
    if (value <= 0) return '0,00';
    return _formatDouble(value);
  }

  String _normalizeText(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .trim();
  }
  late List<ItemGastoModel> _items;
  String _generalCategoria = 'Otros';
  String _initialGeneralCategoria = 'Otros';
  bool _fiscalReviewMode = false;
  bool _anclaFiscalActiva = false;
  int _ivaDocumentalCents = 0;
  bool _mostrarBadgesEnTarjetas = false;
  EstadoReconciliacionFiscal? _estadoFiscal;
  String _fuenteTasa = 'Tasa oficial BCV automática';
  bool _isSaving = false;
  double? _tasaUsdFecha;
  double? _tasaEurFecha;
  double? _tasaUsdtFecha;
  bool _esTasaHistoricaExacta = false;
  bool _esTasaEurExacta = false;
  bool _esTasaUsdtExacta = false;

  String _initialComercio = '';
  String _initialFecha = '';
  String _initialMoneda = '';
  double _initialTotalOriginal = 0.0;
  double _initialTasa = 0.0;
  double _initialRateForItems = 1.0;
  List<ItemGastoModel>? _initialItems;
  bool _initialHasImage = false;
  String _initialTotalUsdStr = '';

  bool _isDirty() {
    if (_isSaving) return false;
    if (_comercioCtrl.text.trim() != _initialComercio.trim()) return true;
    if (_selectedFecha != _initialFecha) return true;
    if (_selectedMoneda != _initialMoneda) return true;
    if (double.tryParse(_totalOriginalCtrl.text.replaceAll(',', '.')) != _initialTotalOriginal) return true;
    if (double.tryParse(_tasaCambioCtrl.text.replaceAll(',', '.')) != _initialTasa) return true;
    if ((_pickedImage != null && !_initialHasImage) || (_imageDeleted && _initialHasImage)) return true;
    if (_totalUsdCtrl.text != _initialTotalUsdStr) return true;
    if ((widget.hideItemsSection || _items.isEmpty) && _generalCategoria != _initialGeneralCategoria) {
      return true;
    }
    final initial = _initialItems;
    if (initial != null) {
      if (initial.length != _items.length) return true;
      for (int i = 0; i < _items.length; i++) {
        final a = initial[i];
        final b = _items[i];
        if (a.descripcion != b.descripcion ||
            a.cantidad != b.cantidad ||
            a.precioUnitario != b.precioUnitario ||
            a.total != b.total ||
            a.categoria != b.categoria ||
            a.tasaIvaPct != b.tasaIvaPct ||
            a.baseImponibleOriginal != b.baseImponibleOriginal ||
            a.baseTotalOriginal != b.baseTotalOriginal) return true;
      }
    } else {
      if (_items.isNotEmpty) return true;
    }
    return false;
  }

  bool _hasUnsavedData() {
    if (_isSaving) return false;
    if (widget.existingGasto != null) return _isDirty();
    if (widget.templateGasto != null) return _isDirty();
    if (widget.queueItemId != null) return _isDirty();

    final total = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    final bool hasAnyData = (_pickedImage != null && !_imageDeleted) ||
        (widget.imageFile != null && !_imageDeleted) ||
        _comercioCtrl.text.trim().isNotEmpty ||
        total > 0 ||
        _items.any((it) => it.descripcion.trim().isNotEmpty || it.precioUnitario > 0 || it.total > 0);

    return hasAnyData;
  }

  Future<void> _cargarTasasChips(String fecha) async {
    final requestId = ++_tasaRequestId;
    final today = DateFormatter.toIsoDate(_effectiveReferenceDate);
    double tUsd;
    double tEur;
    double tUsdt;
    bool esUsdExacta = false;
    bool esEurExacta = false;
    bool esUsdtExacta = false;

    final isToday = fecha.isEmpty || fecha == today;
    final settings = Provider.of<SettingsProvider>(context, listen: false);

    if (isToday) {
      final allRates = await ExchangeRateService.getAllTodayRates();
      tUsd = allRates.usd;
      tEur = allRates.eur;
      tUsdt = allRates.usdt;
      if (!isValidMonetaryRate(tUsd) && isValidMonetaryRate(settings.tasaCambioVesUsd)) {
        tUsd = settings.tasaCambioVesUsd;
      }
      if (!isValidMonetaryRate(tEur) && isValidMonetaryRate(settings.tasaCambioVesEur)) {
        tEur = settings.tasaCambioVesEur;
      }
      if (!isValidMonetaryRate(tUsdt) && isValidMonetaryRate(settings.tasaCambioVesUsdt)) {
        tUsdt = settings.tasaCambioVesUsdt;
      }
      esUsdExacta = !allRates.esReferencia;
      esEurExacta = !allRates.esReferencia;
      esUsdtExacta = !allRates.esReferencia;
    } else {
      final results = await Future.wait([
        ExchangeRateService.getRateForDate(fecha, moneda: 'USD'),
        ExchangeRateService.getRateForDate(fecha, moneda: 'EUR'),
        ExchangeRateService.getRateForDate(fecha, moneda: 'USDT'),
      ]);
      tUsd = results[0];
      tEur = results[1];
      tUsdt = results[2];

      esUsdExacta = tUsd > 0;
      esEurExacta = tEur > 0;
      // DolarAPI histórico continuo de paralelo inicia el 14 de febrero de 2026
      esUsdtExacta = tUsdt > 0 && fecha.compareTo('2026-02-14') >= 0;

      // Fallback pragmático local-first si no hay red o histórico para esa fecha
      if (tUsd <= 0 && settings.tasaCambioVesUsd > 0) {
        tUsd = settings.tasaCambioVesUsd;
      }
      if (tEur <= 0 && settings.tasaCambioVesEur > 0) {
        tEur = settings.tasaCambioVesEur;
      }
      if (tUsdt <= 0 && settings.tasaCambioVesUsdt > 0) {
        tUsdt = settings.tasaCambioVesUsdt;
      }
    }

    if (mounted && _selectedFecha == fecha && requestId == _tasaRequestId) {
      setState(() {
        _tasaUsdFecha = tUsd > 0.0 ? tUsd : null;
        _tasaEurFecha = tEur > 0.0 ? tEur : null;
        _tasaUsdtFecha = tUsdt > 0.0 ? tUsdt : null;
        _tasaOficialUsd = _tasaUsdFecha;
        _tasaOficialEur = _tasaEurFecha;
        _tasaOficialUsdt = _tasaUsdtFecha;
        _esTasaHistoricaExacta = esUsdExacta;
        _esTasaEurExacta = esEurExacta;
        _esTasaUsdtExacta = esUsdtExacta;
        if (tUsdt > 0.0 && _tasaUsdtCtrl.text.isEmpty) {
          _tasaUsdtCtrl.text = tUsdt.toStringAsFixed(2);
        }
        if (tEur > 0.0 && _tasaEurCtrl.text.isEmpty) {
          _tasaEurCtrl.text = tEur.toStringAsFixed(2);
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final GastoModel? sourceGasto = widget.existingGasto ?? widget.templateGasto;
    final bool isDuplicate = widget.existingGasto == null && widget.templateGasto != null;
    _generalCategoria = AppConstants.normalizarCategoria(
      sourceGasto?.categoria ??
          (widget.extractedData?.items.isNotEmpty == true
              ? widget.extractedData!.items.first.categoria
              : 'Otros'),
    );
    _initialGeneralCategoria = _generalCategoria;

    final double? existingTasaUsdt = isDuplicate ? null : widget.existingGasto?.tasaUsdt;
    final double defaultUsdt = (existingTasaUsdt != null && existingTasaUsdt > 0)
        ? existingTasaUsdt
        : settings.tasaCambioVesUsdt;
    _tasaUsdtCtrl = TextEditingController(text: defaultUsdt > 0 ? defaultUsdt.toStringAsFixed(2) : '');

    final double? existingTasaEur = isDuplicate ? null : widget.existingGasto?.tasaEur;
    final double defaultEur = (existingTasaEur != null && existingTasaEur > 0)
        ? existingTasaEur
        : settings.tasaCambioVesEur;
    _tasaEurCtrl = TextEditingController(text: defaultEur > 0 ? defaultEur.toStringAsFixed(2) : '');

    if (sourceGasto != null) {
      final gasto = sourceGasto;
      _comercioCtrl = TextEditingController(text: gasto.comercio);
      _selectedFecha = isDuplicate
          ? DateFormatter.toIsoDate(_effectiveReferenceDate)
          : gasto.fecha;

      final String fuente = gasto.fuenteTasaCambio ?? '';
      final bool isIndexedEur = gasto.moneda == 'VES' &&
          (fuente.contains('indexado a EUR') || fuente == 'EUR_BCV_INDEXADO');
      final bool isIndexedBcv = gasto.moneda == 'VES' &&
          (fuente.contains('indexado a USD') ||
              isIndexedEur ||
              fuente.contains('BCV (Pago en Bs.') ||
              fuente == 'EUR_BCV_INDEXADO');
      final bool isIndexedUsdt = gasto.moneda == 'VES' &&
          (fuente.contains('indexado a USDT') ||
              fuente.contains('Binance P2P') ||
              fuente == 'USDT_INDEXADO');

      double tasa = gasto.tasaCambio;
      if (tasa <= 0 && gasto.moneda == 'VES' && gasto.totalUsd > 0) {
        tasa = gasto.totalOriginalDisplay / gasto.totalUsdDisplay;
      } else if (gasto.moneda == 'EUR' && gasto.totalOriginalDisplay > 0 && gasto.totalUsdDisplay > 0 && tasa > 0) {
        final matchEur = RegExp(r'Euro BCV \(Bs\.\s*([0-9]+(?:\.[0-9]+)?)\)').firstMatch(fuente);
        if (matchEur != null) {
          tasa = double.tryParse(matchEur.group(1)!) ?? ((gasto.totalUsdDisplay * tasa) / gasto.totalOriginalDisplay);
        } else {
          tasa = (gasto.totalUsdDisplay * tasa) / gasto.totalOriginalDisplay;
        }
      }

      if (isIndexedBcv || isIndexedUsdt) {
        _selectedMoneda = isIndexedEur ? 'EUR' : 'USD';
        _metodoLiquidacionUsd = (isIndexedUsdt && !isIndexedEur)
            ? MetodoLiquidacionUsd.pagadoEnBsUsdt
            : MetodoLiquidacionUsd.pagadoEnBsBcv;
        final double indexedAmount = isIndexedUsdt
            ? (gasto.totalUsdtDisplay ?? gasto.totalUsdDisplay)
            : (isIndexedEur && tasa > 0
                ? (gasto.totalOriginalDisplay / tasa)
                : gasto.totalUsdDisplay);
        _totalOriginalCtrl = TextEditingController(text: _formatDouble(indexedAmount));

        final double rateForItems = isIndexedUsdt
            ? ((gasto.tasaUsdt != null && gasto.tasaUsdt! > 0)
                ? gasto.tasaUsdt!
                : (indexedAmount > 0 ? (gasto.totalOriginalDisplay / indexedAmount) : tasa))
            : (tasa > 0 ? tasa : (indexedAmount > 0 ? (gasto.totalOriginalDisplay / indexedAmount) : 1.0));
        _initialRateForItems = rateForItems;
        _items = gasto.items.map((it) {
          final usdPrice = rateForItems > 0 ? (it.precioUnitarioDisplay / rateForItems) : it.precioUnitarioDisplay;
          final usdTotal = rateForItems > 0 ? (it.totalDisplay / rateForItems) : it.totalDisplay;
          if (isDuplicate) {
            return ItemGastoModel(
              descripcion: it.descripcion,
              cantidad: it.cantidad,
              precioUnitario: (usdPrice * 100).round(),
              total: (usdTotal * 100).round(),
              categoria: it.categoria,
              origenCategoria: it.origenCategoria,
            );
          }
          return it.copyWith(
            precioUnitario: (usdPrice * 100).round(),
            total: (usdTotal * 100).round(),
          );
        }).toList();

        if (isDuplicate) {
          final double tasaHoy = isIndexedEur
              ? (settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : settings.tasaCambioVesUsd)
              : (isIndexedUsdt
                  ? (settings.tasaCambioVesUsdt > 0 ? settings.tasaCambioVesUsdt : settings.tasaCambioVesUsd)
                  : settings.tasaCambioVesUsd);
          _tasaCambioCtrl = TextEditingController(text: tasaHoy.toStringAsFixed(2));
          _fuenteTasa = 'Buscando tasa de la fecha...';
          _bolivaresAjustadosManualmente = false;
          final double bsHoy = indexedAmount * (tasaHoy > 0 ? tasaHoy : 1.0);
          _totalBsManualCtrl = TextEditingController(text: bsHoy > 0 ? bsHoy.toStringAsFixed(2) : '');
          final double usdHoy;
          if (isIndexedEur) {
            final eurToUsd = (settings.tasaCambioVesUsd > 0 && tasaHoy > 0)
                ? (tasaHoy / settings.tasaCambioVesUsd)
                : 1.0;
            usdHoy = indexedAmount * eurToUsd;
          } else if (isIndexedUsdt) {
            usdHoy = settings.tasaCambioVesUsd > 0 ? (bsHoy / settings.tasaCambioVesUsd) : indexedAmount;
          } else {
            usdHoy = indexedAmount;
          }
          _totalUsdCtrl = TextEditingController(text: usdHoy > 0 ? usdHoy.toStringAsFixed(2) : '');
          _tasaUsdFecha = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : null;
          _tasaEurFecha = settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : null;
          _tasaUsdtFecha = settings.tasaCambioVesUsdt > 0 ? settings.tasaCambioVesUsdt : null;
        } else {
          _tasaCambioCtrl = TextEditingController(text: tasa.toStringAsFixed(2));
          _fuenteTasa = gasto.fuenteTasaCambio ?? 'Tasa histórica del gasto';
          _totalBsManualCtrl = TextEditingController(text: gasto.totalOriginalDisplay.toStringAsFixed(2));
          _bolivaresAjustadosManualmente = true;
          _totalUsdCtrl = TextEditingController(text: gasto.totalUsdDisplay.toStringAsFixed(2));
          if (isIndexedEur) {
            _tasaEurFecha = tasa > 0 ? tasa : null;
          } else {
            _tasaUsdFecha = tasa > 0 ? tasa : null;
          }
          if (gasto.tasaUsdt != null && gasto.tasaUsdt! > 0) {
            _tasaUsdtFecha = gasto.tasaUsdt;
          }
        }
      } else {
        _selectedMoneda = gasto.moneda;
        _items = isDuplicate
            ? gasto.items
                .map((it) => ItemGastoModel(
                      descripcion: it.descripcion,
                      cantidad: it.cantidad,
                      precioUnitario: it.precioUnitario,
                      total: it.total,
                      categoria: it.categoria,
                      origenCategoria: it.origenCategoria,
                    ))
                .toList()
            : List.from(gasto.items);
        _totalOriginalCtrl = TextEditingController(text: _formatDouble(gasto.totalOriginalDisplay));

        if (gasto.moneda == 'USD' || gasto.moneda == 'EUR') {
          _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;
        } else {
          _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsBcv;
        }

        if (isDuplicate) {
          final double tasaHoy = _selectedMoneda == 'EUR'
              ? (settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : settings.tasaCambioVesUsd)
              : settings.tasaCambioVesUsd;
          _tasaCambioCtrl = TextEditingController(text: tasaHoy.toStringAsFixed(2));
          _fuenteTasa = 'Buscando tasa de la fecha...';
          _bolivaresAjustadosManualmente = false;
          final double origVal = gasto.totalOriginalDisplay;
          final double bsHoy = _selectedMoneda == 'VES'
              ? origVal
              : (origVal * (tasaHoy > 0 ? tasaHoy : 1.0));
          _totalBsManualCtrl = TextEditingController(text: bsHoy > 0 ? bsHoy.toStringAsFixed(2) : '');
          final double usdHoy;
          if (_selectedMoneda == 'VES') {
            usdHoy = tasaHoy > 0 ? (origVal / tasaHoy) : origVal;
          } else if (_selectedMoneda == 'EUR') {
            final eurToUsd = (settings.tasaCambioVesUsd > 0 && tasaHoy > 0)
                ? (tasaHoy / settings.tasaCambioVesUsd)
                : 1.0;
            usdHoy = origVal * eurToUsd;
          } else {
            usdHoy = origVal;
          }
          _totalUsdCtrl = TextEditingController(text: usdHoy > 0 ? usdHoy.toStringAsFixed(2) : '');
          _tasaUsdFecha = settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : null;
          _tasaEurFecha = settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : null;
          _tasaUsdtFecha = settings.tasaCambioVesUsdt > 0 ? settings.tasaCambioVesUsdt : null;
        } else {
          _tasaCambioCtrl = TextEditingController(text: tasa.toStringAsFixed(2));
          _fuenteTasa = gasto.fuenteTasaCambio ?? 'Tasa histórica del gasto';
          _totalBsManualCtrl = TextEditingController(text: gasto.totalOriginalDisplay.toStringAsFixed(2));
          _totalUsdCtrl = TextEditingController(text: gasto.totalUsdDisplay.toStringAsFixed(2));
          if (gasto.moneda == 'EUR') {
            _tasaEurFecha = tasa > 0 ? tasa : null;
          } else {
            _tasaUsdFecha = tasa > 0 ? tasa : null;
          }
          if (gasto.tasaUsdt != null && gasto.tasaUsdt! > 0) {
            _tasaUsdtFecha = gasto.tasaUsdt;
          }
        }
      }
      _monedaItems = _selectedMoneda;
      if (isDuplicate) {
        _actualizarTasaPorFecha(_selectedFecha, esRellenoInicial: true);
      }
    } else {
      final data = widget.extractedData;
      final rawComercio = data?.comercio.trim() ?? '';
      final bool esComercioGenerico = rawComercio.toLowerCase() == 'comercio no especificado' ||
          rawComercio.toLowerCase() == 'comercio desconocido';
      _comercioCtrl = TextEditingController(text: esComercioGenerico ? '' : rawComercio);
      _selectedFecha = data != null
          ? GeminiExtractionResult.parseExtractionDate(data.fecha)
          : (widget.initialFecha != null && widget.initialFecha!.trim().isNotEmpty
              ? widget.initialFecha!.trim()
              : DateTime.now().toIso8601String().substring(0, 10));
      
      final detectedMoneda = data?.moneda.trim();
      if (detectedMoneda != null && detectedMoneda.isNotEmpty && AppConstants.monedas.contains(detectedMoneda)) {
        _selectedMoneda = detectedMoneda;
      } else if (settings.monedaPrincipal.isNotEmpty && AppConstants.monedas.contains(settings.monedaPrincipal)) {
        _selectedMoneda = settings.monedaPrincipal;
      } else {
        _selectedMoneda = 'USD';
      }
      _monedaItems = _selectedMoneda;

      final sesionFiscal = FiscalReconciliationHelper.prepararSesionFiscal(data);
      if (sesionFiscal.activa) {
        _fiscalReviewMode = true;
        _anclaFiscalActiva = true;
        _ivaDocumentalCents = sesionFiscal.ivaDocumentalCents;
        _mostrarBadgesEnTarjetas = sesionFiscal.mostrarBadgesEnTarjetas;
        _items = List<ItemGastoModel>.from(sesionFiscal.items);
      } else {
        _items = List.from(data?.items ?? []);
      }
      _totalBsManualCtrl = TextEditingController();

      if (data?.metodoLiquidacion != null) {
        switch (data!.metodoLiquidacion!) {
          case 'BS_BCV':
            _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsBcv;
            break;
          case 'BS_USDT':
            _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsUsdt;
            break;
          case 'DIVISA':
            _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;
            break;
          default:
            _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;
            break;
        }
      } else {
        _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;
      }
      if (_selectedMoneda == 'EUR' && _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
        _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsBcv;
      }

      if (_items.isEmpty) {
        _items.add(ItemGastoModel(
          descripcion: '',
          cantidad: 1.0,
          precioUnitario: 0,
          total: 0,
          categoria: 'Otros',
          origenCategoria: OrigenCategoria.predeterminada,
        ));
      }

      final double totalOriginalVal = data?.totalOriginal ?? 0.0;
      _totalOriginalCtrl = TextEditingController(text: totalOriginalVal > 0 ? _formatDouble(totalOriginalVal) : '');
      if (_fiscalReviewMode) {
        _estadoFiscal = _calcularEstadoFiscalSinSetState();
        _items = List<ItemGastoModel>.from(_estadoFiscal!.itemsRecalculados);
      }

      double tasaInicial = data?.tasaCambioDetectada ??
          (_selectedMoneda == 'EUR'
              ? (settings.tasaCambioVesEur > 0 ? settings.tasaCambioVesEur : settings.tasaCambioVesUsd)
              : settings.tasaCambioVesUsd);
      _tasaCambioCtrl = TextEditingController(text: tasaInicial.toStringAsFixed(2));

      double totalUsdCalculado;
      if (_selectedMoneda == 'USD') {
        totalUsdCalculado = totalOriginalVal;
      } else if (_selectedMoneda == 'VES') {
        totalUsdCalculado = tasaInicial > 0 ? (totalOriginalVal / tasaInicial) : totalOriginalVal;
      } else if (_selectedMoneda == 'EUR') {
        final tasaEur = tasaInicial > 0 ? tasaInicial : settings.tasaCambioVesEur;
        final tasaUsd = settings.tasaCambioVesUsd;
        final eurToUsdRatio = (tasaUsd > 0 && tasaEur > 0) ? (tasaEur / tasaUsd) : 1.0;
        totalUsdCalculado = totalOriginalVal * eurToUsdRatio;
      } else {
        totalUsdCalculado = totalOriginalVal;
      }
      _totalUsdCtrl = TextEditingController(text: (totalUsdCalculado > 0 && totalOriginalVal > 0) ? totalUsdCalculado.toStringAsFixed(2) : '');
      final double totalBsInicial = totalOriginalVal * (tasaInicial > 0 ? tasaInicial : 1.0);
      _totalBsManualCtrl.text = (totalBsInicial > 0 && totalOriginalVal > 0) ? totalBsInicial.toStringAsFixed(2) : '';

      if (data?.tasaCambioDetectada != null && data!.tasaCambioDetectada! > 0) {
        _fuenteTasa = 'Tasa detectada en la factura';
        _tasaUsdFecha = data.tasaCambioDetectada;
      } else {
        _fuenteTasa = 'Buscando tasa de la fecha...';
        _actualizarTasaPorFecha(_selectedFecha, esRellenoInicial: true);
      }
    }
    
    // Verificar precios anteriores para los items recien cargados

    _initialComercio = _comercioCtrl.text;
    _initialFecha = _selectedFecha;
    _initialMoneda = _selectedMoneda;
    _initialTotalOriginal = double.tryParse(_totalOriginalCtrl.text.replaceAll(',', '.')) ?? 0.0;
    _initialTasa = double.tryParse(_tasaCambioCtrl.text.replaceAll(',', '.')) ?? 0.0;
    _initialItems = List.from(_items);
    _initialHasImage = (widget.existingGasto?.rutaFotoLocal != null && !_imageDeleted) ||
        (widget.imageFile != null && !_imageDeleted);
    _initialTotalUsdStr = _totalUsdCtrl.text;
    _comercioFocusNode.addListener(_onComercioFocusChanged);
    _cargarComerciosFrecuentes();
    _verificarPreciosAnteriores();
  }

  void _onComercioFocusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _cargarComerciosFrecuentes() async {
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      final list = await gastoProvider.obtenerComerciosFrecuentes();
      if (mounted) {
        setState(() {
          _frequentCommerces = list;
        });
      }
    } catch (e) {
      debugPrint('Error al cargar comercios frecuentes en ReviewExpenseScreen: $e');
    }
  }

  void _onSelectFrequentCommerce(String commerce) {
    _comercioCtrl.value = TextEditingValue(
      text: commerce,
      selection: TextSelection.collapsed(offset: commerce.length),
    );
    setState(() {});
    _schedulePriceComparisonCheck();
  }

  Map<String, PriceHistory> _priceComparisons = {};
  Timer? _priceCheckDebounce;

  DateTime get _effectiveReferenceDate => widget.currentDate ?? DateTime.now();

  void _schedulePriceComparisonCheck() {
    _priceCheckDebounce?.cancel();
    _priceCheckDebounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) {
        _verificarPreciosAnteriores();
      }
    });
  }

  Future<void> _verificarPreciosAnteriores() async {
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final normToClientKeys = <String, List<String>>{};
    for (final it in _items) {
      final norm = DatabaseHelper.normalizeProductText(it.descripcion);
      if (norm.length > 2 && !DatabaseHelper.isTaxItem(norm)) {
        normToClientKeys.putIfAbsent(norm, () => []).add(it.clientKey);
      }
    }

    if (normToClientKeys.isEmpty) {
      if (_priceComparisons.isNotEmpty && mounted) {
        setState(() {
          _priceComparisons = {};
        });
      }
      return;
    }

    final historyByDesc = await gastoProvider.buscarHistorialPrecios(
      normToClientKeys.keys.toList(),
      excludeGastoId: widget.existingGasto?.id,
      comercioActual: _comercioCtrl.text,
      referenceDate: _effectiveReferenceDate,
    );

    if (!mounted) return;

    final nextMap = <String, PriceHistory>{};
    for (final entry in normToClientKeys.entries) {
      final history = historyByDesc[entry.key];
      if (history != null) {
        for (final clientKey in entry.value) {
          nextMap[clientKey] = history;
        }
      }
    }

    setState(() {
      _priceComparisons = nextMap;
    });
  }

  IconData _getCategoryIcon(String categoria) => AppConstants.getCategoryIcon(categoria);

  String _symbolForMoneda(String moneda) {
    switch (moneda) {
      case 'VES':
        return 'Bs.';
      case 'EUR':
        return '€';
      case 'USDT':
        return 'USDT';
      case 'USD':
      default:
        return r'$';
    }
  }

  double _effectiveBcvRate(SettingsProvider settings) {
    if (_selectedMoneda == 'EUR') {
      final parsedEur = tryParseAmount(_tasaEurCtrl.text, isPrice: false);
      final offEur = _tasaOficialEur ?? (_tasaEurFecha ?? settings.tasaCambioVesEur);
      if (parsedEur != null && parsedEur > 0 && offEur > 0 && (parsedEur - offEur).abs() > 0.009) {
        return parsedEur;
      }
      if (_tasaEurFecha != null && _tasaEurFecha! > 0) return _tasaEurFecha!;
      final parsed = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? 0.0;
      if (parsed > 0) return parsed;
      return settings.tasaCambioVesEur > 0
          ? settings.tasaCambioVesEur
          : (settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 0.0);
    }
    final parsedUsd = tryParseAmount(_tasaCambioCtrl.text, isPrice: false);
    final offUsd = _tasaOficialUsd ?? (_tasaUsdFecha ?? settings.tasaCambioVesUsd);
    if (parsedUsd != null && parsedUsd > 0 && offUsd > 0 && (parsedUsd - offUsd).abs() > 0.009) {
      return parsedUsd;
    }
    if (_tasaUsdFecha != null && _tasaUsdFecha! > 0) return _tasaUsdFecha!;
    if (parsedUsd != null && parsedUsd > 0) return parsedUsd;
    return settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : 0.0;
  }

  double get _totalUsdtCalculado {
    final original = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final tasaUsdt = (_tasaUsdtFecha != null && _tasaUsdtFecha! > 0)
        ? _tasaUsdtFecha!
        : (tryParseAmount(_tasaUsdtCtrl.text, isPrice: false) ?? settings.tasaCambioVesUsdt);

    if (_selectedMoneda == 'VES') {
      return tasaUsdt > 0 ? (original / tasaUsdt) : 0.0;
    } else if (_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') {
      if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv) {
        final manualBs = _bolivaresAjustadosManualmente
            ? tryParseAmount(_totalBsManualCtrl.text, isPrice: false)
            : null;
        final tasaBcv = _effectiveBcvRate(settings);
        final enVes = (manualBs != null && manualBs > 0) ? manualBs : (original * tasaBcv);
        return tasaUsdt > 0 ? (enVes / tasaUsdt) : original;
      } else if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
        if (_bolivaresAjustadosManualmente) {
          final manualBs = tryParseAmount(_totalBsManualCtrl.text, isPrice: false);
          if (manualBs != null && manualBs > 0 && tasaUsdt > 0) {
            return manualBs / tasaUsdt;
          }
        }
        return original;
      } else {
        // Pagado en divisa directa
        return tryParseAmount(_totalUsdCtrl.text, isPrice: false) ?? original;
      }
    }
    return tryParseAmount(_totalUsdCtrl.text, isPrice: false) ?? original;
  }

  double get _totalEurCalculado {
    final original = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final tasaEur = tryParseAmount(_tasaEurCtrl.text, isPrice: false) ??
        ((_tasaEurFecha != null && _tasaEurFecha! > 0) ? _tasaEurFecha! : settings.tasaCambioVesEur);

    if (_selectedMoneda == 'VES') {
      return tasaEur > 0 ? (original / tasaEur) : 0.0;
    } else if (_selectedMoneda == 'EUR') {
      if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv ||
          _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
        final manualBs = _bolivaresAjustadosManualmente
            ? tryParseAmount(_totalBsManualCtrl.text, isPrice: false)
            : null;
        final enVes = (manualBs != null && manualBs > 0) ? manualBs : (original * tasaEur);
        return tasaEur > 0 ? (enVes / tasaEur) : original;
      }
      return original;
    } else if (_selectedMoneda == 'USD' || _selectedMoneda == 'USDT') {
      final tasaBcv = _effectiveBcvRate(settings);
      final enVes = original * (tasaBcv > 0 ? tasaBcv : 1.0);
      return tasaEur > 0 ? (enVes / tasaEur) : original;
    }
    return original;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = Provider.of<SettingsProvider>(context);
    if (_settingsProvider != settings) {
      _settingsProvider?.removeListener(_onSettingsChanged);
      _settingsProvider = settings;
      _settingsProvider?.addListener(_onSettingsChanged);
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    if (!_userTouchedCurrency &&
        widget.existingGasto == null &&
        (widget.extractedData == null || widget.extractedData!.moneda.trim().isEmpty)) {
      final newMoneda = _settingsProvider?.monedaPrincipal;
      if (newMoneda != null &&
          newMoneda.isNotEmpty &&
          AppConstants.monedas.contains(newMoneda) &&
          newMoneda != _selectedMoneda) {
        setState(() {
          _selectedMoneda = newMoneda;
          _monedaItems = newMoneda;
          _initialMoneda = newMoneda;
          _recalcularTotalUsd();
        });
      }
    }
  }

  @override
  void dispose() {
    _priceCheckDebounce?.cancel();
    _settingsProvider?.removeListener(_onSettingsChanged);
    _comercioFocusNode.removeListener(_onComercioFocusChanged);
    _comercioFocusNode.dispose();
    _comercioCtrl.dispose();
    _totalOriginalCtrl.dispose();
    _tasaCambioCtrl.dispose();
    _tasaEurCtrl.dispose();
    _totalUsdCtrl.dispose();
    _tasaUsdtCtrl.dispose();
    _totalBsManualCtrl.dispose();
    super.dispose();
  }

  void _recalcularTotalUsd() {
    final rawText = _totalOriginalCtrl.text.trim();
    if (rawText.isEmpty) {
      _totalUsdCtrl.text = '';
      if (!_bolivaresAjustadosManualmente) {
        _totalBsManualCtrl.text = '';
      }
      setState(() {});
      return;
    }

    final original = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    final settings = Provider.of<SettingsProvider>(context, listen: false);

    if (_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') {
      final tasaBcv = _effectiveBcvRate(settings);
      final tasaUsdt = (_tasaUsdtFecha != null && _tasaUsdtFecha! > 0)
          ? _tasaUsdtFecha!
          : (tryParseAmount(_tasaUsdtCtrl.text, isPrice: false) ?? settings.tasaCambioVesUsdt);

      if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv) {
        if (!_bolivaresAjustadosManualmente) {
          final totalBs = original * (tasaBcv > 0 ? tasaBcv : 1.0);
          _totalBsManualCtrl.text = totalBs > 0 ? totalBs.toStringAsFixed(2) : '';
        }
        final manualBs = tryParseAmount(_totalBsManualCtrl.text, isPrice: false);
        if (_bolivaresAjustadosManualmente && manualBs != null && manualBs > 0) {
          final enUsd = tasaBcv > 0 ? (manualBs / tasaBcv) : original;
          _totalUsdCtrl.text = enUsd.toStringAsFixed(2);
        } else {
          _totalUsdCtrl.text = original.toStringAsFixed(2);
        }
      } else if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
        if (!_bolivaresAjustadosManualmente) {
          final totalBs = original * (tasaUsdt > 0 ? tasaUsdt : 1.0);
          _totalBsManualCtrl.text = totalBs > 0 ? totalBs.toStringAsFixed(2) : '';
        }
        final manualBs = tryParseAmount(_totalBsManualCtrl.text, isPrice: false);
        final finalBs = (_bolivaresAjustadosManualmente && manualBs != null && manualBs > 0)
            ? manualBs
            : (original * (tasaUsdt > 0 ? tasaUsdt : 1.0));
        final enUsdBcv = tasaBcv > 0 ? (finalBs / tasaBcv) : original;
        _totalUsdCtrl.text = enUsdBcv.toStringAsFixed(2);
      } else {
        // Divisa directa
        if (_selectedMoneda == 'EUR') {
          final tasaEur = tasaBcv;
          final tasaUsd = (_tasaUsdFecha != null && _tasaUsdFecha! > 0) ? _tasaUsdFecha! : settings.tasaCambioVesUsd;
          final eurToUsdRatio = (tasaUsd > 0 && tasaEur > 0) ? (tasaEur / tasaUsd) : 1.0;
          _totalUsdCtrl.text = (original * eurToUsdRatio).toStringAsFixed(2);
        } else {
          _totalUsdCtrl.text = original.toStringAsFixed(2);
        }
      }
    } else if (_selectedMoneda == 'VES') {
      final tasa = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? 1.0;
      final enUsd = tasa > 0 ? (original / tasa) : original;
      _totalUsdCtrl.text = enUsd.toStringAsFixed(2);
    } else if (_selectedMoneda == 'USDT') {
      // 1 USDT se valora a la par de USD para totalUsd
      _totalUsdCtrl.text = original.toStringAsFixed(2);
    } else {
      _totalUsdCtrl.text = original.toStringAsFixed(2);
    }
    setState(() {});
  }

  int _montoTotalActualCents() {
    final total = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    return total > 0 ? (total * 100).round() : 0;
  }

  EstadoReconciliacionFiscal _calcularEstadoFiscalSinSetState() {
    return FiscalReconciliationHelper.reconciliar(
      items: _items,
      ivaDocumentalCents: _ivaDocumentalCents,
      montoTotalCents: _montoTotalActualCents(),
      anclaFiscalActiva: _anclaFiscalActiva,
    );
  }

  void _recalcularFiscalGlobal() {
    if (!_fiscalReviewMode) return;
    final estado = _calcularEstadoFiscalSinSetState();
    _estadoFiscal = estado;
    _items = List<ItemGastoModel>.from(estado.itemsRecalculados);
  }

  void _cambiarTasaFiscalItem(
    int index,
    int nuevaTasaPct, {
    OrigenAlicuota origen = OrigenAlicuota.manual,
  }) {
    if (!_fiscalReviewMode || index < 0 || index >= _items.length) return;
    setState(() {
      final current = _items[index];
      final int baseUnit = current.baseUnitCents;
      final int baseTotal = current.baseTotalCents;
      if (nuevaTasaPct > 0) {
        _items[index] = current.copyWith(
          baseImponibleOriginal: baseUnit,
          baseTotalOriginal: baseTotal,
          tasaIvaPct: nuevaTasaPct,
          origenAlicuota: origen,
        );
      } else {
        _items[index] = current.copyWith(
          precioUnitario: baseUnit,
          total: baseTotal,
          clearBaseImponibleOriginal: true,
          origenAlicuota: origen,
        );
      }
      _recalcularFiscalGlobal();
    });
    _schedulePriceComparisonCheck();
  }

  void _recalcularTotal() {
    // En modo revisión fiscal B-2 no sobrescribimos Monto total para preservar
    // lo realmente pagado en la factura (y las ediciones manuales del total).
    if (_fiscalReviewMode) {
      return;
    }

    final int sumCentavos = _items.fold(0, (acc, item) => acc + item.total);
    final double sum = sumCentavos / 100.0;
    final currentTotal = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;

    // Si aún hay ítems con precio o total en 0 (incompletos) y el total actual supera la suma parcial,
    // preservamos el total general dictado (ej. 15$) para no machacarlo con la suma incompleta (ej. 10$).
    final bool hasUnpricedItems = _items.any((it) => it.precioUnitario <= 0 && it.total <= 0);
    if (hasUnpricedItems && currentTotal > sum) {
      return;
    }

    if (sum > 0) {
      _bolivaresAjustadosManualmente = false;
      _totalOriginalCtrl.text = _formatDouble(sum);
      _monedaItems = _selectedMoneda;
      _recalcularTotalUsd();
    }
  }

  Future<void> _actualizarTasaPorFecha(String fecha, {bool esRellenoInicial = false}) async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final today = DateFormatter.toIsoDate(_effectiveReferenceDate);
    final isToday = fecha.isEmpty || fecha == today;
    setState(() {
      _fuenteTasa = 'Buscando tasa del $fecha...';
      if (!isToday && !esRellenoInicial) {
        _tasaUsdFecha = null;
        _tasaEurFecha = null;
        _tasaUsdtFecha = null;
      }
    });

    await _cargarTasasChips(fecha);

    if (mounted) {
      setState(() {
        _tasaOficialUsd = _tasaUsdFecha;
        _tasaOficialEur = _tasaEurFecha;
        _tasaOficialUsdt = _tasaUsdtFecha;

        if (_tasaUsdtFecha != null && _tasaUsdtFecha! > 0) {
          _tasaUsdtCtrl.text = _tasaUsdtFecha!.toStringAsFixed(2);
        }
        if (_tasaEurFecha != null && _tasaEurFecha! > 0) {
          _tasaEurCtrl.text = _tasaEurFecha!.toStringAsFixed(2);
        }
        final today = DateFormatter.toIsoDate(_effectiveReferenceDate);
        final isToday = fecha == today;
        final parsed = DateTime.tryParse(fecha) ?? DateTime.now();
        final now = DateTime.now();
        final isCurrentMonth = (parsed.year == now.year && parsed.month == now.month);
        final offlineSuffix = settings.esTasaManualUsd
            ? ' · Tasa manual'
            : (settings.estadoTasaUsd == EstadoTasaMoneda.referencia
                ? ' · Última tasa registrada en caché'
                : '');

        if (_selectedMoneda == 'VES') {
          final tasaAplicar = _tasaUsdFecha;
          if (tasaAplicar != null && tasaAplicar > 0) _tasaCambioCtrl.text = tasaAplicar.toStringAsFixed(2);
          if (isToday) {
            _fuenteTasa = 'Tasa oficial BCV (Hoy)$offlineSuffix';
          } else if (_esTasaHistoricaExacta) {
            _fuenteTasa = 'Tasa oficial BCV ($fecha)';
          } else if (isCurrentMonth) {
            _fuenteTasa = 'Tasa referencial actual (sin conexión)';
          } else {
            _fuenteTasa = 'Sin conexión para histórico · Tasa referencial';
          }
        } else if (_selectedMoneda == 'EUR') {
          double? tasaAplicar = _tasaEurFecha;
          if (tasaAplicar != null && tasaAplicar > 0) _tasaCambioCtrl.text = tasaAplicar.toStringAsFixed(2);
          if (isToday) {
            _fuenteTasa = 'Euro BCV oficial (Hoy)$offlineSuffix';
          } else if (_esTasaEurExacta) {
            _fuenteTasa = 'Euro BCV oficial ($fecha)';
          } else if (isCurrentMonth) {
            _fuenteTasa = 'Tasa referencial actual (sin conexión)';
          } else {
            _fuenteTasa = 'Sin conexión para histórico · Tasa referencial';
          }
        } else if (_selectedMoneda == 'USD') {
          double? tasaAplicar = (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) ? _tasaUsdtFecha : _tasaUsdFecha;
          if (tasaAplicar != null && tasaAplicar > 0) _tasaCambioCtrl.text = tasaAplicar.toStringAsFixed(2);
          if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
            if (isToday) {
              _fuenteTasa = 'USDT P2P (Hoy)$offlineSuffix';
            } else if (_esTasaUsdtExacta) {
              _fuenteTasa = 'USDT P2P ($fecha)';
            } else if (_esTasaHistoricaExacta) {
              _fuenteTasa = 'Referencia BCV ($fecha) · Ajusta la tasa P2P';
            } else if (isCurrentMonth) {
              _fuenteTasa = 'Tasa referencial actual (sin conexión)';
            } else {
              _fuenteTasa = 'Sin conexión para histórico · Tasa referencial';
            }
          } else {
            if (isToday) {
              _fuenteTasa = 'Tasa oficial BCV (Hoy)$offlineSuffix';
            } else if (_esTasaHistoricaExacta) {
              _fuenteTasa = 'Tasa oficial BCV ($fecha)';
            } else if (isCurrentMonth) {
              _fuenteTasa = 'Tasa referencial actual (sin conexión)';
            } else {
              _fuenteTasa = 'Sin conexión para histórico · Tasa referencial';
            }
          }
        }
        _recalcularTotalUsd();
        if (esRellenoInicial) {
          _initialTasa = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? 0.0;
          _initialTotalOriginal = double.tryParse(_totalOriginalCtrl.text.replaceAll(',', '.')) ?? 0.0;
          _initialTotalUsdStr = _totalUsdCtrl.text;
        }
      });
    }
  }

  Future<void> _selectDate() async {
    final now = DateTime.now();
    final parsed = DateTime.tryParse(_selectedFecha) ?? now;
    final minDate = AppConstants.fechaMinimaHistoricoTasas;
    final maxDate = DateTime(now.year, now.month, now.day);
    final initialDate = parsed.isBefore(minDate)
        ? minDate
        : (parsed.isAfter(maxDate) ? maxDate : parsed);

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: minDate,
      lastDate: maxDate,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: Colors.black,
              surface: AppColors.card,
              onSurface: AppColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      final nuevaFecha = DateFormatter.toIsoDate(picked);
      if (nuevaFecha != _selectedFecha) {
        setState(() {
          _selectedFecha = nuevaFecha;
        });
        await _actualizarTasaPorFecha(nuevaFecha);
      }
    }
  }

  void _sincronizarCategoriaImpuestos() {
    final domCat = ItemGastoModel.calcularCategoriaDominante(_items);
    for (int i = 0; i < _items.length; i++) {
      if (ItemGastoModel.isTaxDescription(_items[i].descripcion)) {
        _items[i] = _items[i].copyWith(categoria: domCat);
      }
    }
  }

  void _addItem() {
    setState(() {
      _items.add(ItemGastoModel(
        descripcion: '',
        cantidad: 1.0,
        precioUnitario: 0,
        total: 0,
        categoria: 'Otros',
        origenCategoria: OrigenCategoria.predeterminada,
      ));
      _sincronizarCategoriaImpuestos();
      if (_fiscalReviewMode) {
        _recalcularFiscalGlobal();
      }
    });
  }

  void _removeItem(int index) {
    final removedKey = _items[index].clientKey;
    final removedItem = _items[index];
    final removedHistory = _priceComparisons[removedKey];
    final removedIndex = index;

    setState(() {
      _items.removeAt(index);
      _priceComparisons.remove(removedKey);
      _sincronizarCategoriaImpuestos();
      if (_fiscalReviewMode) {
        _recalcularFiscalGlobal();
      }
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        backgroundColor: AppColors.primaryDark,
        content: Row(
          children: [
            const Expanded(
              child: Text(
                'Artículo eliminado',
                style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
              ),
            ),
            InkWell(
              onTap: () {
                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                setState(() {
                  final insertIndex = removedIndex <= _items.length ? removedIndex : _items.length;
                  _items.insert(insertIndex, removedItem);
                  if (removedHistory != null) {
                    _priceComparisons[removedItem.clientKey] = removedHistory;
                  }
                  _sincronizarCategoriaImpuestos();
                  if (_fiscalReviewMode) {
                    _recalcularFiscalGlobal();
                  }
                  _recalcularTotal();
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(Icons.undo_rounded, size: 15, color: Colors.black87),
                    SizedBox(width: 4),
                    Text(
                      'Deshacer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool?> _confirmarGuardadoFallbackFiscal(
    EstadoReconciliacionFiscal estado,
    int ivaFallbackCents,
  ) {
    final sym = _symbolForMoneda(_selectedMoneda);
    final totalDisplay = '$sym ${_formatDisplayMonto(estado.montoTotalCents / 100.0)}';
    final ivaDisplay = '$sym ${_formatDisplayMonto(ivaFallbackCents / 100.0)}';
    final String titulo = ivaFallbackCents > 0
        ? 'Guardar con IVA aparte'
        : 'Guardar con diferencia en el detalle';
    final String mensaje;
    if (estado.anclaFiscalActiva) {
      mensaje = ivaFallbackCents > 0
          ? 'Tu total ($totalDisplay) se guardará exacto. Como no pudimos confirmar qué artículos llevan IVA, guardaremos el impuesto ($ivaDisplay) en una línea aparte.'
          : 'Tu total ($totalDisplay) se guardará exacto y los artículos se guardarán sin desglose de IVA.';
    } else {
      final sumBrutoDisplay = '$sym ${_formatDisplayMonto(estado.sumBrutoCents / 100.0)}';
      mensaje = ivaFallbackCents > 0
          ? 'Tu total ($totalDisplay) se guardará exacto, aunque la suma con IVA ($sumBrutoDisplay) es distinta. Guardaremos el IVA ($ivaDisplay) en una línea aparte.'
          : 'Tu total ($totalDisplay) se guardará exacto, aunque la suma de los artículos ($sumBrutoDisplay) es distinta.';
    }

    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        key: const Key('dialog_fiscal_fallback_confirm'),
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          titulo,
          style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary, fontSize: 16),
        ),
        content: Text(
          mensaje,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(
            key: const Key('btn_fallback_corregir'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Revisar IVA',
              style: TextStyle(color: Color(0xFF4B5563), fontWeight: FontWeight.w600),
            ),
          ),
          ElevatedButton(
            key: const Key('btn_fallback_guardar_asi'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Guardar factura',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _guardarGasto({bool revisarSiguiente = false}) async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    bool usarFallbackIvaSeparado = false;
    int ivaFallbackCents = 0;
    EstadoReconciliacionFiscal? estadoFiscalAlGuardar;
    if (_fiscalReviewMode) {
      estadoFiscalAlGuardar = _calcularEstadoFiscalSinSetState();
      if (!estadoFiscalAlGuardar.puedeGuardarImputado) {
        ivaFallbackCents = estadoFiscalAlGuardar.anclaFiscalActiva && _ivaDocumentalCents > 0
            ? _ivaDocumentalCents
            : estadoFiscalAlGuardar.ivaCalculadoCents;
        final bool? confirmarFallback = await _confirmarGuardadoFallbackFiscal(
          estadoFiscalAlGuardar,
          ivaFallbackCents,
        );
        if (!mounted) return;
        if (confirmarFallback == false) {
          await _abrirHojaAjustarIva();
          return;
        }
        if (confirmarFallback != true) {
          return;
        }
        usarFallbackIvaSeparado = true;
      }
    }

    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final bool hayImagenPorGuardar = !_imageDeleted && (_pickedImage != null || widget.imageFile != null);
    if (settings.guardarFotos && hayImagenPorGuardar && !settings.avisoGaleriaMostrado) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Tus comprobantes también se guardan en la galería',
            style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary, fontSize: 16),
          ),
          content: const Text(
            'Las fotos de tus comprobantes se guardan solo en este teléfono y no se sincronizan en la nube.\n\nAdemás de dentro de la app, guardamos una copia en el álbum "Rinde Más" de la galería de tu teléfono. Esa copia es tuya: queda fuera de la app y no se borra al eliminar tu cuenta. Puedes desactivarlo en Más > Preferencias y datos.',
            style: TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (!mounted) return;
      await settings.marcarAvisoGaleriaMostrado();
      if (!mounted) return;
    }

    setState(() => _isSaving = true);
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);

    String? rutaFotoFinal;
    if (_imageDeleted) {
      rutaFotoFinal = null;
    } else if (_pickedImage != null) {
      if (settings.guardarFotos) {
        rutaFotoFinal = await ImageService.saveImagePermanently(_pickedImage!);
      } else if (widget.queueItemId != null) {
        final isUsed = await DatabaseHelper.instance.isImagePathUsedByOtherQueueItems(widget.queueItemId!, _pickedImage!.path);
        if (!isUsed) {
          await ImageService.deleteTempFile(_pickedImage!);
        }
      } else {
        await ImageService.deleteTempFile(_pickedImage!);
      }
    } else {
      if (widget.existingGasto != null) {
        rutaFotoFinal = widget.existingGasto!.rutaFotoLocal;
        if (widget.imageFile != null && settings.guardarFotos) {
          rutaFotoFinal = await ImageService.saveImagePermanently(widget.imageFile!);
        }
      } else {
        if (settings.guardarFotos && widget.imageFile != null) {
          rutaFotoFinal = await ImageService.saveImagePermanently(widget.imageFile!);
        } else if (widget.imageFile != null && widget.queueItemId != null) {
          final isUsed = await DatabaseHelper.instance.isImagePathUsedByOtherQueueItems(widget.queueItemId!, widget.imageFile!.path);
          if (!isUsed) {
            await ImageService.deleteTempFile(widget.imageFile!);
          }
        } else if (widget.imageFile != null) {
          await ImageService.deleteTempFile(widget.imageFile!);
        }
      }
    }

    double totalOrig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;

    // Si solo hay 1 artículo y el usuario colocó el monto total pero dejó el artículo en 0,
    // o al revés (colocó el precio del artículo y dejó el monto total en 0):
    if (!_fiscalReviewMode && _items.length == 1) {
      final singleItemTotal = _items[0].totalDisplay;
      if (totalOrig > 0 && singleItemTotal <= 0) {
        _items[0] = _items[0].copyWith(
          precioUnitario: (totalOrig * 100).round(),
          total: (totalOrig * 100).round(),
        );
      } else if (totalOrig <= 0 && singleItemTotal > 0) {
        totalOrig = singleItemTotal;
        _totalOriginalCtrl.text = _formatDouble(totalOrig);
        _totalUsdCtrl.text = _totalOriginalCtrl.text;
      }
    } else if (totalOrig <= 0 && _items.isNotEmpty) {
      final sumItems = _items.fold(0.0, (acc, it) => acc + it.totalDisplay);
      if (sumItems > 0) {
        totalOrig = sumItems;
        _totalOriginalCtrl.text = _formatDouble(totalOrig);
        _totalUsdCtrl.text = _totalOriginalCtrl.text;
      }
    }

    final totalUsd = tryParseAmount(_totalUsdCtrl.text, isPrice: false) ?? 0.0;
    final tasa = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? 1.0;

    if (totalOrig <= 0 || totalUsd <= 0) {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El monto del gasto debe ser mayor a 0.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    // Alerta de discrepancia entre Monto Total y Suma de Ítems
    final bool sameCurrency = (_monedaItems == _selectedMoneda);
    final double sumItems = _items.fold(0.0, (acc, it) => acc + it.totalDisplay);
    if (!usarFallbackIvaSeparado &&
        !_fiscalReviewMode &&
        sameCurrency &&
        _items.isNotEmpty &&
        sumItems > 0 &&
        (sumItems - totalOrig).abs() > 0.05) {
      final action = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Diferencia en el monto total',
            style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary, fontSize: 16),
          ),
          content: Text(
            'La suma de los artículos (${_symbolForMoneda(_selectedMoneda)} ${sumItems.toStringAsFixed(2)}) no coincide con el Monto Total (${_symbolForMoneda(_selectedMoneda)} ${totalOrig.toStringAsFixed(2)}).\n\nDiferencia: ${_symbolForMoneda(_selectedMoneda)} ${(sumItems - totalOrig).abs().toStringAsFixed(2)}.\n\n¿Deseas revisar los artículos o guardar con el monto total?',
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryDark,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('Revisar artículos', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'keep'),
              child: Text(
                'Guardar con el total (${_symbolForMoneda(_selectedMoneda)} ${totalOrig.toStringAsFixed(2)})',
                style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'adjust'),
              child: Text(
                'Ajustar total a la suma (${_symbolForMoneda(_selectedMoneda)} ${sumItems.toStringAsFixed(2)})',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            ),
          ],
        ),
      );

      if (action == 'cancel' || action == null) {
        setState(() => _isSaving = false);
        return;
      }

      if (action == 'adjust') {
        _bolivaresAjustadosManualmente = false;
        _totalOriginalCtrl.text = _formatDouble(sumItems);
        _monedaItems = _selectedMoneda;
        _recalcularTotalUsd();
        totalOrig = sumItems;
      }
    }

    double tasaParaGasto = tasa;
    String fuenteFinal = _fuenteTasa;
    final tasaUsdtFinal = (_tasaUsdtFecha != null && _tasaUsdtFecha! > 0)
        ? _tasaUsdtFecha!
        : (tryParseAmount(_tasaUsdtCtrl.text, isPrice: false) ?? settings.tasaCambioVesUsdt);
    final tasaEurFinal = tryParseAmount(_tasaEurCtrl.text, isPrice: false) ??
        ((_tasaEurFecha != null && _tasaEurFecha! > 0) ? _tasaEurFecha! : settings.tasaCambioVesEur);

    String monedaFinal = _selectedMoneda;
    int totalOriginalCentavos;
    int totalUsdCentavos;
    int totalUsdtCentavos;
    int? totalEurCentavos;
    double totalVesCalculado = 0.0;

    if (_selectedMoneda == 'VES') {
      final tUsd = tryParseAmount(_tasaCambioCtrl.text, isPrice: false);
      if (tUsd != null && tUsd > 0) {
        tasaParaGasto = tUsd;
      } else if (tUsd != null && tUsd <= 0) {
        tasaParaGasto = 0.0;
      } else {
        tasaParaGasto = _tasaUsdFecha ?? settings.tasaCambioVesUsd;
      }
      if (tasaParaGasto <= 1.0) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No hay una tasa de cambio válida para convertir los bolívares. Ingresa una tasa en "Ajustar tasas".'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      totalOriginalCentavos = (totalOrig * 100).round();
      final enUsd = tasaParaGasto > 0 ? (totalOrig / tasaParaGasto) : totalOrig;
      totalUsdCentavos = (enUsd * 100).round();
      final enEur = tasaEurFinal > 0 ? (totalOrig / tasaEurFinal) : enUsd;
      totalEurCentavos = (enEur * 100).round();
      final enUsdt = tasaUsdtFinal > 0 ? (totalOrig / tasaUsdtFinal) : enUsd;
      totalUsdtCentavos = (enUsdt * 100).round();
    } else if ((_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') && _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv) {
      // Opción 1: En Bs. · precio a tasa BCV
      monedaFinal = 'VES';
      final tasaBcv = _effectiveBcvRate(settings);
      if (tasaBcv <= 1.0) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No hay una tasa de cambio oficial válida. Ajusta la tasa antes de guardar.'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      final double tasaRefUsd = (_tasaUsdFecha != null && _tasaUsdFecha! > 0)
          ? _tasaUsdFecha!
          : (settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : tasaBcv);
      final manualBs = _bolivaresAjustadosManualmente
          ? tryParseAmount(_totalBsManualCtrl.text, isPrice: false)
          : null;
      totalVesCalculado = (manualBs != null && manualBs > 0) ? manualBs : (totalOrig * tasaBcv);
      totalOriginalCentavos = (totalVesCalculado * 100).round();
      final enUsdBcv = _selectedMoneda == 'EUR'
          ? (tasaRefUsd > 0 ? (totalVesCalculado / tasaRefUsd) : totalOrig)
          : (tasaBcv > 0 ? (totalVesCalculado / tasaBcv) : totalOrig);
      totalUsdCentavos = (enUsdBcv * 100).round();
      final enEur = tasaEurFinal > 0 ? (totalVesCalculado / tasaEurFinal) : (_selectedMoneda == 'EUR' ? totalOrig : enUsdBcv);
      totalEurCentavos = (enEur * 100).round();
      final enUsdt = tasaUsdtFinal > 0 ? (totalVesCalculado / tasaUsdtFinal) : enUsdBcv;
      totalUsdtCentavos = (enUsdt * 100).round();
      tasaParaGasto = tasaBcv;
      fuenteFinal = 'BCV (Pago en Bs. indexado a $_selectedMoneda)';
    } else if ((_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') && _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
      if (_selectedMoneda == 'EUR') {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('El pago en Bs. indexado a USDT solo aplica a precios en USD/USDT. Si el precio era en EUR, regístralo como Divisa directa o en Bolívares (VES).'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      // Opción 2: En Bs. · precio a tasa P2P
      monedaFinal = 'VES';
      final tasaUsdtEfectiva = tasaUsdtFinal > 0 ? tasaUsdtFinal : settings.tasaCambioVesUsdt;
      final tasaBcv = _effectiveBcvRate(settings);
      if (tasaUsdtEfectiva <= 1.0 || tasaBcv <= 1.0) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No hay una tasa de cambio P2P/BCV válida. Ajusta la tasa antes de guardar.'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      final double tasaRefUsd = (_tasaUsdFecha != null && _tasaUsdFecha! > 0)
          ? _tasaUsdFecha!
          : (settings.tasaCambioVesUsd > 0 ? settings.tasaCambioVesUsd : tasaBcv);
      final manualBs = _bolivaresAjustadosManualmente
          ? tryParseAmount(_totalBsManualCtrl.text, isPrice: false)
          : null;
      totalVesCalculado = (manualBs != null && manualBs > 0) ? manualBs : (totalOrig * tasaUsdtEfectiva);
      totalOriginalCentavos = (totalVesCalculado * 100).round();
      final enUsdBcv = tasaRefUsd > 0 ? (totalVesCalculado / tasaRefUsd) : totalOrig;
      totalUsdCentavos = (enUsdBcv * 100).round();
      final enEur = tasaEurFinal > 0 ? (totalVesCalculado / tasaEurFinal) : (_selectedMoneda == 'EUR' ? totalOrig : enUsdBcv);
      totalEurCentavos = (enEur * 100).round();
      final enUsdt = tasaUsdtEfectiva > 0 ? (totalVesCalculado / tasaUsdtEfectiva) : totalOrig;
      totalUsdtCentavos = (enUsdt * 100).round();
      tasaParaGasto = tasaBcv;
      fuenteFinal = _selectedMoneda == 'EUR'
          ? 'Binance P2P (Pago en Bs. indexado a EUR)'
          : 'Binance P2P (Pago en Bs. indexado a USDT)';
    } else if (_selectedMoneda == 'EUR') {
      final eurRate = tasaEurFinal > 0 ? tasaEurFinal : (tasa > 0 ? tasa : settings.tasaCambioVesEur);
      final usdRate = (_tasaUsdFecha != null && _tasaUsdFecha! > 0) ? _tasaUsdFecha! : settings.tasaCambioVesUsd;
      if (usdRate <= 1.0 || eurRate <= 1.0) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No hay tasas oficiales válidas para convertir el gasto en euros. Ajusta las tasas antes de guardar.'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      final totalVes = totalOrig * eurRate;
      tasaParaGasto = usdRate > 0 ? usdRate : 1.0;
      totalOriginalCentavos = (totalOrig * 100).round();
      totalEurCentavos = (totalOrig * 100).round();
      final double equivUsd = (usdRate > 0 && eurRate > 0 ? (totalVes / usdRate) : (totalUsd > 0 ? totalUsd : totalOrig));
      totalUsdCentavos = (equivUsd * 100).round();
      totalUsdtCentavos = totalUsdCentavos;
      if (!fuenteFinal.contains('Euro BCV')) {
        fuenteFinal = 'Euro BCV (Bs. ${eurRate.toStringAsFixed(2)})';
      }
    } else if (_selectedMoneda == 'USDT') {
      final usdRate = (_tasaUsdFecha != null && _tasaUsdFecha! > 0) ? _tasaUsdFecha! : settings.tasaCambioVesUsd;
      final eurRate = tasaEurFinal > 0 ? tasaEurFinal : settings.tasaCambioVesEur;
      tasaParaGasto = usdRate > 0 ? usdRate : 1.0;
      totalOriginalCentavos = (totalOrig * 100).round();
      totalUsdCentavos = (totalOrig * 100).round();
      totalUsdtCentavos = (totalOrig * 100).round();
      final double equivEur = (eurRate > 0 && usdRate > 0) ? (totalOrig * usdRate / eurRate) : totalOrig;
      totalEurCentavos = (equivEur * 100).round();
    } else {
      // USD directo (Pagado en Divisa)
      final tasaRefUsd = (_tasaUsdFecha != null && _tasaUsdFecha! > 0) ? _tasaUsdFecha! : settings.tasaCambioVesUsd;
      final eurRate = tasaEurFinal > 0 ? tasaEurFinal : settings.tasaCambioVesEur;
      tasaParaGasto = tasaRefUsd > 0 ? tasaRefUsd : 1.0;
      totalOriginalCentavos = (totalOrig * 100).round();
      totalUsdCentavos = (totalOrig * 100).round();
      totalUsdtCentavos = (totalOrig * 100).round();
      final double equivEur = (eurRate > 0 && tasaParaGasto > 0) ? (totalOrig * tasaParaGasto / eurRate) : totalOrig;
      totalEurCentavos = (equivEur * 100).round();
      fuenteFinal = 'Divisa Directa';
    }

    final double ratioConversionItems = (monedaFinal == 'VES' && (_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') && totalOrig > 0)
        ? (totalVesCalculado / totalOrig)
        : 1.0;

    final List<ItemGastoModel> sourceItems = usarFallbackIvaSeparado
        ? FiscalReconciliationHelper.construirItemsFallback(
            items: _items,
            ivaCents: ivaFallbackCents,
          )
        : (_fiscalReviewMode && estadoFiscalAlGuardar != null
            ? estadoFiscalAlGuardar.itemsRecalculados
            : _items);

    int unnamedCounter = 1;
    final itemsFinal = <ItemGastoModel>[];
    for (int idx = 0; idx < sourceItems.length; idx++) {
      final it = sourceItems[idx];
      final desc = it.descripcion.trim().isEmpty ? 'Artículo ${unnamedCounter++}' : it.descripcion.trim();
      if (ratioConversionItems != 1.0) {
        final bool canPreserveOriginalBsCents = widget.existingGasto != null &&
            (ratioConversionItems - _initialRateForItems).abs() < 0.0001 &&
            _initialItems != null &&
            idx < _initialItems!.length &&
            idx < widget.existingGasto!.items.length &&
            it.cantidad == _initialItems![idx].cantidad &&
            it.precioUnitario == _initialItems![idx].precioUnitario &&
            it.total == _initialItems![idx].total;

        if (canPreserveOriginalBsCents) {
          final origBsItem = widget.existingGasto!.items[idx];
          itemsFinal.add(it.copyWith(
            descripcion: desc,
            precioUnitario: origBsItem.precioUnitario,
            total: origBsItem.total,
          ));
        } else {
          final bsPrice = it.precioUnitarioDisplay * ratioConversionItems;
          final bsTotal = it.totalDisplay * ratioConversionItems;
          itemsFinal.add(it.copyWith(
            descripcion: desc,
            precioUnitario: (bsPrice * 100).round(),
            total: (bsTotal * 100).round(),
          ));
        }
      } else {
        itemsFinal.add(it.copyWith(descripcion: desc));
      }
    }

    final String predominantCat = (widget.hideItemsSection || itemsFinal.isEmpty)
        ? _generalCategoria
        : ItemGastoModel.calcularCategoriaDominante(itemsFinal);
    for (int i = 0; i < itemsFinal.length; i++) {
      if (ItemGastoModel.isTaxDescription(itemsFinal[i].descripcion)) {
        itemsFinal[i] = itemsFinal[i].copyWith(categoria: predominantCat);
      }
    }

    final comercioFinal = _comercioCtrl.text.trim().isEmpty ? 'Compra general' : _comercioCtrl.text.trim();

    final nuevoGasto = GastoModel(
      id: widget.existingGasto?.id,
      uuid: widget.existingGasto?.uuid ?? UuidGenerator.generate(),
      fecha: _selectedFecha,
      comercio: comercioFinal,
      moneda: monedaFinal,
      totalOriginal: totalOriginalCentavos,
      totalUsd: totalUsdCentavos,
      totalUsdt: totalUsdtCentavos,
      totalEur: totalEurCentavos,
      tasaCambio: tasaParaGasto,
      tasaUsdt: tasaUsdtFinal,
      tasaEur: tasaEurFinal,
      fuenteTasaCambio: fuenteFinal,
      fechaTasaCambio: _selectedFecha,
      categoria: predominantCat,
      rutaFotoLocal: rutaFotoFinal,
      creadoEn: widget.existingGasto?.creadoEn ?? DateTime.now().toIso8601String(),
      firestoreId: widget.existingGasto?.firestoreId,
      ocrText: widget.existingGasto?.ocrText,
    );

    bool success;
    final matchedIds = List<int>.from(widget.extractedData?.matchedShoppingItemIds ?? []);

    if (widget.existingGasto != null) {
      // Confirmación explícita de cambio de monto (A-15)
      final origTotal = widget.existingGasto!.totalOriginal;
      final origMoneda = widget.existingGasto!.moneda;
      final bool montoCambio = origTotal != totalOriginalCentavos || origMoneda != monedaFinal;
      if (montoCambio) {
        setState(() => _isSaving = false);
        final montoAnteriorStr = '${_symbolForMoneda(origMoneda)} ${(origTotal / 100.0).toStringAsFixed(2)}';
        final montoNuevoStr = '${_symbolForMoneda(monedaFinal)} ${(totalOriginalCentavos / 100.0).toStringAsFixed(2)}';
        final bool? confirmar = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Confirmas el cambio de monto?'),
            content: Text(
              'Estás modificando el importe registrado de $montoAnteriorStr a $montoNuevoStr. '
              'Esta acción recalculará las equivalencias asociadas.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Revisar'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryDark,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Actualizar monto', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
        if (confirmar != true) {
          if (!mounted) return;
          return;
        }
        setState(() => _isSaving = true);
      }

      success = await gastoProvider.actualizarGasto(nuevoGasto, itemsFinal);
    } else {
      try {
        final pendingShopping = await DatabaseHelper.instance.getPendingShoppingItems();
        for (final item in itemsFinal) {
          final descNorm = _normalizeText(item.descripcion);
          if (descNorm.length >= 2) {
            for (final shopItem in pendingShopping) {
              final shopNorm = _normalizeText(shopItem.name);
              if (shopNorm.isNotEmpty && (descNorm == shopNorm || descNorm.contains(shopNorm) || shopNorm.contains(descNorm))) {
                if (shopItem.id != null && !matchedIds.contains(shopItem.id!)) {
                  matchedIds.add(shopItem.id!);
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Error cotejando lista de compras: $e');
      }

      if (widget.onCustomSave != null) {
        try {
          final insertedId = await widget.onCustomSave!(nuevoGasto, itemsFinal);
          success = insertedId > 0;
        } catch (e) {
          debugPrint('ReviewExpenseScreen: Error en onCustomSave: $e');
          success = false;
        }
      } else {
        success = await gastoProvider.agregarGasto(nuevoGasto, itemsFinal, shoppingItemIds: matchedIds);
      }
    }

    if (!mounted) return;
    setState(() => _isSaving = false);

    if (success) {
      if (widget.existingGasto == null && widget.templateGasto == null) {
        unawaited(ReviewPromptService.instance.recordNewExpenseSaved());
      }
      if (widget.onExpenseSaved != null) {
        try {
          await widget.onExpenseSaved!(nuevoGasto);
        } catch (e) {
          debugPrint('ReviewExpenseScreen: Error en callback onExpenseSaved: $e');
        }
        if (!mounted) return;
      }
      if (widget.existingGasto != null &&
          (_imageDeleted || _pickedImage != null) &&
          widget.existingGasto!.rutaFotoLocal != null &&
          widget.existingGasto!.rutaFotoLocal!.isNotEmpty &&
          widget.existingGasto!.rutaFotoLocal != rutaFotoFinal) {
        try {
          final oldFile = File(widget.existingGasto!.rutaFotoLocal!);
          if (await oldFile.exists()) {
            await oldFile.delete();
          }
        } catch (e) {
          debugPrint('Error al eliminar archivo anterior del comprobante: $e');
        }
        if (!mounted) return;
      }

      final queueProvider = Provider.of<ScanQueueProvider>(context, listen: false);
      if (widget.queueItemId != null) {
        await queueProvider.removeItem(widget.queueItemId!);
      }

      // Si el usuario eligió revisar la siguiente y hay más facturas en la cola
      if (revisarSiguiente && queueProvider.readyItems.isNotEmpty) {
        final nextItem = queueProvider.readyItems.first;
        final result = GeminiExtractionResult.fromQueueJson(nextItem['extracted_data']);
        final file = File((nextItem['image_path'] as String?) ?? '');

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Gasto registrado. Cargando siguiente factura...', style: TextStyle(color: Colors.black)),
              backgroundColor: AppColors.primaryDark,
              duration: Duration(seconds: 1),
            ),
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (context) => ReviewExpenseScreen(
                imageFile: file.existsSync() ? file : null,
                extractedData: result,
                queueItemId: nextItem['id'],
              ),
            ),
          );
        }
        return;
      }

      bool isAnon = false;
      if (widget.existingGasto == null) {
        try {
          final user = FirebaseAuth.instance.currentUser;
          isAnon = user == null || user.isAnonymous;
        } catch (_) {
          isAnon = false;
        }
      }

      if (isAnon && widget.existingGasto == null) {
        final rootMessenger = ScaffoldMessenger.of(context);
        bool cuentaVinculada = false;

        final authAction = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) {
            bool isLinking = false;
            String? errorMessage;

            return StatefulBuilder(
              builder: (context, setDialogState) {
                return PopScope(
                  canPop: !isLinking,
                  child: AlertDialog(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    backgroundColor: AppColors.card,
                    title: const Row(
                      children: [
                        Icon(Icons.check_circle_outline, color: Colors.green),
                        SizedBox(width: 8),
                        Text(
                          'Compra registrada',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        ),
                      ],
                    ),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Tu compra se guardó en tu teléfono.\n\nSi lo deseas, puedes vincular con Google para respaldar y sincronizar tus gastos entre dispositivos.',
                          style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                        ),
                        if (isLinking) ...[
                          const SizedBox(height: 20),
                          const Center(
                            child: Column(
                              children: [
                                CircularProgressIndicator(color: Colors.black),
                                SizedBox(height: 12),
                                Text(
                                  'Conectando con Google y respaldando...',
                                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      if (errorMessage != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.error_outline, color: AppColors.error, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  errorMessage!,
                                  style: const TextStyle(fontSize: 12, color: AppColors.error),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                  actions: isLinking
                      ? []
                      : [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  icon: const Icon(Icons.login, size: 18),
                                  label: Text(
                                    errorMessage != null ? 'Reintentar vinculación' : 'Vincular con Google',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primary,
                                    foregroundColor: Colors.black,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  onPressed: () async {
                                    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
                                    bool descartarLocales = false;

                                    if (gastoProvider.gastos.isNotEmpty) {
                                      final decision = await mostrarDialogoFusionarOReemplazar(context);
                                      if (!ctx.mounted) return;
                                      if (decision == null) return;
                                      descartarLocales = decision;
                                    }

                                    setDialogState(() {
                                      isLinking = true;
                                      errorMessage = null;
                                    });

                                    final error = await gastoProvider
                                        .vincularCuentaGoogle(descartarDatosLocales: descartarLocales);
                                    if (!ctx.mounted) return;

                                    if (error == 'CANCELLED') {
                                      setDialogState(() {
                                        isLinking = false;
                                      });
                                    } else if (error != null) {
                                      await gastoProvider.checkPendingReplaceBlock();
                                      setDialogState(() {
                                        isLinking = false;
                                        errorMessage = error;
                                      });
                                    } else {
                                      cuentaVinculada = true;
                                      if (descartarLocales) {
                                        try {
                                          Provider.of<ChatProvider>(context, listen: false).clearConversation();
                                        } catch (_) {}
                                      }
                                      await gastoProvider.checkPendingReplaceBlock();
                                      await Provider.of<SettingsProvider>(context, listen: false).loadSettings();
                                      if (!ctx.mounted) return;
                                      Navigator.pop(ctx, 'google');
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.alternate_email, size: 18, color: AppColors.textSecondary),
                                  label: const Text(
                                    'Vincular con correo',
                                    style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  onPressed: () => Navigator.pop(ctx, 'email'),
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, 'skip'),
                                child: const Text('Ahora no', style: TextStyle(color: AppColors.textSecondary)),
                              ),
                            ],
                          ),
                        ],
                  ),
                );
              },
            );
          },
        );

        if (authAction == 'email' && mounted) {
          await mostrarModalAutenticacionEmail(
            context,
            onSuccess: () {
              cuentaVinculada = true;
            },
          );
        }

        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          if (cuentaVinculada) {
            rootMessenger.showSnackBar(
              const SnackBar(
                content: Text('Cuenta vinculada con éxito. Gastos sincronizados.', style: TextStyle(color: Colors.white)),
                backgroundColor: AppColors.secondary,
              ),
            );
          } else {
            rootMessenger.showSnackBar(
              const SnackBar(
                content: Text('Gasto registrado con éxito', style: TextStyle(color: Colors.black)),
                backgroundColor: AppColors.primaryDark,
              ),
            );
          }
        }
      } else {
        final isEdit = widget.existingGasto != null;
        final isCustomCommitmentSave = widget.onCustomSave != null;
        final isDuplicateSave =
            widget.existingGasto == null && widget.templateGasto != null && !isCustomCommitmentSave;
        int? duplicatedId;
        if (isDuplicateSave) {
          for (final g in gastoProvider.gastos) {
            if (g.uuid == nuevoGasto.uuid && g.id != null) {
              duplicatedId = g.id;
              break;
            }
          }
        }

        final rootMessenger = ScaffoldMessenger.of(context);
        if (isCustomCommitmentSave) {
          rootMessenger.showSnackBar(
            const SnackBar(
              content: Text('Pago registrado con éxito', style: TextStyle(color: Colors.black)),
              backgroundColor: AppColors.primaryDark,
            ),
          );
        } else if (isDuplicateSave && matchedIds.isEmpty) {
          final int? undoGastoId = duplicatedId;
          bool undoHandled = false;
          rootMessenger.showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Gasto duplicado con éxito',
                      style: TextStyle(color: Colors.black),
                    ),
                  ),
                  if (undoGastoId != null)
                    InkWell(
                      key: const Key('snackbar_undo_duplicate'),
                      onTap: () {
                        if (undoHandled) return;
                        undoHandled = true;
                        rootMessenger.hideCurrentSnackBar();
                        gastoProvider.eliminarGasto(undoGastoId);
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.undo_rounded, size: 15, color: Colors.black87),
                            SizedBox(width: 4),
                            Text(
                              'Deshacer',
                              style: TextStyle(
                                color: Colors.black87,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              backgroundColor: AppColors.primaryDark,
              duration: const Duration(seconds: 4),
            ),
          );
        } else if (matchedIds.isNotEmpty) {
          rootMessenger.showSnackBar(
            SnackBar(
              content: Text(
                isEdit
                    ? 'Gasto actualizado y ${matchedIds.length} ítem(s) de tu lista marcados como comprados.'
                    : 'Gasto registrado y ${matchedIds.length} ítem(s) de tu lista marcados como comprados.',
                style: const TextStyle(color: Colors.black),
              ),
              backgroundColor: AppColors.primaryDark,
            ),
          );
        } else {
          rootMessenger.showSnackBar(
            SnackBar(
              content: Text(
                isEdit ? 'Gasto actualizado con éxito' : 'Gasto registrado con éxito',
                style: const TextStyle(color: Colors.black),
              ),
              backgroundColor: AppColors.primaryDark,
            ),
          );
        }

        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(gastoProvider.errorMessage?.isNotEmpty == true ? gastoProvider.errorMessage! : 'No se pudo guardar el gasto. Intenta de nuevo.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _guardarComoBorrador() async {
    if (_isSaving) return;

    String imagePathToSave = '';
    if (!_imageDeleted) {
      if (_pickedImage != null) {
        imagePathToSave = _pickedImage!.path;
      } else if (widget.imageFile != null) {
        imagePathToSave = widget.imageFile!.path;
      }
    }

    final itemsToSave = _items.where((it) {
      final hasDesc = it.descripcion.trim().isNotEmpty;
      final hasVal = it.precioUnitario > 0 || it.total > 0;
      return hasDesc || hasVal;
    }).toList();

    double totalParsed = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
    if (totalParsed <= 0 && itemsToSave.isNotEmpty) {
      final sumCentavos = itemsToSave.fold<int>(0, (sum, it) => sum + it.total);
      totalParsed = sumCentavos / 100.0;
    }

    final String comercioInput = _comercioCtrl.text.trim();
    final bool hasData = comercioInput.isNotEmpty ||
        itemsToSave.isNotEmpty ||
        totalParsed > 0 ||
        imagePathToSave.isNotEmpty;

    if (!hasData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay información para guardar como borrador'),
          backgroundColor: AppColors.surface,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final String comercioFinal = comercioInput.isEmpty
          ? 'Comercio no especificado'
          : comercioInput;

      final double? tasaDetectada = double.tryParse(_tasaCambioCtrl.text.replaceAll(',', '.'));

      String metodoLiqStr;
      switch (_metodoLiquidacionUsd) {
        case MetodoLiquidacionUsd.pagadoEnBsBcv:
          metodoLiqStr = 'BS_BCV';
          break;
        case MetodoLiquidacionUsd.pagadoEnBsUsdt:
          metodoLiqStr = 'BS_USDT';
          break;
        case MetodoLiquidacionUsd.pagadoEnDivisa:
          metodoLiqStr = 'DIVISA';
          break;
      }

      final List<ItemGastoModel> draftItems;
      final IvaModo draftIvaModo;
      final double draftImpuestoIva;
      if (_fiscalReviewMode) {
        final estadoDraft = _calcularEstadoFiscalSinSetState();
        final int ivaDraftCents = _anclaFiscalActiva && _ivaDocumentalCents > 0
            ? _ivaDocumentalCents
            : estadoDraft.ivaCalculadoCents;
        draftImpuestoIva = ivaDraftCents / 100.0;
        if (estadoDraft.puedeGuardarImputado) {
          draftIvaModo = IvaModo.imputado;
          draftItems = estadoDraft.itemsRecalculados.where((it) {
            final hasDesc = it.descripcion.trim().isNotEmpty;
            final hasVal = it.precioUnitario > 0 || it.total > 0 || it.baseUnitCents > 0;
            return hasDesc || hasVal;
          }).toList();
        } else {
          draftIvaModo = IvaModo.renglonSeparado;
          draftItems = FiscalReconciliationHelper.construirItemsFallback(
            items: itemsToSave,
            ivaCents: ivaDraftCents,
            fillEmptyNames: false,
          );
        }
      } else {
        final bool hasImputedItems = itemsToSave.any((it) => it.baseImponibleOriginal != null);
        final bool hasIvaLine = itemsToSave.any((it) => ItemGastoModel.isIvaOnlyDescription(it.descripcion));
        draftIvaModo = hasImputedItems
            ? IvaModo.imputado
            : (hasIvaLine ? IvaModo.renglonSeparado : IvaModo.noInformado);
        draftImpuestoIva = 0.0;
        draftItems = itemsToSave;
      }

      final draftResult = GeminiExtractionResult(
        comercio: comercioFinal,
        fecha: _selectedFecha,
        moneda: _selectedMoneda,
        totalOriginal: totalParsed,
        impuestoIva: draftImpuestoIva,
        tasaCambioDetectada: tasaDetectada,
        items: draftItems,
        metodoLiquidacion: metodoLiqStr,
        ivaModo: draftIvaModo,
      );

      final String jsonStr = jsonEncode(draftResult.toMap());
      final queueProvider = Provider.of<ScanQueueProvider>(context, listen: false);

      await queueProvider.saveDraft(
        queueItemId: widget.queueItemId,
        imagePath: imagePathToSave,
        extractedData: jsonStr,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Guardado como borrador (por revisar)', style: TextStyle(color: Colors.black)),
          backgroundColor: AppColors.primary,
          duration: Duration(seconds: 2),
        ),
      );

      Navigator.pop(context);
    } catch (e) {
      debugPrint('Error al guardar borrador: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al guardar borrador: $e'),
            backgroundColor: AppColors.error,
          ),
        );
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _abrirSelectorIvaItem(int idx) async {
    if (!_fiscalReviewMode || idx < 0 || idx >= _items.length) return;
    final item = _items[idx];
    final int tasaAnterior = item.tasaIvaPct;
    final OrigenAlicuota origenAnterior = item.origenAlicuota;
    final String itemClientKey = item.clientKey;
    final String itemLabel = item.descripcion.trim().isEmpty
        ? 'Artículo ${idx + 1}'
        : item.descripcion.trim();

    final int? nuevaTasa = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          key: const Key('sheet_selector_iva_item'),
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.78,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '¿Este artículo paga IVA?',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    itemLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B5563)),
                  ),
                  const SizedBox(height: 12),
                  for (final opt in const [
                    (
                      rate: 16,
                      title: 'Paga IVA 16% (G)',
                      subtitle: 'Tasa general de factura fiscal',
                    ),
                    (
                      rate: 0,
                      title: 'Exento (E)',
                      subtitle: 'Sin impuesto (alimentos básicos, etc.)',
                    ),
                    (
                      rate: 8,
                      title: 'Paga IVA 8% (R)',
                      subtitle: 'Tasa reducida',
                    ),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          key: Key('opt_iva_item_${opt.rate}'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => Navigator.pop(sheetCtx, opt.rate),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: tasaAnterior == opt.rate
                                    ? AppColors.primaryDark
                                    : AppColors.border,
                                width: tasaAnterior == opt.rate ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        opt.title,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        opt.subtitle,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF4B5563),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  tasaAnterior == opt.rate
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 20,
                                  color: tasaAnterior == opt.rate
                                      ? AppColors.textPrimary
                                      : const Color(0xFF9CA3AF),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || nuevaTasa == null || nuevaTasa == tasaAnterior) return;
    final currentIdx = _items.indexWhere((it) => it.clientKey == itemClientKey);
    if (currentIdx == -1) return;

    _cambiarTasaFiscalItem(currentIdx, nuevaTasa);

    final String msg = nuevaTasa == 0
        ? 'Marcado como Exento'
        : 'Marcado con IVA $nuevaTasa%';
    bool undoHandled = false;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        backgroundColor: AppColors.primaryDark,
        content: Row(
          children: [
            Expanded(
              child: Text(
                msg,
                style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
              ),
            ),
            InkWell(
              key: const Key('btn_deshacer_cambio_iva'),
              onTap: () {
                if (undoHandled) return;
                undoHandled = true;
                messenger.hideCurrentSnackBar();
                if (!mounted) return;
                final undoIdx = _items.indexWhere((it) => it.clientKey == itemClientKey);
                if (undoIdx != -1) {
                  _cambiarTasaFiscalItem(undoIdx, tasaAnterior, origen: origenAnterior);
                }
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.undo_rounded, size: 15, color: Colors.black87),
                    SizedBox(width: 4),
                    Text(
                      'Deshacer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFiscalGrossStrip(int idx, ItemGastoModel item) {
    final sym = _symbolForMoneda(_selectedMoneda);
    final bool isTaxed = item.tasaIvaPct > 0;
    final bool showBadge = isTaxed
        ? (_mostrarBadgesEnTarjetas || item.origenAlicuota == OrigenAlicuota.manual)
        : (item.origenAlicuota == OrigenAlicuota.manual);

    final String rightText;
    if (isTaxed) {
      final bool showExactUnit = item.cantidad != 1.0 &&
          item.cantidad > 0 &&
          item.total > 0 &&
          (item.precioUnitario * item.cantidad).round() == item.total;
      rightText = showExactUnit
          ? 'Con IVA ${item.tasaIvaPct}%: $sym ${_formatDisplayMonto(item.totalDisplay)} (${_formatDouble(item.cantidad)} × $sym ${_formatDisplayMonto(item.precioUnitarioDisplay)})'
          : 'Con IVA ${item.tasaIvaPct}%: $sym ${_formatDisplayMonto(item.totalDisplay)}';
    } else {
      rightText = 'Sin IVA';
    }

    final String badgeLabel = item.tasaIvaPct == 16
        ? 'G · 16% ▾'
        : (item.tasaIvaPct == 8 ? 'R · 8% ▾' : 'Exento ▾');

    return Container(
      key: ValueKey('item_tax_gross_${item.clientKey}'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(top: 6),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showBadge) ...[
            Tooltip(
              message: 'Toca para cambiar el IVA de este artículo',
              child: Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(color: AppColors.border, width: 1),
                ),
                child: InkWell(
                  key: ValueKey('item_tax_badge_${item.clientKey}'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _abrirSelectorIvaItem(idx),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Text(
                      badgeLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              rightText,
              textAlign: showBadge ? TextAlign.right : TextAlign.left,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isTaxed ? 12 : 11.5,
                fontWeight: isTaxed ? FontWeight.w600 : FontWeight.w500,
                color: isTaxed ? AppColors.textPrimary : const Color(0xFF4B5563),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiscalSuggestionBanner(SugerenciaCorreccionFiscal sug) {
    final String rawDesc = (sug.itemIndex >= 0 && sug.itemIndex < _items.length)
        ? _items[sug.itemIndex].descripcion
        : sug.descripcion;
    final String descLimpia = rawDesc.trim().isEmpty
        ? 'este artículo'
        : rawDesc.trim();
    final String pregunta = sug.tasaSugeridaPct > 0
        ? 'Posible ajuste de IVA: ¿"$descLimpia" lleva IVA ${sug.tasaSugeridaPct}% (${sug.tasaSugeridaPct == 8 ? 'R' : 'G'})?'
        : 'Posible ajuste de IVA: ¿"$descLimpia" es Exento (E)?';

    return Container(
      key: const Key('fiscal_suggestion_banner'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF59E0B), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.auto_fix_high_rounded, size: 16, color: AppColors.textPrimary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  pregunta,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              key: const Key('btn_aplicar_sugerencia_fiscal'),
              onPressed: () => _cambiarTasaFiscalItem(sug.itemIndex, sug.tasaSugeridaPct),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text(
                'Corregir',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiscalFooterRow(
    String label,
    String amount, {
    bool isBold = false,
    Color? textColor,
  }) {
    final Color effectiveLabelColor = textColor ?? (isBold ? AppColors.textPrimary : const Color(0xFF4B5563));
    final Color effectiveAmountColor = textColor ?? AppColors.textPrimary;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isBold ? 13 : 12,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: effectiveLabelColor,
            ),
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              amount,
              style: TextStyle(
                fontSize: isBold ? 13.5 : 12,
                fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
                color: effectiveAmountColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFiscalSummaryFooter(EstadoReconciliacionFiscal estado) {
    final sym = _symbolForMoneda(_selectedMoneda);
    final int gravados = estado.cantidadMarcadosGravados;
    final String gravadosLabel = gravados == 1 ? '1 gravado' : '$gravados gravados';

    final IconData statusIcon;
    final Color statusIconColor;
    final Color statusColor;
    final String statusText;
    if (estado.cuadraConFactura) {
      statusIcon = Icons.check_circle_outline_rounded;
      statusIconColor = const Color(0xFF15803D);
      statusColor = const Color(0xFF15803D);
      statusText = 'Cuadra con la factura';
    } else if (estado.anclaFiscalActiva && !estado.ivaCuadra) {
      final diffIva = (estado.ivaCalculadoCents - estado.ivaDocumentalCents).abs();
      statusIcon = Icons.warning_amber_rounded;
      statusIconColor = AppColors.caution;
      statusColor = AppColors.textPrimary;
      statusText = 'IVA por revisar (dif. $sym ${_formatDisplayMonto(diffIva / 100.0)})';
    } else if (estado.anclaFiscalActiva && !estado.totalCuadra) {
      final diffTot = ((estado.subtotalBaseCents + estado.ivaDocumentalCents) - estado.montoTotalCents).abs();
      statusIcon = Icons.warning_amber_rounded;
      statusIconColor = AppColors.caution;
      statusColor = AppColors.textPrimary;
      statusText = 'Detalle por revisar (dif. $sym ${_formatDisplayMonto(diffTot / 100.0)})';
    } else if (estado.totalCuadra) {
      statusIcon = Icons.info_outline_rounded;
      statusIconColor = const Color(0xFF4B5563);
      statusColor = const Color(0xFF4B5563);
      statusText = 'IVA recalculado según tus ediciones';
    } else {
      final diffTot = (estado.sumBrutoCents - estado.montoTotalCents).abs();
      statusIcon = Icons.warning_amber_rounded;
      statusIconColor = AppColors.caution;
      statusColor = AppColors.textPrimary;
      statusText = 'Total difiere en $sym ${_formatDisplayMonto(diffTot / 100.0)}';
    }

    return Container(
      key: const Key('fiscal_summary_footer'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardLighter,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFiscalFooterRow(
            'Subtotal sin IVA',
            '$sym ${_formatDisplayMonto(estado.subtotalBaseCents / 100.0)}',
          ),
          const SizedBox(height: 4),
          _buildFiscalFooterRow(
            estado.anclaFiscalActiva ? 'IVA de la factura' : 'IVA calculado',
            '$sym ${_formatDisplayMonto((estado.anclaFiscalActiva ? estado.ivaDocumentalCents : estado.ivaCalculadoCents) / 100.0)}',
          ),
          if (estado.anclaFiscalActiva && !estado.ivaCuadra) ...[
            const SizedBox(height: 4),
            _buildFiscalFooterRow(
              'IVA calculado',
              '$sym ${_formatDisplayMonto(estado.ivaCalculadoCents / 100.0)}',
              textColor: AppColors.textPrimary,
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(statusIcon, size: 15, color: statusIconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          if (!estado.puedeGuardarImputado) ...[
            const SizedBox(height: 3),
            const Padding(
              padding: EdgeInsets.only(left: 21),
              child: Text(
                'Puedes ajustarlo abajo o guardar directo con el IVA aparte.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF4B5563),
                  height: 1.3,
                ),
              ),
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, color: AppColors.border),
          ),
          _buildFiscalFooterRow(
            'Total con IVA',
            '$sym ${_formatDisplayMonto(estado.sumBrutoCents / 100.0)}',
            isBold: true,
          ),
          const SizedBox(height: 8),
          InkWell(
            key: const Key('btn_ajustar_iva_footer'),
            onTap: _abrirHojaAjustarIva,
            borderRadius: BorderRadius.circular(9),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.tune_rounded, size: 16, color: Color(0xFF4B5563)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ajustar IVA · $gravadosLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF4B5563)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _abrirHojaAjustarIva() async {
    if (!_fiscalReviewMode) return;
    final sym = _symbolForMoneda(_selectedMoneda);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final estado = _estadoFiscal ?? _calcularEstadoFiscalSinSetState();
            return SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.78,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Ajustar IVA por artículo',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            estado.cuadraConFactura
                                ? '✓ Cuadra'
                                : 'Calc: $sym ${_formatDisplayMonto(estado.ivaCalculadoCents / 100.0)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: estado.cuadraConFactura
                                  ? const Color(0xFF15803D)
                                  : AppColors.textPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Indica qué artículos pagan IVA en la factura.',
                        style: TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                      ),
                      const SizedBox(height: 10),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _items.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.border),
                          itemBuilder: (_, idx) {
                            final it = _items[idx];
                            final label = it.descripcion.trim().isEmpty
                                ? 'Artículo ${idx + 1}'
                                : it.descripcion.trim();
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Base: $sym ${_formatDisplayMonto(it.baseTotalDisplay)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF4B5563),
                                            fontFeatures: [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    decoration: BoxDecoration(
                                      color: AppColors.cardLighter,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final opt in const [
                                          (rate: 0, text: 'Exento'),
                                          (rate: 16, text: '16%'),
                                          (rate: 8, text: '8%'),
                                        ])
                                          InkWell(
                                            key: ValueKey('sheet_iva_${it.clientKey}_${opt.rate}'),
                                            borderRadius: BorderRadius.circular(7),
                                            onTap: () {
                                              _cambiarTasaFiscalItem(idx, opt.rate);
                                              setSheetState(() {});
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: it.tasaIvaPct == opt.rate
                                                    ? AppColors.primary
                                                    : Colors.transparent,
                                                borderRadius: BorderRadius.circular(7),
                                              ),
                                              child: Text(
                                                opt.text,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: it.tasaIvaPct == opt.rate
                                                      ? FontWeight.bold
                                                      : FontWeight.w500,
                                                  color: it.tasaIvaPct == opt.rate
                                                      ? Colors.black
                                                      : const Color(0xFF4B5563),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          key: const Key('btn_cerrar_hoja_ajustar_iva'),
                          onPressed: () => Navigator.pop(sheetCtx),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: const Text('Listo', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildLiquidacionPill({
    required Key key,
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.surface : AppColors.cardLighter,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.border,
              width: isSelected ? 2.0 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    )
                  ]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                  color: isSelected ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTasaVesSelector({
    required Key key,
    required String title,
    required double rate,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary.withValues(alpha: 0.12) : AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppColors.primaryDark : AppColors.border,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Bs. ${rate.toStringAsFixed(2)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _effectiveBottomInset(BuildContext context) {
    final mqInset = MediaQuery.of(context).viewInsets.bottom;
    if (mqInset > 0) return mqInset;
    final view = View.maybeOf(context);
    if (view != null && view.devicePixelRatio > 0) {
      return view.viewInsets.bottom / view.devicePixelRatio;
    }
    return 0.0;
  }

  Widget _buildSummaryAndSaveActions(
    SettingsProvider settings, {
    required bool hasMoreInQueue,
    required int readyCount,
  }) {
    final totalVal = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;

    String secLabel = '';
    String secValue = '';
    if (_selectedMoneda == 'VES') {
      secLabel = 'Equiv. USD (BCV)';
      final usdVal = tryParseAmount(_totalUsdCtrl.text, isPrice: false) ?? 0.0;
      secValue = '\$ ${_formatDisplayMonto(usdVal)}';
    } else if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv ||
        _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
      secLabel = 'Pagaste';
      final bool isBcv = _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv;
      final tRate = isBcv
          ? _effectiveBcvRate(settings)
          : ((_tasaUsdtFecha != null && _tasaUsdtFecha! > 0)
              ? _tasaUsdtFecha!
              : (tryParseAmount(_tasaUsdtCtrl.text, isPrice: false) ?? settings.tasaCambioVesUsdt));
      final manualBs = _bolivaresAjustadosManualmente ? tryParseAmount(_totalBsManualCtrl.text, isPrice: false) : null;
      final totalBs = (manualBs != null && manualBs > 0) ? manualBs : (totalVal * (tRate > 0 ? tRate : 1.0));
      secValue = 'Bs. ${_formatDisplayMonto(totalBs)}';
    } else {
      secLabel = 'Forma de pago';
      secValue = 'Divisa directa';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Total del gasto',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${_symbolForMoneda(_selectedMoneda)} ${_formatDisplayMonto(totalVal)}',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    secLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      secValue,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (hasMoreInQueue) ...[
          ElevatedButton.icon(
            key: const Key('btn_guardar_gasto'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isSaving ? null : () => _guardarGasto(revisarSiguiente: true),
            icon: const Icon(Icons.arrow_forward, color: Colors.black),
            label: _isSaving
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2))
                : Text(
                    'Guardar y revisar siguiente (${readyCount - 1} más)',
                    style: const TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isSaving ? null : () => _guardarGasto(revisarSiguiente: false),
            child: const Text(
              'Guardar y salir al inicio',
              style: TextStyle(color: AppColors.textPrimary, fontSize: 14),
            ),
          ),
        ] else ...[
          ElevatedButton(
            key: const Key('btn_guardar_gasto'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isSaving ? null : () => _guardarGasto(revisarSiguiente: false),
            child: _isSaving
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2))
                : const Text('Guardar Gasto', style: TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final queueProvider = Provider.of<ScanQueueProvider>(context);
    final readyCount = queueProvider.readyItems.length;
    final isQueueItem = widget.queueItemId != null;
    final hasMoreInQueue = isQueueItem && readyCount > 1;
    final isKeyboardOpen = _effectiveBottomInset(context) > 0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (!_hasUnsavedData() || _isSaving) {
          if (mounted) Navigator.pop(context);
          return;
        }
        if (widget.existingGasto != null || widget.onCustomSave != null) {
          final action = await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              backgroundColor: AppColors.card,
              title: const Text('¿Guardar modificaciones?', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
              content: const Text(
                'Tienes modificaciones sin guardar en este gasto. ¿Deseas guardarlas antes de salir?',
                style: TextStyle(color: AppColors.textSecondary, height: 1.4),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'discard'),
                  child: const Text('Descartar', style: TextStyle(color: AppColors.error)),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'cancel'),
                  child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.pop(ctx, 'save'),
                  child: const Text('Guardar gasto', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );

          if (action == 'save') {
            await _guardarGasto(revisarSiguiente: false);
          } else if (action == 'discard' && mounted) {
            Navigator.pop(context);
          }
          return;
        }

        final action = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            backgroundColor: AppColors.card,
            title: const Text('¿Guardar como borrador?', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
            content: Text(
              widget.queueItemId != null
                  ? '¿Deseas guardar las modificaciones realizadas en este borrador antes de salir?'
                  : 'Tienes datos en este gasto. Puedes guardarlo para completarlo después desde Inicio o Gastos.',
              style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'discard'),
                child: const Text('Descartar', style: TextStyle(color: AppColors.error)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'cancel'),
                child: const Text('Seguir editando', style: TextStyle(color: AppColors.textSecondary)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => Navigator.pop(ctx, 'draft'),
                child: const Text('Guardar borrador', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );

        if (action == 'draft') {
          await _guardarComoBorrador();
        } else if (action == 'discard' && mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
      bottomNavigationBar: isKeyboardOpen
          ? null
          : Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 10,
                    offset: const Offset(0, -3),
                  ),
                ],
                border: const Border(top: BorderSide(color: AppColors.border)),
              ),
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                      child: _buildSummaryAndSaveActions(
                        settings,
                        hasMoreInQueue: hasMoreInQueue,
                        readyCount: readyCount,
                      ),
                    ),
                  ),
                ),
              ),
            ),
      appBar: AppBar(
        title: Text(
          widget.customTitle != null
              ? widget.customTitle!
              : (widget.existingGasto != null
                  ? 'Editar gasto'
                  : (widget.templateGasto != null
                      ? 'Duplicar gasto'
                      : (isQueueItem && readyCount > 1
                          ? (widget.imageFile != null
                              ? 'Revisar Factura ($readyCount en cola)'
                              : 'Revisar Gasto ($readyCount en cola)')
                          : (widget.queueItemId != null || widget.imageFile != null
                              ? (widget.imageFile != null ? 'Revisar Factura' : 'Revisar Gasto')
                              : 'Registrar gasto')))),
        ),
        actions: [
          if (widget.existingGasto == null && widget.onCustomSave == null)
            IconButton(
              key: const Key('btn_guardar_borrador_appbar'),
              icon: const Icon(Icons.bookmark_border_rounded, color: AppColors.textSecondary),
              tooltip: 'Guardar borrador',
              onPressed: _isSaving ? null : _guardarComoBorrador,
            ),
          if (widget.existingGasto != null)
            IconButton(
              key: const Key('btn_eliminar_gasto_appbar'),
              icon: const Icon(Icons.delete_outline, color: AppColors.error),
              tooltip: 'Eliminar gasto',
              onPressed: _isSaving ? null : _confirmarYEliminarGastoExistente,
            ),
          if (widget.queueItemId != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: AppColors.error),
              tooltip: widget.imageFile != null ? 'Descartar Factura' : 'Descartar Gasto',
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: AppColors.card,
                    title: const Text('Descartar Factura', style: TextStyle(color: AppColors.textPrimary)),
                    content: const Text('¿Seguro que deseas descartar esta factura escaneada? No se guardará en tu historial.', style: TextStyle(color: AppColors.textSecondary)),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Descartar', style: TextStyle(color: AppColors.error)),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  final qProvider = Provider.of<ScanQueueProvider>(context, listen: false);
                  await qProvider.removeItem(widget.queueItemId!);
                  if (!mounted) return;

                  if (qProvider.readyItems.isNotEmpty) {
                    final nextItem = qProvider.readyItems.first;
                    final result = GeminiExtractionResult.fromQueueJson(nextItem['extracted_data']);
                    final file = File((nextItem['image_path'] as String?) ?? '');

                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Factura descartada. Cargando siguiente...', style: TextStyle(color: Colors.black)),
                        backgroundColor: AppColors.primaryDark,
                        duration: Duration(seconds: 1),
                      ),
                    );

                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (context) => ReviewExpenseScreen(
                          imageFile: file.existsSync() ? file : null,
                          extractedData: result,
                          queueItemId: nextItem['id'],
                        ),
                      ),
                    );
                  } else {
                    Navigator.pop(context);
                  }
                }
              },
            ),
        ],
      ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Form(
              key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildImageHeader(),
            // TARJETA 1: INFORMACIÓN GENERAL
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Información General',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const Key('comercio_text_field'),
                    controller: _comercioCtrl,
                    focusNode: _comercioFocusNode,
                    textCapitalization: TextCapitalization.words,
                    onChanged: (_) {
                      setState(() {});
                      _schedulePriceComparisonCheck();
                    },
                    decoration: const InputDecoration(
                      labelText: '¿Dónde gastaste? (opcional)',
                      hintText: 'Ej. Farmatodo, Panadería...',
                      prefixIcon: Icon(Icons.storefront_outlined, color: AppColors.textSecondary),
                    ),
                  ),
                  FrequentCommerceChips(
                    key: const Key('frequent_commerce_chips'),
                    commerces: _frequentCommerces,
                    query: _comercioCtrl.text,
                    isVisible: _comercioFocusNode.hasFocus,
                    onSelected: _onSelectFrequentCommerce,
                  ),
                  const Padding(
                    key: Key('comercio_helper_text'),
                    padding: EdgeInsets.only(top: 6, left: 12),
                    child: Text(
                      'Puedes dejarlo en blanco si fue un gasto informal.',
                      style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: _selectDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: '¿Cuándo gastaste?',
                        prefixIcon: Icon(Icons.calendar_today_outlined, color: AppColors.textSecondary),
                      ),
                      child: Text(
                        DateFormatter.formatDate(_selectedFecha),
                        style: const TextStyle(color: AppColors.textPrimary),
                      ),
                    ),
                  ),
                  if (_selectedFecha != DateTime.now().toIso8601String().substring(0, 10)) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.info_outline, size: 14, color: AppColors.textSecondary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            'Se usará la tasa oficial del ${DateFormatter.formatDate(_selectedFecha)}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (widget.hideItemsSection || _items.isEmpty) ...[
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: const Key('general_category_dropdown'),
                      isExpanded: true,
                      value: AppConstants.categorias.contains(_generalCategoria)
                          ? _generalCategoria
                          : 'Otros',
                      icon: const Icon(Icons.arrow_drop_down, size: 20, color: Color(0xFF4B5563)),
                      dropdownColor: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      decoration: const InputDecoration(
                        labelText: 'Categoría',
                        prefixIcon: Icon(Icons.category_outlined, color: AppColors.textSecondary),
                      ),
                      items: AppConstants.categorias.map((cat) {
                        final catColor = AppColors.categoryColors[cat] ?? AppColors.textSecondary;
                        final catIcon = _getCategoryIcon(cat);
                        return DropdownMenuItem<String>(
                          value: cat,
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: catColor.withValues(alpha: 0.15),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(catIcon, size: 13, color: catColor),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  cat,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            _generalCategoria = val;
                          });
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 18),
                  const Text(
                    '¿En qué moneda están los precios?',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    'La moneda de la factura o de los productos.',
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: AppColors.cardLighter,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    padding: const EdgeInsets.all(2),
                    child: Row(
                      children: [
                        for (final m in AppConstants.monedas)
                          Expanded(
                            child: InkWell(
                              key: Key('expense_currency_${m.toLowerCase()}_btn'),
                              onTap: () {
                                if (_selectedMoneda == m) return;
                                _userTouchedCurrency = true;
                                setState(() {
                                  _selectedMoneda = m;
                                  _monedaItems = m;

                                  if (m == 'EUR' && _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) {
                                    _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsBcv;
                                  }

                                  final today = DateTime.now().toIso8601String().substring(0, 10);
                                  final isToday = _selectedFecha == today;
                                  final offUsd = _tasaOficialUsd ?? (_tasaUsdFecha ?? settings.tasaCambioVesUsd);
                                  final offEur = _tasaOficialEur ?? (_tasaEurFecha ?? settings.tasaCambioVesEur);
                                  final currentCustomRate = tryParseAmount(_tasaCambioCtrl.text, isPrice: false);
                                  final bool hasCustomUsdRate = currentCustomRate != null && offUsd > 0 && (currentCustomRate - offUsd).abs() > 0.009;

                                  if (m == 'EUR') {
                                    final currentEur = tryParseAmount(_tasaEurCtrl.text, isPrice: false);
                                    final bool hasCustomEur = currentEur != null && offEur > 0 && (currentEur - offEur).abs() > 0.009;
                                    if (!hasCustomEur) {
                                      final val = _tasaEurFecha ?? settings.tasaCambioVesEur;
                                      if (val > 0) _tasaEurCtrl.text = val.toStringAsFixed(2);
                                    }
                                    _fuenteTasa = isToday
                                        ? 'Euro BCV oficial (Hoy)'
                                        : (_esTasaEurExacta
                                            ? 'Euro BCV oficial ($_selectedFecha)'
                                            : 'Euro referencial ($_selectedFecha)');
                                  } else if (m == 'VES' || m == 'USD') {
                                    if (!hasCustomUsdRate) {
                                      final val = _tasaUsdFecha ?? settings.tasaCambioVesUsd;
                                      if (val > 0) _tasaCambioCtrl.text = val.toStringAsFixed(2);
                                    }
                                    _fuenteTasa = isToday
                                        ? 'Dólar BCV oficial (Hoy)'
                                        : (_esTasaHistoricaExacta
                                            ? 'Dólar BCV oficial ($_selectedFecha)'
                                            : 'Dólar referencial ($_selectedFecha)');
                                  }
                                  _recalcularTotalUsd();
                                });
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: _selectedMoneda == m ? AppColors.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: _selectedMoneda == m
                                      ? Border.all(color: AppColors.primaryDark, width: 1.5)
                                      : null,
                                  boxShadow: _selectedMoneda == m
                                      ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4)]
                                      : null,
                                ),
                                child: Text(
                                  m,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: _selectedMoneda == m ? FontWeight.bold : FontWeight.normal,
                                    color: AppColors.textPrimary,
                                  ),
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
            const SizedBox(height: 16),
            // TARJETA 4: DETALLE DE ARTÍCULOS
            if (!widget.hideItemsSection) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _items.length > 1 ? '¿En qué gastaste? (${_items.length} artículos)' : '¿En qué gastaste?',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        ),
                      ),
                      Text(
                        'Precios en ${_symbolForMoneda(_selectedMoneda)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Builder(builder: (context) {
                    if (_items.isEmpty) return const SizedBox.shrink();
                    final totalOrig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
                    if (totalOrig <= 0) return const SizedBox.shrink();
                    final allUnpriced = _items.every((it) => it.total <= 0 && it.precioUnitario <= 0);
                    final someUnpriced = !allUnpriced && _items.any((it) => it.total <= 0 && it.precioUnitario <= 0);
                    if (!allUnpriced && !someUnpriced) return const SizedBox.shrink();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.cardLighter,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              allUnpriced
                                  ? 'Solo se registró el total general. Puedes dejar los precios vacíos: el total se conserva exacto.'
                                  : 'Algunos artículos no tienen precio individual. Puedes dejarlos así: el total general se conserva exacto.',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (_items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Sin artículos detallados.', style: TextStyle(color: AppColors.textMuted)),
                    )
                  else
                    ..._items.asMap().entries.expand((entry) {
                      final idx = entry.key;
                      final item = entry.value;

                      final cant = item.cantidad > 0 ? item.cantidad : 1.0;
                      double unitPrice = item.precioUnitarioDisplay;
                      if (item.totalDisplay > 0) {
                        unitPrice = item.totalDisplay / cant;
                      }
                      final double shelfTaxFactor = DatabaseHelper.shelfPriceFactorForCurrentItems(
                        targetItem: item,
                        allItems: _items,
                      );
                      final double effectiveShelfUnitPrice = unitPrice * shelfTaxFactor;

                      double currentUsd = effectiveShelfUnitPrice;
                      final tasa = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? 1.0;
                      if (_selectedMoneda == 'VES') {
                        if (tasa > 0) currentUsd = effectiveShelfUnitPrice / tasa;
                      } else {
                        final sumItems = _items.fold(0.0, (prev, it) => prev + it.totalDisplay);
                        final totalOrig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
                        if (totalOrig > 0 && sumItems > totalOrig * 5 && tasa > 0) {
                          currentUsd = effectiveShelfUnitPrice / tasa;
                        }
                      }

                      final itemHistory = _priceComparisons[item.clientKey];

                      return <Widget>[
                        if (idx > 0)
                          Divider(
                            key: ValueKey('item_divider_${item.clientKey}'),
                            height: 12,
                            thickness: 1,
                            color: AppColors.border,
                          ),
                        Card(
                          key: ValueKey('item_card_${item.clientKey}'),
                        margin: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide.none,
                        ),
                        elevation: 0,
                        color: AppColors.cardLighter,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Fila 1: Concepto (w600) + Papelera
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: item.descripcion,
                                      textCapitalization: TextCapitalization.sentences,
                                      textInputAction: TextInputAction.next,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: AppColors.surface,
                                        labelText: 'Concepto',
                                        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                                        hintText: 'Ej. Harina PAN, Taxi...',
                                        hintStyle: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.normal,
                                          color: AppColors.textMuted,
                                        ),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.border),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.primaryDark, width: 2),
                                        ),
                                      ),
                                      onChanged: (v) {
                                        _items[idx] = _items[idx].copyWith(descripcion: v);
                                        if (_items[idx].origenCategoria != OrigenCategoria.manual && !ItemGastoModel.isTaxDescription(v)) {
                                          final sugerida = CategoryClassifierService.clasificar(v);
                                          if (sugerida != null) {
                                            if (sugerida != _items[idx].categoria) {
                                              setState(() {
                                                _items[idx] = _items[idx].copyWith(
                                                  categoria: sugerida,
                                                  origenCategoria: OrigenCategoria.automatica,
                                                );
                                                _sincronizarCategoriaImpuestos();
                                              });
                                            }
                                          } else if (_items[idx].origenCategoria == OrigenCategoria.automatica) {
                                            setState(() {
                                              _items[idx] = _items[idx].copyWith(
                                                categoria: 'Otros',
                                                origenCategoria: OrigenCategoria.predeterminada,
                                              );
                                              _sincronizarCategoriaImpuestos();
                                            });
                                          }
                                        }
                                        if (_fiscalReviewMode &&
                                            _estadoFiscal?.sugerenciaUnica?.itemIndex == idx) {
                                          setState(() {});
                                        }
                                        _schedulePriceComparisonCheck();
                                      },
                                    ),
                                  ),
                                  if (_items.length > 1) ...[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                        color: AppColors.error.withValues(alpha: 0.75),
                                      ),
                                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                                      padding: EdgeInsets.zero,
                                      onPressed: () => _removeItem(idx),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Fila 2: Cantidad (35%) y Precio (65%)
                              Row(
                                children: [
                                  Expanded(
                                    flex: 35,
                                    child: TextFormField(
                                      initialValue: _formatDouble(item.cantidad),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      textInputAction: TextInputAction.next,
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: AppColors.surface,
                                        labelText: 'Cant.',
                                        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.border),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.primaryDark, width: 2),
                                        ),
                                      ),
                                      onChanged: (v) {
                                        final cant = tryParseAmount(v, isPrice: false) ?? 1.0;
                                        setState(() {
                                          final currentIt = _items[idx];
                                          if (_fiscalReviewMode) {
                                            final int baseUnit = currentIt.baseUnitCents;
                                            final int baseTotal = (cant * baseUnit).round();
                                            if (currentIt.tasaIvaPct > 0) {
                                              _items[idx] = currentIt.copyWith(
                                                cantidad: cant,
                                                baseImponibleOriginal: baseUnit,
                                                baseTotalOriginal: baseTotal,
                                              );
                                            } else {
                                              _items[idx] = currentIt.copyWith(
                                                cantidad: cant,
                                                precioUnitario: baseUnit,
                                                total: baseTotal,
                                                clearBaseImponibleOriginal: true,
                                              );
                                            }
                                            _recalcularFiscalGlobal();
                                          } else {
                                            final int? baseCents = currentIt.baseImponibleOriginal;
                                            final int nuevoTotal = (baseCents != null && currentIt.tasaIvaPct > 0)
                                                ? (cant * baseCents * (100 + currentIt.tasaIvaPct) / 100.0).round()
                                                : (cant * currentIt.precioUnitarioDisplay * 100).round();
                                            _items[idx] = currentIt.copyWith(
                                              cantidad: cant,
                                              total: nuevoTotal,
                                            );
                                          }
                                        });
                                        _recalcularTotal();
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 65,
                                    child: TextFormField(
                                      initialValue: _fiscalReviewMode
                                          ? _formatDouble(item.baseUnitDisplay)
                                          : _formatDouble(item.precioUnitarioDisplay),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      textInputAction: idx < _items.length - 1 ? TextInputAction.next : TextInputAction.done,
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: AppColors.surface,
                                        labelText: _fiscalReviewMode
                                            ? (item.tasaIvaPct > 0 ? 'Precio (sin IVA)' : 'Precio')
                                            : (item.baseImponibleOriginal != null
                                                ? 'Precio (con IVA)'
                                                : 'Precio'),
                                        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                                        prefixText: '${_symbolForMoneda(_selectedMoneda)} ',
                                        prefixStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF4B5563)),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.border),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.primaryDark, width: 2),
                                        ),
                                      ),
                                      onChanged: (v) {
                                        final prec = tryParseAmount(v, isPrice: false) ?? 0.0;
                                        setState(() {
                                          final currentIt = _items[idx];
                                          if (_fiscalReviewMode) {
                                            final int baseUnit = (prec * 100).round();
                                            final int baseTotal = (currentIt.cantidad * baseUnit).round();
                                            if (currentIt.tasaIvaPct > 0) {
                                              _items[idx] = currentIt.copyWith(
                                                baseImponibleOriginal: baseUnit,
                                                baseTotalOriginal: baseTotal,
                                              );
                                            } else {
                                              _items[idx] = currentIt.copyWith(
                                                precioUnitario: baseUnit,
                                                total: baseTotal,
                                                clearBaseImponibleOriginal: true,
                                              );
                                            }
                                            _recalcularFiscalGlobal();
                                          } else {
                                            _items[idx] = currentIt.copyWith(
                                              precioUnitario: (prec * 100).round(),
                                              total: (currentIt.cantidad * prec * 100).round(),
                                              clearBaseImponibleOriginal: true,
                                            );
                                          }
                                        });
                                        _recalcularTotal();
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Fila 3: Categoría (65%, misma caja que los demás campos) y Total (35%)
                              Row(
                                children: [
                                  Expanded(
                                    flex: 65,
                                    child: DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      value: AppConstants.categorias.contains(item.categoria) ? item.categoria : 'Otros',
                                      icon: const Icon(Icons.arrow_drop_down, size: 20, color: Color(0xFF4B5563)),
                                      dropdownColor: AppColors.surface,
                                      borderRadius: BorderRadius.circular(12),
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: AppColors.surface,
                                        labelText: 'Categoría',
                                        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.border),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                          borderSide: const BorderSide(color: AppColors.primaryDark, width: 2),
                                        ),
                                      ),
                                      items: AppConstants.categorias.map((cat) {
                                        final catColor = AppColors.categoryColors[cat] ?? AppColors.textSecondary;
                                        final catIcon = _getCategoryIcon(cat);
                                        return DropdownMenuItem<String>(
                                          value: cat,
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 22,
                                                height: 22,
                                                decoration: BoxDecoration(
                                                  color: catColor.withValues(alpha: 0.15),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(catIcon, size: 13, color: catColor),
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  cat,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: (val) {
                                        if (val != null) {
                                          setState(() {
                                            _items[idx] = _items[idx].copyWith(
                                              categoria: val,
                                              origenCategoria: OrigenCategoria.manual,
                                            );
                                            _sincronizarCategoriaImpuestos();
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 35,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          _fiscalReviewMode && item.tasaIvaPct > 0
                                              ? 'Total sin IVA'
                                              : 'Total',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF4B5563),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            _fiscalReviewMode
                                                ? '${_symbolForMoneda(_selectedMoneda)} ${_formatDisplayMonto(_items[idx].baseTotalDisplay)}'
                                                : '${_symbolForMoneda(_selectedMoneda)} ${_formatDisplayMonto(_items[idx].totalDisplay)}',
                                            style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.textPrimary,
                                              fontFeatures: [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (_fiscalReviewMode &&
                                  (item.tasaIvaPct > 0 ||
                                      item.origenAlicuota == OrigenAlicuota.manual))
                                _buildFiscalGrossStrip(idx, item),
                              if (!_fiscalReviewMode && item.baseImponibleOriginal != null)
                                Container(
                                  key: ValueKey('item_tax_base_${item.clientKey}'),
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(top: 8),
                                  padding: const EdgeInsets.only(top: 6, left: 4),
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      top: BorderSide(color: AppColors.border, width: 1),
                                    ),
                                  ),
                                  child: Text(
                                    'Base impresa: ${_symbolForMoneda(_selectedMoneda)} ${_formatDisplayMonto(item.baseImponibleOriginal! / 100.0)} (+${item.tasaIvaPct > 0 ? item.tasaIvaPct : 16}% IVA)',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF4B5563),
                                    ),
                                  ),
                                ),
                              if (itemHistory != null &&
                                  !(_fiscalReviewMode &&
                                      _estadoFiscal != null &&
                                      _estadoFiscal!.anclaFiscalActiva &&
                                      !_estadoFiscal!.ivaCuadra))
                                _PriceComparisonLine(
                                  key: ValueKey('price_comparison_${item.clientKey}'),
                                  clientKey: item.clientKey,
                                  history: itemHistory,
                                  currentUsd: currentUsd,
                                  comercioActual: _comercioCtrl.text,
                                  referenceDate: _effectiveReferenceDate,
                                  onTap: () {
                                    final desc = item.descripcion.trim();
                                    if (desc.isEmpty) return;
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) => PriceRadarScreen(
                                          showBackButton: true,
                                          initialProductBaseKey:
                                              PriceRadarEngine.extractBaseProductKey(desc),
                                          initialQuery: desc,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    ];
                  }),
                  if (_fiscalReviewMode && _estadoFiscal != null && _items.isNotEmpty)
                    const Divider(
                      key: Key('fiscal_section_divider'),
                      height: 16,
                      thickness: 1,
                      color: AppColors.border,
                    ),
                  if (_fiscalReviewMode && _estadoFiscal?.sugerenciaUnica != null)
                    _buildFiscalSuggestionBanner(_estadoFiscal!.sugerenciaUnica!),
                  if (_fiscalReviewMode && _estadoFiscal != null)
                    _buildFiscalSummaryFooter(_estadoFiscal!),
                  if (_items.isNotEmpty)
                    const Divider(
                      key: Key('add_item_section_divider'),
                      height: 24,
                      thickness: 1,
                      color: AppColors.border,
                    )
                  else
                    const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('review_expense_add_item_btn'),
                    onPressed: _addItem,
                    icon: const Icon(Icons.add, size: 18, color: AppColors.primaryDark),
                    label: Text(
                      _items.isEmpty ? 'Agregar artículo' : 'Agregar otro artículo',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      side: const BorderSide(color: AppColors.primaryDark, width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      backgroundColor: AppColors.surface,
                    ),
                  ),
                ],
              ),
            ),
              const SizedBox(height: 16),
            ],
            // TARJETA 5: MONTO TOTAL DE LA COMPRA
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Monto total',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Total general cobrado por el gasto.',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('input_monto_total'),
                    controller: _totalOriginalCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Monto total (${_symbolForMoneda(_selectedMoneda)})',
                      prefixText: '${_symbolForMoneda(_selectedMoneda)} ',
                      prefixStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    onChanged: (val) {
                      _bolivaresAjustadosManualmente = false;
                      if (_fiscalReviewMode) {
                        _anclaFiscalActiva = false;
                        _recalcularFiscalGlobal();
                      }
                      _totalUsdCtrl.text = val;
                      _recalcularTotalUsd();
                    },
                    validator: (val) => validatePositiveAmount(val),
                  ),
                  Builder(builder: (context) {
                    if (_fiscalReviewMode) return const SizedBox.shrink();
                    final totalOrig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
                    final sumItems = _items.fold(0.0, (acc, it) => acc + it.totalDisplay);
                    final diff = (sumItems - totalOrig).abs();
                    if (_items.isNotEmpty && sumItems > 0 && totalOrig > 0 && diff > 0.05) {
                      return Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF9C3),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFEF08A)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFF92400E)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'La suma de los artículos (${_symbolForMoneda(_selectedMoneda)} ${_formatDouble(sumItems)}) no coincide con el total (${_symbolForMoneda(_selectedMoneda)} ${_formatDouble(totalOrig)}). Diferencia: ${_symbolForMoneda(_selectedMoneda)} ${_formatDouble(diff)}.',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF92400E), fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  }),
                  if (_selectedMoneda == 'VES') ...[
                    const SizedBox(height: 14),
                    // Tarjeta con las 3 equivalencias simultáneas + botón de Divulgación Progresiva (Ajustar tasas)
                    Builder(builder: (context) {
                      final orig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
                      final tUsd = tryParseAmount(_tasaCambioCtrl.text, isPrice: false) ?? (_tasaUsdFecha ?? settings.tasaCambioVesUsd);
                      final totalUsdDisp = tUsd > 0 ? (orig / tUsd) : orig;

                      final offUsd = _tasaOficialUsd ?? (_tasaUsdFecha ?? settings.tasaCambioVesUsd);
                      final offEur = _tasaOficialEur ?? (_tasaEurFecha ?? settings.tasaCambioVesEur);
                      final offUsdt = _tasaOficialUsdt ?? (_tasaUsdtFecha ?? settings.tasaCambioVesUsdt);
                      final pUsd = tryParseAmount(_tasaCambioCtrl.text, isPrice: false);
                      final pEur = tryParseAmount(_tasaEurCtrl.text, isPrice: false);
                      final pUsdt = tryParseAmount(_tasaUsdtCtrl.text, isPrice: false);
                      final bool anyRateModified =
                          (pUsd != null && offUsd > 0 && (pUsd - offUsd).abs() > 0.009) ||
                          (pEur != null && offEur > 0 && (pEur - offEur).abs() > 0.009) ||
                          (pUsdt != null && offUsdt > 0 && (pUsdt - offUsdt).abs() > 0.009);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            decoration: BoxDecoration(
                              color: AppColors.cardLighter,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('Equiv. USD (BCV)', style: TextStyle(fontSize: 10, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
                                      const SizedBox(height: 3),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '\$ ${totalUsdDisp.toStringAsFixed(2)}',
                                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(width: 1, height: 26, color: AppColors.border),
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('Equiv. EUR (BCV)', style: TextStyle(fontSize: 10, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
                                      const SizedBox(height: 3),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '€ ${_totalEurCalculado.toStringAsFixed(2)}',
                                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(width: 1, height: 26, color: AppColors.border),
                                Expanded(
                                  child: Column(
                                    children: [
                                      const Text('Equiv. USDT (P2P)', style: TextStyle(fontSize: 10, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
                                      const SizedBox(height: 3),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '${_totalUsdtCalculado.toStringAsFixed(2)} USDT',
                                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: anyRateModified
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFEF9C3),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: const Color(0xFFFEF08A)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: const [
                                            Icon(Icons.edit_note, size: 14, color: Color(0xFF92400E)),
                                            SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                'Tasa personalizada activa',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Text(
                                        'Tasas del $_selectedFecha',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                      ),
                              ),
                              const SizedBox(width: 8),
                              InkWell(
                                key: const Key('btn_ajustar_tasas_ves'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  setState(() {
                                    _mostrarAjusteTasasVes = !_mostrarAjusteTasasVes;
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.tune, size: 13, color: AppColors.textSecondary),
                                      const SizedBox(width: 4),
                                      Text(
                                        _mostrarAjusteTasasVes ? 'Ocultar tasas ▴' : 'Ajustar tasas ▾',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_mostrarAjusteTasasVes) ...[
                            const SizedBox(height: 10),
                            // Fila fija de 3 columnas para seleccionar tasa a editar (sin scroll ni checkmarks superpuestos)
                            Row(
                              children: [
                                Expanded(
                                  child: _buildTasaVesSelector(
                                    key: const Key('chip_rate_usd_bcv'),
                                    title: 'Dólar BCV',
                                    rate: _tasaUsdFecha ?? settings.tasaCambioVesUsd,
                                    isSelected: _monedaTasaSeleccionadaVes == 'USD',
                                    onTap: () {
                                      if (_monedaTasaSeleccionadaVes == 'USD') return;
                                      setState(() => _monedaTasaSeleccionadaVes = 'USD');
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _buildTasaVesSelector(
                                    key: const Key('chip_rate_eur_bcv'),
                                    title: 'Euro BCV',
                                    rate: _tasaEurFecha ?? settings.tasaCambioVesEur,
                                    isSelected: _monedaTasaSeleccionadaVes == 'EUR',
                                    onTap: () {
                                      if (_monedaTasaSeleccionadaVes == 'EUR') return;
                                      setState(() => _monedaTasaSeleccionadaVes = 'EUR');
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _buildTasaVesSelector(
                                    key: const Key('chip_rate_usdt_binance'),
                                    title: 'USDT P2P',
                                    rate: _tasaUsdtFecha ?? settings.tasaCambioVesUsdt,
                                    isSelected: _monedaTasaSeleccionadaVes == 'USDT',
                                    onTap: () {
                                      if (_monedaTasaSeleccionadaVes == 'USDT') return;
                                      setState(() => _monedaTasaSeleccionadaVes = 'USDT');
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // Campo editable de la tasa seleccionada con botón de restaurar
                            Builder(builder: (context) {
                              final TextEditingController activeCtrl;
                              final String activeLabel;
                              final IconData activeIcon;
                              final double officialRate;

                              if (_monedaTasaSeleccionadaVes == 'EUR') {
                                activeCtrl = _tasaEurCtrl;
                                activeLabel = 'Tasa Euro BCV';
                                activeIcon = Icons.euro;
                                officialRate = offEur;
                              } else if (_monedaTasaSeleccionadaVes == 'USDT') {
                                activeCtrl = _tasaUsdtCtrl;
                                activeLabel = 'Tasa USDT P2P';
                                activeIcon = Icons.account_balance_wallet_outlined;
                                officialRate = offUsdt;
                              } else {
                                activeCtrl = _tasaCambioCtrl;
                                activeLabel = 'Tasa Dólar BCV';
                                activeIcon = Icons.attach_money;
                                officialRate = offUsd;
                              }

                              final parsedVal = tryParseAmount(activeCtrl.text, isPrice: false);
                              final bool isModified = parsedVal != null && officialRate > 0 && (parsedVal - officialRate).abs() > 0.009;

                              return TextFormField(
                                key: const Key('input_tasa_ves'),
                                controller: activeCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: activeLabel,
                                  prefixIcon: Icon(activeIcon, color: AppColors.textSecondary, size: 18),
                                  suffixIcon: isModified
                                      ? IconButton(
                                          key: const Key('btn_restore_official_rate'),
                                          icon: const Icon(Icons.restart_alt, color: AppColors.textSecondary),
                                          tooltip: 'Restaurar tasa oficial (Bs. ${officialRate.toStringAsFixed(2)})',
                                          onPressed: () {
                                            setState(() {
                                              activeCtrl.text = officialRate.toStringAsFixed(2);
                                              _recalcularTotalUsd();
                                            });
                                          },
                                        )
                                      : null,
                                  helperText: isModified
                                      ? 'Tasa modificada manualmente (Sugerida: Bs. ${officialRate.toStringAsFixed(2)})'
                                      : 'Tasa oficial correspondiente al $_selectedFecha',
                                  helperStyle: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 10,
                                  ),
                                ),
                                onChanged: (_) => _recalcularTotalUsd(),
                              );
                            }),
                          ],
                        ],
                      );
                    }),
                  ] else if (_selectedMoneda == 'USDT') ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('cintillo_usdt_info'),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.cardLighter,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: const [
                          Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Se guardará en USDT (USD 1:1)  •  Contravalor en Bs. a tasa P2P guardado en segundo plano.',
                              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // TARJETA 4: FORMA DE PAGO (SOLO USD O EUR)
            if (_selectedMoneda == 'USD' || _selectedMoneda == 'EUR') ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '¿Cómo pagaste?',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Selecciona la forma en que liquidaste la cuenta.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _buildLiquidacionPill(
                            key: const Key('btn_pagado_en_divisa'),
                            title: 'En divisa',
                            subtitle: 'Directa',
                            isSelected: _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnDivisa,
                            onTap: () {
                              if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnDivisa) return;
                              setState(() {
                                _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnDivisa;
                                _bolivaresAjustadosManualmente = false;
                                _recalcularTotalUsd();
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _buildLiquidacionPill(
                            key: const Key('btn_pagado_en_bs'),
                            title: 'En Bs.',
                            subtitle: 'A tasa BCV',
                            isSelected: _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv,
                            onTap: () {
                              if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv) return;
                              setState(() {
                                _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsBcv;
                                _bolivaresAjustadosManualmente = false;
                                _recalcularTotalUsd();
                              });
                            },
                          ),
                        ),
                        if (_selectedMoneda != 'EUR') ...[
                          const SizedBox(width: 6),
                          Expanded(
                            child: _buildLiquidacionPill(
                              key: const Key('btn_pagado_en_bs_usdt'),
                              title: 'En Bs.',
                              subtitle: 'A tasa P2P',
                              isSelected: _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt,
                              onTap: () {
                                if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt) return;
                                setState(() {
                                  _metodoLiquidacionUsd = MetodoLiquidacionUsd.pagadoEnBsUsdt;
                                  _bolivaresAjustadosManualmente = false;
                                  _recalcularTotalUsd();
                                });
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (_metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv || _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsUsdt)
                      Builder(builder: (context) {
                        final bool isBcv = _metodoLiquidacionUsd == MetodoLiquidacionUsd.pagadoEnBsBcv;
                        final tRate = isBcv ? _effectiveBcvRate(settings) : ((_tasaUsdtFecha != null && _tasaUsdtFecha! > 0) ? _tasaUsdtFecha! : (tryParseAmount(_tasaUsdtCtrl.text, isPrice: false) ?? settings.tasaCambioVesUsdt));
                        final rateLabel = isBcv ? 'Tasa BCV' : 'Tasa P2P';
                        final double officialRate = isBcv
                            ? (_selectedMoneda == 'EUR'
                                ? (_tasaOficialEur ?? (_tasaEurFecha ?? settings.tasaCambioVesEur))
                                : (_tasaOficialUsd ?? (_tasaUsdFecha ?? settings.tasaCambioVesUsd)))
                            : (_tasaOficialUsdt ?? (_tasaUsdtFecha ?? settings.tasaCambioVesUsdt));
                        final activeCtrl = isBcv
                            ? (_selectedMoneda == 'EUR' ? _tasaEurCtrl : _tasaCambioCtrl)
                            : _tasaUsdtCtrl;
                        final double totalOrig = tryParseAmount(_totalOriginalCtrl.text, isPrice: false) ?? 0.0;
                        final double currentRateVal = tryParseAmount(activeCtrl.text, isPrice: false) ?? tRate;
                        final bool isRateModified = officialRate > 0 && (currentRateVal - officialRate).abs() > 0.009;

                        return Container(
                          margin: const EdgeInsets.only(top: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.cardLighter,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '$rateLabel: Bs. ${tRate.toStringAsFixed(2)} por ${_selectedMoneda == 'EUR' ? 'euro' : 'dólar'}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    key: const Key('btn_ajustar_tasa_liquidacion'),
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () {
                                      setState(() {
                                        _mostrarAjusteTasaLiquidacion = !_mostrarAjusteTasaLiquidacion;
                                      });
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _mostrarAjusteTasaLiquidacion ? 'Ocultar tasa' : 'Ajustar tasa',
                                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                          ),
                                          Icon(
                                            _mostrarAjusteTasaLiquidacion ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                                            size: 16,
                                            color: AppColors.textPrimary,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_mostrarAjusteTasaLiquidacion) ...[
                                const SizedBox(height: 8),
                                TextFormField(
                                  key: const Key('input_tasa_liquidacion'),
                                  controller: activeCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Tasa cobrada en caja (Bs./${_selectedMoneda == 'EUR' ? 'EUR' : 'USD'})',
                                    labelStyle: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                    prefixText: 'Bs. ',
                                    prefixStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                    suffixIcon: isRateModified
                                        ? IconButton(
                                            key: const Key('btn_restore_official_liquidation_rate'),
                                            icon: const Icon(Icons.restart_alt, size: 18, color: AppColors.textSecondary),
                                            tooltip: 'Restaurar tasa oficial (Bs. ${officialRate.toStringAsFixed(2)})',
                                            onPressed: () {
                                              setState(() {
                                                activeCtrl.text = officialRate.toStringAsFixed(2);
                                                if (totalOrig > 0) {
                                                  _totalBsManualCtrl.text = (totalOrig * officialRate).toStringAsFixed(2);
                                                  _bolivaresAjustadosManualmente = false;
                                                }
                                                _recalcularTotalUsd();
                                              });
                                            },
                                          )
                                        : null,
                                  ),
                                  onChanged: (valRate) {
                                    final parsedR = tryParseAmount(valRate, isPrice: false);
                                    if (parsedR != null && parsedR > 0 && totalOrig > 0) {
                                      _totalBsManualCtrl.text = (totalOrig * parsedR).toStringAsFixed(2);
                                      _bolivaresAjustadosManualmente = true;
                                    }
                                    _recalcularTotalUsd();
                                  },
                                ),
                              ],
                              const SizedBox(height: 10),
                              TextFormField(
                                key: const Key('input_total_bs_manual'),
                                controller: _totalBsManualCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                decoration: InputDecoration(
                                  labelText: 'Bolívares finales cobrados en tarjeta/punto',
                                  labelStyle: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  prefixText: 'Bs. ',
                                  prefixStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onChanged: (valBs) {
                                  _bolivaresAjustadosManualmente = true;
                                  final parsedBs = tryParseAmount(valBs, isPrice: false);
                                  if (parsedBs != null && parsedBs > 0 && totalOrig > 0) {
                                    final effectiveRate = parsedBs / totalOrig;
                                    activeCtrl.text = effectiveRate.toStringAsFixed(2);
                                  }
                                  _recalcularTotalUsd();
                                },
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Calculado automáticamente. Ajústalo si pagaste otro monto en caja.',
                                style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        );
                      })
                    else ...[
                      const SizedBox(height: 10),
                      Container(
                        key: const Key('cintillo_divisa_info'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.cardLighter,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _selectedMoneda == 'EUR'
                                    ? 'Se guardará en EUR (Divisa directa).'
                                    : 'Se guardará en USD (Divisa directa).',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: AppColors.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (isKeyboardOpen) ...[
              const SizedBox(height: 16),
              Container(
                key: const Key('inline_keyboard_save_section'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: _buildSummaryAndSaveActions(
                  settings,
                  hasMoreInQueue: hasMoreInQueue,
                  readyCount: readyCount,
                ),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    ),
  ),
),
  );
  }

  void _verImagenCompleta(File file) {
    ReceiptViewerDialog.show(
      context,
      imagePath: file.path,
      title: _comercioCtrl.text.trim().isNotEmpty ? _comercioCtrl.text.trim() : 'Comprobante',
      subtitle: DateFormatter.formatDate(_selectedFecha),
      amount: _totalUsdCtrl.text.trim().isNotEmpty ? '\$ ${_totalUsdCtrl.text.trim()}' : null,
    );
  }

  Widget _buildImageHeader() {
    File? fileToShow;

    if (_imageDeleted) {
      fileToShow = null;
    } else if (_pickedImage != null) {
      fileToShow = _pickedImage;
    } else if (widget.imageFile != null) {
      fileToShow = widget.imageFile;
    } else if (widget.existingGasto?.rutaFotoLocal != null) {
      final file = File(widget.existingGasto!.rutaFotoLocal!);
      if (file.existsSync()) {
        fileToShow = file;
      }
    }

    if (fileToShow == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16.0),
        child: OutlinedButton.icon(
          onPressed: _showImagePickerOptions,
          icon: const Icon(Icons.add_a_photo, color: AppColors.textSecondary),
          label: const Text(
            'Adjuntar comprobante (Opcional)',
            style: TextStyle(color: AppColors.textPrimary),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppColors.border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(vertical: 12),
            minimumSize: const Size(double.infinity, 50),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: () => _verImagenCompleta(fileToShow!),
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
                      errorBuilder: (context, error, stackTrace) => const Center(
                        child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 36),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                              style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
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
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: _showImagePickerOptions,
                icon: const Icon(Icons.edit, size: 18, color: AppColors.textPrimary),
                label: const Text('Cambiar comprobante', style: TextStyle(color: AppColors.textPrimary)),
              ),
              TextButton.icon(
                key: const Key('btn_eliminar_comprobante'),
                onPressed: _confirmarEliminarComprobante,
                icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                label: const Text('Eliminar comprobante', style: TextStyle(color: AppColors.error)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmarEliminarComprobante() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          '¿Eliminar comprobante?',
          style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Se quitará la imagen adjunta de este gasto. Los montos y detalles del formulario se conservarán.',
          style: TextStyle(color: AppColors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            key: const Key('btn_confirmar_eliminar_comprobante'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Eliminar',
              style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      setState(() {
        _imageDeleted = true;
        _pickedImage = null;
      });
    }
  }

  Future<void> _confirmarYEliminarGastoExistente() async {
    final existing = widget.existingGasto;
    if (existing == null) return;
    final comercioNombre = _comercioCtrl.text.trim().isNotEmpty
        ? _comercioCtrl.text.trim()
        : existing.comercio;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          '¿Eliminar gasto?',
          style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: Text(
          '¿Deseas eliminar el gasto de "$comercioNombre"?',
          style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            key: const Key('btn_confirmar_eliminar_gasto'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Eliminar',
              style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      if (existing.id != null) {
        final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
        final ok = await gastoProvider.eliminarGasto(existing.id!);
        if (!mounted) return;
        if (!ok) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(gastoProvider.errorMessage ?? 'No se pudo eliminar el gasto.'),
              backgroundColor: AppColors.error,
            ),
          );
          return;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gasto eliminado', style: TextStyle(color: Colors.black)),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
      Navigator.pop(context);
    }
  }

  void _showImagePickerOptions() {
    ReviewExpenseScreen.showImagePickerOptions(
      context,
      onPickImage: _pickImage,
    );
  }
}

String _relativeDate(String fechaIso, {DateTime? referenceDate}) {
  return DatabaseHelper.formatRelativePriceDate(fechaIso, referenceDate: referenceDate);
}

class _PriceComparisonLine extends StatelessWidget {
  final String clientKey;
  final PriceHistory history;
  final double currentUsd;
  final String comercioActual;
  final DateTime referenceDate;
  final VoidCallback? onTap;

  const _PriceComparisonLine({
    super.key,
    required this.clientKey,
    required this.history,
    required this.currentUsd,
    required this.comercioActual,
    required this.referenceDate,
    this.onTap,
  });

  UnitPriceRef? _bestRecentPrice() {
    if (history.entradas.isNotEmpty) {
      UnitPriceRef? best;
      for (final ref in history.entradas) {
        final age = DatabaseHelper.daysBetweenIsoAndReference(ref.fecha, referenceDate: referenceDate);
        if (age != null && age >= 0 && age <= 30 && ref.precioUsd > 0) {
          if (best == null || ref.precioUsd < best.precioUsd) {
            best = ref;
          }
        }
      }
      if (best != null) return best;
    }
    final mp = history.mejorPrecio;
    if (mp != null && mp.precioUsd > 0) {
      final age = DatabaseHelper.daysBetweenIsoAndReference(mp.fecha, referenceDate: referenceDate);
      if (age != null && age >= 0 && age <= 30) {
        return mp;
      }
    }
    return null;
  }

  UnitPriceRef? _referenceOldPrice(UnitPriceRef? mismoComercioRef) {
    if (mismoComercioRef != null && mismoComercioRef.precioUsd > 0) {
      final age = DatabaseHelper.daysBetweenIsoAndReference(mismoComercioRef.fecha, referenceDate: referenceDate);
      if (age != null && age >= 31 && age <= 60) {
        return mismoComercioRef;
      }
    }
    final mp = history.mejorPrecio;
    if (mp != null && mp.precioUsd > 0) {
      final age = DatabaseHelper.daysBetweenIsoAndReference(mp.fecha, referenceDate: referenceDate);
      if (age != null && age >= 31 && age <= 60) {
        return mp;
      }
    }
    for (final ref in history.entradas) {
      final age = DatabaseHelper.daysBetweenIsoAndReference(ref.fecha, referenceDate: referenceDate);
      if (age != null && age >= 31 && age <= 60 && ref.precioUsd > 0) {
        return ref;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final mismoComercioRef = history.mismoComercioPara(comercioActual);
    final mismoAge = mismoComercioRef != null
        ? DatabaseHelper.daysBetweenIsoAndReference(mismoComercioRef.fecha, referenceDate: referenceDate)
        : null;

    String? message;
    Color textColor = AppColors.textPrimary;
    FontWeight weight = FontWeight.w600;

    // Prioridad 1: Coincidencia en el mismo comercio (0 a 30 días)
    if (mismoComercioRef != null &&
        mismoComercioRef.precioUsd > 0 &&
        mismoAge != null &&
        mismoAge >= 0 &&
        mismoAge <= 30) {
      if (currentUsd <= 0) return const SizedBox.shrink();
      final prevUsd = mismoComercioRef.precioUsd;
      final comercioDisplay = DatabaseHelper.formatCommerceDisplay(mismoComercioRef.comercio);
      final relDate = _relativeDate(mismoComercioRef.fecha, referenceDate: referenceDate);
      if (currentUsd > (prevUsd * 1.05)) {
        final diff = ((currentUsd / prevUsd) - 1) * 100;
        message = '🔺 Está ${diff.toStringAsFixed(0)}% más caro por unidad en $comercioDisplay ($relDate)';
        textColor = AppColors.error;
      } else if (currentUsd < (prevUsd * 0.95)) {
        final diff = (1 - (currentUsd / prevUsd)) * 100;
        message = '🟢 Te salió un ${diff.toStringAsFixed(0)}% más económico por unidad en $comercioDisplay ($relDate)';
        textColor = AppColors.textPrimary;
      } else {
        return const SizedBox.shrink();
      }
    } else {
      // Prioridad 2: Sin coincidencia en el comercio (0 a 30 días) -> Mejor precio del mercado (0 a 30 días)
      final mejorReciente = _bestRecentPrice();
      if (mejorReciente != null) {
        if (currentUsd <= 0) return const SizedBox.shrink();
        final prevUsd = mejorReciente.precioUsd;
        final comercioDisplay = DatabaseHelper.formatCommerceDisplay(mejorReciente.comercio);
        final relDate = _relativeDate(mejorReciente.fecha, referenceDate: referenceDate);
        if (currentUsd > (prevUsd * 1.05)) {
          final diff = ((currentUsd / prevUsd) - 1) * 100;
          message = '🔺 Está ${diff.toStringAsFixed(0)}% más caro por unidad que en $comercioDisplay ($relDate)';
          textColor = AppColors.error;
        } else if (currentUsd < (prevUsd * 0.95)) {
          final diff = (1 - (currentUsd / prevUsd)) * 100;
          message = '🟢 Te salió un ${diff.toStringAsFixed(0)}% más económico por unidad que en $comercioDisplay ($relDate)';
          textColor = AppColors.textPrimary;
        } else {
          return const SizedBox.shrink();
        }
      } else {
        // Prioridad 3: Cualquier dato entre 31 y 60 días -> línea gris de referencia sin porcentaje
        final oldRef = _referenceOldPrice(mismoComercioRef);
        if (oldRef != null) {
          final prevUsd = oldRef.precioUsd;
          final comercioDisplay = DatabaseHelper.formatCommerceDisplay(oldRef.comercio);
          final relDate = _relativeDate(oldRef.fecha, referenceDate: referenceDate);
          message = 'Referencia: \$${prevUsd.toStringAsFixed(2)}/ud en $comercioDisplay ($relDate)';
          textColor = AppColors.textMuted;
          weight = FontWeight.w500;
        }
      }
    }

    if (message == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('price_comparison_tap_$clientKey'),
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    message,
                    key: ValueKey('price_comparison_$clientKey'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 11,
                      fontWeight: weight,
                    ),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
