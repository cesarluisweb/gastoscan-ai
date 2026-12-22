import '../datasources/local/database_helper.dart';
import '../../domain/backup/backup_format.dart';
import '../../domain/backup/backup_restore_plan.dart';
import '../models/gasto_model.dart';
import '../models/item_gasto_model.dart';
import '../models/presupuesto_remoto_model.dart';
import '../models/categoria_model.dart';

class GastoRepository {
  final DatabaseHelper _dbHelper;

  GastoRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<int> guardarGasto(GastoModel gasto, List<ItemGastoModel> items) {
    return _dbHelper.insertGasto(gasto, items);
  }

  Future<void> actualizarGasto(GastoModel gasto, List<ItemGastoModel> items) {
    return _dbHelper.updateGasto(gasto, items);
  }

  Future<void> actualizarGastoSyncStatus(GastoModel gasto) {
    return _dbHelper.updateGastoSyncStatus(gasto);
  }

  /// Control de concurrencia optimista al recibir ACK de Firestore
  Future<int> marcarGastoSincronizadoCondicional(
    int id,
    String expectedActualizadoEn, {
    String? firestoreId,
  }) {
    return _dbHelper.marcarGastoSincronizadoCondicional(
      id,
      expectedActualizadoEn,
      firestoreId: firestoreId,
    );
  }

  /// Borrado lógico
  Future<int> eliminarGasto(int id) {
    return _dbHelper.softDeleteGasto(id);
  }

  /// Restaura un gasto borrado lógicamente (Deshacer)
  Future<int> restaurarGasto(int id) {
    return _dbHelper.restoreSoftDeletedGasto(id);
  }

  Future<GastoModel?> obtenerGastoPorUuid(String uuid) {
    return _dbHelper.getGastoByUuid(uuid);
  }

  /// Borrado físico (usado por el SyncService cuando ya se borró en Firebase)
  Future<int> eliminarGastoFisico(int id) {
    return _dbHelper.deleteGasto(id);
  }

  Future<int> eliminarRutaFotoLocal(int gastoId) {
    return _dbHelper.clearRutaFotoLocal(gastoId);
  }

  Future<int> actualizarRutaFotoLocal(int gastoId, String rutaFotoLocal) {
    return _dbHelper.updateRutaFotoLocal(gastoId, rutaFotoLocal);
  }

  Future<int> eliminarRutasFotosLocales(List<int> gastoIds) {
    return _dbHelper.clearRutasFotosLocales(gastoIds);
  }

  Future<List<GastoModel>> obtenerGastos() {
    return _dbHelper.getAllGastos();
  }

  Future<List<GastoModel>> obtenerTodosLosGastosConBorrados() {
    return _dbHelper.getAllGastosConBorrados();
  }

  Future<List<GastoModel>> obtenerGastosNoSincronizados() {
    return _dbHelper.getUnsyncedGastos();
  }

  Future<List<GastoModel>> obtenerGastosPorMes(int year, int month) {
    return _dbHelper.getGastosByMonth(year, month);
  }

  Future<Map<String, int>?> obtenerUltimoMesConGastos() {
    return _dbHelper.getLatestExpenseMonth();
  }

  Future<List<String>> obtenerCreadoEnEnRango(
    String startDateIso,
    String endDateIso,
  ) {
    return _dbHelper.getCreadoEnCandidatesInRange(startDateIso, endDateIso);
  }

  Future<bool> tieneGastosActivosAntesDe(int anio, int mes) {
    return _dbHelper.hasActiveExpensesBefore(anio, mes);
  }

  Future<int> obtenerConteoGastosActivos() {
    return _dbHelper.getActiveExpensesCount();
  }

  Future<Map<String, double>> obtenerTotalesMes(int year, int month) {
    return _dbHelper.getMonthlyTotals(year, month);
  }

  Future<Map<String, double>> obtenerTotalesPorCategoria(int year, int month, {String moneda = 'USD'}) {
    return _dbHelper.getCategoryTotals(year, month, moneda: moneda);
  }

  Future<int> repararTasasHistoricasIncompletas({
    double tasaFallback = 474.0,
    bool dryRun = true,
  }) {
    return _dbHelper.repararTasasHistoricasIncompletas(
      tasaFallback: tasaFallback,
      dryRun: dryRun,
    );
  }

  Future<Map<String, PriceHistory>> buscarHistorialPrecios(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) {
    return _dbHelper.findPriceHistory(
      descripcionesNormalizadas,
      excludeGastoId: excludeGastoId,
      comercioActual: comercioActual,
      diasVentana: diasVentana,
      referenceDate: referenceDate,
    );
  }

  Future<Map<String, dynamic>?> buscarPrecioAnterior(String descripcion, {int? excludeGastoId}) {
    return _dbHelper.findPreviousPrice(descripcion, excludeGastoId: excludeGastoId);
  }

  Future<List<String>> obtenerComerciosFrecuentes({
    int limit = 8,
    int windowDays = 180,
    DateTime? referenceDate,
  }) {
    return _dbHelper.getFrequentCommerces(
      limit: limit,
      windowDays: windowDays,
      referenceDate: referenceDate,
    );
  }

  Future<Map<String, double>> obtenerPresupuestosCategorias() {
    return _dbHelper.getAllPresupuestosCategorias();
  }

  Future<void> guardarPresupuestoCategoria(String categoria, double presupuesto) {
    return _dbHelper.setPresupuestoCategoria(categoria, presupuesto);
  }

  Future<double> obtenerPresupuestoGeneralMes(int anio, int mes) {
    return _dbHelper.getPresupuestoGeneral(anio, mes);
  }

  Future<double> obtenerMetaAhorroMes(int anio, int mes) {
    return _dbHelper.getMetaAhorro(anio, mes);
  }

  Future<String> obtenerMonedaPresupuestoGeneralMes(int anio, int mes) {
    return _dbHelper.getPresupuestoGeneralMoneda(anio, mes);
  }

  Future<void> guardarPresupuestoGeneralMes(int anio, int mes, double monto, {String moneda = 'USD', double metaAhorro = 0.0}) {
    return _dbHelper.setPresupuestoGeneral(anio, mes, monto, moneda: moneda, metaAhorro: metaAhorro);
  }

  Future<Map<String, double>> obtenerPresupuestosCategoriasMes(int anio, int mes) {
    return _dbHelper.getPresupuestosCategorias(anio, mes);
  }

  Future<void> guardarPresupuestoCategoriaMes(int anio, int mes, String categoria, double presupuesto, {String moneda = 'USD'}) {
    return _dbHelper.setPresupuestoCategoriaMensual(anio, mes, categoria, presupuesto, moneda: moneda);
  }

  Future<void> guardarPresupuestosCategoriasMes(int anio, int mes, Map<String, double> presupuestos, {String moneda = 'USD'}) {
    return _dbHelper.setPresupuestosCategorias(anio, mes, presupuestos, moneda: moneda);
  }

  Future<List<CategoriaModel>> obtenerCategorias() {
    return _dbHelper.getAllCategorias();
  }

  Future<int> guardarCategoria(CategoriaModel categoria) {
    return _dbHelper.insertCategoria(categoria);
  }

  Future<double> obtenerPresupuestoPorCategoria(String categoria) {
    return _dbHelper.getPresupuestoPorCategoria(categoria);
  }

  Future<List<Map<String, dynamic>>> obtenerTodosLosPresupuestosMensuales() {
    return _dbHelper.getAllPresupuestosMensualesCompletos();
  }

  Future<Map<String, dynamic>?> obtenerUltimoPresupuestoConfigurado({
    int? antesDeAnio,
    int? antesDeMes,
    bool estrictamenteAnterior = false,
  }) {
    return _dbHelper.getUltimoPresupuestoConfigurado(
      antesDeAnio: antesDeAnio,
      antesDeMes: antesDeMes,
      estrictamenteAnterior: estrictamenteAnterior,
    );
  }

  Future<void> guardarPresupuestoMensualCompleto({
    required int anio,
    required int mes,
    required double general,
    required String moneda,
    required Map<String, double> categorias,
    double metaAhorro = 0.0,
    String? actualizadoEn,
  }) {
    return _dbHelper.guardarPresupuestoMensualCompleto(
      anio: anio,
      mes: mes,
      general: general,
      moneda: moneda,
      categorias: categorias,
      metaAhorro: metaAhorro,
      actualizadoEn: actualizadoEn,
    );
  }

  /// Limpia todos los registros financieros locales de SQLite
  Future<void> limpiarDatosLocales() {
    return _dbHelper.limpiarBaseDatosLocal();
  }

  Future<void> marcarComoPendiente(int id) {
    return _dbHelper.marcarComoPendiente(id);
  }

  Future<void> repararFirestoreId(int id, String firestoreId) {
    return _dbHelper.repararFirestoreId(id, firestoreId);
  }

  Future<int> repararFirestoreIdsSincronizados() {
    return _dbHelper.repararFirestoreIdsSincronizados();
  }

  Future<BackupDocument> exportarSnapshotRespaldo({
    bool includeOcrText = true,
    bool includePhotos = true,
  }) {
    return _dbHelper.exportarSnapshotRespaldo(
      includeOcrText: includeOcrText,
      includePhotos: includePhotos,
    );
  }

  Future<BackupLocalState> leerEstadoLocalParaRespaldo({
    bool Function(String path)? photoExists,
  }) {
    return _dbHelper.leerEstadoLocalParaRespaldo(photoExists: photoExists);
  }

  Future<BackupRestoreResult> importarRespaldo(
    BackupDocument document, {
    bool reviveDeletedLocal = false,
    Map<String, String> restoredPhotoPathsByUuid = const {},
    bool Function(String path)? photoExists,
  }) {
    return _dbHelper.importarRespaldo(
      document,
      reviveDeletedLocal: reviveDeletedLocal,
      restoredPhotoPathsByUuid: restoredPhotoPathsByUuid,
      photoExists: photoExists,
    );
  }

  Future<List<String>> insertarLoteGastosImportados(List<GastoModel> gastos) {
    return _dbHelper.insertImportedGastosBatch(gastos);
  }

  Future<({int softDeleted, int skippedEdited, int notFound})> deshacerGastosImportadosSinEditar({
    required List<String> uuids,
    required String expectedActualizadoEn,
    required String deletedAtIso,
  }) {
    return _dbHelper.softDeleteUneditedImportedGastos(
      uuids: uuids,
      expectedActualizadoEn: expectedActualizadoEn,
      deletedAtIso: deletedAtIso,
    );
  }

  Future<void> reemplazarDatosLocales({
    required List<GastoModel> gastos,
    required List<PresupuestoRemotoModel> presupuestos,
  }) {
    return _dbHelper.reemplazarDatosLocales(
      gastos: gastos,
      presupuestos: presupuestos,
    );
  }

  /// Obtiene todas las rutas de archivos de recibos y temporales registradas localmente
  Future<List<String>> obtenerRutasArchivosApp() async {
    final rutas = <String>[];
    try {
      final gastos = await _dbHelper.getAllGastosConBorrados();
      for (final g in gastos) {
        if (g.rutaFotoLocal != null && g.rutaFotoLocal!.isNotEmpty) {
          rutas.add(g.rutaFotoLocal!);
        }
      }
      final queuePaths = await _dbHelper.getAllScanQueueImagePaths();
      rutas.addAll(queuePaths);
    } catch (_) {}
    return rutas;
  }
}
