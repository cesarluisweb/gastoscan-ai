import '../finance/periodo_observado.dart';

/// Estados visibles de un día en la tira móvil de 7 días y el historial.
///
/// Solo existen 4 estados reales (sin celdas futuras):
/// [registrado], [sinGasto], [protegido] y [vacio].
enum EstadoDiaHabito {
  registrado,
  sinGasto,
  protegido,
  vacio,
}

/// Proyección mínima de un registro de `gastos` para alimentar al motor puro.
class HabitoGastoInput {
  final String fecha;
  final String creadoEn;
  final bool eliminado;

  const HabitoGastoInput({
    required this.fecha,
    required this.creadoEn,
    this.eliminado = false,
  });
}

/// Registro persistido en SQLite (`habito_dias`) y Firestore (`/users/{uid}/habitos/{fecha}`).
class HabitoDiaRecord {
  static const String modoGasto = 'gasto';
  static const String modoSinGasto = 'sin_gasto';

  final String fecha;
  final bool sinGasto;
  final String? recuperadoModo;
  final String? recuperadoEn;
  final String? gastoUuid;
  final String creadoEn;
  final String actualizadoEn;
  final String? eliminadoEn;
  final int synced;

  const HabitoDiaRecord({
    required this.fecha,
    required this.sinGasto,
    this.recuperadoModo,
    this.recuperadoEn,
    this.gastoUuid,
    required this.creadoEn,
    required this.actualizadoEn,
    this.eliminadoEn,
    this.synced = 0,
  });

  bool get isDeleted => eliminadoEn != null && eliminadoEn!.isNotEmpty;
  bool get isRecovered => recuperadoEn != null && recuperadoEn!.isNotEmpty;

  HabitoDiaRecord copyWith({
    String? fecha,
    bool? sinGasto,
    String? recuperadoModo,
    bool clearRecuperadoModo = false,
    String? recuperadoEn,
    bool clearRecuperadoEn = false,
    String? gastoUuid,
    bool clearGastoUuid = false,
    String? creadoEn,
    String? actualizadoEn,
    String? eliminadoEn,
    bool clearEliminadoEn = false,
    int? synced,
  }) {
    return HabitoDiaRecord(
      fecha: fecha ?? this.fecha,
      sinGasto: sinGasto ?? this.sinGasto,
      recuperadoModo: clearRecuperadoModo ? null : (recuperadoModo ?? this.recuperadoModo),
      recuperadoEn: clearRecuperadoEn ? null : (recuperadoEn ?? this.recuperadoEn),
      gastoUuid: clearGastoUuid ? null : (gastoUuid ?? this.gastoUuid),
      creadoEn: creadoEn ?? this.creadoEn,
      actualizadoEn: actualizadoEn ?? this.actualizadoEn,
      eliminadoEn: clearEliminadoEn ? null : (eliminadoEn ?? this.eliminadoEn),
      synced: synced ?? this.synced,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'fecha': fecha,
      'sin_gasto': sinGasto ? 1 : 0,
      'recuperado_modo': recuperadoModo,
      'recuperado_en': recuperadoEn,
      'gasto_uuid': gastoUuid,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
      'synced': synced,
    };
  }

  factory HabitoDiaRecord.fromMap(Map<String, dynamic> map) {
    final rawSinGasto = map['sin_gasto'];
    final bool sinGastoVal = rawSinGasto == 1 || rawSinGasto == true;
    final rawSynced = map['synced'];
    final int syncedVal = rawSynced is int ? rawSynced : (rawSynced == true ? 1 : 0);
    return HabitoDiaRecord(
      fecha: (map['fecha'] as String?)?.trim() ?? '',
      sinGasto: sinGastoVal,
      recuperadoModo: _nonEmptyStringOrNull(map['recuperado_modo']),
      recuperadoEn: _nonEmptyStringOrNull(map['recuperado_en']),
      gastoUuid: _nonEmptyStringOrNull(map['gasto_uuid']),
      creadoEn: (map['creado_en'] as String?)?.trim() ?? '',
      actualizadoEn: (map['actualizado_en'] as String?)?.trim() ?? '',
      eliminadoEn: _nonEmptyStringOrNull(map['eliminado_en']),
      synced: syncedVal,
    );
  }

  Map<String, dynamic> toFirestorePayload() {
    return {
      'fecha': fecha,
      'sin_gasto': sinGasto,
      'recuperado_modo': recuperadoModo,
      'recuperado_en': recuperadoEn,
      'gasto_uuid': gastoUuid,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
    };
  }

  factory HabitoDiaRecord.fromFirestore(String docId, Map<String, dynamic> data) {
    final rawSinGasto = data['sin_gasto'];
    final bool sinGastoVal = rawSinGasto == true || rawSinGasto == 1;
    final String fechaVal = _nonEmptyStringOrNull(data['fecha']) ?? docId;
    final String creadoVal = _nonEmptyStringOrNull(data['creado_en']) ??
        _nonEmptyStringOrNull(data['actualizado_en']) ??
        '${fechaVal}T00:00:00.000';
    final String actualizadoVal = _nonEmptyStringOrNull(data['actualizado_en']) ?? creadoVal;

    return HabitoDiaRecord(
      fecha: fechaVal,
      sinGasto: sinGastoVal,
      recuperadoModo: _nonEmptyStringOrNull(data['recuperado_modo']),
      recuperadoEn: _nonEmptyStringOrNull(data['recuperado_en']),
      gastoUuid: _nonEmptyStringOrNull(data['gasto_uuid']),
      creadoEn: creadoVal,
      actualizadoEn: actualizadoVal,
      eliminadoEn: _nonEmptyStringOrNull(data['eliminado_en']),
      synced: 1,
    );
  }

  static String? _nonEmptyStringOrNull(dynamic value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Estado evaluado de un día calendario específico.
class DiaHabitoEvaluado {
  final DateTime fecha;
  final String fechaIso;
  final EstadoDiaHabito estado;
  final bool esHoy;
  final bool cumpliDia;
  final bool sinGastoConfirmado;
  final bool tieneGastoActivoEnFecha;
  final bool tieneGastoCreadoEseDia;
  final bool fueRecuperado;
  final String? recuperadoModo;
  final bool esRecuperable;

  const DiaHabitoEvaluado({
    required this.fecha,
    required this.fechaIso,
    required this.estado,
    required this.esHoy,
    required this.cumpliDia,
    required this.sinGastoConfirmado,
    required this.tieneGastoActivoEnFecha,
    required this.tieneGastoCreadoEseDia,
    required this.fueRecuperado,
    this.recuperadoModo,
    this.esRecuperable = false,
  });
}

/// Fotografía inmutable del estado de hábitos lista para la interfaz.
class HabitoSnapshot {
  final DateTime hoy;
  final String hoyIso;
  final int rachaActual;
  final int mejorRacha;
  final int siguienteHito;
  final int diasParaSiguienteHito;
  final int freezesDisponibles;
  final int progresoFreezeDias;
  final String freezeActivoDesde;
  final List<DiaHabitoEvaluado> historial;
  final List<DiaHabitoEvaluado> ultimos7Dias;
  final String? primerDiaActivoIso;
  final DiaHabitoEvaluado estadoHoy;
  final bool puedeConfirmarSinGastoHoy;
  final bool puestaAlDiaDisponibleEstaSemana;
  final int diasRecuperadosEstaSemana;
  final List<DiaHabitoEvaluado> diasRecuperables;

  const HabitoSnapshot({
    required this.hoy,
    required this.hoyIso,
    required this.rachaActual,
    required this.mejorRacha,
    required this.siguienteHito,
    required this.diasParaSiguienteHito,
    required this.freezesDisponibles,
    required this.progresoFreezeDias,
    required this.freezeActivoDesde,
    required this.historial,
    required this.ultimos7Dias,
    required this.primerDiaActivoIso,
    required this.estadoHoy,
    required this.puedeConfirmarSinGastoHoy,
    required this.puestaAlDiaDisponibleEstaSemana,
    required this.diasRecuperadosEstaSemana,
    required this.diasRecuperables,
  });

  /// Formatea un [DateTime] a clave calendario `YYYY-MM-DD`.
  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parsea una clave `YYYY-MM-DD` de forma segura.
  static DateTime? parseIsoDate(String? raw) {
    return PeriodoObservado.parseFechaCalendario(raw);
  }
}
