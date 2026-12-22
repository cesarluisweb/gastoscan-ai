import '../finance/periodo_observado.dart';
import 'habito_models.dart';

/// Motor determinista de hábitos financieros y rachas protegidas (`RET-01`).
///
/// Reglas clave:
/// - `cumpliDia` deriva de `gastos.creado_en` (parseado con
///   [PeriodoObservado.parseCreadoEnChronological], incluyendo soft-deletes),
///   confirmaciones `"sin gasto"` vigentes o recuperaciones por puesta al día.
/// - `sinGastoConfirmado` es un hecho separado: exige que no exista ningún
///   gasto activo (`eliminado == false`) con `fecha == día`.
/// - Los *Streak Freezes* no son retroactivos respecto a [freezeActivoDesdeIso]:
///   stock inicial 0, se gana 1 cada 7 días activos seguidos (máx. 2) y no
///   cuentan los días protegidos ni los recuperados para avanzar `0/7`.
class HabitoEngine {
  static const List<int> hitos = [3, 7, 14, 30, 60, 100, 180, 365];
  static const int diasPorFreeze = 7;
  static const int maxFreezes = 2;
  static const int maxDiasPuestaAlDiaPorSemana = 2;
  static const int ventanaPuestaAlDiaDias = 7;

  static HabitoSnapshot evaluar({
    required List<HabitoGastoInput> gastos,
    required List<HabitoDiaRecord> registrosHabito,
    required String freezeActivoDesdeIso,
    DateTime? currentDate,
  }) {
    final rawNow = currentDate ?? DateTime.now();
    final hoy = DateTime(rawNow.year, rawNow.month, rawNow.day);
    final hoyIso = HabitoSnapshot.formatIsoDate(hoy);

    final freezeStart = HabitoSnapshot.parseIsoDate(freezeActivoDesdeIso) ?? hoy;
    final freezeStartIso = HabitoSnapshot.formatIsoDate(freezeStart);

    // 1. Indexar actividad real desde `gastos`
    final Set<String> diasConGastoCreado = {};
    final Set<String> diasConGastoActivoEnFecha = {};
    DateTime? earliestDate;
    DateTime? earliestActiveDate;

    void trackEarliest(DateTime candidate) {
      if (candidate.isAfter(hoy)) return;
      if (earliestDate == null || candidate.isBefore(earliestDate!)) {
        earliestDate = candidate;
      }
    }

    void trackEarliestActive(DateTime candidate) {
      if (candidate.isAfter(hoy)) return;
      if (earliestActiveDate == null || candidate.isBefore(earliestActiveDate!)) {
        earliestActiveDate = candidate;
      }
    }

    for (final g in gastos) {
      // Hecho 1: día en que ocurrió la acción de registro (incluye eliminados)
      final dtCreado = PeriodoObservado.parseCreadoEnChronological(g.creadoEn);
      if (dtCreado != null) {
        final diaCreado = DateTime(dtCreado.year, dtCreado.month, dtCreado.day);
        if (!diaCreado.isAfter(hoy)) {
          diasConGastoCreado.add(HabitoSnapshot.formatIsoDate(diaCreado));
          trackEarliest(diaCreado);
          trackEarliestActive(diaCreado);
        }
      }

      // Hecho 2 (bloqueo/revocación de "Hoy no gasté nada"): solo gastos activos
      if (!g.eliminado) {
        final diaGasto = PeriodoObservado.parseFechaCalendario(g.fecha);
        if (diaGasto != null && !diaGasto.isAfter(hoy)) {
          diasConGastoActivoEnFecha.add(HabitoSnapshot.formatIsoDate(diaGasto));
        }
      }
    }

    // 2. Indexar registros de `habito_dias` (no borrados y no futuros)
    final Map<String, HabitoDiaRecord> habitoPorDia = {};
    for (final rec in registrosHabito) {
      if (rec.isDeleted) continue;
      final diaRec = HabitoSnapshot.parseIsoDate(rec.fecha);
      if (diaRec == null || diaRec.isAfter(hoy)) continue;
      final key = HabitoSnapshot.formatIsoDate(diaRec);
      habitoPorDia[key] = rec;
      trackEarliest(diaRec);
      trackEarliestActive(diaRec);
    }

    // Semana calendario actual (Lunes..Domingo)
    final lunesSemana = DateTime(hoy.year, hoy.month, hoy.day - (hoy.weekday - 1));
    final domingoSemana = DateTime(lunesSemana.year, lunesSemana.month, lunesSemana.day + 6);
    final inicioVentanaRecuperacion = DateTime(hoy.year, hoy.month, hoy.day - ventanaPuestaAlDiaDias);

    trackEarliest(lunesSemana);
    trackEarliest(inicioVentanaRecuperacion);

    final startDay = earliestDate ?? lunesSemana;

    // 3. Evaluar línea temporal día a día (inmune a horario de verano)
    int streak = 0;
    int bestStreak = 0;
    int freezeStock = 0;
    int freezeProgress = 0;

    final Map<String, DiaHabitoEvaluado> evaluadosPorDia = {};

    DateTime cursor = startDay;
    while (!cursor.isAfter(hoy)) {
      final iso = HabitoSnapshot.formatIsoDate(cursor);
      final esHoy = cursor.year == hoy.year && cursor.month == hoy.month && cursor.day == hoy.day;

      final hasCreated = diasConGastoCreado.contains(iso);
      final hasActiveOnDate = diasConGastoActivoEnFecha.contains(iso);
      final rec = habitoPorDia[iso];

      final esRecuperadoConGasto =
          rec != null && rec.isRecovered && rec.recuperadoModo == HabitoDiaRecord.modoGasto;
      final sinGastoEfectivo = rec != null && rec.sinGasto && !hasActiveOnDate;
      final cumpliDia = hasCreated || esRecuperadoConGasto || sinGastoEfectivo;
      final fueRecuperado = rec != null && rec.isRecovered && (esRecuperadoConGasto || sinGastoEfectivo);

      // Solo la actividad ocurrida el mismo día (sin ser solo recuperación) avanza 0/7 hacia freeze.
      final avanzaFreeze = hasCreated || (sinGastoEfectivo && !rec.isRecovered);

      final EstadoDiaHabito estadoDia;

      if (cumpliDia) {
        streak += 1;
        if (streak > bestStreak) {
          bestStreak = streak;
        }
        if (avanzaFreeze && !cursor.isBefore(freezeStart)) {
          if (freezeStock < maxFreezes) {
            freezeProgress += 1;
            if (freezeProgress >= diasPorFreeze) {
              freezeStock += 1;
              freezeProgress = 0;
            }
          }
        }
        estadoDia = (hasCreated || esRecuperadoConGasto)
            ? EstadoDiaHabito.registrado
            : EstadoDiaHabito.sinGasto;
      } else if (esHoy) {
        // Hoy aún está en curso: no consume freeze ni reinicia la racha vigente.
        estadoDia = EstadoDiaHabito.vacio;
      } else if (!cursor.isBefore(freezeStart) && streak > 0 && freezeStock > 0) {
        // Día pasado vacío cubierto automáticamente por un Freeze.
        freezeStock -= 1;
        freezeProgress = 0;
        estadoDia = EstadoDiaHabito.protegido;
      } else {
        streak = 0;
        freezeProgress = 0;
        estadoDia = EstadoDiaHabito.vacio;
      }

      evaluadosPorDia[iso] = DiaHabitoEvaluado(
        fecha: cursor,
        fechaIso: iso,
        estado: estadoDia,
        esHoy: esHoy,
        cumpliDia: cumpliDia,
        sinGastoConfirmado: sinGastoEfectivo,
        tieneGastoActivoEnFecha: hasActiveOnDate,
        tieneGastoCreadoEseDia: hasCreated,
        fueRecuperado: fueRecuperado,
        recuperadoModo: fueRecuperado ? rec.recuperadoModo : null,
      );

      cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    }

    // 4. Contar cuántos días fueron recuperados durante la semana calendario actual (L..D)
    int diasRecuperadosEstaSemana = 0;
    for (final rec in habitoPorDia.values) {
      if (!rec.isRecovered) continue;
      final recDate = HabitoSnapshot.parseIsoDate(rec.recuperadoEn);
      if (recDate == null) continue;
      if (!recDate.isBefore(lunesSemana) && !recDate.isAfter(domingoSemana)) {
        diasRecuperadosEstaSemana += 1;
      }
    }
    final puestaAlDiaDisponible = diasRecuperadosEstaSemana < maxDiasPuestaAlDiaPorSemana;

    // 5. Construir lista de días recuperables (últimos 7 días anteriores a hoy)
    final List<DiaHabitoEvaluado> diasRecuperables = [];
    for (int offset = 1; offset <= ventanaPuestaAlDiaDias; offset++) {
      final candidateDate = DateTime(hoy.year, hoy.month, hoy.day - offset);
      final iso = HabitoSnapshot.formatIsoDate(candidateDate);
      final eval = evaluadosPorDia[iso];
      if (eval == null) continue;
      if (eval.estado == EstadoDiaHabito.vacio || eval.estado == EstadoDiaHabito.protegido) {
        final marked = DiaHabitoEvaluado(
          fecha: eval.fecha,
          fechaIso: eval.fechaIso,
          estado: eval.estado,
          esHoy: false,
          cumpliDia: eval.cumpliDia,
          sinGastoConfirmado: eval.sinGastoConfirmado,
          tieneGastoActivoEnFecha: eval.tieneGastoActivoEnFecha,
          tieneGastoCreadoEseDia: eval.tieneGastoCreadoEseDia,
          fueRecuperado: eval.fueRecuperado,
          recuperadoModo: eval.recuperadoModo,
          esRecuperable: puestaAlDiaDisponible,
        );
        evaluadosPorDia[iso] = marked;
        diasRecuperables.add(marked);
      }
    }

    // 6. Construir historial ascendente (startDay..hoy) y ventana móvil de 7 días (hoy-6..hoy)
    final List<DiaHabitoEvaluado> historial = [];
    DateTime histCursor = startDay;
    while (!histCursor.isAfter(hoy)) {
      final iso = HabitoSnapshot.formatIsoDate(histCursor);
      historial.add(evaluadosPorDia[iso]!);
      histCursor = DateTime(histCursor.year, histCursor.month, histCursor.day + 1);
    }

    final List<DiaHabitoEvaluado> ultimos7Dias = historial.length >= 7
        ? historial.sublist(historial.length - 7)
        : List<DiaHabitoEvaluado>.from(historial);

    final estadoHoy = evaluadosPorDia[hoyIso]!;
    final siguienteHito = calcularSiguienteHito(streak);
    final diasParaSiguienteHito = (siguienteHito - streak).clamp(0, siguienteHito);
    final firstActive = earliestActiveDate;
    final primerDiaActivoIso =
        firstActive != null ? HabitoSnapshot.formatIsoDate(firstActive) : null;

    return HabitoSnapshot(
      hoy: hoy,
      hoyIso: hoyIso,
      rachaActual: streak,
      mejorRacha: bestStreak,
      siguienteHito: siguienteHito,
      diasParaSiguienteHito: diasParaSiguienteHito,
      freezesDisponibles: freezeStock,
      progresoFreezeDias: freezeStock >= maxFreezes ? 0 : freezeProgress,
      freezeActivoDesde: freezeStartIso,
      historial: historial,
      ultimos7Dias: ultimos7Dias,
      primerDiaActivoIso: primerDiaActivoIso,
      estadoHoy: estadoHoy,
      puedeConfirmarSinGastoHoy: !estadoHoy.tieneGastoActivoEnFecha && !estadoHoy.sinGastoConfirmado,
      puestaAlDiaDisponibleEstaSemana: puestaAlDiaDisponible,
      diasRecuperadosEstaSemana: diasRecuperadosEstaSemana,
      diasRecuperables: diasRecuperables,
    );
  }

  /// Devuelve el siguiente hito estrictamente mayor que [rachaActual], o `365` al alcanzar el máximo.
  static int calcularSiguienteHito(int rachaActual) {
    for (final hito in hitos) {
      if (rachaActual < hito) return hito;
    }
    return hitos.last;
  }
}
