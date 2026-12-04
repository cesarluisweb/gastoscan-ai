import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/amount_parser.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/settings_provider.dart';
import 'category_chart.dart';

class BudgetBottomSheet extends StatefulWidget {
  final String? initialCategory;
  final PresupuestoPropuesto? initialPropuesto;

  const BudgetBottomSheet({
    Key? key,
    this.initialCategory,
    this.initialPropuesto,
  }) : super(key: key);

  static Future<void> show(
    BuildContext context, {
    String? initialCategory,
    PresupuestoPropuesto? initialPropuesto,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => BudgetBottomSheet(
        initialCategory: initialCategory,
        initialPropuesto: initialPropuesto,
      ),
    );
  }

  @override
  State<BudgetBottomSheet> createState() => _BudgetBottomSheetState();
}

class _BudgetBottomSheetState extends State<BudgetBottomSheet> {
  late final ScrollController _scrollController;
  late TextEditingController _generalBudgetCtrl;
  late TextEditingController _savingsGoalCtrl;
  final Map<String, TextEditingController> _categoryControllers = {};
  final Map<String, FocusNode> _categoryFocusNodes = {};
  final Map<String, GlobalKey> _categoryKeys = {};
  String _selectedMoneda = 'USD';

  double? _baseGeneralAmount;
  String _baseGeneralMoneda = 'USD';
  double? _baseSavingsAmount;
  String _baseSavingsMoneda = 'USD';
  final Map<String, double?> _baseCategoryAmounts = {};
  final Map<String, String> _baseCategoryMonedas = {};
  bool _isConverting = false;
  bool _hasScrolledOnKeyboardOpen = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final propuesto = widget.initialPropuesto;
    _selectedMoneda = propuesto != null ? propuesto.moneda : gastoProvider.monedaPresupuesto;
    _baseGeneralMoneda = _selectedMoneda;
    _baseSavingsMoneda = _selectedMoneda;

    final currentGeneral =
        propuesto != null ? propuesto.general : gastoProvider.presupuestoGeneral;
    _baseGeneralAmount = currentGeneral > 0 ? currentGeneral : null;
    _generalBudgetCtrl = TextEditingController(
      text: currentGeneral > 0
          ? (currentGeneral % 1 == 0
              ? currentGeneral.toInt().toString()
              : currentGeneral.toStringAsFixed(2))
          : '',
    );
    _generalBudgetCtrl.addListener(_onGeneralChanged);

    final currentMeta =
        propuesto != null ? propuesto.metaAhorro : gastoProvider.metaAhorro;
    _baseSavingsAmount = currentMeta > 0 ? currentMeta : null;
    _savingsGoalCtrl = TextEditingController(
      text: currentMeta > 0
          ? (currentMeta % 1 == 0
              ? currentMeta.toInt().toString()
              : currentMeta.toStringAsFixed(2))
          : '',
    );
    _savingsGoalCtrl.addListener(_onSavingsChanged);

    for (final cat in AppConstants.categorias) {
      _categoryFocusNodes[cat] = FocusNode();
      _categoryKeys[cat] = GlobalKey();
      final double currentBudget;
      if (propuesto != null) {
        double found = propuesto.categorias[cat] ?? 0.0;
        if (found == 0.0) {
          for (final entry in propuesto.categorias.entries) {
            if (entry.key.toLowerCase().trim() == cat.toLowerCase().trim()) {
              found = entry.value;
              break;
            }
          }
        }
        currentBudget = found;
      } else {
        currentBudget = gastoProvider.getPresupuestoCategoria(cat);
      }
      _baseCategoryAmounts[cat] = currentBudget > 0 ? currentBudget : null;
      _baseCategoryMonedas[cat] = _selectedMoneda;
      final ctrl = TextEditingController(
        text: currentBudget > 0
            ? (currentBudget % 1 == 0
                ? currentBudget.toInt().toString()
                : currentBudget.toStringAsFixed(2))
            : '',
      );
      ctrl.addListener(() => _onCategoryChanged(cat));
      _categoryControllers[cat] = ctrl;
    }

    if (widget.initialCategory != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final targetCat = _canonicalCategory(widget.initialCategory);
        if (targetCat != null) {
          final focusNode = _categoryFocusNodes[targetCat];
          if (focusNode != null) {
            focusNode.requestFocus();
            final ctrl = _categoryControllers[targetCat];
            if (ctrl != null && ctrl.text.isNotEmpty) {
              ctrl.selection = TextSelection(
                baseOffset: 0,
                extentOffset: ctrl.text.length,
              );
            }
          }
          _scrollToCategory(targetCat);
        }
      });

      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted && widget.initialCategory != null) {
          _scrollToCategory(widget.initialCategory!);
        }
      });
    }
  }

  void _scrollToCategory(String category) {
    if (!mounted) return;
    final targetCat = _canonicalCategory(category);
    if (targetCat == null) return;

    final key = _categoryKeys[targetCat];
    final targetContext = key?.currentContext;
    if (targetContext != null && targetContext.mounted) {
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.3,
      );
    }
  }

  String? _canonicalCategory(String? cat) {
    if (cat == null) return null;
    final trimmed = cat.trim().toLowerCase();
    for (final c in AppConstants.categorias) {
      if (c.trim().toLowerCase() == trimmed) return c;
    }
    return null;
  }

  void _onGeneralChanged() {
    if (_isConverting) return;
    _baseGeneralAmount = tryParseAmount(_generalBudgetCtrl.text, isPrice: false);
    _baseGeneralMoneda = _selectedMoneda;
    if (mounted) setState(() {});
  }

  void _onSavingsChanged() {
    if (_isConverting) return;
    _baseSavingsAmount = tryParseAmount(_savingsGoalCtrl.text, isPrice: false);
    _baseSavingsMoneda = _selectedMoneda;
    if (mounted) setState(() {});
  }

  void _onCategoryChanged(String cat) {
    if (_isConverting) return;
    final ctrl = _categoryControllers[cat];
    if (ctrl != null) {
      _baseCategoryAmounts[cat] = tryParseAmount(ctrl.text, isPrice: false);
      _baseCategoryMonedas[cat] = _selectedMoneda;
    }
    if (mounted) setState(() {});
  }

  void _cambiarMoneda(
    String nuevaMoneda, {
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
  }) {
    if (nuevaMoneda == _selectedMoneda) return;

    _isConverting = true;

    double toVes(double val, String moneda) {
      switch (moneda) {
        case 'VES':
          return val;
        case 'EUR':
          return val * (tasaEur > 0 ? tasaEur : (tasaUsd > 0 ? tasaUsd : 1.0));
        case 'USD':
        case 'USDT':
        default:
          return val * (tasaUsd > 0 ? tasaUsd : 1.0);
      }
    }

    double fromVes(double ves, String moneda) {
      switch (moneda) {
        case 'VES':
          return ves;
        case 'EUR':
          final r = tasaEur > 0 ? tasaEur : (tasaUsd > 0 ? tasaUsd : 0.0);
          return r > 0 ? ves / r : ves;
        case 'USD':
        case 'USDT':
        default:
          final r = tasaUsd > 0 ? tasaUsd : 0.0;
          return r > 0 ? ves / r : ves;
      }
    }

    double convertirMonto(double val, String from, String to) {
      if (from == to) return val;
      // Paridad 1:1 directa entre USD y USDT en fijación de límites y presupuestos
      if ((from == 'USD' && to == 'USDT') || (from == 'USDT' && to == 'USD')) {
        return val;
      }
      final effFrom = (from == 'USDT') ? 'USD' : from;
      final effTo = (to == 'USDT') ? 'USD' : to;
      if (effFrom == effTo) return val;

      final double ves = toVes(val, effFrom);
      return fromVes(ves, effTo);
    }

    String formatear(double val) {
      final rounded = (val * 100).round() / 100.0;
      return rounded % 1 == 0 ? rounded.toInt().toString() : rounded.toStringAsFixed(2);
    }

    // Convertir presupuesto general a partir de base
    if (_baseGeneralAmount != null && _baseGeneralAmount! > 0) {
      if (nuevaMoneda == _baseGeneralMoneda) {
        _generalBudgetCtrl.text = _baseGeneralAmount! % 1 == 0
            ? _baseGeneralAmount!.toInt().toString()
            : _baseGeneralAmount!.toStringAsFixed(2);
      } else {
        final double nuevoGen = convertirMonto(_baseGeneralAmount!, _baseGeneralMoneda, nuevaMoneda);
        _generalBudgetCtrl.text = formatear(nuevoGen);
      }
    }

    // Convertir meta de ahorro a partir de base
    if (_baseSavingsAmount != null && _baseSavingsAmount! > 0) {
      if (nuevaMoneda == _baseSavingsMoneda) {
        _savingsGoalCtrl.text = _baseSavingsAmount! % 1 == 0
            ? _baseSavingsAmount!.toInt().toString()
            : _baseSavingsAmount!.toStringAsFixed(2);
      } else {
        final double nuevoMeta = convertirMonto(_baseSavingsAmount!, _baseSavingsMoneda, nuevaMoneda);
        _savingsGoalCtrl.text = formatear(nuevoMeta);
      }
    }

    // Convertir categorías a partir de base
    for (final entry in _categoryControllers.entries) {
      final cat = entry.key;
      final ctrl = entry.value;
      final baseVal = _baseCategoryAmounts[cat];
      final baseMoneda = _baseCategoryMonedas[cat] ?? _selectedMoneda;
      if (baseVal != null && baseVal > 0) {
        if (nuevaMoneda == baseMoneda) {
          ctrl.text = baseVal % 1 == 0
              ? baseVal.toInt().toString()
              : baseVal.toStringAsFixed(2);
        } else {
          final double nuevoVal = convertirMonto(baseVal, baseMoneda, nuevaMoneda);
          ctrl.text = formatear(nuevoVal);
        }
      }
    }

    _isConverting = false;

    setState(() {
      _selectedMoneda = nuevaMoneda;
    });
  }

  @override
  void dispose() {
    _generalBudgetCtrl.removeListener(_onGeneralChanged);
    _generalBudgetCtrl.dispose();
    _savingsGoalCtrl.removeListener(_onSavingsChanged);
    _savingsGoalCtrl.dispose();
    for (final ctrl in _categoryControllers.values) {
      ctrl.dispose();
    }
    for (final fn in _categoryFocusNodes.values) {
      fn.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  double get _montoGeneral {
    return tryParseAmount(_generalBudgetCtrl.text, isPrice: false) ?? 0.0;
  }

  double get _montoMetaAhorro {
    return tryParseAmount(_savingsGoalCtrl.text, isPrice: false) ?? 0.0;
  }

  double get _limiteParaGastar {
    final gen = _montoGeneral;
    final meta = _montoMetaAhorro;
    if (meta <= 0) return gen;
    return (gen - meta).clamp(0.0, double.infinity);
  }

  double get _sumaCategorias {
    double total = 0.0;
    for (final ctrl in _categoryControllers.values) {
      final val = tryParseAmount(ctrl.text, isPrice: false) ?? 0.0;
      if (val > 0) total += val;
    }
    return total;
  }

  bool get _isMetaExceeded {
    final gen = _montoGeneral;
    final meta = _montoMetaAhorro;
    return gen > 0 && meta > gen;
  }

  bool get _isCategoriesExceeded {
    final gen = _montoGeneral;
    if (gen <= 0) return false;
    final limite = _limiteParaGastar;
    return _sumaCategorias > limite;
  }

  bool get _isExceeded => _isMetaExceeded || _isCategoriesExceeded;

  /// true si algún campo tiene texto no vacío que no es un monto válido
  /// (ej. "1.234,56" mal formado o letras). Evita guardar 0 en silencio.
  bool get _hasInvalidAmount {
    if (_generalBudgetCtrl.text.trim().isNotEmpty &&
        tryParseAmount(_generalBudgetCtrl.text, isPrice: false) == null) {
      return true;
    }
    if (_savingsGoalCtrl.text.trim().isNotEmpty &&
        tryParseAmount(_savingsGoalCtrl.text, isPrice: false) == null) {
      return true;
    }
    for (final ctrl in _categoryControllers.values) {
      if (ctrl.text.trim().isNotEmpty &&
          tryParseAmount(ctrl.text, isPrice: false) == null) {
        return true;
      }
    }
    return false;
  }

  Future<void> _guardar() async {
    if (_hasInvalidAmount) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Hay montos no válidos. Revisa los campos antes de guardar.',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_isMetaExceeded) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La meta de ahorro no puede superar el presupuesto general.',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_isCategoriesExceeded) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La suma de las categorías supera el límite para gastar.',
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
    final Map<String, double> categoriasMap = {};
    for (final entry in _categoryControllers.entries) {
      final val = tryParseAmount(entry.value.text, isPrice: false) ?? 0.0;
      if (val > 0) {
        categoriasMap[entry.key] = val;
      }
    }

    final success = await gastoProvider.guardarTodoElPresupuesto(
      _montoGeneral,
      categoriasMap,
      moneda: _selectedMoneda,
      metaAhorro: _montoMetaAhorro,
    );

    if (mounted) {
      if (success) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Presupuestos actualizados correctamente',
              style: TextStyle(color: Colors.black),
            ),
            backgroundColor: AppColors.primary,
            duration: Duration(seconds: 2),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              gastoProvider.errorMessage ?? 'Error al guardar los presupuestos',
              style: const TextStyle(color: Colors.white),
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final gastoProvider = Provider.of<GastoProvider>(context);
    final settings = Provider.of<SettingsProvider>(context);
    final mesNombre = DateFormatter.obtenerNombreMes(gastoProvider.selectedMonth);
    final anio = gastoProvider.selectedYear;

    final gen = _montoGeneral;
    final meta = _montoMetaAhorro;
    final limite = _limiteParaGastar;
    final suma = _sumaCategorias;
    final disponible = limite - suma;
    final bool metaExceeded = _isMetaExceeded;
    final bool categoriesExceeded = _isCategoriesExceeded;
    final bool exceeded = _isExceeded;
    final prefix = () {
      switch (_selectedMoneda) {
        case 'VES':
          return 'Bs. ';
        case 'EUR':
          return '€ ';
        case 'USDT':
          return 'USDT ';
        case 'USD':
        default:
          return '\$ ';
      }
    }();

    String fmt(double monto) => CurrencyFormatter.formatAmount(monto, _selectedMoneda);

    final mediaQuery = MediaQuery.of(context);
    final bottomInset = mediaQuery.viewInsets.bottom;

    if (widget.initialCategory != null && bottomInset > 0 && !_hasScrolledOnKeyboardOpen) {
      _hasScrolledOnKeyboardOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.initialCategory != null) {
          _scrollToCategory(widget.initialCategory!);
        }
      });
    }

    return Padding(
      padding: EdgeInsets.only(
        bottom: bottomInset,
      ),
      child: Material(
        key: const Key('sheet_surface_budget'),
        color: AppColors.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: mediaQuery.size.height * 0.88,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
            // Encabezado
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.account_balance_wallet_outlined, color: AppColors.primaryDark),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Presupuestos ($mesNombre $anio)',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: AppColors.textSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(color: AppColors.border),
            const SizedBox(height: 6),

            // Selector de Moneda (USD / VES)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Flexible(
                  child: Text(
                    'Moneda del presupuesto:',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.cardLighter,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  padding: const EdgeInsets.all(2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final m in AppConstants.monedas)
                        InkWell(
                          key: Key('budget_currency_${m.toLowerCase()}_btn'),
                          onTap: () => _cambiarMoneda(
                            m,
                            tasaUsd: settings.tasaCambioVesUsd,
                            tasaEur: settings.tasaCambioVesEur,
                            tasaUsdt: settings.tasaCambioVesUsdt,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: _selectedMoneda == m ? AppColors.surface : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: _selectedMoneda == m
                                  ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4)]
                                  : null,
                            ),
                            child: Text(
                              m,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: _selectedMoneda == m ? FontWeight.bold : FontWeight.normal,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                controller: _scrollController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Sección 1: Presupuesto General y Meta de Ahorro
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Presupuesto General Mensual ($_selectedMoneda)',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('input_presupuesto_general'),
                          controller: _generalBudgetCtrl,
                          cursorColor: AppColors.textPrimary,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            prefixText: prefix,
                            hintText: '0.00',
                            filled: true,
                            fillColor: AppColors.cardLighter,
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
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const Icon(Icons.savings_outlined, size: 16, color: AppColors.primaryDark),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Meta de Ahorro / Inversión ($_selectedMoneda) (Opcional)',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('input_meta_ahorro'),
                          controller: _savingsGoalCtrl,
                          cursorColor: AppColors.textPrimary,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            prefixText: prefix,
                            hintText: '0.00',
                            filled: true,
                            fillColor: AppColors.cardLighter,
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
                          ),
                        ),
                        if (meta > 0 && gen > 0 && !metaExceeded) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppColors.cardLighter,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Límite para gastar:',
                                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  fmt(limite),
                                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (gen > 0) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (limite > 0 ? (suma / limite) : 1.0).clamp(0.0, 1.0),
                              backgroundColor: AppColors.border,
                              color: categoriesExceeded ? AppColors.error : AppColors.primaryDark,
                              minHeight: 6,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Asignado: ${fmt(suma)}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                categoriesExceeded
                                    ? 'Exceso: ${fmt(suma - limite)}'
                                    : 'Disponible: ${fmt(disponible)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: categoriesExceeded ? AppColors.error : AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (metaExceeded) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const Key('alert_meta_ahorro_excedida'),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.error.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.error),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.error),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'La meta de ahorro (${fmt(meta)}) no puede superar el presupuesto general (${fmt(gen)}).',
                                    style: const TextStyle(color: AppColors.error, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else if (categoriesExceeded) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const Key('alert_presupuesto_excedido'),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.error.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.error),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.error),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    meta > 0
                                        ? 'La suma de categorías (${fmt(suma)}) supera el límite para gastar (${fmt(limite)}). Ajusta los montos.'
                                        : 'La suma de categorías (${fmt(suma)}) supera el presupuesto general (${fmt(gen)}). Ajusta los montos.',
                                    style: const TextStyle(color: AppColors.error, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Sección 2: Presupuestos por Categoría
                  const Text(
                    'Presupuestos por Categoría (Opcional)',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Opcional: define un límite mensual para las categorías que quieras controlar.',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 10),

                  ...AppConstants.categorias.map((cat) {
                    final color = AppColors.categoryColors[cat] ?? AppColors.primary;
                    final ctrl = _categoryControllers[cat]!;

                    return Container(
                      key: _categoryKeys[cat],
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              CategoryChart.getCategoryIcon(cat),
                              size: 14,
                              color: color,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              cat,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 110,
                            child: TextField(
                              key: Key('input_presupuesto_categoria_$cat'),
                              controller: ctrl,
                              focusNode: _categoryFocusNodes[cat],
                              cursorColor: AppColors.textPrimary,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                prefixText: prefix,
                                hintText: '0',
                                filled: true,
                                fillColor: AppColors.cardLighter,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(color: AppColors.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(color: AppColors.border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(color: AppColors.primaryDark, width: 1.5),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),

            const SizedBox(height: 12),

            // Botón Guardar
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('btn_guardar_presupuestos_all'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: exceeded ? AppColors.textMuted : AppColors.primary,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: exceeded ? null : _guardar,
                child: const Text(
                  'Guardar Presupuestos',
                  style: TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
            ),
          ),
        ),
      ),
    ),
  );
}
}
