import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/gasto_model.dart';
import '../../data/models/item_gasto_model.dart';
import 'receipt_viewer_dialog.dart';

String toTitleCase(String text) {
  if (text.isEmpty) return text;
  final isAllUpper = text == text.toUpperCase() && text.contains(RegExp(r'[A-Za-z]'));
  if (!isAllUpper) return text;

  return text.split(' ').map((word) {
    if (word.isEmpty) return word;
    final lower = word.toLowerCase();
    if (lower == 'c.a.' || lower == 's.a.' || lower == 's.r.l.' || lower == 'c.a' || lower == 's.a') {
      return word.toUpperCase();
    }
    return lower[0].toUpperCase() + lower.substring(1);
  }).join(' ');
}

String cleanItemDescription(String desc) {
  return desc
      .replaceAll(RegExp(r'\s*\([GERgerExX]+\)\s*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*-(G|E|R)\s*$', caseSensitive: false), '')
      .trim();
}

class ExpenseCard extends StatefulWidget {
  final GastoModel gasto;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback? onDuplicate;
  final VoidCallback? onMakeFixed;
  final String monedaPrincipal;
  final bool initiallyExpanded;
  final bool showDirectItemBreakdown;
  final double tasaCambio;
  final double tasaEur;
  final double tasaUsdt;
  final String? searchQuery;
  final bool hideAmounts;
  final bool isFixedExpense;

  const ExpenseCard({
    Key? key,
    required this.gasto,
    required this.onDelete,
    required this.onEdit,
    this.onDuplicate,
    this.onMakeFixed,
    this.monedaPrincipal = 'USD',
    this.initiallyExpanded = false,
    this.showDirectItemBreakdown = false,
    this.tasaCambio = 1.0,
    this.tasaEur = 0.0,
    this.tasaUsdt = 0.0,
    this.searchQuery,
    this.hideAmounts = false,
    this.isFixedExpense = false,
  }) : super(key: key);

  @override
  State<ExpenseCard> createState() => _ExpenseCardState();
}

class _ExpenseCardState extends State<ExpenseCard> {
  bool _expanded = false;
  bool _showAllItems = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    if (widget.initiallyExpanded) {
      _showAllItems = true;
    }
  }

  @override
  void didUpdateWidget(ExpenseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyExpanded != oldWidget.initiallyExpanded) {
      _expanded = widget.initiallyExpanded;
      if (widget.initiallyExpanded) {
        _showAllItems = true;
      }
    }
  }

  String _normalizeChar(String ch) {
    switch (ch.toLowerCase()) {
      case 'á':
        return 'a';
      case 'é':
        return 'e';
      case 'í':
        return 'i';
      case 'ó':
        return 'o';
      case 'ú':
      case 'ü':
        return 'u';
      default:
        return ch.toLowerCase();
    }
  }

  String _normalizeForSearch(String text) {
    final buffer = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      buffer.write(_normalizeChar(text[i]));
    }
    return buffer.toString();
  }

  Widget _buildHighlightedText(
    String text, {
    required String? query,
    required TextStyle style,
    String prefix = '',
    int? maxLines,
    TextOverflow overflow = TextOverflow.ellipsis,
  }) {
    final trimmedQuery = query?.trim() ?? '';
    if (trimmedQuery.isEmpty || text.isEmpty) {
      return Text(
        '$prefix$text',
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    final normQuery = _normalizeForSearch(trimmedQuery);
    if (normQuery.isEmpty) {
      return Text(
        '$prefix$text',
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    final normBuffer = StringBuffer();
    final List<int> origStartForNorm = [];
    final List<int> origEndForNorm = [];
    for (int i = 0; i < text.length; i++) {
      final normCh = _normalizeChar(text[i]);
      for (int k = 0; k < normCh.length; k++) {
        normBuffer.write(normCh[k]);
        origStartForNorm.add(i);
        origEndForNorm.add(i + 1);
      }
    }

    final normText = normBuffer.toString();
    final List<InlineSpan> spans = [];
    if (prefix.isNotEmpty) {
      spans.add(TextSpan(text: prefix));
    }
    int searchFrom = 0;
    int origCursor = 0;
    bool hasMatch = false;

    while (searchFrom <= normText.length - normQuery.length) {
      final matchIndex = normText.indexOf(normQuery, searchFrom);
      if (matchIndex == -1) break;

      hasMatch = true;
      final origMatchStart = origStartForNorm[matchIndex];
      final origMatchEnd = origEndForNorm[matchIndex + normQuery.length - 1];

      if (origMatchStart > origCursor) {
        spans.add(TextSpan(text: text.substring(origCursor, origMatchStart)));
      }
      spans.add(
        TextSpan(
          text: text.substring(origMatchStart, origMatchEnd),
          style: style.copyWith(
            backgroundColor: AppColors.primaryLight,
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
            decoration: TextDecoration.underline,
            decorationColor: AppColors.textPrimary,
            decorationThickness: 2.0,
          ),
        ),
      );
      origCursor = origMatchEnd;
      searchFrom = matchIndex + normQuery.length;
    }

    if (!hasMatch) {
      return Text(
        '$prefix$text',
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    if (origCursor < text.length) {
      spans.add(TextSpan(text: text.substring(origCursor)));
    }

    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: overflow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final catColor = AppColors.categoryColors[widget.gasto.categoria] ?? AppColors.textSecondary;

    final tasa = widget.gasto.tasaCambio > 0
        ? widget.gasto.tasaCambio
        : (widget.tasaCambio > 0 ? widget.tasaCambio : 1.0);
    final double ves = widget.gasto.moneda == 'VES'
        ? widget.gasto.totalOriginalDisplay
        : widget.gasto.totalUsdDisplay * tasa;
    final double usd = widget.gasto.totalUsdDisplay;

    final primaryFormatted = widget.hideAmounts
        ? CurrencyFormatter.formatMasked(widget.monedaPrincipal)
        : CurrencyFormatter.formatPreferido(
            usd,
            ves,
            tasa,
            widget.monedaPrincipal,
            tasaEur: (widget.gasto.tasaEurDisplay != null && widget.gasto.tasaEurDisplay! > 0) ? widget.gasto.tasaEurDisplay! : widget.tasaEur,
            tasaUsdt: (widget.gasto.tasaUsdtDisplay != null && widget.gasto.tasaUsdtDisplay! > 0) ? widget.gasto.tasaUsdtDisplay! : widget.tasaUsdt,
            totalUsdt: widget.gasto.totalUsdtDisplay,
            totalEur: widget.gasto.totalEurDisplay,
            monedaOrigen: widget.gasto.moneda,
          );

    final secondaryFormatted = widget.hideAmounts
        ? CurrencyFormatter.formatMasked(widget.monedaPrincipal == 'VES' ? 'USD' : 'VES')
        : CurrencyFormatter.formatSecundario(
            usd,
            ves,
            tasa,
            widget.monedaPrincipal,
          );

    final String tasaStr = CurrencyFormatter.formatVes(tasa).replaceAll('Bs. ', '');

    final bool hasOtrosMarker = widget.gasto.items.any(
      (it) => AppConstants.isOtrosArticulosMarker(cleanItemDescription(it.descripcion)),
    );
    final int namedItemsCount = widget.gasto.items
        .where((it) => !AppConstants.isOtrosArticulosMarker(cleanItemDescription(it.descripcion)))
        .length;

    String formatItemsCountLabel() {
      if (hasOtrosMarker) {
        if (namedItemsCount == 0) return AppConstants.otrosArticulosMarker;
        final base = namedItemsCount == 1 ? '1 artículo' : '$namedItemsCount artículos';
        return '$base + otros';
      }
      final count = widget.gasto.items.length;
      return count == 1 ? '1 artículo' : '$count artículos';
    }

    final String subtitleText;
    if (!widget.showDirectItemBreakdown) {
      final fechaStr = DateFormatter.formatDate(widget.gasto.fecha);
      if (widget.gasto.items.isNotEmpty) {
        subtitleText = '$fechaStr • ${formatItemsCountLabel()}';
      } else {
        subtitleText = fechaStr;
      }
    } else {
      if (widget.gasto.items.isNotEmpty) {
        subtitleText = '${formatItemsCountLabel()} • Tasa $tasaStr';
      } else {
        subtitleText = 'Tasa $tasaStr';
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () {
              if (widget.gasto.items.isNotEmpty) {
                if (widget.showDirectItemBreakdown) {
                  if (widget.gasto.items.length > 4) {
                    setState(() => _showAllItems = !_showAllItems);
                  }
                } else {
                  setState(() => _expanded = !_expanded);
                }
              }
            },
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
              child: Row(
                children: [
                  if (!widget.showDirectItemBreakdown) ...[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: catColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        AppConstants.getCategoryIcon(widget.gasto.categoria),
                        color: catColor,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHighlightedText(
                          toTitleCase(widget.gasto.comercio),
                          query: widget.searchQuery,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                subtitleText,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (widget.isFixedExpense) ...[
                              const SizedBox(width: 6),
                              Container(
                                key: const Key('expense_card_fixed_badge'),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: AppColors.cardLighter,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: AppColors.border, width: 0.8),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.event_repeat_rounded,
                                      size: 10.5,
                                      color: AppColors.textSecondary,
                                    ),
                                    SizedBox(width: 2.5),
                                    Text(
                                      'Fijo',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (widget.gasto.rutaFotoLocal != null && widget.gasto.rutaFotoLocal!.isNotEmpty) ...[
                              const SizedBox(width: 5),
                              const Icon(
                                Icons.photo_outlined,
                                size: 14,
                                color: AppColors.textSecondary,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            primaryFormatted,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                            maxLines: 1,
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            secondaryFormatted,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                              fontSize: 13,
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.more_vert, color: AppColors.textSecondary, size: 20),
                    color: AppColors.surface,
                    onSelected: (val) {
                      if (val == 'edit') widget.onEdit();
                      if (val == 'duplicate' && widget.onDuplicate != null) {
                        widget.onDuplicate!();
                      }
                      if (val == 'make_fixed' && widget.onMakeFixed != null) {
                        widget.onMakeFixed!();
                      }
                      if (val == 'view_receipt' && widget.gasto.rutaFotoLocal != null && widget.gasto.rutaFotoLocal!.isNotEmpty) {
                        ReceiptViewerDialog.show(
                          context,
                          imagePath: widget.gasto.rutaFotoLocal!,
                          title: widget.gasto.comercio,
                          subtitle: DateFormatter.formatDate(widget.gasto.fecha),
                          amount: CurrencyFormatter.formatUsd(widget.gasto.totalUsdDisplay),
                        );
                      }
                      if (val == 'delete') widget.onDelete();
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit_outlined, color: AppColors.primaryDark, size: 18),
                            SizedBox(width: 8),
                            Text('Editar', style: TextStyle(color: AppColors.textPrimary)),
                          ],
                        ),
                      ),
                      if (widget.onDuplicate != null)
                        const PopupMenuItem(
                          key: Key('expense_card_menu_duplicate'),
                          value: 'duplicate',
                          child: Row(
                            children: [
                              Icon(Icons.copy_rounded, color: AppColors.primaryDark, size: 18),
                              SizedBox(width: 8),
                              Text('Duplicar', style: TextStyle(color: AppColors.textPrimary)),
                            ],
                          ),
                        ),
                      if (widget.onMakeFixed != null && !widget.isFixedExpense)
                        const PopupMenuItem(
                          key: Key('expense_card_menu_make_fixed'),
                          value: 'make_fixed',
                          child: Row(
                            children: [
                              Icon(Icons.event_repeat_rounded, color: AppColors.primaryDark, size: 18),
                              SizedBox(width: 8),
                              Text('Hacer fijo', style: TextStyle(color: AppColors.textPrimary)),
                            ],
                          ),
                        ),
                      if (widget.gasto.rutaFotoLocal != null && widget.gasto.rutaFotoLocal!.isNotEmpty)
                        const PopupMenuItem(
                          value: 'view_receipt',
                          child: Row(
                            children: [
                              Icon(Icons.photo_outlined, color: AppColors.primaryDark, size: 18),
                              SizedBox(width: 8),
                              Text('Ver comprobante', style: TextStyle(color: AppColors.textPrimary)),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline, color: AppColors.error, size: 18),
                            SizedBox(width: 8),
                            Text('Eliminar', style: TextStyle(color: AppColors.error)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if ((widget.showDirectItemBreakdown || _expanded) && widget.gasto.items.isNotEmpty) ...[
            const Divider(height: 1, thickness: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Builder(
                builder: (context) {
                  final bool hasMoreThan4 = widget.gasto.items.length > 4;
                  final List<ItemGastoModel> itemsToShow;
                  if (widget.showDirectItemBreakdown && hasMoreThan4 && !_showAllItems) {
                    itemsToShow = widget.gasto.items.take(4).toList();
                  } else {
                    itemsToShow = widget.gasto.items;
                  }

                  final bool hasExpenseTotal =
                      widget.gasto.totalOriginal > 0 || widget.gasto.totalUsd > 0;
                  final bool allItemsUnpriced = hasExpenseTotal &&
                      widget.gasto.items.isNotEmpty &&
                      widget.gasto.items.every(
                        (it) => it.total <= 0 && it.precioUnitario <= 0,
                      );
                  final bool someItemsUnpriced = hasExpenseTotal &&
                      !allItemsUnpriced &&
                      widget.gasto.items.any(
                        (it) => it.total <= 0 && it.precioUnitario <= 0,
                      );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (allItemsUnpriced || someItemsUnpriced)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.cardLighter,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 14,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  allItemsUnpriced
                                      ? 'Solo se registró el total general'
                                      : 'Algunos artículos sin precio individual',
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ...itemsToShow.map((it) {
                        final bool isItemUnpriced =
                            hasExpenseTotal && it.total <= 0 && it.precioUnitario <= 0;
                        final double itemRatio = (widget.gasto.totalOriginalDisplay > 0)
                            ? (it.totalDisplay / widget.gasto.totalOriginalDisplay)
                            : (widget.gasto.items.isNotEmpty ? (1.0 / widget.gasto.items.length) : 0.0);

                        final double itemUsd = itemRatio > 0
                            ? (widget.gasto.totalUsdDisplay * itemRatio)
                            : CurrencyFormatter.convertAmount(
                                it.totalDisplay,
                                widget.gasto.moneda,
                                'USD',
                                tasa,
                                tasaEur: widget.tasaEur,
                                tasaUsdt: widget.tasaUsdt,
                              );

                        final double itemVes = (widget.gasto.moneda == 'VES')
                            ? it.totalDisplay
                            : (itemUsd * tasa);

                        final double itemDisplay;
                        switch (widget.monedaPrincipal.toUpperCase()) {
                          case 'VES':
                            itemDisplay = itemVes;
                            break;
                          case 'EUR':
                            itemDisplay = CurrencyFormatter.convertFromUsd(
                              itemUsd,
                              'EUR',
                              tasa,
                              tasaEur: widget.tasaEur,
                              tasaUsdt: widget.tasaUsdt,
                            );
                            break;
                          case 'USDT':
                            final double usdtBase = widget.gasto.totalUsdtDisplay ?? (widget.gasto.moneda == 'USD' ? widget.gasto.totalUsdDisplay : 0.0);
                            itemDisplay = itemRatio > 0
                                ? (usdtBase * itemRatio)
                                : usdtBase;
                            break;
                          case 'USD':
                          default:
                            itemDisplay = itemUsd;
                            break;
                        }

                        final String itemText = CurrencyFormatter.formatAmountMaybeMasked(
                          itemDisplay,
                          widget.monedaPrincipal,
                          hideAmounts: widget.hideAmounts,
                        );
                        final cleanDesc = cleanItemDescription(it.descripcion);
                        final bool isOtherMarker = AppConstants.isOtrosArticulosMarker(cleanDesc);
                        final Color itCatColor = isOtherMarker
                            ? (AppColors.categoryColors['Otros'] ?? AppColors.textSecondary)
                            : (AppColors.categoryColors[it.categoria] ?? AppColors.textSecondary);
                        final IconData itCatIcon = isOtherMarker
                            ? Icons.more_horiz_rounded
                            : AppConstants.getCategoryIcon(it.categoria);

                        final double itemSecondaryDisplay = (widget.monedaPrincipal.toUpperCase() == 'VES')
                            ? itemUsd
                            : itemVes;
                        final String secondaryCurrency = (widget.monedaPrincipal.toUpperCase() == 'VES')
                            ? 'USD'
                            : 'VES';
                        final String secondaryItemText = CurrencyFormatter.formatAmountMaybeMasked(
                          itemSecondaryDisplay,
                          secondaryCurrency,
                          hideAmounts: widget.hideAmounts,
                        );

                        final bool showUnitSubtext = it.cantidad > 1 && !isItemUnpriced;
                        final String unitPriceSubtext;
                        if (showUnitSubtext) {
                          final double unitPrimary = itemDisplay / it.cantidad;
                          final double unitSecondary = itemSecondaryDisplay / it.cantidad;
                          final String cantStr = it.cantidad.toStringAsFixed(it.cantidad % 1 == 0 ? 0 : 2);
                          final String unitPrimaryStr = CurrencyFormatter.formatAmountMaybeMasked(
                            unitPrimary,
                            widget.monedaPrincipal,
                            hideAmounts: widget.hideAmounts,
                          );
                          final String unitSecondaryStr = CurrencyFormatter.formatAmountMaybeMasked(
                            unitSecondary,
                            secondaryCurrency,
                            hideAmounts: widget.hideAmounts,
                          );
                          unitPriceSubtext = '${cantStr}x a $unitPrimaryStr ($unitSecondaryStr) c/u';
                        } else {
                          unitPriceSubtext = '';
                        }

                        final String trimmedQuery = widget.searchQuery?.trim() ?? '';
                        final String normQuery = trimmedQuery.isNotEmpty
                            ? _normalizeForSearch(trimmedQuery)
                            : '';
                        final bool itemMatchesQuery = normQuery.isNotEmpty &&
                            _normalizeForSearch(cleanDesc).contains(normQuery);

                        final itemRow = Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: itCatColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Icon(itCatIcon, size: 12, color: itCatColor),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildHighlightedText(
                                    cleanDesc,
                                    prefix: isOtherMarker
                                        ? ''
                                        : '${it.cantidad.toStringAsFixed(it.cantidad % 1 == 0 ? 0 : 2)}x ',
                                    query: widget.searchQuery,
                                    style: TextStyle(
                                      color: isOtherMarker
                                          ? AppColors.textSecondary
                                          : AppColors.textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      fontStyle: isOtherMarker
                                          ? FontStyle.italic
                                          : FontStyle.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (showUnitSubtext) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      unitPriceSubtext,
                                      style: const TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (!allItemsUnpriced) ...[
                              const SizedBox(width: 8),
                              if (isItemUnpriced)
                                const Text(
                                  'Sin precio',
                                  style: TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                )
                              else
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 130),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          itemText,
                                          style: const TextStyle(
                                            color: AppColors.textPrimary,
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          secondaryItemText,
                                          style: const TextStyle(
                                            color: AppColors.textSecondary,
                                            fontSize: 11,
                                            fontWeight: FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        );

                        if (itemMatchesQuery) {
                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 2),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppColors.primaryLight.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: AppColors.primaryDark.withValues(alpha: 0.65),
                                width: 1,
                              ),
                            ),
                            child: itemRow,
                          );
                        }

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: itemRow,
                        );
                      }),
                      if (widget.showDirectItemBreakdown && hasMoreThan4) ...[
                        const SizedBox(height: 8),
                        Center(
                          child: InkWell(
                            key: Key('expense_card_toggle_more_${widget.gasto.uuid}'),
                            onTap: () {
                              setState(() => _showAllItems = !_showAllItems);
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: AppColors.cardLighter,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _showAllItems
                                        ? 'Ver menos'
                                        : 'Ver ${widget.gasto.items.length - 4} artículos más',
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    _showAllItems ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                    size: 16,
                                    color: AppColors.textPrimary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
