import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../domain/habitos/habito_engine.dart';
import '../../domain/habitos/habito_models.dart';
import '../../providers/habitos_provider.dart';

/// Hoja inferior "Mis hábitos" (`RET-01`, Entrega 1).
///
/// Sigue el patrón shrink-wrapped edge-to-edge de `DESIGN.md` §4.11:
/// fondo transparente en la ruta, `Material` con esquinas superiores de 24 dp,
/// barrita superior de 40×4 sin botón `X`, `SafeArea(top: false)` y scroll interno.
class HabitsDetailSheet extends StatefulWidget {
  final HabitosProvider habitosProvider;
  final Future<void> Function(DiaHabitoEvaluado dia) onRecoverWithExpense;
  final void Function(String message)? onFeedbackMessage;

  const HabitsDetailSheet({
    super.key,
    required this.habitosProvider,
    required this.onRecoverWithExpense,
    this.onFeedbackMessage,
  });

  static Future<void> show(
    BuildContext context, {
    required HabitosProvider habitosProvider,
    required Future<void> Function(DiaHabitoEvaluado dia) onRecoverWithExpense,
    void Function(String message)? onFeedbackMessage,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return HabitsDetailSheet(
          habitosProvider: habitosProvider,
          onRecoverWithExpense: onRecoverWithExpense,
          onFeedbackMessage: onFeedbackMessage,
        );
      },
    );
  }

  static const List<String> _dayShortNames = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  static const List<String> _monthShortNames = [
    'ene',
    'feb',
    'mar',
    'abr',
    'may',
    'jun',
    'jul',
    'ago',
    'sep',
    'oct',
    'nov',
    'dic',
  ];

  static String formatDayLabel(DateTime date, {bool esHoy = false}) {
    final dow = _dayShortNames[(date.weekday - 1).clamp(0, 6)];
    final mon = _monthShortNames[(date.month - 1).clamp(0, 11)];
    final base = '$dow ${date.day} $mon';
    return esHoy ? '$base (Hoy)' : base;
  }

  static String formatRangeLabel(DateTime firstDay, DateTime lastDay) {
    final firstMon = _monthShortNames[(firstDay.month - 1).clamp(0, 11)];
    final lastMon = _monthShortNames[(lastDay.month - 1).clamp(0, 11)];
    if (firstDay.month == lastDay.month && firstDay.year == lastDay.year) {
      return '${firstDay.day}–${lastDay.day} $lastMon';
    }
    return '${firstDay.day} $firstMon – ${lastDay.day} $lastMon';
  }

  @override
  State<HabitsDetailSheet> createState() => _HabitsDetailSheetState();
}

class _HabitsDetailSheetState extends State<HabitsDetailSheet> {
  int _offsetDias = 0;
  String? _offsetHoyIso;

  Future<void> _confirmarRecuperacionSinGasto(DiaHabitoEvaluado dia) async {
    final label = HabitsDetailSheet.formatDayLabel(dia.fecha);
    final esProtegido = dia.estado == EstadoDiaHabito.protegido;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) {
        return AlertDialog(
          key: const Key('dialog_confirm_recuperar_sin_gasto'),
          backgroundColor: AppColors.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            '¿Confirmas sin gasto el $label?',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            esProtegido
                ? 'Al recuperar este día con puesta al día, tu Freeze vuelve al stock disponible.'
                : 'Este día quedará completado mediante tu puesta al día semanal.',
            style: const TextStyle(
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
    final ok = await widget.habitosProvider.registrarRecuperacionSinGasto(dia.fechaIso);
    if (!ok) return;
    widget.onFeedbackMessage?.call(
      esProtegido
          ? '$label recuperado · Se devolvió 1 Freeze'
          : '$label completado con puesta al día',
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxSheetHeight = mq.size.height * 0.78;

    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Material(
        key: const Key('sheet_surface_habitos'),
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxSheetHeight),
            child: AnimatedBuilder(
              animation: widget.habitosProvider,
              builder: (builderContext, _) {
                final snapshot = widget.habitosProvider.snapshot;
                if (snapshot == null) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: CircularProgressIndicator(color: AppColors.primaryDark),
                    ),
                  );
                }

                // Lectura pura: si cambió el día mientras la hoja estaba abierta, el offset vuelve a 0
                final int effectiveOffset = _offsetHoyIso == snapshot.hoyIso ? _offsetDias : 0;

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Barrita superior centrada 40×4 (DESIGN.md §4.11)
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 8),
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildHeader(snapshot),
                            const SizedBox(height: 14),
                            if (snapshot.estadoHoy.tieneGastoCreadoEseDia &&
                                snapshot.estadoHoy.sinGastoConfirmado &&
                                !snapshot.estadoHoy.tieneGastoActivoEnFecha) ...[
                              _buildDualFactBanner(),
                              const SizedBox(height: 14),
                            ],
                            _buildFreezeSection(snapshot),
                            const SizedBox(height: 16),
                            _buildCatchupSection(snapshot),
                            const SizedBox(height: 16),
                            _buildHistorySection(snapshot, effectiveOffset),
                            const SizedBox(height: 14),
                            _buildBackupNote(),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              child: TextButton(
                                key: const Key('btn_cerrar_mis_habitos'),
                                style: TextButton.styleFrom(
                                  backgroundColor: AppColors.cardLighter,
                                  foregroundColor: AppColors.textPrimary,
                                  minimumSize: const Size(double.infinity, 46),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => Navigator.pop(builderContext),
                                child: const Text(
                                  'Cerrar',
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(HabitoSnapshot snapshot) {
    final streak = snapshot.rachaActual;
    final streakLabel = streak == 1 ? '1 día' : '$streak días';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Mis hábitos',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Constancia diaria · Siguiente hito: ${snapshot.siguienteHito} días',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.primaryDark),
          ),
          child: Text(
            streakLabel,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDualFactBanner() {
    return Container(
      key: const Key('sheet_dual_sin_gasto_banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.thumb_up_alt_rounded, size: 17, color: AppColors.savingsReserve),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sin gastos hoy',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.savingsReserve,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Hoy cumpliste registrando un gasto de otra fecha y además confirmaste cero gastos hoy.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.savingsReserve,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFreezeSection(HabitoSnapshot snapshot) {
    final freezes = snapshot.freezesDisponibles;
    final stockFull = freezes >= HabitoEngine.maxFreezes;
    final progressRatio = stockFull
        ? 1.0
        : (snapshot.progresoFreezeDias / HabitoEngine.diasPorFreeze).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: const Icon(Icons.shield_outlined, size: 18, color: Color(0xFF1D4ED8)),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Protección de racha (Freeze)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      'Se gana cada 7 días activos · Máximo 2',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$freezes/${HabitoEngine.maxFreezes}',
                key: const Key('sheet_freeze_stock'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1D4ED8),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Progreso al próximo Freeze',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF4B5563)),
                ),
              ),
              Text(
                stockFull
                    ? 'Stock completo'
                    : '${snapshot.progresoFreezeDias}/${HabitoEngine.diasPorFreeze} días',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progressRatio,
              minHeight: 6,
              backgroundColor: AppColors.trackNeutral,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.info),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatchupSection(HabitoSnapshot snapshot) {
    final remainingSlots =
        (HabitoEngine.maxDiasPuestaAlDiaPorSemana - snapshot.diasRecuperadosEstaSemana)
            .clamp(0, HabitoEngine.maxDiasPuestaAlDiaPorSemana);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.history_rounded, size: 17, color: AppColors.textPrimary),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'Puesta al día semanal',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!snapshot.puestaAlDiaDisponibleEstaSemana)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardLighter,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Ya usaste tu puesta al día de esta semana. Vuelve a estar disponible el próximo lunes.',
              style: TextStyle(fontSize: 12, color: Color(0xFF4B5563), height: 1.35),
            ),
          )
        else if (snapshot.diasRecuperables.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardLighter,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'No tienes días pendientes ni protegidos esta semana. ¡Vas al día!',
              style: TextStyle(fontSize: 12, color: Color(0xFF4B5563), height: 1.35),
            ),
          )
        else ...[
          Text(
            'Puedes completar hasta $remainingSlots ${remainingSlots == 1 ? 'día' : 'días'} de los últimos 7 registrando un gasto olvidado o confirmando sin gasto. No suma al avance del Freeze.',
            style: const TextStyle(fontSize: 12, color: Color(0xFF4B5563), height: 1.35),
          ),
          const SizedBox(height: 10),
          ...snapshot.diasRecuperables.map((dia) {
            final esProtegido = dia.estado == EstadoDiaHabito.protegido;
            return Container(
              key: Key('catchup_day_${dia.fechaIso}'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.card,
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
                          HabitsDetailSheet.formatDayLabel(dia.fecha),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: esProtegido ? const Color(0xFFEFF6FF) : AppColors.cardLighter,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              esProtegido ? 'Protegido · devuelve 1 Freeze' : 'Vacío',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: esProtegido ? const Color(0xFF1D4ED8) : const Color(0xFF4B5563),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          key: Key('btn_catchup_gasto_${dia.fechaIso}'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: const BorderSide(color: AppColors.primaryDark),
                            ),
                          ),
                          onPressed: () {
                            Navigator.pop(context);
                            widget.onRecoverWithExpense(dia);
                          },
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Registrar gasto',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          key: Key('btn_catchup_sin_gasto_${dia.fechaIso}'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.textPrimary,
                            side: const BorderSide(color: AppColors.border),
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: () => _confirmarRecuperacionSinGasto(dia),
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'No gasté ese día',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildHistorySection(HabitoSnapshot snapshot, int effectiveOffset) {
    final hist = snapshot.historial;
    if (hist.isEmpty) return const SizedBox.shrink();

    final int maxOffset = (hist.length - 1).clamp(0, hist.length - 1);
    final int clampedOffset = effectiveOffset.clamp(0, maxOffset);
    final int endIdx = (hist.length - 1 - clampedOffset).clamp(0, hist.length - 1);
    final int startIdx = (endIdx - 6).clamp(0, endIdx);
    final List<DiaHabitoEvaluado> windowAsc = hist.sublist(startIdx, endIdx + 1);
    final List<DiaHabitoEvaluado> windowDesc = windowAsc.reversed.toList();

    // Botón ‹ solo habilitado cuando existe actividad real anterior al inicio de la ventana visible
    int firstActiveIdx = hist.length;
    final firstActiveIso = snapshot.primerDiaActivoIso;
    if (firstActiveIso != null) {
      final idx = hist.indexWhere((d) => d.fechaIso == firstActiveIso);
      if (idx != -1) {
        firstActiveIdx = idx;
      }
    }
    final bool canGoBack = startIdx > firstActiveIdx;
    final bool canGoForward = clampedOffset > 0;

    final String rangeLabel = clampedOffset == 0
        ? 'Últimos 7 días'
        : HabitsDetailSheet.formatRangeLabel(windowAsc.first.fecha, windowAsc.last.fecha);

    final bool canRevokeToday = clampedOffset == 0 &&
        snapshot.estadoHoy.sinGastoConfirmado &&
        !snapshot.estadoHoy.tieneGastoActivoEnFecha;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.history_rounded, size: 17, color: AppColors.textPrimary),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Historial',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            if (clampedOffset > 0) ...[
              const SizedBox(width: 8),
              InkWell(
                key: const Key('btn_volver_a_hoy'),
                borderRadius: BorderRadius.circular(999),
                onTap: () => setState(() {
                  _offsetHoyIso = snapshot.hoyIso;
                  _offsetDias = 0;
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.primaryDark),
                  ),
                  child: const Text(
                    'Volver a hoy',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        // Navegador ‹ Últimos 7 días ›
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              IconButton(
                key: const Key('btn_historial_anterior'),
                tooltip: '7 días anteriores',
                onPressed: canGoBack
                    ? () => setState(() {
                          _offsetHoyIso = snapshot.hoyIso;
                          _offsetDias = clampedOffset + 7;
                        })
                    : null,
                icon: Icon(
                  Icons.chevron_left_rounded,
                  size: 20,
                  color: canGoBack ? AppColors.textPrimary : AppColors.textMuted,
                ),
                constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                padding: EdgeInsets.zero,
              ),
              Expanded(
                child: Text(
                  rangeLabel,
                  key: const Key('historial_rango_label'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                key: const Key('btn_historial_siguiente'),
                tooltip: '7 días siguientes',
                onPressed: canGoForward
                    ? () => setState(() {
                          _offsetHoyIso = snapshot.hoyIso;
                          _offsetDias = (clampedOffset - 7).clamp(0, maxOffset);
                        })
                    : null,
                icon: Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: canGoForward ? AppColors.textPrimary : AppColors.textMuted,
                ),
                constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              for (int i = 0; i < windowDesc.length; i++) ...[
                _buildWeekRow(windowDesc[i]),
                if (i < windowDesc.length - 1)
                  const Divider(height: 1, thickness: 1, color: AppColors.divider),
              ],
            ],
          ),
        ),
        if (canRevokeToday) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: InkWell(
              key: const Key('btn_quitar_sin_gasto_hoy'),
              borderRadius: BorderRadius.circular(6),
              onTap: () async {
                final ok = await widget.habitosProvider.revocarSinGastoHoy();
                if (ok) {
                  widget.onFeedbackMessage?.call('Confirmación de hoy retirada');
                }
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  'Quitar confirmación de hoy',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWeekRow(DiaHabitoEvaluado dia) {
    final String label;
    final Color bg;
    final Color fg;

    switch (dia.estado) {
      case EstadoDiaHabito.registrado:
        label = 'Registrado';
        bg = AppColors.primaryLight;
        fg = AppColors.textPrimary;
        break;
      case EstadoDiaHabito.sinGasto:
        label = 'Sin gasto';
        bg = const Color(0xFFECFDF5);
        fg = AppColors.savingsReserve;
        break;
      case EstadoDiaHabito.protegido:
        label = 'Protegido (Freeze)';
        bg = const Color(0xFFEFF6FF);
        fg = const Color(0xFF1D4ED8);
        break;
      case EstadoDiaHabito.vacio:
        label = dia.esHoy ? 'En curso' : 'Vacío';
        bg = AppColors.cardLighter;
        fg = const Color(0xFF4B5563);
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Text(
              HabitsDetailSheet.formatDayLabel(dia.fecha, esHoy: dia.esHoy),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: dia.esHoy ? FontWeight.w700 : FontWeight.w500,
                color: dia.esHoy ? AppColors.textPrimary : const Color(0xFF374151),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (dia.fueRecuperado) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.cardLighter,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.border),
              ),
              child: const Text(
                'Recuperado',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF4B5563),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupNote() {
    final isSignedIn = widget.habitosProvider.isSignedInAccount;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isSignedIn ? Icons.cloud_done_outlined : Icons.smartphone_outlined,
            size: 17,
            color: isSignedIn ? AppColors.savingsReserve : AppColors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isSignedIn
                  ? 'Respaldado en tu cuenta de Google. Tu racha, días sin gasto y Freezes sobreviven al cambiar de teléfono.'
                  : 'Guardado en este dispositivo. Vincula tu cuenta de Google en Más para conservar tu racha si cambias de teléfono.',
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF4B5563),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
