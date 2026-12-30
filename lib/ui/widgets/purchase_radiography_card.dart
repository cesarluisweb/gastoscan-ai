import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/gasto_model.dart';

/// Rangos de clasificación de compras por magnitud en USD.
enum PurchaseSizeBucket {
  hormiga,
  medias,
  fuertes,
}

/// Tarjeta 6 — Radiografía de Compras (Gastos Hormiga vs. Fuertes)
/// Clasifica las compras del mes en 3 rangos según su magnitud en USD
/// (< $4, $4-$25, > $25) y destaca el gasto individual más alto.
class PurchaseRadiographyCard extends StatelessWidget {
  static const double antExpenseMaxUsd = 4.0;
  static const double mediumExpenseMaxUsd = 25.0;

  static PurchaseSizeBucket classifyUsd(double usd) {
    if (usd < antExpenseMaxUsd) return PurchaseSizeBucket.hormiga;
    if (usd <= mediumExpenseMaxUsd) return PurchaseSizeBucket.medias;
    return PurchaseSizeBucket.fuertes;
  }

  final List<GastoModel> gastosMes;
  final String monedaPrincipal;
  final double tasaCambio;
  final double tasaEur;
  final double tasaUsdt;
  final bool hideAmounts;
  final void Function(PurchaseSizeBucket bucket)? onBucketTap;
  final void Function(GastoModel gasto)? onHighestExpenseTap;

  const PurchaseRadiographyCard({
    Key? key,
    required this.gastosMes,
    this.monedaPrincipal = 'USD',
    this.tasaCambio = 1.0,
    this.tasaEur = 0.0,
    this.tasaUsdt = 0.0,
    this.hideAmounts = false,
    this.onBucketTap,
    this.onHighestExpenseTap,
  }) : super(key: key);

  double _convertGastoToActiveCurrency(GastoModel gasto) {
    final double usdRate = tasaCambio > 0 ? tasaCambio : 1.0;
    final double eurRate = tasaEur > 0 ? tasaEur : usdRate;

    if (monedaPrincipal == 'VES') {
      if (gasto.moneda == 'VES') {
        return gasto.totalOriginalDisplay;
      }
      final rate = gasto.tasaCambio > 0 ? gasto.tasaCambio : usdRate;
      return gasto.totalUsdDisplay * rate;
    } else if (monedaPrincipal == 'USDT') {
      return (gasto.totalUsdt != null && gasto.totalUsdt! > 0)
          ? (gasto.totalUsdtDisplay ?? (gasto.moneda == 'USD' ? gasto.totalUsdDisplay : 0.0))
          : gasto.totalUsdDisplay;
    } else if (monedaPrincipal == 'EUR') {
      final rate = gasto.tasaCambio > 0 ? gasto.tasaCambio : usdRate;
      final ves = gasto.moneda == 'VES'
          ? gasto.totalOriginalDisplay
          : gasto.totalUsdDisplay * rate;
      return eurRate > 0 ? ves / eurRate : gasto.totalUsdDisplay;
    } else {
      // USD
      return gasto.totalUsdDisplay;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (gastosMes.isEmpty) {
      return const SizedBox.shrink();
    }

    int countHormiga = 0;
    double sumHormiga = 0.0;

    int countMedias = 0;
    double sumMedias = 0.0;

    int countFuertes = 0;
    double sumFuertes = 0.0;

    GastoModel? mayorGasto;
    double mayorGastoUsd = -1.0;

    for (final g in gastosMes) {
      final double usd = g.totalUsdDisplay;
      final double activeMonto = _convertGastoToActiveCurrency(g);

      switch (classifyUsd(usd)) {
        case PurchaseSizeBucket.hormiga:
          countHormiga++;
          sumHormiga += activeMonto;
          break;
        case PurchaseSizeBucket.medias:
          countMedias++;
          sumMedias += activeMonto;
          break;
        case PurchaseSizeBucket.fuertes:
          countFuertes++;
          sumFuertes += activeMonto;
          break;
      }

      if (usd > mayorGastoUsd) {
        mayorGastoUsd = usd;
        mayorGasto = g;
      }
    }

    final double totalSuma = sumHormiga + sumMedias + sumFuertes;
    final int totalCount = gastosMes.length;

    Widget buildRow({
      required PurchaseSizeBucket bucket,
      required String label,
      required int count,
      required double amount,
      required Color barColor,
    }) {
      final double ratio = totalSuma > 0 ? (amount / totalSuma).clamp(0.0, 1.0) : 0.0;
      final String formattedAmount = CurrencyFormatter.formatAmountMaybeMasked(
        amount,
        monedaPrincipal,
        hideAmounts: hideAmounts,
      );

      final content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 165),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      '$count ${count == 1 ? 'compra' : 'compras'} · $formattedAmount',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                if (onBucketTap != null) ...[
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: AppColors.textSecondary,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                backgroundColor: AppColors.cardLighter,
                valueColor: AlwaysStoppedAnimation<Color>(barColor),
              ),
            ),
          ],
        ),
      );

      if (onBucketTap == null) {
        return content;
      }

      return Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('purchase_radiography_row_${bucket.name}'),
          onTap: () => onBucketTap!(bucket),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: content,
          ),
        ),
      );
    }

    // Pie con mayor gasto
    Widget? mayorGastoWidget;
    if (mayorGasto != null) {
      final String nombre = mayorGasto.comercio.trim().isNotEmpty
          ? mayorGasto.comercio
          : mayorGasto.categoria;
      final double montoActivo = _convertGastoToActiveCurrency(mayorGasto);
      final String montoFmt = CurrencyFormatter.formatAmountMaybeMasked(
        montoActivo,
        monedaPrincipal,
        hideAmounts: hideAmounts,
      );

      String fechaFmt = mayorGasto.fecha;
      final d = DateTime.tryParse(mayorGasto.fecha);
      if (d != null) {
        fechaFmt = '${d.day} de ${DateFormatter.getMonthName(d.month)}';
      }

      final GastoModel highest = mayorGasto;
      final rowContent = Row(
        children: [
          const Text('🏆 ', style: TextStyle(fontSize: 14)),
          Expanded(
            child: Text.rich(
              key: const Key('purchase_radiography_highest_expense'),
              TextSpan(
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
                children: [
                  const TextSpan(text: 'Mayor gasto: '),
                  TextSpan(
                    text: nombre,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  TextSpan(
                    text: ' ($montoFmt el $fechaFmt)',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onHighestExpenseTap != null) ...[
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: AppColors.textSecondary,
            ),
          ],
        ],
      );

      mayorGastoWidget = onHighestExpenseTap != null
          ? Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('purchase_radiography_highest_expense_tap'),
                onTap: () => onHighestExpenseTap!(highest),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: rowContent,
                ),
              ),
            )
          : rowContent;
    }

    return Container(
      key: const Key('card_purchase_radiography'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cabecera: Título y badge de registros
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Radiografía de Compras',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.cardLighter,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border.withValues(alpha: 0.6)),
                ),
                child: Text(
                  '$totalCount ${totalCount == 1 ? 'registro' : 'registros'}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 3 filas de clasificación
          buildRow(
            bucket: PurchaseSizeBucket.hormiga,
            label: '🐜 Gastos hormiga (menores a \$ ${antExpenseMaxUsd.toInt()})',
            count: countHormiga,
            amount: sumHormiga,
            barColor: const Color(0xFF64748B), // Slate suave
          ),
          buildRow(
            bucket: PurchaseSizeBucket.medias,
            label: '🛒 Compras medias (\$ ${antExpenseMaxUsd.toInt()} a \$ ${mediumExpenseMaxUsd.toInt()})',
            count: countMedias,
            amount: sumMedias,
            barColor: const Color(0xFF3B82F6), // Azul medio
          ),
          buildRow(
            bucket: PurchaseSizeBucket.fuertes,
            label: '🐘 Gastos fuertes (mayores a \$ ${mediumExpenseMaxUsd.toInt()})',
            count: countFuertes,
            amount: sumFuertes,
            barColor: const Color(0xFFE11D48), // Rosa intenso / carmesí
          ),

          if (mayorGastoWidget != null) ...[
            const SizedBox(height: 10),
            Divider(
              height: 1,
              thickness: 1,
              color: AppColors.border.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 10),
            mayorGastoWidget,
          ],
        ],
      ),
    );
  }
}
