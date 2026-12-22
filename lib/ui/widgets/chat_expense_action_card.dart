import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/gasto_model.dart';
import '../../services/chat_expense_action_service.dart';

/// Tarjeta interactiva AI-12 dentro de las burbujas del Asistente IA.
/// Soporta los 5 estados validados: selector de ambigüedad, edición directa,
/// derivación a `ReviewExpenseScreen`, confirmación de borrado y tarjeta obsoleta.
class ChatExpenseActionCard extends StatelessWidget {
  final ChatExpenseActionProposal proposal;
  final ValueChanged<GastoModel>? onSelectCandidate;
  final VoidCallback? onApplyEdit;
  final VoidCallback? onConfirmDelete;
  final VoidCallback? onOpenExpense;
  final VoidCallback? onCancel;

  const ChatExpenseActionCard({
    super.key,
    required this.proposal,
    this.onSelectCandidate,
    this.onApplyEdit,
    this.onConfirmDelete,
    this.onOpenExpense,
    this.onCancel,
  });

  static const Color _greenBadgeBg = Color(0xFFD1FAE5);
  static const Color _deleteCardBg = Color(0xFFFFFBFB);

  @override
  Widget build(BuildContext context) {
    if (proposal.status == ChatExpenseActionStatus.selecting) {
      return _buildSelectorCard();
    }

    final target = proposal.targetGasto;
    if (target == null) return const SizedBox.shrink();

    if (proposal.kind == ChatExpenseActionKind.delete) {
      return _buildDeleteCard(target);
    }

    if (proposal.requiresFullReview) {
      return _buildComplexDerivationCard(target);
    }

    return _buildDirectEditCard(target);
  }

  Widget _buildBadge({
    required String label,
    required Color bg,
    required Color fg,
    Color? borderColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: borderColor != null ? Border.all(color: borderColor) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  String _formatShortDate(String isoDate) {
    try {
      final parsed = DateTime.parse(isoDate);
      final monthName = DateFormatter.getMonthName(parsed.month);
      final shortMonth =
          monthName.length >= 3 ? monthName.substring(0, 3).toLowerCase() : monthName;
      return '${parsed.day} $shortMonth ${parsed.year}';
    } catch (_) {
      return isoDate;
    }
  }

  String _itemsSummaryLabel(GastoModel gasto) {
    final count = gasto.items.length;
    final hasTax = ChatExpenseActionService.hasTaxBreakdown(gasto);
    final base = count <= 1 ? '1 artículo' : '$count artículos';
    return hasTax ? '$base · IVA desglosado' : base;
  }

  Widget _buildSelectorCard() {
    final candidates = proposal.candidates;
    return Container(
      key: const Key('chat_ai12_selector_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildBadge(
                label: 'Elige un gasto',
                bg: AppColors.primaryLight,
                fg: AppColors.textPrimary,
                borderColor: AppColors.primaryDark,
              ),
              Text(
                '${candidates.length} coincidencias',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...List.generate(candidates.length, (i) {
            final c = candidates[i];
            final amountText = CurrencyFormatter.formatAmount(
              c.totalOriginalDisplay,
              c.moneda,
            );
            return Padding(
              padding: EdgeInsets.only(bottom: i == candidates.length - 1 ? 0 : 6),
              child: InkWell(
                key: Key('chat_ai12_candidate_$i'),
                onTap: () => onSelectCandidate?.call(c),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.comercio,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_formatShortDate(c.fecha)} · ${c.categoria}',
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
                      Text(
                        amountText,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('chat_ai12_cancel_btn'),
              onPressed: onCancel,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Cancelar', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectEditCard(GastoModel target) {
    final preview = proposal.updatedGastoPreview ?? target;
    final status = proposal.status;

    Widget badge;
    if (status == ChatExpenseActionStatus.applied) {
      badge = _buildBadge(
        label: '✓ Cambio aplicado',
        bg: _greenBadgeBg,
        fg: AppColors.savingsReserve,
      );
    } else if (status == ChatExpenseActionStatus.cancelled) {
      badge = _buildBadge(
        label: 'Cancelado',
        bg: AppColors.cardLighter,
        fg: AppColors.markerNeutral,
      );
    } else if (status == ChatExpenseActionStatus.staleBlocked) {
      badge = _buildBadge(
        label: 'Gasto desactualizado',
        bg: AppColors.errorTint,
        fg: AppColors.errorStrong,
      );
    } else {
      badge = _buildBadge(
        label: 'Confirmar edición',
        bg: AppColors.primaryLight,
        fg: AppColors.textPrimary,
        borderColor: AppColors.primaryDark,
      );
    }

    final diffRows = <Widget>[];
    if (preview.comercio != target.comercio) {
      diffRows.add(_buildDiffRow('Comercio', target.comercio, preview.comercio));
    }
    if (preview.fecha != target.fecha) {
      diffRows.add(
        _buildDiffRow(
          'Fecha',
          _formatShortDate(target.fecha),
          _formatShortDate(preview.fecha),
        ),
      );
    }
    if (preview.totalOriginal != target.totalOriginal) {
      diffRows.add(
        _buildDiffRow(
          'Monto',
          CurrencyFormatter.formatAmount(target.totalOriginalDisplay, target.moneda),
          CurrencyFormatter.formatAmount(preview.totalOriginalDisplay, preview.moneda),
        ),
      );
    }
    if (preview.categoria != target.categoria) {
      diffRows.add(_buildDiffRow('Categoría', target.categoria, preview.categoria));
    }

    final bool touchedAmountOrDate =
        preview.totalOriginal != target.totalOriginal ||
        preview.fecha != target.fecha;

    return Container(
      key: const Key('chat_ai12_edit_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              badge,
              Text(
                _formatShortDate(target.fecha),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  target.comercio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _itemsSummaryLabel(target),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          if (diffRows.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(children: diffRows),
            ),
          ],
          if (touchedAmountOrDate &&
              target.tasaCambio > 1 &&
              status == ChatExpenseActionStatus.pending) ...[
            const SizedBox(height: 6),
            Text(
              'Se conserva la tasa guardada (${target.tasaCambio.toStringAsFixed(2)} Bs/\$). Si necesitas otra tasa, toca Abrir gasto.',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (status == ChatExpenseActionStatus.staleBlocked) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.errorTint,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Este gasto fue modificado o eliminado fuera del chat. Ábrelo para editarlo con los datos actuales.',
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.errorStrong,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          _buildEditActions(status),
        ],
      ),
    );
  }

  Widget _buildDiffRow(String label, String oldValue, String newValue) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                Text(
                  oldValue,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                Text(
                  '→ $newValue',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditActions(ChatExpenseActionStatus status) {
    if (status == ChatExpenseActionStatus.applied) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Expanded(
            child: Text(
              'Gasto actualizado y sincronizado.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            key: const Key('chat_ai12_open_btn'),
            onPressed: onOpenExpense,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Ver gasto',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );
    }

    if (status == ChatExpenseActionStatus.cancelled) {
      return const Text(
        'No se realizó ningún cambio.',
        style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
      );
    }

    if (status == ChatExpenseActionStatus.staleBlocked) {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          key: const Key('chat_ai12_open_btn'),
          onPressed: onOpenExpense,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.textPrimary,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text(
            'Abrir gasto',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ElevatedButton(
          key: const Key('chat_ai12_apply_btn'),
          onPressed: onApplyEdit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.textPrimary,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text(
            'Aplicar',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
        OutlinedButton(
          key: const Key('chat_ai12_open_btn'),
          onPressed: onOpenExpense,
          style: OutlinedButton.styleFrom(
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.textPrimary,
            side: const BorderSide(color: AppColors.border),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text(
            'Abrir gasto',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(
          key: const Key('chat_ai12_cancel_btn'),
          onPressed: onCancel,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Cancelar', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Widget _buildComplexDerivationCard(GastoModel target) {
    final isCancelled = proposal.status == ChatExpenseActionStatus.cancelled;
    final amountText = CurrencyFormatter.formatAmount(
      target.totalOriginalDisplay,
      target.moneda,
    );

    return Container(
      key: const Key('chat_ai12_complex_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildBadge(
                label: isCancelled ? 'Cancelado' : 'Requiere revisión completa',
                bg: isCancelled ? AppColors.cardLighter : AppColors.primaryLight,
                fg: isCancelled ? AppColors.markerNeutral : AppColors.textPrimary,
                borderColor: isCancelled ? null : AppColors.primaryDark,
              ),
              Text(
                _formatShortDate(target.fecha),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildExpenseSummaryBox(target, amountText),
          const SizedBox(height: 8),
          Text(
            proposal.fullReviewReason ??
                'Ábrelo para ajustar los detalles directamente en la ventana de edición.',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          if (isCancelled)
            const Text(
              'No se realizó ningún cambio.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            )
          else
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    key: const Key('chat_ai12_open_btn'),
                    onPressed: onOpenExpense,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.textPrimary,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Abrir gasto',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('chat_ai12_cancel_btn'),
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                  ),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildDeleteCard(GastoModel target) {
    final status = proposal.status;
    final amountText = CurrencyFormatter.formatAmount(
      target.totalOriginalDisplay,
      target.moneda,
    );

    Widget badge;
    if (status == ChatExpenseActionStatus.deleted) {
      badge = _buildBadge(
        label: '✓ Gasto eliminado',
        bg: AppColors.cardLighter,
        fg: AppColors.markerNeutral,
      );
    } else if (status == ChatExpenseActionStatus.cancelled) {
      badge = _buildBadge(
        label: 'Cancelado',
        bg: AppColors.cardLighter,
        fg: AppColors.markerNeutral,
      );
    } else if (status == ChatExpenseActionStatus.staleBlocked) {
      badge = _buildBadge(
        label: 'Gasto desactualizado',
        bg: AppColors.errorTint,
        fg: AppColors.errorStrong,
      );
    } else {
      badge = _buildBadge(
        label: 'Confirmar eliminación',
        bg: AppColors.errorTint,
        fg: AppColors.errorStrong,
      );
    }

    return Container(
      key: const Key('chat_ai12_delete_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _deleteCardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.errorBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              badge,
              Text(
                _formatShortDate(target.fecha),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildExpenseSummaryBox(target, amountText),
          if (status == ChatExpenseActionStatus.staleBlocked) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.errorTint,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Este gasto ya fue modificado o eliminado fuera del chat.',
                style: TextStyle(fontSize: 11, color: AppColors.errorStrong),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (status == ChatExpenseActionStatus.deleted)
            const Text(
              'Eliminado de tu historial y sincronizado.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            )
          else if (status == ChatExpenseActionStatus.cancelled)
            const Text(
              'El gasto se mantiene intacto.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            )
          else if (status == ChatExpenseActionStatus.staleBlocked)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                key: const Key('chat_ai12_open_btn'),
                onPressed: onOpenExpense,
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text('Abrir gasto', style: TextStyle(fontSize: 12)),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ElevatedButton(
                  key: const Key('chat_ai12_delete_btn'),
                  onPressed: onConfirmDelete,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.error,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Eliminar',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                OutlinedButton(
                  key: const Key('chat_ai12_open_btn'),
                  onPressed: onOpenExpense,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    foregroundColor: AppColors.textPrimary,
                    side: const BorderSide(color: AppColors.border),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Abrir gasto',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  key: const Key('chat_ai12_cancel_btn'),
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildExpenseSummaryBox(GastoModel target, String amountText) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target.comercio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${target.categoria} · ${_itemsSummaryLabel(target)}',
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
          Text(
            amountText,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
