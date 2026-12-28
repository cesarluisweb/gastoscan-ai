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

  static String _resumirComercios(List<String> comercios) {
    final clean = <String>[];
    for (final c in comercios) {
      final t = c.trim();
      if (t.isNotEmpty && !clean.contains(t)) {
        clean.add(t);
      }
    }
    if (clean.isEmpty) return 'Tus compromisos';
    if (clean.length == 1) return clean.first;
    if (clean.length == 2) return '${clean[0]} y ${clean[1]}';
    return '${clean[0]}, ${clean[1]} y ${clean.length - 2} más';
  }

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
      final String baseTitle;
      if (first.esVencido) {
        baseTitle = 'Pago pendiente vencido';
      } else if (first.diasRestantes == 0) {
        baseTitle = 'Pago pendiente para hoy';
      } else {
        baseTitle = 'Pago pendiente para mañana';
      }
      final int otrosMes = resumen.cantidadPendientes - 1;
      title = otrosMes > 0
          ? '$baseTitle (+$otrosMes más este mes)'
          : baseTitle;
      subtitle = otrosMes > 0
          ? '${first.comercio} ($firstAmount) · Toca para revisar todos'
          : '${first.comercio} ($firstAmount) · Toca para registrar';
    } else {
      final double urgentSum = urgentes.fold<double>(
        0.0,
        (acc, c) => acc + c.montoEnLente(monedaLente),
      );
      final String urgentTotalFormatted = CurrencyFormatter.formatAmountMaybeMasked(
        urgentSum,
        monedaLente,
        hideAmounts: hideAmounts,
      );
      final bool todosHoy = urgentes.every((c) => !c.esVencido && c.diasRestantes == 0);
      final bool todosManana = urgentes.every((c) => !c.esVencido && c.diasRestantes == 1);

      if (hasVencidos) {
        title =
            'Tienes ${urgentes.length} pagos pendientes (${vencidos.length} ${vencidos.length == 1 ? 'vencido' : 'vencidos'})';
      } else if (todosHoy) {
        title = 'Tienes ${urgentes.length} pagos pendientes para hoy';
      } else if (todosManana) {
        title = 'Tienes ${urgentes.length} pagos pendientes para mañana';
      } else {
        title = 'Tienes ${urgentes.length} pagos pendientes entre hoy y mañana';
      }
      final comerciosText = _resumirComercios(urgentes.map((c) => c.comercio).toList());
      subtitle = '$comerciosText ($urgentTotalFormatted) · Toca para revisar';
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
