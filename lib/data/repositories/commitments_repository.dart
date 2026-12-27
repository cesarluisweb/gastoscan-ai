import '../../core/utils/uuid_generator.dart';
import '../../domain/commitments/commitment_models.dart';
import '../../domain/commitments/recurrence_engine.dart';
import '../datasources/local/database_helper.dart';
import '../models/gasto_model.dart';
import '../models/item_gasto_model.dart';

/// Repositorio local de gastos fijos y ocurrencias (`gastos_fijos` y `gastos_fijos_ocurrencias`).
class CommitmentsRepository {
  final DatabaseHelper _dbHelper;

  CommitmentsRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<List<GastoFijoModel>> obtenerPlantillas({bool includeDeleted = false}) async {
    final rows = await _dbHelper.getGastosFijos(includeDeleted: includeDeleted);
    return rows.map(GastoFijoModel.fromMap).toList();
  }

  Future<GastoFijoModel?> obtenerPlantillaPorUuid(String uuid) async {
    final row = await _dbHelper.getGastoFijoByUuid(uuid);
    return row != null ? GastoFijoModel.fromMap(row) : null;
  }

  Future<List<GastoFijoOcurrenciaModel>> obtenerOcurrencias({
    bool includeDeleted = false,
  }) async {
    final rows = await _dbHelper.getGastoFijoOcurrencias(includeDeleted: includeDeleted);
    return rows.map(GastoFijoOcurrenciaModel.fromMap).toList();
  }

  Future<GastoFijoOcurrenciaModel?> obtenerOcurrenciaPorClave(String clave) async {
    final row = await _dbHelper.getGastoFijoOcurrenciaByClave(clave);
    return row != null ? GastoFijoOcurrenciaModel.fromMap(row) : null;
  }

  Future<GastoFijoModel> guardarPlantilla(
    GastoFijoModel plantilla, {
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final ts = current.toIso8601String();
    final hoyIso = RecurrenceEngine.formatIsoDate(
      DateTime(current.year, current.month, current.day),
    );

    final existing = plantilla.uuid.isNotEmpty
        ? await obtenerPlantillaPorUuid(plantilla.uuid)
        : null;

    String vigenteDesde = plantilla.vigenteDesde.isNotEmpty
        ? plantilla.vigenteDesde
        : plantilla.fechaInicio;

    if (existing != null) {
      final bool cambioReglaRecurrencia =
          existing.frecuencia != plantilla.frecuencia ||
          existing.diaMes != plantilla.diaMes ||
          existing.diaSemana != plantilla.diaSemana;
      if (cambioReglaRecurrencia) {
        // Avanza vigente_desde a hoy si era pasado para no fabricar vencidos retroactivos
        if (vigenteDesde.compareTo(hoyIso) < 0) {
          vigenteDesde = hoyIso;
        }
      }
    }

    final saved = plantilla.copyWith(
      uuid: plantilla.uuid.isNotEmpty ? plantilla.uuid : UuidGenerator.generate(),
      vigenteDesde: vigenteDesde,
      creadoEn: existing?.creadoEn ?? (plantilla.creadoEn.isNotEmpty ? plantilla.creadoEn : ts),
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );

    await _dbHelper.upsertGastoFijo(saved.toMap());
    return saved;
  }

  Future<void> eliminarPlantilla(String uuid, {DateTime? now}) async {
    final existing = await obtenerPlantillaPorUuid(uuid);
    if (existing == null) return;
    final ts = (now ?? DateTime.now()).toIso8601String();
    final deleted = existing.copyWith(
      activo: false,
      actualizadoEn: ts,
      eliminadoEn: ts,
      synced: 0,
    );
    await _dbHelper.upsertGastoFijo(deleted.toMap());
  }

  Future<GastoFijoOcurrenciaModel> omitirOcurrencia({
    required String plantillaUuid,
    required String fechaProgramada,
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final clave = CommitmentValidation.buildOccurrenceKey(plantillaUuid, fechaProgramada);
    final existing = await obtenerOcurrenciaPorClave(clave);
    final occ = GastoFijoOcurrenciaModel(
      clave: clave,
      plantillaUuid: plantillaUuid,
      fechaProgramada: fechaProgramada,
      estado: EstadoOcurrencia.omitido,
      gastoUuid: null,
      creadoEn: existing?.creadoEn ?? ts,
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );
    await _dbHelper.upsertGastoFijoOcurrencia(occ.toMap());
    return occ;
  }

  Future<void> reactivarOcurrencia(String clave, {DateTime? now}) async {
    final existing = await obtenerOcurrenciaPorClave(clave);
    if (existing == null || existing.esEliminado) return;
    final ts = (now ?? DateTime.now()).toIso8601String();
    final reverted = existing.copyWith(
      gastoUuid: null,
      actualizadoEn: ts,
      eliminadoEn: ts,
      synced: 0,
    );
    await _dbHelper.upsertGastoFijoOcurrencia(reverted.toMap());
  }

  /// Registra el pago de una ocurrencia en una única transacción SQLite atómica.
  /// Deriva `gasto_uuid` determinista en el primer registro para evitar duplicados
  /// si se registra offline en dos dispositivos antes de sincronizar.
  Future<int> registrarPagoCompromiso({
    required GastoModel gasto,
    List<ItemGastoModel> items = const [],
    required String plantillaUuid,
    required String fechaProgramada,
    DateTime? now,
  }) async {
    final clave = CommitmentValidation.buildOccurrenceKey(plantillaUuid, fechaProgramada);
    final existingOcc = await obtenerOcurrenciaPorClave(clave);
    final String gastoUuid = existingOcc == null
        ? CommitmentValidation.buildDeterministicGastoUuid(clave)
        : (gasto.uuid.isNotEmpty ? gasto.uuid : UuidGenerator.generate());

    final gastoFinal = gasto.copyWith(uuid: gastoUuid, synced: 0);
    return await _dbHelper.pagarCompromisoAtomico(
      gasto: gastoFinal,
      items: items,
      ocurrenciaClave: clave,
      plantillaUuid: plantillaUuid,
      fechaProgramada: fechaProgramada,
      now: now,
    );
  }

  Future<int> reconciliarConGastosEliminados({DateTime? now}) async {
    return await _dbHelper.reconciliarOcurrenciasConGastosEliminados(now: now);
  }

  // --- Métodos para SyncService ---

  Future<void> upsertPlantillaDesdeRemoto(GastoFijoModel model) async {
    await _dbHelper.upsertGastoFijo(model.copyWith(synced: 1).toMap());
  }

  Future<void> upsertOcurrenciaDesdeRemoto(GastoFijoOcurrenciaModel model) async {
    await _dbHelper.upsertGastoFijoOcurrencia(model.copyWith(synced: 1).toMap());
  }

  Future<List<GastoFijoModel>> obtenerPlantillasPendientesSync() async {
    final rows = await _dbHelper.getUnsyncedGastosFijos();
    return rows.map(GastoFijoModel.fromMap).toList();
  }

  Future<void> marcarPlantillaSincronizada(String uuid) async {
    await _dbHelper.markGastoFijoSynced(uuid);
  }

  Future<List<GastoFijoOcurrenciaModel>> obtenerOcurrenciasPendientesSync() async {
    final rows = await _dbHelper.getUnsyncedGastoFijoOcurrencias();
    return rows.map(GastoFijoOcurrenciaModel.fromMap).toList();
  }

  Future<void> marcarOcurrenciaSincronizada(String clave) async {
    await _dbHelper.markGastoFijoOcurrenciaSynced(clave);
  }

  Future<void> limpiarLocales() async {
    await _dbHelper.clearGastosFijosLocales();
  }

  Future<void> reemplazarLocales({
    required List<GastoFijoModel> plantillas,
    required List<GastoFijoOcurrenciaModel> ocurrencias,
  }) async {
    await _dbHelper.clearGastosFijosLocales();
    for (final p in plantillas) {
      await _dbHelper.upsertGastoFijo(p.copyWith(synced: 1).toMap());
    }
    for (final o in ocurrencias) {
      await _dbHelper.upsertGastoFijoOcurrencia(o.copyWith(synced: 1).toMap());
    }
  }
}
