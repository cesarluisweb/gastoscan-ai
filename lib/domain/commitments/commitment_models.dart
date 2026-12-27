import '../../core/constants/app_constants.dart';
import '../../data/models/gasto_model.dart';
import '../monetary/metodo_liquidacion.dart';

const Object _commitmentUnset = Object();

/// Frecuencia de recurrencia soportada por el motor de compromisos.
///
/// En v1 de `FIN-16` la interfaz expone [mensual] y [semanal].
/// [cada14Dias] queda soportada en el motor para `FIN-15` (Cashea).
enum FrecuenciaCompromiso {
  mensual,
  semanal,
  cada14Dias;

  String toCode() {
    switch (this) {
      case FrecuenciaCompromiso.mensual:
        return 'MENSUAL';
      case FrecuenciaCompromiso.semanal:
        return 'SEMANAL';
      case FrecuenciaCompromiso.cada14Dias:
        return 'CADA_14_DIAS';
    }
  }

  static FrecuenciaCompromiso fromCode(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'SEMANAL':
        return FrecuenciaCompromiso.semanal;
      case 'CADA_14_DIAS':
        return FrecuenciaCompromiso.cada14Dias;
      case 'MENSUAL':
      default:
        return FrecuenciaCompromiso.mensual;
    }
  }
}

/// Estado persistido de una ocurrencia de gasto fijo.
/// La ausencia de fila activa en `gastos_fijos_ocurrencias` significa pendiente.
enum EstadoOcurrencia {
  pagado,
  omitido;

  String toCode() {
    switch (this) {
      case EstadoOcurrencia.pagado:
        return 'PAGADO';
      case EstadoOcurrencia.omitido:
        return 'OMITIDO';
    }
  }

  static EstadoOcurrencia? fromCode(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'PAGADO':
        return EstadoOcurrencia.pagado;
      case 'OMITIDO':
        return EstadoOcurrencia.omitido;
      default:
        return null;
    }
  }
}

/// Origen del compromiso en el motor compartido (`FIN-16` hoy, `FIN-15` Cashea mañana).
enum OrigenCompromiso {
  gastoFijo,
  cuotaCashea,
}

/// Reglas deterministas de validación y claves para gastos fijos y compromisos.
class CommitmentValidation {
  static const List<String> canonicalCurrencies = ['USD', 'VES', 'USDT', 'EUR'];

  static String metodoToCode(MetodoLiquidacion metodo) {
    switch (metodo) {
      case MetodoLiquidacion.divisa:
        return 'DIVISA';
      case MetodoLiquidacion.bsBcv:
        return 'BS_BCV';
      case MetodoLiquidacion.bsUsdt:
        return 'BS_USDT';
    }
  }

  static MetodoLiquidacion metodoFromCode(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'BS_BCV':
        return MetodoLiquidacion.bsBcv;
      case 'BS_USDT':
        return MetodoLiquidacion.bsUsdt;
      case 'DIVISA':
      default:
        return MetodoLiquidacion.divisa;
    }
  }

  /// Matriz estricta alineada con `buildNewExpenseTuple` (`expense_tuple.dart`).
  static List<MetodoLiquidacion> validMethodsForCurrency(String moneda) {
    switch (moneda.trim().toUpperCase()) {
      case 'USD':
        return const [
          MetodoLiquidacion.divisa,
          MetodoLiquidacion.bsBcv,
          MetodoLiquidacion.bsUsdt,
        ];
      case 'VES':
        return const [MetodoLiquidacion.divisa];
      case 'USDT':
        return const [
          MetodoLiquidacion.divisa,
          MetodoLiquidacion.bsUsdt,
        ];
      case 'EUR':
        return const [
          MetodoLiquidacion.divisa,
          MetodoLiquidacion.bsBcv,
        ];
      default:
        return const [MetodoLiquidacion.divisa];
    }
  }

  static bool isValidCurrencyMethod(String moneda, String metodoCode) {
    final upperMoneda = moneda.trim().toUpperCase();
    if (!canonicalCurrencies.contains(upperMoneda)) return false;
    final metodo = metodoFromCode(metodoCode);
    if (metodoToCode(metodo) != metodoCode.trim().toUpperCase()) return false;
    return validMethodsForCurrency(upperMoneda).contains(metodo);
  }

  static MetodoLiquidacion normalizeMetodoForCurrency(
    String moneda,
    MetodoLiquidacion metodo,
  ) {
    final valid = validMethodsForCurrency(moneda);
    return valid.contains(metodo) ? metodo : valid.first;
  }

  static String normalizeMoneda(String? raw) {
    final upper = (raw ?? 'USD').trim().toUpperCase();
    return canonicalCurrencies.contains(upper) ? upper : 'USD';
  }

  static String buildOccurrenceKey(String plantillaUuid, String fechaProgramada) {
    return '${plantillaUuid}_$fechaProgramada';
  }

  /// Deriva un `gasto_uuid` determinista (<= 64 chars, válido en Firestore y `.zip`)
  /// para evitar gastos duplicados si una misma ocurrencia se registra offline
  /// en dos dispositivos distintos antes de sincronizar.
  static String buildDeterministicGastoUuid(String occurrenceKey) {
    final sanitized = occurrenceKey.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final direct = 'gfo_$sanitized';
    if (direct.length <= 64) {
      return direct;
    }
    // Hash determinista FNV-1a de 64 bits (dividido en dos de 32 bits) para garantizar <= 64 chars
    int h1 = 0x811c9dc5;
    int h2 = 0x01000193;
    for (int i = 0; i < occurrenceKey.length; i++) {
      final c = occurrenceKey.codeUnitAt(i);
      h1 ^= c;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (c + i);
      h2 = (h2 * 0x85ebca6b) & 0xffffffff;
    }
    final hex1 = h1.toRadixString(16).padLeft(8, '0');
    final hex2 = h2.toRadixString(16).padLeft(8, '0');
    return 'gfo_${hex1}_$hex2';
  }

  static String nombreDiaSemana(int diaSemana) {
    switch (diaSemana) {
      case 1:
        return 'Lunes';
      case 2:
        return 'Martes';
      case 3:
        return 'Miércoles';
      case 4:
        return 'Jueves';
      case 5:
        return 'Viernes';
      case 6:
        return 'Sábado';
      case 7:
        return 'Domingo';
      default:
        return 'Lunes';
    }
  }
}

/// Plantilla de gasto fijo / recurrente persistida en `gastos_fijos`.
class GastoFijoModel {
  final String uuid;
  final String comercio;
  final String categoria;
  final String moneda;
  final MetodoLiquidacion metodoLiquidacion;
  final int montoEstimado; // centavos (> 0)
  final FrecuenciaCompromiso frecuencia;
  final int? diaMes; // 1..31 si mensual
  final int? diaSemana; // 1..7 ISO (lun..dom) si semanal
  final String fechaInicio; // YYYY-MM-DD
  final String vigenteDesde; // YYYY-MM-DD
  final bool recordatorioActivo;
  final bool activo;
  final String creadoEn;
  final String actualizadoEn;
  final String? eliminadoEn;
  final int synced;

  const GastoFijoModel({
    required this.uuid,
    required this.comercio,
    required this.categoria,
    required this.moneda,
    required this.metodoLiquidacion,
    required this.montoEstimado,
    required this.frecuencia,
    this.diaMes,
    this.diaSemana,
    required this.fechaInicio,
    required this.vigenteDesde,
    this.recordatorioActivo = true,
    this.activo = true,
    required this.creadoEn,
    required this.actualizadoEn,
    this.eliminadoEn,
    this.synced = 0,
  });

  bool get esEliminado => eliminadoEn != null && eliminadoEn!.trim().isNotEmpty;
  double get montoEstimadoDisplay => montoEstimado / 100.0;
  String get metodoLiquidacionCode => CommitmentValidation.metodoToCode(metodoLiquidacion);

  String get subtituloFrecuencia {
    if (frecuencia == FrecuenciaCompromiso.semanal) {
      final dia = diaSemana ?? 1;
      return 'Semanal · ${CommitmentValidation.nombreDiaSemana(dia)}';
    }
    final dia = diaMes ?? 1;
    return 'Mensual · Día $dia';
  }

  Map<String, dynamic> toMap() {
    return {
      'uuid': uuid,
      'comercio': comercio,
      'categoria': categoria,
      'moneda': moneda,
      'metodo_liquidacion': metodoLiquidacionCode,
      'monto_estimado': montoEstimado,
      'frecuencia': frecuencia.toCode(),
      'dia_mes': frecuencia == FrecuenciaCompromiso.mensual ? (diaMes ?? 1) : null,
      'dia_semana': frecuencia == FrecuenciaCompromiso.semanal ? (diaSemana ?? 1) : null,
      'fecha_inicio': fechaInicio,
      'vigente_desde': vigenteDesde,
      'recordatorio_activo': recordatorioActivo ? 1 : 0,
      'activo': activo ? 1 : 0,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
      'synced': synced,
    };
  }

  /// Payload canónico para Firestore (`/users/{uid}/gastos_fijos/{uuid}`).
  Map<String, dynamic> toFirestoreMap() {
    return {
      'uuid': uuid,
      'comercio': comercio,
      'categoria': categoria,
      'moneda': moneda,
      'metodo_liquidacion': metodoLiquidacionCode,
      'monto_estimado': montoEstimado,
      'frecuencia': frecuencia.toCode(),
      'dia_mes': frecuencia == FrecuenciaCompromiso.mensual ? (diaMes ?? 1) : null,
      'dia_semana': frecuencia == FrecuenciaCompromiso.semanal ? (diaSemana ?? 1) : null,
      'fecha_inicio': fechaInicio,
      'vigente_desde': vigenteDesde,
      'recordatorio_activo': recordatorioActivo,
      'activo': activo,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
    };
  }

  factory GastoFijoModel.fromMap(Map<String, dynamic> map) {
    final monedaNorm = CommitmentValidation.normalizeMoneda(map['moneda'] as String?);
    final metodoRaw = CommitmentValidation.metodoFromCode(map['metodo_liquidacion'] as String?);
    final metodoNorm = CommitmentValidation.normalizeMetodoForCurrency(monedaNorm, metodoRaw);
    final freq = FrecuenciaCompromiso.fromCode(map['frecuencia'] as String?);
    final fechaInicio = (map['fecha_inicio'] as String?)?.trim() ?? '';
    final vigenteRaw = (map['vigente_desde'] as String?)?.trim();
    final vigenteDesde = (vigenteRaw != null && vigenteRaw.isNotEmpty) ? vigenteRaw : fechaInicio;
    final recRaw = map['recordatorio_activo'];
    final actRaw = map['activo'];

    return GastoFijoModel(
      uuid: (map['uuid'] as String? ?? '').trim(),
      comercio: (map['comercio'] as String? ?? '').trim(),
      categoria: AppConstants.normalizarCategoria(map['categoria'] as String?),
      moneda: monedaNorm,
      metodoLiquidacion: metodoNorm,
      montoEstimado: (map['monto_estimado'] as num?)?.toInt() ?? 0,
      frecuencia: freq,
      diaMes: (map['dia_mes'] as num?)?.toInt(),
      diaSemana: (map['dia_semana'] as num?)?.toInt(),
      fechaInicio: fechaInicio,
      vigenteDesde: vigenteDesde,
      recordatorioActivo: recRaw is bool ? recRaw : ((recRaw as num?)?.toInt() ?? 1) == 1,
      activo: actRaw is bool ? actRaw : ((actRaw as num?)?.toInt() ?? 1) == 1,
      creadoEn: (map['creado_en'] as String?) ?? DateTime.now().toIso8601String(),
      actualizadoEn: (map['actualizado_en'] as String?) ??
          (map['creado_en'] as String?) ??
          DateTime.now().toIso8601String(),
      eliminadoEn: map['eliminado_en'] as String?,
      synced: (map['synced'] as num?)?.toInt() ?? 0,
    );
  }

  GastoFijoModel copyWith({
    String? uuid,
    String? comercio,
    String? categoria,
    String? moneda,
    MetodoLiquidacion? metodoLiquidacion,
    int? montoEstimado,
    FrecuenciaCompromiso? frecuencia,
    Object? diaMes = _commitmentUnset,
    Object? diaSemana = _commitmentUnset,
    String? fechaInicio,
    String? vigenteDesde,
    bool? recordatorioActivo,
    bool? activo,
    String? creadoEn,
    String? actualizadoEn,
    Object? eliminadoEn = _commitmentUnset,
    int? synced,
  }) {
    final nextMoneda = moneda ?? this.moneda;
    final nextMetodo = CommitmentValidation.normalizeMetodoForCurrency(
      nextMoneda,
      metodoLiquidacion ?? this.metodoLiquidacion,
    );
    return GastoFijoModel(
      uuid: uuid ?? this.uuid,
      comercio: comercio ?? this.comercio,
      categoria: categoria ?? this.categoria,
      moneda: nextMoneda,
      metodoLiquidacion: nextMetodo,
      montoEstimado: montoEstimado ?? this.montoEstimado,
      frecuencia: frecuencia ?? this.frecuencia,
      diaMes: identical(diaMes, _commitmentUnset) ? this.diaMes : diaMes as int?,
      diaSemana: identical(diaSemana, _commitmentUnset) ? this.diaSemana : diaSemana as int?,
      fechaInicio: fechaInicio ?? this.fechaInicio,
      vigenteDesde: vigenteDesde ?? this.vigenteDesde,
      recordatorioActivo: recordatorioActivo ?? this.recordatorioActivo,
      activo: activo ?? this.activo,
      creadoEn: creadoEn ?? this.creadoEn,
      actualizadoEn: actualizadoEn ?? this.actualizadoEn,
      eliminadoEn: identical(eliminadoEn, _commitmentUnset)
          ? this.eliminadoEn
          : eliminadoEn as String?,
      synced: synced ?? this.synced,
    );
  }
}

/// Estado persistido de una ocurrencia específica (`plantillaUuid_YYYY-MM-DD`).
class GastoFijoOcurrenciaModel {
  final String clave;
  final String plantillaUuid;
  final String fechaProgramada; // YYYY-MM-DD
  final EstadoOcurrencia estado;
  final String? gastoUuid;
  final String creadoEn;
  final String actualizadoEn;
  final String? eliminadoEn;
  final int synced;

  const GastoFijoOcurrenciaModel({
    required this.clave,
    required this.plantillaUuid,
    required this.fechaProgramada,
    required this.estado,
    this.gastoUuid,
    required this.creadoEn,
    required this.actualizadoEn,
    this.eliminadoEn,
    this.synced = 0,
  });

  bool get esEliminado => eliminadoEn != null && eliminadoEn!.trim().isNotEmpty;

  Map<String, dynamic> toMap() {
    return {
      'clave': clave,
      'plantilla_uuid': plantillaUuid,
      'fecha_programada': fechaProgramada,
      'estado': estado.toCode(),
      'gasto_uuid': gastoUuid,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
      'synced': synced,
    };
  }

  /// Payload canónico para Firestore (`/users/{uid}/gastos_fijos_ocurrencias/{clave}`).
  Map<String, dynamic> toFirestoreMap() {
    return {
      'clave': clave,
      'plantilla_uuid': plantillaUuid,
      'fecha_programada': fechaProgramada,
      'estado': estado.toCode(),
      'gasto_uuid': gastoUuid,
      'creado_en': creadoEn,
      'actualizado_en': actualizadoEn,
      'eliminado_en': eliminadoEn,
    };
  }

  factory GastoFijoOcurrenciaModel.fromMap(Map<String, dynamic> map) {
    final estado = EstadoOcurrencia.fromCode(map['estado'] as String?) ??
        EstadoOcurrencia.omitido;
    return GastoFijoOcurrenciaModel(
      clave: (map['clave'] as String? ?? '').trim(),
      plantillaUuid: (map['plantilla_uuid'] as String? ?? '').trim(),
      fechaProgramada: (map['fecha_programada'] as String? ?? '').trim(),
      estado: estado,
      gastoUuid: map['gasto_uuid'] as String?,
      creadoEn: (map['creado_en'] as String?) ?? DateTime.now().toIso8601String(),
      actualizadoEn: (map['actualizado_en'] as String?) ??
          (map['creado_en'] as String?) ??
          DateTime.now().toIso8601String(),
      eliminadoEn: map['eliminado_en'] as String?,
      synced: (map['synced'] as num?)?.toInt() ?? 0,
    );
  }

  GastoFijoOcurrenciaModel copyWith({
    String? clave,
    String? plantillaUuid,
    String? fechaProgramada,
    EstadoOcurrencia? estado,
    Object? gastoUuid = _commitmentUnset,
    String? creadoEn,
    String? actualizadoEn,
    Object? eliminadoEn = _commitmentUnset,
    int? synced,
  }) {
    return GastoFijoOcurrenciaModel(
      clave: clave ?? this.clave,
      plantillaUuid: plantillaUuid ?? this.plantillaUuid,
      fechaProgramada: fechaProgramada ?? this.fechaProgramada,
      estado: estado ?? this.estado,
      gastoUuid: identical(gastoUuid, _commitmentUnset)
          ? this.gastoUuid
          : gastoUuid as String?,
      creadoEn: creadoEn ?? this.creadoEn,
      actualizadoEn: actualizadoEn ?? this.actualizadoEn,
      eliminadoEn: identical(eliminadoEn, _commitmentUnset)
          ? this.eliminadoEn
          : eliminadoEn as String?,
      synced: synced ?? this.synced,
    );
  }
}

/// Contrato uniforme de compromiso pendiente compartido entre `FIN-16` (Gastos Fijos)
/// y el futuro `FIN-15` (Cashea / Cuotas).
class CompromisoPendiente {
  final String clave;
  final OrigenCompromiso origen;
  final String plantillaUuid;
  final String comercio;
  final String categoria;
  final int montoCentavos;
  final String moneda;
  final MetodoLiquidacion metodoLiquidacion;
  final String fechaProgramada; // YYYY-MM-DD
  final bool esVencido;
  final int diasRestantes;
  final bool permiteOmitir;
  final String subtituloOrigen;
  final FrecuenciaCompromiso frecuencia;
  final double montoUsd;
  final double montoVes;
  final double montoUsdt;
  final double montoEur;

  const CompromisoPendiente({
    required this.clave,
    required this.origen,
    required this.plantillaUuid,
    required this.comercio,
    required this.categoria,
    required this.montoCentavos,
    required this.moneda,
    required this.metodoLiquidacion,
    required this.fechaProgramada,
    required this.esVencido,
    required this.diasRestantes,
    required this.permiteOmitir,
    required this.subtituloOrigen,
    required this.frecuencia,
    required this.montoUsd,
    required this.montoVes,
    required this.montoUsdt,
    required this.montoEur,
  });

  double get montoDisplay => montoCentavos / 100.0;

  double montoEnLente(String lente) {
    switch (lente) {
      case 'VES':
        return montoVes;
      case 'USDT':
        return montoUsdt;
      case 'EUR':
        return montoEur;
      case 'USD':
      default:
        return montoUsd;
    }
  }

  /// Construye un `GastoModel` plantilla compatible con `ReviewExpenseScreen.templateGasto`
  /// para que el formulario se abra prellenado con la moneda y liquidación reales.
  GastoModel toTemplateGasto({
    required String fechaPago,
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
  }) {
    final safeUsd = tasaUsd > 1.0 ? tasaUsd : 1.0;
    final safeEur = tasaEur > 1.0 ? tasaEur : safeUsd;
    final safeUsdt = tasaUsdt > 1.0 ? tasaUsdt : safeUsd;
    final nowIso = DateTime.now().toIso8601String();

    if (moneda == 'VES') {
      return GastoModel(
        uuid: '',
        fecha: fechaPago,
        comercio: comercio,
        moneda: 'VES',
        totalOriginal: montoCentavos,
        totalUsd: (montoUsd * 100).round(),
        totalUsdt: (montoUsdt * 100).round(),
        totalEur: (montoEur * 100).round(),
        tasaCambio: safeUsd,
        tasaUsdt: safeUsdt,
        tasaEur: safeEur,
        fuenteTasaCambio: 'BCV Oficial',
        fechaTasaCambio: fechaPago,
        categoria: categoria,
        creadoEn: nowIso,
        items: const [],
      );
    }

    if (metodoLiquidacion == MetodoLiquidacion.bsBcv) {
      final double rate = moneda == 'EUR' ? safeEur : safeUsd;
      final int bsCents = (montoDisplay * rate * 100).round();
      return GastoModel(
        uuid: '',
        fecha: fechaPago,
        comercio: comercio,
        moneda: 'VES',
        totalOriginal: bsCents,
        totalUsd: (montoUsd * 100).round(),
        totalUsdt: (montoUsdt * 100).round(),
        totalEur: (montoEur * 100).round(),
        tasaCambio: rate,
        tasaUsdt: safeUsdt,
        tasaEur: safeEur,
        fuenteTasaCambio: moneda == 'EUR'
            ? 'BCV Oficial (indexado a EUR)'
            : 'BCV Oficial (indexado a USD)',
        fechaTasaCambio: fechaPago,
        categoria: categoria,
        creadoEn: nowIso,
        items: const [],
      );
    }

    if (metodoLiquidacion == MetodoLiquidacion.bsUsdt) {
      final int bsCents = (montoDisplay * safeUsdt * 100).round();
      return GastoModel(
        uuid: '',
        fecha: fechaPago,
        comercio: comercio,
        moneda: 'VES',
        totalOriginal: bsCents,
        totalUsd: (montoUsd * 100).round(),
        totalUsdt: (montoUsdt * 100).round(),
        totalEur: (montoEur * 100).round(),
        tasaCambio: safeUsdt,
        tasaUsdt: safeUsdt,
        tasaEur: safeEur,
        fuenteTasaCambio: moneda == 'USDT'
            ? 'USDT P2P (indexado a USDT)'
            : 'USDT P2P (indexado a USD)',
        fechaTasaCambio: fechaPago,
        categoria: categoria,
        creadoEn: nowIso,
        items: const [],
      );
    }

    // DIVISA directa (USD, USDT o EUR)
    return GastoModel(
      uuid: '',
      fecha: fechaPago,
      comercio: comercio,
      moneda: moneda,
      totalOriginal: montoCentavos,
      totalUsd: (montoUsd * 100).round(),
      totalUsdt: (montoUsdt * 100).round(),
      totalEur: (montoEur * 100).round(),
      tasaCambio: safeUsd,
      tasaUsdt: safeUsdt,
      tasaEur: safeEur,
      fuenteTasaCambio: moneda == 'EUR'
          ? 'Euro BCV (Bs. ${safeEur.toStringAsFixed(2)})'
          : 'Divisa directa',
      fechaTasaCambio: fechaPago,
      categoria: categoria,
      creadoEn: nowIso,
      items: const [],
    );
  }
}

/// Estado consolidado de compromisos para un mes `(anio, mes)`.
class ResumenCompromisosMes {
  final int anio;
  final int mes;
  final bool esMesActual;
  final bool esMesPasado;
  final List<CompromisoPendiente> pendientes;
  final List<CompromisoPendiente> urgentes;
  final List<GastoFijoOcurrenciaModel> resueltosMes;
  final double totalPendienteUsd;
  final double totalPendienteVes;
  final double totalPendienteUsdt;
  final double totalPendienteEur;

  const ResumenCompromisosMes({
    required this.anio,
    required this.mes,
    required this.esMesActual,
    required this.esMesPasado,
    this.pendientes = const [],
    this.urgentes = const [],
    this.resueltosMes = const [],
    this.totalPendienteUsd = 0.0,
    this.totalPendienteVes = 0.0,
    this.totalPendienteUsdt = 0.0,
    this.totalPendienteEur = 0.0,
  });

  factory ResumenCompromisosMes.vacio({
    required int anio,
    required int mes,
    bool esMesActual = false,
    bool esMesPasado = false,
  }) {
    return ResumenCompromisosMes(
      anio: anio,
      mes: mes,
      esMesActual: esMesActual,
      esMesPasado: esMesPasado,
    );
  }

  bool get tienePendientes => pendientes.isNotEmpty;
  bool get tieneUrgentes => urgentes.isNotEmpty;
  int get cantidadPendientes => pendientes.length;

  double totalEnLente(String lente) {
    switch (lente) {
      case 'VES':
        return totalPendienteVes;
      case 'USDT':
        return totalPendienteUsdt;
      case 'EUR':
        return totalPendienteEur;
      case 'USD':
      default:
        return totalPendienteUsd;
    }
  }
}

/// Aritmética centralizada del Modelo B compartida entre `SummaryCard`,
/// `AnalysisScreen`, `SavingsHealthCalculator` y `AiInsightCard`.
class CommitmentBudgetModelB {
  final double presupuesto;
  final double metaAhorro;
  final double limiteParaGastar;
  final double gastado;
  final double porPagar;
  final double disponibleLibre;
  final bool esSobregiroReal;
  final double excesoReal;
  final bool compromisosExcedenLimite;
  final double faltanteCompromisos;
  final bool compromisosTocanAhorro;
  final bool esPrecaucion;
  final bool tanqueAgotado;
  final bool ahorroInvadidoReal;
  final double ahorroRestanteReal;

  const CommitmentBudgetModelB({
    required this.presupuesto,
    required this.metaAhorro,
    required this.limiteParaGastar,
    required this.gastado,
    required this.porPagar,
    required this.disponibleLibre,
    required this.esSobregiroReal,
    required this.excesoReal,
    required this.compromisosExcedenLimite,
    required this.faltanteCompromisos,
    required this.compromisosTocanAhorro,
    required this.esPrecaucion,
    required this.tanqueAgotado,
    required this.ahorroInvadidoReal,
    required this.ahorroRestanteReal,
  });

  factory CommitmentBudgetModelB.calcular({
    required double presupuesto,
    required double metaAhorro,
    required double gastado,
    required double porPagar,
  }) {
    final double gen = presupuesto > 0 ? presupuesto : 0.0;
    final double meta = (metaAhorro > 0 && gen > 0)
        ? (metaAhorro > gen ? gen : metaAhorro)
        : 0.0;
    final bool hasBudget = gen > 0;
    final bool hasSavings = meta > 0;
    final double limite = hasSavings ? (gen - meta).clamp(0.0, double.infinity) : gen;
    final double spent = gastado > 0 ? gastado : 0.0;
    final double pending = porPagar > 0 ? porPagar : 0.0;

    final double disponible = hasBudget
        ? (limite - spent - pending).clamp(0.0, double.infinity)
        : 0.0;

    const double eps = 0.004;
    final bool overReal = hasBudget && spent > limite + eps;
    final double excess = overReal ? (spent - limite) : 0.0;
    final bool commitOver = hasBudget && !overReal && (spent + pending > limite + eps);
    final double shortfall = commitOver ? (spent + pending - limite) : 0.0;
    final bool touchSavings = commitOver && hasSavings;

    final double effectiveUsedRatio = (hasBudget && limite > 0)
        ? ((spent + pending) / limite)
        : 0.0;
    final bool caution = hasBudget && !overReal && !commitOver && effectiveUsedRatio >= 0.85;
    final bool exhausted = hasBudget && spent >= gen - eps;
    final bool savingsInvaded = hasSavings && spent > limite + eps;
    final double savingsRem = hasSavings
        ? (gen - spent).clamp(0.0, meta)
        : 0.0;

    return CommitmentBudgetModelB(
      presupuesto: gen,
      metaAhorro: meta,
      limiteParaGastar: limite,
      gastado: spent,
      porPagar: pending,
      disponibleLibre: disponible,
      esSobregiroReal: overReal,
      excesoReal: excess,
      compromisosExcedenLimite: commitOver,
      faltanteCompromisos: shortfall,
      compromisosTocanAhorro: touchSavings,
      esPrecaucion: caution,
      tanqueAgotado: exhausted,
      ahorroInvadidoReal: savingsInvaded,
      ahorroRestanteReal: savingsRem,
    );
  }
}
