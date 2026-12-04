import '../../data/models/gasto_model.dart';

/// Estados posibles de observación temporal para un mes calendario `(anio, mes)`.
enum EstadoPeriodoObservado {
  /// Cobertura continua desde el día 1 del mes.
  normal,

  /// Observación iniciada después del día 1 (usuario nuevo o retorno tras inactividad > 15 días).
  parcial,

  /// Mes pasado sin registros creados dentro del propio mes (p. ej. solo facturas retroactivas).
  sinCobertura,

  /// Sesión autenticada con 0 gastos locales y sin sincronización inicial completada.
  desconocido,

  /// Mes posterior al mes actual.
  futuro,
}

/// Modelo puro e inmutable que separa el mes calendario del período realmente observado.
class PeriodoObservado {
  /// Umbral de UX a partir del cual un inicio tardío (día > 7, más de una semana)
  /// bloquea proyecciones mensuales y solicita confirmación al heredar presupuesto.
  static const int kUmbralDiasArranqueUx = 7;

  /// Brecha máxima en días entre el último registro previo y el primer registro del mes
  /// (o la fecha actual si aún no hay registros) para mantener continuidad desde el día 1.
  static const int kMaxBrechaContinuidadDias = 15;

  /// Días observados mínimos para considerar confiable una métrica de ritmo/promedio.
  /// Equivalente a `dias_transcurridos > 3` de AI-11 Etapa 0 y `diasGraciaInicioMes = 3`.
  static const int kMinDiasMuestraSuficiente = 4;

  /// Cantidad mínima de compras dentro de la ventana observada para mostrar ritmo/promedio.
  static const int kMinComprasMuestraSuficiente = 3;

  static const Duration _venezuelaOffset = Duration(hours: 4);

  static final RegExp _explicitTimezoneRegex = RegExp(
    r'(?:[zZ]|[+-]\d{2}:?\d{2})$',
  );

  final int anio;
  final int mes;
  final EstadoPeriodoObservado estado;
  final DateTime? inicioObservacion;
  final int diasObservados;
  final int diasTotalesMes;
  final int diasRestantesFuturos;
  final int comprasEnVentana;
  final bool esMesActual;
  final bool esMesPasado;
  final bool esMesFuturo;
  final bool tieneGastosActivosPrevios;
  final bool mesSinGastosActivos;

  const PeriodoObservado({
    required this.anio,
    required this.mes,
    required this.estado,
    required this.inicioObservacion,
    required this.diasObservados,
    required this.diasTotalesMes,
    required this.diasRestantesFuturos,
    required this.comprasEnVentana,
    required this.esMesActual,
    required this.esMesPasado,
    required this.esMesFuturo,
    required this.tieneGastosActivosPrevios,
    required this.mesSinGastosActivos,
  });

  bool get esNormal => estado == EstadoPeriodoObservado.normal;
  bool get esMesParcial => estado == EstadoPeriodoObservado.parcial;
  bool get esSinCobertura => estado == EstadoPeriodoObservado.sinCobertura;
  bool get esDesconocido => estado == EstadoPeriodoObservado.desconocido;

  /// Mes parcial iniciado en los primeros 7 días (puede proyectar hacia adelante con muestra suficiente).
  bool get esParcialLeve =>
      esMesParcial &&
      inicioObservacion != null &&
      inicioObservacion!.day <= kUmbralDiasArranqueUx;

  /// Mes parcial iniciado después del día 7 (más de una semana sin observar).
  bool get esParcialFuerte =>
      esMesParcial &&
      inicioObservacion != null &&
      inicioObservacion!.day > kUmbralDiasArranqueUx;

  /// Muestra mínima alcanzada para calcular y exhibir un promedio diario observado confiable.
  bool get tieneMuestraSuficiente =>
      (esNormal || esMesParcial) &&
      diasObservados >= kMinDiasMuestraSuficiente &&
      comprasEnVentana >= kMinComprasMuestraSuficiente;

  /// Precedencia estricta (1 -> 8) de motivos por los que no es confiable proyectar el cierre del mes.
  /// Devuelve `null` únicamente cuando la proyección es confiable.
  String? get motivoSinProyeccion {
    if (esDesconocido) return 'estado_desconocido';
    if (esMesFuturo) return 'mes_futuro';
    if (esSinCobertura) return 'sin_cobertura';
    if (esMesPasado) return 'mes_cerrado';
    if (esParcialFuerte) return 'mes_parcial';
    if (diasRestantesFuturos < 2) return 'cierre_inminente';
    if (diasObservados < kMinDiasMuestraSuficiente) {
      return esNormal ? 'inicio_de_mes' : 'mes_parcial';
    }
    if (comprasEnVentana < kMinComprasMuestraSuficiente) {
      return 'pocos_gastos';
    }
    return null;
  }

  bool get proyeccionConfiable => motivoSinProyeccion == null;

  /// Indica si este mes tiene cobertura completa utilizable como referencia comparativa
  /// para el mes siguiente (evita falsos aumentos contra meses parciales o sin cobertura).
  bool get esComparableComoMesAnterior => esNormal;

  /// Indica si un presupuesto configurado en este mes debe pedirse confirmar en el mes siguiente
  /// en lugar de adoptarse en silencio.
  bool get requiereConfirmacionDeContinuidad {
    if (esParcialFuerte) return true;
    if (esSinCobertura) return true;
    if (!tieneGastosActivosPrevios && mesSinGastosActivos) return true;
    return false;
  }

  /// Filtra los gastos activos que pertenecen a la ventana observada (`fecha >= inicioObservacion`).
  /// En estado `normal`, `inicioObservacion` es el día 1, por lo que incluye todos los gastos del mes.
  /// En estados sin observación (`desconocido`, `futuro`, `sinCobertura`), devuelve lista vacía.
  List<GastoModel> filtrarGastosEnVentana(List<GastoModel> gastosMes) {
    final inicio = inicioObservacion;
    if (inicio == null || (!esNormal && !esMesParcial)) {
      return const [];
    }
    final inicioSoloFecha = DateTime(inicio.year, inicio.month, inicio.day);
    final resultado = <GastoModel>[];
    for (final g in gastosMes) {
      final fechaGasto = parseFechaCalendario(g.fecha);
      if (fechaGasto == null) continue;
      if (fechaGasto.year != anio || fechaGasto.month != mes) continue;
      if (!fechaGasto.isBefore(inicioSoloFecha)) {
        resultado.add(g);
      }
    }
    return resultado;
  }

  /// Suma el total en ventana en la moneda solicitada usando el mismo criterio de lentes de la app.
  double calcularGastoEnVentana(
    List<GastoModel> gastosMes, {
    required String moneda,
    double tasaUsd = 1.0,
    double tasaEur = 0.0,
  }) {
    final enVentana = filtrarGastosEnVentana(gastosMes);
    if (enVentana.isEmpty) return 0.0;
    final norm = moneda.toUpperCase().trim();
    final safeUsdRate = tasaUsd > 0 ? tasaUsd : 1.0;
    final safeEurRate = tasaEur > 0 ? tasaEur : safeUsdRate;

    double total = 0.0;
    for (final g in enVentana) {
      if (norm == 'VES') {
        if (g.moneda == 'VES') {
          total += g.totalOriginalDisplay;
        } else {
          final rate = g.tasaCambio > 0 ? g.tasaCambio : safeUsdRate;
          total += g.totalUsdDisplay * rate;
        }
      } else if (norm == 'USDT') {
        if (g.totalUsdt != null && g.totalUsdt! > 0) {
          total += g.totalUsdtDisplay ?? g.totalUsdDisplay;
        } else {
          total += g.totalUsdDisplay;
        }
      } else if (norm == 'EUR') {
        if (g.totalEur != null && g.totalEur! > 0) {
          total += g.totalEurDisplay ?? g.totalUsdDisplay;
        } else {
          final rate = g.tasaCambio > 0 ? g.tasaCambio : safeUsdRate;
          final ves = g.moneda == 'VES'
              ? g.totalOriginalDisplay
              : g.totalUsdDisplay * rate;
          total += safeEurRate > 0 ? (ves / safeEurRate) : g.totalUsdDisplay;
        }
      } else {
        total += g.totalUsdDisplay;
      }
    }
    return total;
  }

  /// Resuelve una fecha calendario en hora local Venezuela (UTC-4) cuando no se inyecta una fecha local fija.
  static DateTime resolveReferenceDate({DateTime? currentDate}) {
    if (currentDate == null) {
      final vet = DateTime.now().toUtc().subtract(_venezuelaOffset);
      return DateTime(vet.year, vet.month, vet.day);
    }
    if (currentDate.isUtc) {
      final vet = currentDate.subtract(_venezuelaOffset);
      return DateTime(vet.year, vet.month, vet.day);
    }
    return DateTime(currentDate.year, currentDate.month, currentDate.day);
  }

  /// Parsea `creado_en` de forma cronológica tolerando formatos mixtos:
  /// - Timestamps con sufijo `'Z'` u offset explícito (p. ej. panel web `toISOString()`):
  ///   se convierten a reloj calendario de Venezuela (`UTC-4`).
  /// - Timestamps locales naive (Flutter `DateTime.now().toIso8601String()`):
  ///   se preservan exactamente sin desplazar zona horaria.
  static DateTime? parseCreadoEnChronological(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;

    final hasExplicitZone =
        trimmed.contains('T') && _explicitTimezoneRegex.hasMatch(trimmed);
    if (hasExplicitZone || parsed.isUtc) {
      final vet = parsed.toUtc().subtract(_venezuelaOffset);
      return DateTime(
        vet.year,
        vet.month,
        vet.day,
        vet.hour,
        vet.minute,
        vet.second,
        vet.millisecond,
        vet.microsecond,
      );
    }

    return DateTime(
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
      parsed.millisecond,
      parsed.microsecond,
    );
  }

  /// Parsea la fecha de transacción `YYYY-MM-DD` (ignorando hora si existiera).
  static DateTime? parseFechaCalendario(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.length < 10) return null;
    final datePart = trimmed.substring(0, 10);
    final parts = datePart.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    return DateTime(y, m, d);
  }

  /// Devuelve el timestamp cronológicamente más antiguo que cayó dentro de `(anio, mes)`.
  static DateTime? minChronologicalDateInMonth(
    Iterable<String> rawTimestamps,
    int anio,
    int mes,
  ) {
    DateTime? minTs;
    for (final raw in rawTimestamps) {
      final dt = parseCreadoEnChronological(raw);
      if (dt == null) continue;
      if (dt.year != anio || dt.month != mes) continue;
      if (minTs == null || dt.isBefore(minTs)) {
        minTs = dt;
      }
    }
    return minTs;
  }

  /// Devuelve el timestamp cronológicamente más reciente estrictamente anterior al día 1 de `(anio, mes)`.
  static DateTime? maxChronologicalDateBeforeMonth(
    Iterable<String> rawTimestamps,
    int anio,
    int mes,
  ) {
    final startOfMonth = DateTime(anio, mes, 1);
    DateTime? maxTs;
    for (final raw in rawTimestamps) {
      final dt = parseCreadoEnChronological(raw);
      if (dt == null) continue;
      if (!dt.isBefore(startOfMonth)) continue;
      if (maxTs == null || dt.isAfter(maxTs)) {
        maxTs = dt;
      }
    }
    return maxTs;
  }

  /// Calcula la distancia exacta en días calendario entre dos fechas (inmune a horario de verano).
  static int calendarDaysBetween(DateTime earlier, DateTime later) {
    final a = DateTime.utc(earlier.year, earlier.month, earlier.day);
    final b = DateTime.utc(later.year, later.month, later.day);
    return b.difference(a).inDays;
  }

  /// Calcula el [PeriodoObservado] definitivo para `(anio, mes)`.
  static PeriodoObservado calcular({
    required int anio,
    required int mes,
    required List<GastoModel> gastosMes,
    Iterable<String> creadoEnCandidatosMes = const [],
    Iterable<String> creadoEnCandidatosAnteriores = const [],
    bool tieneGastosActivosPrevios = false,
    bool esDesconocido = false,
    DateTime? currentDate,
  }) {
    final hoy = resolveReferenceDate(currentDate: currentDate);
    final diasTotalesMes = DateTime(anio, mes + 1, 0).day;
    final esMesActual = (anio == hoy.year && mes == hoy.month);
    final esMesFuturo =
        (anio > hoy.year) || (anio == hoy.year && mes > hoy.month);
    final esMesPasado =
        (anio < hoy.year) || (anio == hoy.year && mes < hoy.month);

    if (esDesconocido) {
      final diasRestantes = esMesActual
          ? (diasTotalesMes - hoy.day).clamp(0, diasTotalesMes)
          : (esMesFuturo ? diasTotalesMes : 0);
      return PeriodoObservado(
        anio: anio,
        mes: mes,
        estado: EstadoPeriodoObservado.desconocido,
        inicioObservacion: null,
        diasObservados: 0,
        diasTotalesMes: diasTotalesMes,
        diasRestantesFuturos: diasRestantes,
        comprasEnVentana: 0,
        esMesActual: esMesActual,
        esMesPasado: esMesPasado,
        esMesFuturo: esMesFuturo,
        tieneGastosActivosPrevios: tieneGastosActivosPrevios,
        mesSinGastosActivos: gastosMes.isEmpty,
      );
    }

    if (esMesFuturo) {
      return PeriodoObservado(
        anio: anio,
        mes: mes,
        estado: EstadoPeriodoObservado.futuro,
        inicioObservacion: null,
        diasObservados: 0,
        diasTotalesMes: diasTotalesMes,
        diasRestantesFuturos: diasTotalesMes,
        comprasEnVentana: 0,
        esMesActual: false,
        esMesPasado: false,
        esMesFuturo: true,
        tieneGastosActivosPrevios: tieneGastosActivosPrevios,
        mesSinGastosActivos: gastosMes.isEmpty,
      );
    }

    final primerEnMes =
        minChronologicalDateInMonth(creadoEnCandidatosMes, anio, mes);
    final ultimoAnterior =
        maxChronologicalDateBeforeMonth(creadoEnCandidatosAnteriores, anio, mes);

    EstadoPeriodoObservado estado;
    DateTime? inicioObservacion;

    if (primerEnMes != null) {
      final refDate =
          DateTime(primerEnMes.year, primerEnMes.month, primerEnMes.day);
      final brecha = ultimoAnterior != null
          ? calendarDaysBetween(ultimoAnterior, refDate)
          : null;
      if (refDate.day == 1 ||
          (brecha != null && brecha <= kMaxBrechaContinuidadDias)) {
        estado = EstadoPeriodoObservado.normal;
        inicioObservacion = DateTime(anio, mes, 1);
      } else {
        estado = EstadoPeriodoObservado.parcial;
        inicioObservacion = refDate;
      }
    } else if (esMesActual) {
      final refDate = DateTime(hoy.year, hoy.month, hoy.day);
      final brecha = ultimoAnterior != null
          ? calendarDaysBetween(ultimoAnterior, refDate)
          : null;
      if (refDate.day == 1 ||
          (brecha != null && brecha <= kMaxBrechaContinuidadDias)) {
        estado = EstadoPeriodoObservado.normal;
        inicioObservacion = DateTime(anio, mes, 1);
      } else {
        estado = EstadoPeriodoObservado.parcial;
        inicioObservacion = refDate;
      }
    } else {
      // Mes pasado sin registros creados dentro de (anio, mes):
      // - Si hay gastos (p. ej. facturas retroactivas cargadas en meses posteriores) -> sinCobertura.
      // - Si el mes quedó vacío pero un veterano tuvo actividad reciente justo antes del día 1 -> normal
      //   (evita interrumpir herencia de presupuesto de veteranos en meses vacíos).
      final startOfMonth = DateTime(anio, mes, 1);
      final brechaInicio = ultimoAnterior != null
          ? calendarDaysBetween(ultimoAnterior, startOfMonth)
          : null;
      if (gastosMes.isEmpty &&
          brechaInicio != null &&
          brechaInicio <= kMaxBrechaContinuidadDias) {
        estado = EstadoPeriodoObservado.normal;
        inicioObservacion = startOfMonth;
      } else {
        estado = EstadoPeriodoObservado.sinCobertura;
        inicioObservacion = null;
      }
    }

    int diasObservados = 0;
    int diasRestantesFuturos = 0;
    if (estado == EstadoPeriodoObservado.normal ||
        estado == EstadoPeriodoObservado.parcial) {
      final int diaRef = esMesActual ? hoy.day : diasTotalesMes;
      final int startDay = inicioObservacion!.day;
      diasObservados = diaRef >= startDay
          ? (diaRef - startDay + 1).clamp(1, diasTotalesMes)
          : 1;
      diasRestantesFuturos = esMesActual
          ? (diasTotalesMes - hoy.day).clamp(0, diasTotalesMes)
          : 0;
    }

    final preliminar = PeriodoObservado(
      anio: anio,
      mes: mes,
      estado: estado,
      inicioObservacion: inicioObservacion,
      diasObservados: diasObservados,
      diasTotalesMes: diasTotalesMes,
      diasRestantesFuturos: diasRestantesFuturos,
      comprasEnVentana: 0,
      esMesActual: esMesActual,
      esMesPasado: esMesPasado,
      esMesFuturo: false,
      tieneGastosActivosPrevios: tieneGastosActivosPrevios,
      mesSinGastosActivos: gastosMes.isEmpty,
    );

    final comprasVentana = preliminar.filtrarGastosEnVentana(gastosMes).length;

    return PeriodoObservado(
      anio: anio,
      mes: mes,
      estado: estado,
      inicioObservacion: inicioObservacion,
      diasObservados: diasObservados,
      diasTotalesMes: diasTotalesMes,
      diasRestantesFuturos: diasRestantesFuturos,
      comprasEnVentana: comprasVentana,
      esMesActual: esMesActual,
      esMesPasado: esMesPasado,
      esMesFuturo: false,
      tieneGastosActivosPrevios: tieneGastosActivosPrevios,
      mesSinGastosActivos: gastosMes.isEmpty,
    );
  }
}
