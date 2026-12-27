import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'budget_bottom_sheet.dart';
import 'currency_lens_dropdown.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../domain/commitments/commitment_models.dart';

class SummaryCard extends StatelessWidget {
  final double totalUsd;
  final double totalVes;
  final double totalUsdt;
  final double totalEur;
  final String periodo;
  final String monedaPrincipal;
  final double tasaCambio;
  final double tasaEur;
  final double tasaUsdt;
  final double presupuestoGeneral;
  final double metaAhorro;
  final String monedaPresupuesto;
  final int? mes;
  final int? anio;
  final ValueChanged<String>? onMonedaChanged;
  final bool hideAmounts;
  final bool isFirstTimeEmpty;
  final double compromisosPorPagar;
  final int compromisosPendientesCount;
  final VoidCallback? onOpenCommitments;

  const SummaryCard({
    Key? key,
    required this.totalUsd,
    required this.totalVes,
    this.totalUsdt = 0.0,
    this.totalEur = 0.0,
    required this.periodo,
    this.monedaPrincipal = 'USD',
    this.tasaCambio = 1.0,
    this.tasaEur = 0.0,
    this.tasaUsdt = 0.0,
    this.presupuestoGeneral = 0.0,
    this.metaAhorro = 0.0,
    this.monedaPresupuesto = 'USD',
    this.mes,
    this.anio,
    this.onMonedaChanged,
    this.hideAmounts = false,
    this.isFirstTimeEmpty = false,
    this.compromisosPorPagar = 0.0,
    this.compromisosPendientesCount = 0,
    this.onOpenCommitments,
  }) : super(key: key);

  double _convertBudgetToLens(double amount) {
    if (amount <= 0) return 0.0;
    if (monedaPresupuesto == monedaPrincipal) return amount;

    final double usdRate = tasaCambio > 0 ? tasaCambio : 1.0;
    final double eurRate = tasaEur > 0 ? tasaEur : usdRate;

    double inUsd = amount;
    if (monedaPresupuesto == 'VES') {
      inUsd = amount / usdRate;
    } else if (monedaPresupuesto == 'EUR') {
      inUsd = (amount * eurRate) / usdRate;
    } else if (monedaPresupuesto == 'USDT') {
      inUsd = amount;
    }

    if (monedaPrincipal == 'USD' || monedaPrincipal == 'USDT') {
      return inUsd;
    } else if (monedaPrincipal == 'VES') {
      return inUsd * usdRate;
    } else if (monedaPrincipal == 'EUR') {
      return eurRate > 0 ? (inUsd * usdRate) / eurRate : inUsd;
    }
    return amount;
  }

  @override
  Widget build(BuildContext context) {
    final double usdtEff = totalUsdt > 0 ? totalUsdt : totalUsd;
    final double usdRate = tasaCambio > 0 ? tasaCambio : 1.0;
    final double eurRate = tasaEur > 0 ? tasaEur : usdRate;
    final double vesEquiv = totalVes > 0 ? totalVes : (totalUsd * usdRate);

    final double effectiveSpent;
    if (monedaPrincipal == 'VES') {
      effectiveSpent = vesEquiv;
    } else if (monedaPrincipal == 'USDT') {
      effectiveSpent = usdtEff;
    } else if (monedaPrincipal == 'EUR') {
      effectiveSpent = totalEur > 0 ? totalEur : (eurRate > 0 ? (vesEquiv / eurRate) : totalUsd);
    } else {
      effectiveSpent = totalUsd;
    }

    final hasBudget = presupuestoGeneral > 0;
    final hasSavingsGoal = metaAhorro > 0;

    final double budgetInLens = _convertBudgetToLens(presupuestoGeneral);
    final double metaInLens = _convertBudgetToLens(metaAhorro);

    final limiteParaGastar = hasSavingsGoal
        ? (budgetInLens - metaInLens).clamp(0.0, double.infinity)
        : budgetInLens;

    final targetBudget = hasSavingsGoal ? limiteParaGastar : budgetInLens;

    final now = DateTime.now();
    final targetYear = anio ?? now.year;
    final targetMonth = mes ?? now.month;
    final isPastMonth = targetYear < now.year ||
        (targetYear == now.year && targetMonth < now.month);

    final double effectiveCommitments =
        (!isPastMonth && compromisosPorPagar > 0) ? compromisosPorPagar : 0.0;
    final bool hasPendingCommitments = !isPastMonth && compromisosPendientesCount > 0;

    final modelB = CommitmentBudgetModelB.calcular(
      presupuesto: budgetInLens,
      metaAhorro: metaInLens,
      gastado: effectiveSpent,
      porPagar: effectiveCommitments,
    );

    final isOverBudget = modelB.esSobregiroReal;
    final isCommitmentsOverLimit = modelB.compromisosExcedenLimite;
    final rem = modelB.disponibleLibre;
    final excess = modelB.excesoReal;
    final shortfall = modelB.faltanteCompromisos;

    final spentFormatted = CurrencyFormatter.formatAmountMaybeMasked(effectiveSpent, monedaPrincipal, hideAmounts: hideAmounts);
    final targetFormatted = CurrencyFormatter.formatAmountMaybeMasked(targetBudget, monedaPrincipal, hideAmounts: hideAmounts);
    final remFormatted = CurrencyFormatter.formatAmountMaybeMasked(rem, monedaPrincipal, hideAmounts: hideAmounts);
    final excessFormatted = CurrencyFormatter.formatAmountMaybeMasked(excess, monedaPrincipal, hideAmounts: hideAmounts);
    final metaFormatted = CurrencyFormatter.formatAmountMaybeMasked(metaInLens, monedaPrincipal, hideAmounts: hideAmounts);
    final commitmentsFormatted = CurrencyFormatter.formatAmountMaybeMasked(effectiveCommitments, monedaPrincipal, hideAmounts: hideAmounts);
    final shortfallFormatted = CurrencyFormatter.formatAmountMaybeMasked(shortfall, monedaPrincipal, hideAmounts: hideAmounts);

    final bool isTankExhausted = modelB.tanqueAgotado;
    final bool isSavingsInvaded = modelB.ahorroInvadidoReal;
    final bool isOverLimitOrExhausted = isOverBudget || isTankExhausted;
    final bool isCaution = modelB.esPrecaucion;
    final bool isSavingsCompromised = hasSavingsGoal && isOverBudget;
    final bool isAllReserved = hasSavingsGoal && budgetInLens > 0 && metaInLens >= budgetInLens;
    final double savingsRemaining = modelB.ahorroRestanteReal;
    final String savingsRemainingFormatted =
        CurrencyFormatter.formatAmountMaybeMasked(savingsRemaining, monedaPrincipal, hideAmounts: hideAmounts);

    String formatSecundarioAmount(double amountInLens) {
      if (hideAmounts) {
        return CurrencyFormatter.formatMasked(monedaPrincipal == 'VES' ? 'USD' : 'VES');
      }
      if (monedaPrincipal == 'VES') {
        final inUsd = amountInLens / usdRate;
        return CurrencyFormatter.formatUsd(inUsd);
      } else {
        final inVes = amountInLens * usdRate;
        return CurrencyFormatter.formatVes(inVes);
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ========================================================
          // 1. ESTADO SIN PRESUPUESTO DEFINIDO
          // ========================================================
          if (!hasBudget) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Expanded(
                  child: Text(
                    'Total gastado',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CurrencyLensDropdown(
                  monedaSeleccionada: monedaPrincipal,
                  onMonedaChanged: onMonedaChanged,
                ),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                spentFormatted,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -1,
                ),
              ),
            ),
            const SizedBox(height: 3),
            if (isFirstTimeEmpty && tasaCambio > 1.0 && !hideAmounts)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      '≈ ${formatSecundarioAmount(effectiveSpent)}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Container(
                          key: const Key('summary_card_bcv_rate_pill'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text.rich(
                            TextSpan(
                              text: 'Tasa BCV hoy: ',
                              style: const TextStyle(
                                color: AppColors.textSpent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                              children: [
                                TextSpan(
                                  text: CurrencyFormatter.formatVes(tasaCambio),
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            else
              Text(
                '≈ ${formatSecundarioAmount(effectiveSpent)}',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 16),
            InkWell(
              key: const Key('summary_card_set_budget_btn'),
              onTap: () => BudgetBottomSheet.show(context),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(vertical: isFirstTimeEmpty ? 11 : 13),
                decoration: BoxDecoration(
                  color: isFirstTimeEmpty
                      ? AppColors.background
                      : const Color(0xFFFACC15), // Secundario en Día 0; acento amarillo normal
                  borderRadius: BorderRadius.circular(12),
                  border: isFirstTimeEmpty
                      ? Border.all(color: const Color(0xFFD1D5DB))
                      : null,
                  boxShadow: isFirstTimeEmpty
                      ? null
                      : [
                          BoxShadow(
                            color: const Color(0xFFFACC15).withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
                child: const Center(
                  child: Text(
                    '+ Definir presupuesto del mes',
                    style: TextStyle(
                      color: Color(0xFF0F172A), // Texto oscuro
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            if (hasPendingCommitments) ...[
              const SizedBox(height: 10),
              InkWell(
                key: const Key('summary_card_commitments_line'),
                onTap: onOpenCommitments,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(
                                  color: AppColors.primaryDark,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'Por pagar este mes ·',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                commitmentsFormatted,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '($compromisosPendientesCount)',
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (onOpenCommitments != null)
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ] else ...[
            // ========================================================
            // 2. ESTADO CON PRESUPUESTO DEFINIDO
            // ========================================================
            // Fila superior: Disponible para gastar / Aviso preventivo / Pastilla Excedido <---> Selector
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: isOverBudget
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2), // Fondo rojo suave
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              hasSavingsGoal ? 'Excedido del límite' : 'Excedido del presupuesto',
                              style: const TextStyle(
                                color: Color(0xFFDC2626), // Texto rojo negrita
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        )
                      : isCommitmentsOverLimit
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                key: const Key('summary_card_commitments_preventive_badge'),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppColors.primaryDark),
                                ),
                                child: Text(
                                  modelB.compromisosTocanAhorro
                                      ? 'Compromisos tocan tu ahorro'
                                      : 'Faltan $shortfallFormatted para compromisos',
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                            )
                          : Text(
                              isPastMonth ? 'Te sobraron' : 'Disponible para gastar',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                ),
                const SizedBox(width: 8),
                CurrencyLensDropdown(
                  monedaSeleccionada: monedaPrincipal,
                  onMonedaChanged: onMonedaChanged,
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Monto protagonista (32sp negrita)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                isOverBudget ? '- $excessFormatted' : remFormatted,
                style: TextStyle(
                  color: isOverBudget
                      ? const Color(0xFFDC2626)
                      : (isCommitmentsOverLimit
                          ? AppColors.textPrimary
                          : (isCaution ? AppColors.caution : const Color(0xFF16A34A))),
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -1,
                ),
              ),
            ),
            const SizedBox(height: 3),
            // Equivalente secundario del monto protagonista
            Text(
              '≈ ${formatSecundarioAmount(isOverBudget ? excess : rem)}',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),

            // Fila de contexto sobre la barra (Límite vs Gastado)
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Izquierda (tocable): Límite: $ Y ✏️
                Flexible(
                  child: InkWell(
                    key: const Key('summary_card_edit_budget_btn'),
                    onTap: () => BudgetBottomSheet.show(context),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              hasSavingsGoal ? 'Límite: ' : 'Presupuesto: ',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              targetFormatted,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.edit_outlined,
                              size: 15,
                              color: AppColors.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Derecha: Gastado: $ X
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Gastado: ',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          spentFormatted,
                          style: const TextStyle(
                            color: AppColors.textSpent,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            // Barra de progreso con marcador vertical de ahorro (Tanque que se vacía)
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final double totalWidth = constraints.maxWidth;
                const double notchWidth = 6.0; // 2dp halo + 2dp línea + 2dp halo
                const double notchHalf = notchWidth / 2;
                const double notchMinCenter = 8.0; // garantiza >= 5dp de banda visible

                final double rawSavingsRatio = (hasSavingsGoal && budgetInLens > 0)
                    ? (metaInLens / budgetInLens).clamp(0.0, 1.0)
                    : 0.0;
                final double barFillRatio = budgetInLens > 0
                    ? ((budgetInLens - effectiveSpent) / budgetInLens).clamp(0.0, 1.0)
                    : 0.0;
                final double freeAfterCommitRatio = budgetInLens > 0
                    ? ((budgetInLens - effectiveSpent - effectiveCommitments) / budgetInLens)
                        .clamp(0.0, 1.0)
                    : 0.0;

                final double fillEnd = barFillRatio * totalWidth;
                final double commitBandStart = freeAfterCommitRatio * totalWidth;
                final double commitBandWidth =
                    (effectiveCommitments > 0 && !isTankExhausted)
                        ? math.max(0.0, fillEnd - commitBandStart)
                        : 0.0;
                final double maxMarkerCenter = math.max(notchMinCenter, totalWidth - notchMinCenter);
                // Mismo clamp en dp para banda y muesca: nunca se desalinean.
                final double markerPos = !hasSavingsGoal
                    ? 0.0
                    : (isAllReserved
                        ? totalWidth
                        : (totalWidth * rawSavingsRatio).clamp(notchMinCenter, maxMarkerCenter));
                final double reserveWidth = hasSavingsGoal ? math.min(fillEnd, markerPos) : 0.0;
                final bool showNotch = hasSavingsGoal && !isAllReserved;

                final Color barColor = isOverLimitOrExhausted
                    ? AppColors.errorStrong
                    : (isCaution ? AppColors.caution : AppColors.balancePositive);
                final Color reserveColor = isOverLimitOrExhausted
                    ? AppColors.errorStrong
                    : AppColors.savingsReserve;
                final Color trackColor = isTankExhausted ? AppColors.errorTint : AppColors.trackNeutral;

                return Semantics(
                  label: 'Saldo disponible del presupuesto',
                  value: '${(barFillRatio * 100).round()}% disponible',
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Container(
                          height: 10,
                          decoration: BoxDecoration(
                            color: trackColor,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          // IMPORTANTE: foregroundDecoration, NO decoration.
                          // Un border en decoration inserta 1dp el hijo y desalinea
                          // totalWidth (markerPos/fillEnd) respecto al carril pintado.
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: isTankExhausted ? AppColors.errorBorder : AppColors.trackBorder,
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (isSavingsInvaded && !isTankExhausted)
                                Positioned(
                                  left: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: markerPos, // antes savingsMarkerPos (raw): usar el clamp
                                  child: Container(
                                    key: const Key('summary_card_savings_invaded_tint'),
                                    color: AppColors.errorTint,
                                  ),
                                ),
                              // SIN CAMBIOS: misma key, mismo value, mismo color.
                              LinearProgressIndicator(
                                key: const Key('summary_card_progress_indicator'),
                                value: isTankExhausted ? 0.0 : barFillRatio,
                                minHeight: 10,
                                backgroundColor: isTankExhausted ? AppColors.errorTint : Colors.transparent,
                                valueColor: AlwaysStoppedAnimation<Color>(barColor),
                              ),
                              // Banda de reserva ENCIMA del indicador (dos tonos).
                              if (reserveWidth > 0)
                                Positioned(
                                  left: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: reserveWidth,
                                  child: Container(
                                    key: const Key('summary_card_savings_reserve_band'),
                                    color: reserveColor,
                                  ),
                                ),
                              // Banda de compromisos diferenciada (amarillo marca rayado; nunca marrón ni fundida con ámbar)
                              if (commitBandWidth > 0)
                                Positioned(
                                  left: commitBandStart,
                                  top: 0,
                                  bottom: 0,
                                  width: commitBandWidth,
                                  child: CustomPaint(
                                    key: const Key('summary_card_commitments_band'),
                                    painter: const _CommitmentStripePainter(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // Muesca: halo de 2dp a cada lado + línea de 2dp al centro.
                      if (showNotch)
                        Positioned(
                          left: markerPos - notchHalf,
                          top: -3,
                          bottom: -3,
                          width: notchWidth,
                          child: Stack(
                            children: [
                              const Positioned.fill(
                                child: ColoredBox(color: AppColors.card), // fondo de la tarjeta
                              ),
                              Positioned(
                                left: 2,
                                right: 2,
                                top: 0,
                                bottom: 0,
                                child: Container(
                                  key: const Key('summary_card_savings_marker'),
                                  decoration: BoxDecoration(
                                    color: isOverLimitOrExhausted
                                        ? AppColors.errorStrong
                                        : AppColors.markerNeutral,
                                    borderRadius: BorderRadius.circular(1),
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

            // Leyenda de estado de ahorro (si hasSavingsGoal es true)
            if (hasSavingsGoal) ...[
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  key: const Key('summary_card_savings_legend'),
                  children: [
                    Icon(
                      Icons.savings_outlined,
                      size: 16,
                      color: isSavingsCompromised ? AppColors.errorStrong : AppColors.savingsReserve,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isSavingsCompromised ? 'Ahorro comprometido · quedan' : 'Ahorro protegido ·',
                      style: TextStyle(
                        color: isSavingsCompromised ? AppColors.errorStrong : AppColors.savingsReserve,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isSavingsCompromised ? savingsRemainingFormatted : metaFormatted,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Leyenda de compromisos pendientes (1 línea plana sin caja, hermana de Ahorro protegido)
            if (hasPendingCommitments) ...[
              const SizedBox(height: 8),
              InkWell(
                key: const Key('summary_card_commitments_line'),
                onTap: onOpenCommitments,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(
                                  color: AppColors.primaryDark,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'Por pagar este mes ·',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                commitmentsFormatted,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '($compromisosPendientesCount)',
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (onOpenCommitments != null)
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CommitmentStripePainter extends CustomPainter {
  const _CommitmentStripePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = AppColors.primaryLight;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final stripePaint = Paint()
      ..color = AppColors.primaryDark
      ..strokeWidth = 2.5;
    for (double x = -size.height; x < size.width + size.height; x += 6.5) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        stripePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
