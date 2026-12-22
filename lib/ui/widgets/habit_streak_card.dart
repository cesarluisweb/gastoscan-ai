import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../domain/habitos/habito_engine.dart';
import '../../domain/habitos/habito_models.dart';

/// Tarjeta compacta de Hábitos Financieros y Rachas Protegidas para Inicio (`RET-01`).
class HabitStreakCard extends StatelessWidget {
  final HabitoSnapshot snapshot;
  final VoidCallback onOpenDetails;
  final Future<bool> Function() onConfirmSinGastoHoy;
  final Future<bool> Function() onRevocarSinGastoHoy;

  const HabitStreakCard({
    super.key,
    required this.snapshot,
    required this.onOpenDetails,
    required this.onConfirmSinGastoHoy,
    required this.onRevocarSinGastoHoy,
  });

  static const List<String> _weekLetters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
  static const List<String> _dayFullNames = [
    'lunes',
    'martes',
    'miércoles',
    'jueves',
    'viernes',
    'sábado',
    'domingo',
  ];
  static const List<String> _monthFullNames = [
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];

  static String _estadoSemantics(DiaHabitoEvaluado dia) {
    switch (dia.estado) {
      case EstadoDiaHabito.registrado:
        return 'registrado';
      case EstadoDiaHabito.sinGasto:
        return 'sin gasto';
      case EstadoDiaHabito.protegido:
        return 'protegido con Freeze';
      case EstadoDiaHabito.vacio:
        return dia.esHoy ? 'en curso' : 'vacío';
    }
  }

  Future<void> _handleZeroSpendTap(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) {
        return AlertDialog(
          key: const Key('dialog_confirm_sin_gasto'),
          backgroundColor: AppColors.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.thumb_up_alt_rounded, size: 20, color: AppColors.savingsReserve),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '¿Hoy no gastaste nada?',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: const Text(
            'Es tu declaración personal de hoy. Si más tarde registras un gasto con fecha de hoy, el día cambia automáticamente a "Registrado" sin perder tu racha.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text(
                'Cancelar',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
            ElevatedButton(
              key: const Key('btn_confirmar_sin_gasto_dialog'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: const Text(
                'Confirmar',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final ok = await onConfirmSinGastoHoy();
    if (!ok || !context.mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    bool undoHandled = false;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: AppColors.primaryDark,
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            const Expanded(
              child: Text(
                'Día sin gastos confirmado',
                style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
              ),
            ),
            InkWell(
              key: const Key('btn_deshacer_sin_gasto_snackbar'),
              borderRadius: BorderRadius.circular(6),
              onTap: () {
                if (undoHandled) return;
                undoHandled = true;
                messenger.hideCurrentSnackBar();
                onRevocarSinGastoHoy();
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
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
                        fontWeight: FontWeight.w700,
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

  @override
  Widget build(BuildContext context) {
    final streak = snapshot.rachaActual;
    final nextMilestone = snapshot.siguienteHito;
    final remaining = snapshot.diasParaSiguienteHito;
    final progressRatio = nextMilestone > 0 ? (streak / nextMilestone).clamp(0.0, 1.0) : 0.0;

    final String streakHeadline = streak == 0
        ? 'Empieza hoy tu racha'
        : streak == 1
            ? '1 día seguido'
            : '$streak días seguidos';

    final String milestoneText = streak == 0
        ? 'Registra un gasto o confirma hoy · Meta: 3 días'
        : remaining == 0
            ? 'Alcanzaste el hito de $nextMilestone días'
            : 'Te ${remaining == 1 ? 'falta 1 día' : 'faltan $remaining días'} para $nextMilestone';

    final bool hasFreezes = snapshot.freezesDisponibles > 0;

    return Container(
      key: const Key('habit_streak_card'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
          // Encabezado tocable hacia "Mis hábitos"
          InkWell(
            key: const Key('habit_card_header'),
            borderRadius: BorderRadius.circular(10),
            onTap: onOpenDetails,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.primaryDark),
                    ),
                    child: const Icon(
                      Icons.local_fire_department_rounded,
                      size: 18,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Tu racha',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                            height: 1.15,
                          ),
                        ),
                        Text(
                          streakHeadline,
                          key: const Key('habit_streak_headline'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                            height: 1.2,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    key: const Key('habit_freeze_badge'),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: hasFreezes ? const Color(0xFFEFF6FF) : AppColors.cardLighter,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: hasFreezes ? const Color(0xFFBFDBFE) : AppColors.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 13,
                          color: hasFreezes ? const Color(0xFF1D4ED8) : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${snapshot.freezesDisponibles}/${HabitoEngine.maxFreezes}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: hasFreezes ? const Color(0xFF1E3A8A) : AppColors.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: AppColors.textMuted,
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Tira móvil de últimos 7 días (Hoy siempre a la derecha, sin celdas futuras)
          Row(
            children: [
              for (final dia in snapshot.ultimos7Dias)
                Expanded(
                  child: _buildDayCell(dia),
                ),
            ],
          ),

          const SizedBox(height: 12),

          // Progreso al siguiente hito
          Row(
            children: [
              Expanded(
                child: Text(
                  milestoneText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF4B5563),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$streak/$nextMilestone',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progressRatio,
              minHeight: 5,
              backgroundColor: AppColors.trackNeutral,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.textPrimary),
            ),
          ),

          const SizedBox(height: 12),
          const Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: 10),

          // Pie contextual: botón "Hoy no gasté nada" o estado compacto
          if (snapshot.puedeConfirmarSinGastoHoy)
            _buildZeroSpendAction(context)
          else
            _buildCompactStatusFooter(),
        ],
      ),
    );
  }

  Widget _buildDayCell(DiaHabitoEvaluado dia) {
    final Widget badge;

    if (dia.estado == EstadoDiaHabito.registrado) {
      badge = Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppColors.primary,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.primaryDark, width: 1.5),
        ),
        child: const Icon(Icons.check_rounded, size: 17, color: AppColors.textPrimary),
      );
    } else if (dia.estado == EstadoDiaHabito.sinGasto) {
      badge = Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: const Color(0xFFECFDF5),
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.balancePositive, width: 1.5),
        ),
        child: const Icon(Icons.thumb_up_alt_rounded, size: 15, color: AppColors.savingsReserve),
      );
    } else if (dia.estado == EstadoDiaHabito.protegido) {
      badge = Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AppColors.info, width: 1.5),
        ),
        child: const Icon(Icons.shield_outlined, size: 15, color: Color(0xFF1D4ED8)),
      );
    } else if (dia.esHoy) {
      // Hoy en curso: borde activo neutro/oscuro, nunca mensaje de pérdida
      badge = Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.textPrimary, width: 1.8),
        ),
        child: Center(
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.primaryDark,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.textPrimary, width: 1),
            ),
          ),
        ),
      );
    } else {
      badge = Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppColors.cardLighter,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.border),
        ),
        child: Center(
          child: Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: AppColors.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      );
    }

    final weekdayIdx = (dia.fecha.weekday - 1).clamp(0, 6);
    final monthIdx = (dia.fecha.month - 1).clamp(0, 11);
    final letter = _weekLetters[weekdayIdx];
    final labelText = dia.esHoy ? 'Hoy' : '$letter ${dia.fecha.day}';
    final semanticsLabel =
        '${_dayFullNames[weekdayIdx]} ${dia.fecha.day} de ${_monthFullNames[monthIdx]} · ${_estadoSemantics(dia)}';

    return Semantics(
      label: semanticsLabel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          badge,
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                labelText,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: dia.esHoy ? FontWeight.w800 : FontWeight.w500,
                  color: dia.esHoy ? AppColors.textPrimary : AppColors.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: dia.esHoy ? AppColors.textPrimary : Colors.transparent,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildZeroSpendAction(BuildContext context) {
    final bool yaCumplioConOtroDia = snapshot.estadoHoy.tieneGastoCreadoEseDia;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (yaCumplioConOtroDia) ...[
          const Row(
            children: [
              Icon(Icons.check_rounded, size: 14, color: AppColors.savingsReserve),
              SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Hoy ya cumpliste con un gasto de otra fecha. ¿Hoy tampoco gastaste?',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.savingsReserve,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            key: const Key('btn_hoy_no_gaste_nada'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.textPrimary,
              elevation: 0,
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppColors.primaryDark),
              ),
            ),
            onPressed: () => _handleZeroSpendTap(context),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.thumb_up_alt_rounded, size: 18, color: AppColors.textPrimary),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Hoy no gasté nada',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactStatusFooter() {
    final hoy = snapshot.estadoHoy;
    final IconData icon;
    final Color iconColor;
    final String text;

    if (hoy.tieneGastoCreadoEseDia &&
        hoy.sinGastoConfirmado &&
        !hoy.tieneGastoActivoEnFecha) {
      icon = Icons.check_rounded;
      iconColor = AppColors.textPrimary;
      text = 'Hoy cumplido · Sin gastos hoy';
    } else if (hoy.tieneGastoCreadoEseDia) {
      icon = Icons.check_rounded;
      iconColor = AppColors.textPrimary;
      text = 'Hoy ya registraste';
    } else {
      icon = Icons.thumb_up_alt_rounded;
      iconColor = AppColors.savingsReserve;
      text = 'Día sin gastos confirmado';
    }

    return InkWell(
      key: const Key('habit_card_footer_status'),
      borderRadius: BorderRadius.circular(8),
      onTap: onOpenDetails,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(icon, size: 15, color: iconColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: iconColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'Mis hábitos →',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
