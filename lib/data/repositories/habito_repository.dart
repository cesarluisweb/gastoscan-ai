import '../../domain/habitos/habito_models.dart';
import '../datasources/local/database_helper.dart';

/// Repositorio local de hábitos financieros (`habito_dias` y `habito_meta`).
class HabitoRepository {
  static const String metaFreezeActivoDesde = 'freeze_activo_desde';

  final DatabaseHelper _dbHelper;

  HabitoRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<List<HabitoGastoInput>> obtenerInputsGastos() async {
    final rows = await _dbHelper.getGastosActividadHabitos();
    return rows.map((row) {
      final eliminadoEn = row['eliminado_en'] as String?;
      return HabitoGastoInput(
        fecha: (row['fecha'] as String?) ?? '',
        creadoEn: (row['creado_en'] as String?) ?? '',
        eliminado: eliminadoEn != null && eliminadoEn.trim().isNotEmpty,
      );
    }).toList();
  }

  Future<List<HabitoDiaRecord>> obtenerRegistrosHabito({bool includeDeleted = false}) async {
    final rows = await _dbHelper.getHabitoDias(includeDeleted: includeDeleted);
    return rows.map(HabitoDiaRecord.fromMap).toList();
  }

  Future<HabitoDiaRecord?> obtenerRegistroPorFecha(String fechaIso) async {
    final row = await _dbHelper.getHabitoDiaByFecha(fechaIso);
    if (row == null) return null;
    return HabitoDiaRecord.fromMap(row);
  }

  Future<String?> obtenerFreezeActivoDesde() async {
    final row = await _dbHelper.getHabitoMeta(metaFreezeActivoDesde);
    final valor = (row?['valor'] as String?)?.trim();
    return (valor != null && valor.isNotEmpty) ? valor : null;
  }

  Future<String> obtenerOInicializarFreezeActivoDesde({DateTime? currentDate}) async {
    final existing = await obtenerFreezeActivoDesde();
    if (existing != null) return existing;

    final now = currentDate ?? DateTime.now();
    final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));
    await _dbHelper.upsertHabitoMeta(
      clave: metaFreezeActivoDesde,
      valor: hoyIso,
      actualizadoEn: now.toIso8601String(),
      synced: 0,
    );
    return hoyIso;
  }

  Future<void> guardarFreezeActivoDesde(
    String fechaIso, {
    required String actualizadoEn,
    int synced = 0,
  }) async {
    await _dbHelper.upsertHabitoMeta(
      clave: metaFreezeActivoDesde,
      valor: fechaIso,
      actualizadoEn: actualizadoEn,
      synced: synced,
    );
  }

  /// Confirma `"Hoy no gasté nada"` para [fechaIso].
  Future<HabitoDiaRecord> confirmarSinGasto(String fechaIso, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final existing = await obtenerRegistroPorFecha(fechaIso);

    final existingCreado = existing?.creadoEn;
    final creadoVal = (existingCreado != null && existingCreado.isNotEmpty) ? existingCreado : ts;

    final record = HabitoDiaRecord(
      fecha: fechaIso,
      sinGasto: true,
      recuperadoModo: existing != null && !existing.isDeleted ? existing.recuperadoModo : null,
      recuperadoEn: existing != null && !existing.isDeleted ? existing.recuperadoEn : null,
      gastoUuid: existing != null && !existing.isDeleted ? existing.gastoUuid : null,
      creadoEn: creadoVal,
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );

    await _dbHelper.upsertHabitoDia(record.toMap());
    return record;
  }

  /// Revoca la confirmación `"sin gasto"` de [fechaIso].
  /// Retorna `true` si había una confirmación activa y se modificó.
  Future<bool> revocarSinGastoSiExiste(String fechaIso, {DateTime? now}) async {
    final existing = await obtenerRegistroPorFecha(fechaIso);
    if (existing == null || existing.isDeleted || !existing.sinGasto) {
      return false;
    }

    final ts = (now ?? DateTime.now()).toIso8601String();
    final mantieneRecuperacionGasto =
        existing.isRecovered && existing.recuperadoModo == HabitoDiaRecord.modoGasto;

    final updated = mantieneRecuperacionGasto
        ? existing.copyWith(
            sinGasto: false,
            actualizadoEn: ts,
            clearEliminadoEn: true,
            synced: 0,
          )
        : existing.copyWith(
            sinGasto: false,
            clearRecuperadoModo: true,
            clearRecuperadoEn: true,
            clearGastoUuid: true,
            actualizadoEn: ts,
            eliminadoEn: ts,
            synced: 0,
          );

    await _dbHelper.upsertHabitoDia(updated.toMap());
    return true;
  }

  /// Registra una recuperación de Puesta al día semanal (`'gasto'` o `'sin_gasto'`).
  Future<HabitoDiaRecord> registrarRecuperacion({
    required String fechaTarget,
    required String modo,
    required String recuperadoEnIso,
    String? gastoUuid,
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final existing = await obtenerRegistroPorFecha(fechaTarget);
    final isSinGasto = modo == HabitoDiaRecord.modoSinGasto;

    final existingCreado = existing?.creadoEn;
    final creadoVal = (existingCreado != null && existingCreado.isNotEmpty) ? existingCreado : ts;

    final record = HabitoDiaRecord(
      fecha: fechaTarget,
      sinGasto: isSinGasto,
      recuperadoModo: modo,
      recuperadoEn: recuperadoEnIso,
      gastoUuid: isSinGasto ? null : gastoUuid,
      creadoEn: creadoVal,
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );

    await _dbHelper.upsertHabitoDia(record.toMap());
    return record;
  }

  Future<void> upsertRegistroDesdeRemoto(HabitoDiaRecord record) async {
    await _dbHelper.upsertHabitoDia(record.copyWith(synced: 1).toMap());
  }

  Future<List<HabitoDiaRecord>> obtenerPendientesSync() async {
    final rows = await _dbHelper.getUnsyncedHabitoDias();
    return rows.map(HabitoDiaRecord.fromMap).toList();
  }

  Future<void> marcarDiaSincronizado(String fechaIso) async {
    await _dbHelper.markHabitoDiaSynced(fechaIso);
  }

  Future<List<Map<String, dynamic>>> obtenerMetaPendienteSync() async {
    return await _dbHelper.getUnsyncedHabitoMeta();
  }

  Future<void> marcarMetaSincronizada(String clave) async {
    await _dbHelper.markHabitoMetaSynced(clave);
  }

  Future<void> limpiarHabitosLocales() async {
    await _dbHelper.clearHabitosLocales();
  }

  Future<void> reemplazarHabitosLocales({
    required List<HabitoDiaRecord> dias,
    String? freezeActivoDesde,
    String? metaActualizadoEn,
  }) async {
    await _dbHelper.clearHabitosLocales();
    for (final dia in dias) {
      await _dbHelper.upsertHabitoDia(dia.copyWith(synced: 1).toMap());
    }
    if (freezeActivoDesde != null && freezeActivoDesde.isNotEmpty) {
      await _dbHelper.upsertHabitoMeta(
        clave: metaFreezeActivoDesde,
        valor: freezeActivoDesde,
        actualizadoEn: metaActualizadoEn ?? DateTime.now().toIso8601String(),
        synced: 1,
      );
    }
  }
}
