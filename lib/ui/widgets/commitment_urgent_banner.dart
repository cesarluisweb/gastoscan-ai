import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../domain/commitments/commitment_models.dart';

/// Banner superior accionable estilo `GlobalScanQueueBanner` que aparece en `Inicio`
/// únicamente cuando existen compromisos vencidos o con vencimiento Hoy / Mañana.
class CommitmentUrgentBanner extends StatelessWidget {
  final ResumenCompromisosMes resumen;
  final String monedaLente;
  final bool hideAmounts;
  final VoidCallback onTap;

  const CommitmentUrgentBanner({
    super.key,
    required this.resumen,
    required this.monedaLente,
    required this.onTap,
    this.hideAmounts = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!resumen.tieneUrgentes) {
      return const SizedBox.shrink();
    }

    final urgentes = resumen.urgentes;
    final vencidos = urgentes.where((c) => c.esVencido).toList();
    final hasVencidos = vencidos.isNotEmpty;
    final first = hasVencidos ? vencidos.first : urgentes.first;

    final firstAmount = CurrencyFormatter.formatAmountMaybeMasked(
      first.montoEnLente(monedaLente),
      monedaLente,
      hideAmounts: hideAmounts,
    );

    final String title;
    final String subtitle;

    if (urgentes.length == 1) {
      if (first.esVencido) {
        title = 'Pago pendiente vencido';
      } else if (first.diasRestantes == 0) {
        title = 'Pago pendiente para hoy';
      } else {
        title = 'Pago pendiente para mañana';
      }
      subtitle = '${first.comercio} ($firstAmount) · Toca para registrar';
    } else {
      title = hasVencidos
          ? '${urgentes.length} pagos por atender (${vencidos.length} ${vencidos.length == 1 ? 'vencido' : 'vencidos'})'
          : '${urgentes.length} pagos pendientes entre hoy y mañana';
      subtitle = 'Incluye ${first.comercio} ($firstAmount) · Toca para revisar';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: const Key('commitment_urgent_top_banner'),
        color: const Color(0xFFFFFDF5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.primaryLight),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF9C3),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFFDE047), width: 1),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.event_repeat_rounded,
                      color: AppColors.textPrimary,
                      size: 20,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  Icons.arrow_forward_rounded,
                  color: AppColors.textPrimary,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
