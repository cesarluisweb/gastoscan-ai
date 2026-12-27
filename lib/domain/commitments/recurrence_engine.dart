import '../monetary/expense_tuple.dart';
import '../monetary/metodo_liquidacion.dart';
import '../monetary/rate_market.dart';
import '../monetary/rate_quote_input.dart';
import 'commitment_models.dart';

/// Motor puro y determinista de cálculo de ocurrencias recurrentes y proyección
/// multimoneda para `FIN-16` (y puente para `FIN-15` Cashea).
class RecurrenceEngine {
  static const int maxWeeklyCarryOver = 5;

  /// Último día válido del mes `(anio, mes)`, respetando años bisiestos.
  static int lastDayOfMonth(int anio, int mes) {
    return DateTime(anio, mes + 1, 0).day;
  }

  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime? parseIsoDate(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.length < 10) return null;
    final parts = s.substring(0, 10).split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return dt;
  }

  static String _yearMonthPrefix(int anio, int mes) {
    return '${anio.toString().padLeft(4, '0')}-${mes.toString().padLeft(2, '0')}';
  }

  /// Retorna la fecha mínima efectiva desde la cual una plantilla puede emitir
  /// nuevas ocurrencias pendientes (`max(fechaInicio, vigenteDesde)`).
  static String fechaMinimaEmision(GastoFijoModel plantilla) {
    final fInicio = plantilla.fechaInicio.trim();
    final fVigente = plantilla.vigenteDesde.trim();
    if (fVigente.isEmpty) return fInicio;
    if (fInicio.isEmpty) return fVigente;
    return fVigente.compareTo(fInicio) >= 0 ? fVigente : fInicio;
  }

  /// Calcula todas las fechas programadas (`YYYY-MM-DD`) de [plantilla] dentro
  /// del mes `(anio, mes)` respetando `fecha_inicio` y `vigente_desde`.
  static List<String> fechasEnMes(
    GastoFijoModel plantilla,
    int anio,
    int mes,
  ) {
    if (!plantilla.activo || plantilla.esEliminado || plantilla.montoEstimado <= 0) {
      return const [];
    }

    final minDate = fechaMinimaEmision(plantilla);
    final int lastDay = lastDayOfMonth(anio, mes);
    final List<String> fechas = [];

    switch (plantilla.frecuencia) {
      case FrecuenciaCompromiso.mensual:
        final int targetDay = (plantilla.diaMes ?? 1).clamp(1, lastDay);
        final String iso = formatIsoDate(DateTime(anio, mes, targetDay));
        if (minDate.isEmpty || iso.compareTo(minDate) >= 0) {
          fechas.add(iso);
        }
        break;

      case FrecuenciaCompromiso.semanal:
        final int targetWeekday = (plantilla.diaSemana ?? DateTime.monday).clamp(1, 7);
        for (int day = 1; day <= lastDay; day++) {
          final dt = DateTime(anio, mes, day);
          if (dt.weekday == targetWeekday) {
            final iso = formatIsoDate(dt);
            if (minDate.isEmpty || iso.compareTo(minDate) >= 0) {
              fechas.add(iso);
            }
          }
        }
        break;

      case FrecuenciaCompromiso.cada14Dias:
        final anchor = parseIsoDate(plantilla.fechaInicio);
        if (anchor == null) break;
        final monthStart = DateTime(anio, mes, 1);
        final monthEnd = DateTime(anio, mes, lastDay);
        DateTime cursor = anchor;
        if (cursor.isBefore(monthStart)) {
          final diffDays = monthStart.difference(cursor).inDays;
          final steps = (diffDays + 13) ~/ 14;
          cursor = cursor.add(Duration(days: steps * 14));
        }
        while (!cursor.isAfter(monthEnd)) {
          final iso = formatIsoDate(cursor);
          if (minDate.isEmpty || iso.compareTo(minDate) >= 0) {
            fechas.add(iso);
          }
          cursor = cursor.add(const Duration(days: 14));
        }
        break;
    }

    return fechas;
  }

  /// Proyecta un monto pendiente a los 4 lentes usando la misma matemática
  /// determinista de `buildNewExpenseTuple` (`expense_tuple.dart`).
  static ({double usd, double ves, double usdt, double eur}) proyectarMontoEnLentes({
    required int montoCentavos,
    required String moneda,
    required MetodoLiquidacion metodo,
    required String fechaReferencia,
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
  }) {
    if (montoCentavos <= 0) {
      return (usd: 0.0, ves: 0.0, usdt: 0.0, eur: 0.0);
    }

    final String monedaNorm = CommitmentValidation.normalizeMoneda(moneda);
    final MetodoLiquidacion metodoNorm =
        CommitmentValidation.normalizeMetodoForCurrency(monedaNorm, metodo);

    final double safeUsd = isValidMonetaryRate(tasaUsd) ? tasaUsd : 0.0;
    final double safeEur = isValidMonetaryRate(tasaEur) ? tasaEur : safeUsd;
    final double safeUsdt = isValidMonetaryRate(tasaUsdt) ? tasaUsdt : safeUsd;

    if (isValidMonetaryRate(safeUsd) &&
        isValidMonetaryRate(safeEur) &&
        isValidMonetaryRate(safeUsdt)) {
      final String fechaValida = (fechaReferencia.compareTo('2023-01-03') >= 0)
          ? fechaReferencia
          : '2026-01-01';
      final result = buildNewExpenseTuple(
        monedaOriginal: monedaNorm,
        montoOriginalCentavos: montoCentavos,
        metodo: metodoNorm,
        fechaGasto: fechaValida,
        cotizacionUsd: RateQuoteInput(
          mercado: RateMarket.usdOficial,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'commitments:projection_usd',
          valor: safeUsd,
          fechaSolicitada: fechaValida,
          fechaEfectiva: fechaValida,
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
        cotizacionEur: RateQuoteInput(
          mercado: RateMarket.eurOficial,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'commitments:projection_eur',
          valor: safeEur,
          fechaSolicitada: fechaValida,
          fechaEfectiva: fechaValida,
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
        cotizacionUsdt: RateQuoteInput(
          mercado: RateMarket.usdtP2p,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'commitments:projection_usdt',
          valor: safeUsdt,
          fechaSolicitada: fechaValida,
          fechaEfectiva: fechaValida,
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
      );
      if (result is TupleBuildSuccess) {
        final t = result.tuple;
        final double ves = t.monedaPersistida == 'VES'
            ? t.totalOriginalDisplay
            : (t.totalUsdDisplay * t.tasaCambio);
        return (
          usd: t.totalUsdDisplay,
          ves: ves,
          usdt: t.totalUsdtDisplay,
          eur: t.totalEurDisplay,
        );
      }
    }

    // Fallback seguro si el usuario aún no ha descargado tasas válidas (> 1.0)
    final double amt = montoCentavos / 100.0;
    if (monedaNorm == 'VES') {
      return (usd: 0.0, ves: amt, usdt: 0.0, eur: 0.0);
    }
    if (monedaNorm == 'EUR') {
      return (usd: amt, ves: 0.0, usdt: amt, eur: amt);
    }
    return (usd: amt, ves: 0.0, usdt: amt, eur: amt);
  }

  /// Evalúa los compromisos de un mes `(anio, mes)` para alimentar `SummaryCard`,
  /// el banner urgente superior, `AnalysisScreen`, `AiInsightCard` y `CommitmentsScreen`.
  static ResumenCompromisosMes evaluarMes({
    required List<GastoFijoModel> plantillas,
    required List<GastoFijoOcurrenciaModel> ocurrencias,
    required int anio,
    required int mes,
    required DateTime hoy,
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
    List<CompromisoPendiente> compromisosExternos = const [],
  }) {
    final DateTime todayDate = DateTime(hoy.year, hoy.month, hoy.day);
    final String todayIso = formatIsoDate(todayDate);
    final bool esMesActual = anio == todayDate.year && mes == todayDate.month;
    final bool esMesPasado = anio < todayDate.year ||
        (anio == todayDate.year && mes < todayDate.month);

    final String targetPrefix = _yearMonthPrefix(anio, mes);

    // Ocurrencias activas (no eliminadas)
    final Map<String, GastoFijoOcurrenciaModel> activeByKey = {};
    final List<GastoFijoOcurrenciaModel> resueltosMes = [];
    for (final occ in ocurrencias) {
      if (occ.esEliminado) continue;
      activeByKey[occ.clave] = occ;
      if (occ.fechaProgramada.startsWith(targetPrefix)) {
        resueltosMes.add(occ);
      }
    }

    // Regla aprobada: en meses pasados no se altera "Te sobraron" ni se suman pendientes.
    if (esMesPasado) {
      return ResumenCompromisosMes(
        anio: anio,
        mes: mes,
        esMesActual: false,
        esMesPasado: true,
        resueltosMes: resueltosMes,
      );
    }

    // Mes calendario inmediato anterior (solo para arrastre de vencidos en mes actual)
    final DateTime prevMonthDt = DateTime(anio, mes - 1, 1);
    final int prevAnio = prevMonthDt.year;
    final int prevMes = prevMonthDt.month;
    final String prevPrefix = _yearMonthPrefix(prevAnio, prevMes);

    final List<CompromisoPendiente> pendientes = [];

    for (final plantilla in plantillas) {
      if (!plantilla.activo || plantilla.esEliminado || plantilla.montoEstimado <= 0) {
        continue;
      }

      // 1. Arrastre de vencidos del mes calendario inmediato anterior (solo si es mes actual)
      if (esMesActual) {
        final bool prevCoveredMonthly = plantilla.frecuencia == FrecuenciaCompromiso.mensual &&
            _tieneOcurrenciaActivaEnMes(activeByKey.values, plantilla.uuid, prevPrefix);

        if (!prevCoveredMonthly) {
          final prevFechas = fechasEnMes(plantilla, prevAnio, prevMes);
          int carriedCount = 0;
          for (final fecha in prevFechas) {
            if (plantilla.frecuencia == FrecuenciaCompromiso.semanal &&
                carriedCount >= maxWeeklyCarryOver) {
              break;
            }
            final clave = CommitmentValidation.buildOccurrenceKey(plantilla.uuid, fecha);
            if (activeByKey.containsKey(clave)) continue;

            pendientes.add(_buildPendiente(
              plantilla: plantilla,
              clave: clave,
              fechaProgramada: fecha,
              todayDate: todayDate,
              todayIso: todayIso,
              tasaUsd: tasaUsd,
              tasaEur: tasaEur,
              tasaUsdt: tasaUsdt,
            ));
            carriedCount++;
          }
        }
      }

      // 2. Ocurrencias del mes consultado
      final bool currentCoveredMonthly = plantilla.frecuencia == FrecuenciaCompromiso.mensual &&
          _tieneOcurrenciaActivaEnMes(activeByKey.values, plantilla.uuid, targetPrefix);

      if (!currentCoveredMonthly) {
        final fechasMes = fechasEnMes(plantilla, anio, mes);
        for (final fecha in fechasMes) {
          final clave = CommitmentValidation.buildOccurrenceKey(plantilla.uuid, fecha);
          if (activeByKey.containsKey(clave)) continue;

          pendientes.add(_buildPendiente(
            plantilla: plantilla,
            clave: clave,
            fechaProgramada: fecha,
            todayDate: todayDate,
            todayIso: todayIso,
            tasaUsd: tasaUsd,
            tasaEur: tasaEur,
            tasaUsdt: tasaUsdt,
          ));
        }
      }
    }

    // Integrar compromisos externos (puente directo para futuras cuotas Cashea FIN-15)
    pendientes.addAll(compromisosExternos);

    // Orden: vencidos primero, luego por fecha ascendente, luego alfabético
    pendientes.sort((a, b) {
      if (a.esVencido != b.esVencido) {
        return a.esVencido ? -1 : 1;
      }
      final cmpDate = a.fechaProgramada.compareTo(b.fechaProgramada);
      if (cmpDate != 0) return cmpDate;
      return a.comercio.toLowerCase().compareTo(b.comercio.toLowerCase());
    });

    double sumUsd = 0.0;
    double sumVes = 0.0;
    double sumUsdt = 0.0;
    double sumEur = 0.0;
    final List<CompromisoPendiente> urgentes = [];

    for (final p in pendientes) {
      sumUsd += p.montoUsd;
      sumVes += p.montoVes;
      sumUsdt += p.montoUsdt;
      sumEur += p.montoEur;
      if (esMesActual && (p.esVencido || p.diasRestantes <= 1)) {
        urgentes.add(p);
      }
    }

    return ResumenCompromisosMes(
      anio: anio,
      mes: mes,
      esMesActual: esMesActual,
      esMesPasado: false,
      pendientes: pendientes,
      urgentes: urgentes,
      resueltosMes: resueltosMes,
      totalPendienteUsd: sumUsd,
      totalPendienteVes: sumVes,
      totalPendienteUsdt: sumUsdt,
      totalPendienteEur: sumEur,
    );
  }

  /// Devuelve la próxima fecha pendiente (`>= hoy`) de [plantilla] para agendar
  /// únicamente la siguiente notificación en `NotificationService`.
  static String? proximaOcurrenciaParaRecordatorio(
    GastoFijoModel plantilla,
    List<GastoFijoOcurrenciaModel> ocurrencias,
    DateTime hoy,
  ) {
    if (!plantilla.activo ||
        plantilla.esEliminado ||
        !plantilla.recordatorioActivo ||
        plantilla.montoEstimado <= 0) {
      return null;
    }

    final DateTime todayDate = DateTime(hoy.year, hoy.month, hoy.day);
    final String todayIso = formatIsoDate(todayDate);

    final Map<String, GastoFijoOcurrenciaModel> activeByKey = {};
    for (final occ in ocurrencias) {
      if (!occ.esEliminado && occ.plantillaUuid == plantilla.uuid) {
        activeByKey[occ.clave] = occ;
      }
    }

    // Buscar en mes actual y mes siguiente
    for (int monthOffset = 0; monthOffset <= 1; monthOffset++) {
      final target = DateTime(todayDate.year, todayDate.month + monthOffset, 1);
      final prefix = _yearMonthPrefix(target.year, target.month);
      if (plantilla.frecuencia == FrecuenciaCompromiso.mensual &&
          _tieneOcurrenciaActivaEnMes(activeByKey.values, plantilla.uuid, prefix)) {
        continue;
      }
      final fechas = fechasEnMes(plantilla, target.year, target.month);
      for (final fecha in fechas) {
        if (fecha.compareTo(todayIso) < 0) continue;
        final clave = CommitmentValidation.buildOccurrenceKey(plantilla.uuid, fecha);
        if (!activeByKey.containsKey(clave)) {
          return fecha;
        }
      }
    }

    return null;
  }

  static bool _tieneOcurrenciaActivaEnMes(
    Iterable<GastoFijoOcurrenciaModel> ocurrenciasActivas,
    String plantillaUuid,
    String yearMonthPrefix,
  ) {
    for (final occ in ocurrenciasActivas) {
      if (occ.plantillaUuid == plantillaUuid &&
          !occ.esEliminado &&
          occ.fechaProgramada.startsWith(yearMonthPrefix)) {
        return true;
      }
    }
    return false;
  }

  static CompromisoPendiente _buildPendiente({
    required GastoFijoModel plantilla,
    required String clave,
    required String fechaProgramada,
    required DateTime todayDate,
    required String todayIso,
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
  }) {
    final dt = parseIsoDate(fechaProgramada) ?? todayDate;
    final int diasRestantes = dt.difference(todayDate).inDays;
    final bool esVencido = diasRestantes < 0;

    final proj = proyectarMontoEnLentes(
      montoCentavos: plantilla.montoEstimado,
      moneda: plantilla.moneda,
      metodo: plantilla.metodoLiquidacion,
      fechaReferencia: todayIso,
      tasaUsd: tasaUsd,
      tasaEur: tasaEur,
      tasaUsdt: tasaUsdt,
    );

    return CompromisoPendiente(
      clave: clave,
      origen: OrigenCompromiso.gastoFijo,
      plantillaUuid: plantilla.uuid,
      comercio: plantilla.comercio,
      categoria: plantilla.categoria,
      montoCentavos: plantilla.montoEstimado,
      moneda: plantilla.moneda,
      metodoLiquidacion: plantilla.metodoLiquidacion,
      fechaProgramada: fechaProgramada,
      esVencido: esVencido,
      diasRestantes: diasRestantes,
      permiteOmitir: true,
      subtituloOrigen: plantilla.subtituloFrecuencia,
      frecuencia: plantilla.frecuencia,
      montoUsd: proj.usd,
      montoVes: proj.ves,
      montoUsdt: proj.usdt,
      montoEur: proj.eur,
    );
  }
}
