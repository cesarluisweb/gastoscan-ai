import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/models/gasto_model.dart';
import '../data/models/item_gasto_model.dart';
import '../data/repositories/commitments_repository.dart';
import '../domain/commitments/commitment_models.dart';
import '../domain/commitments/recurrence_engine.dart';
import '../services/notification_service.dart';
import '../services/sync_coordinator.dart';

/// Proveedor reactivo de Gastos Fijos y Compromisos (`FIN-16` / puente `FIN-15`).
class CommitmentsProvider with ChangeNotifier {
  final CommitmentsRepository _repository;
  final SyncCoordinator _syncCoordinator;
  final NotificationService _notificationService;
  final DateTime Function() _now;
  final bool _scheduleNotifications;

  List<GastoFijoModel> _plantillas = const [];
  List<GastoFijoOcurrenciaModel> _ocurrencias = const [];
  ResumenCompromisosMes _resumen = ResumenCompromisosMes.vacio(
    anio: DateTime.now().year,
    mes: DateTime.now().month,
    esMesActual: true,
  );

  int _selectedYear = DateTime.now().year;
  int _selectedMonth = DateTime.now().month;
  double _tasaUsd = 0.0;
  double _tasaEur = 0.0;
  double _tasaUsdt = 0.0;
  bool _recordatoriosGlobalesActivos = true;

  int _lastGastoMutationCount = -1;
  int _loadRevision = 0;
  bool _isLoading = false;
  bool _disposed = false;

  CommitmentsProvider({
    CommitmentsRepository? repository,
    SyncCoordinator? syncCoordinator,
    NotificationService? notificationService,
    DateTime Function()? now,
    bool autoLoad = true,
    bool scheduleNotifications = true,
  })  : _repository = repository ?? CommitmentsRepository(),
        _syncCoordinator = syncCoordinator ?? SyncCoordinator.instance,
        _notificationService = notificationService ?? NotificationService.instance,
        _now = now ?? DateTime.now,
        _scheduleNotifications = scheduleNotifications {
    final current = _now();
    _selectedYear = current.year;
    _selectedMonth = current.month;
    _resumen = ResumenCompromisosMes.vacio(
      anio: _selectedYear,
      mes: _selectedMonth,
      esMesActual: true,
    );
    if (autoLoad) {
      scheduleMicrotask(() {
        if (!_disposed) {
          cargarCompromisos();
        }
      });
    }
  }

  List<GastoFijoModel> get plantillas => List.unmodifiable(_plantillas);
  List<GastoFijoOcurrenciaModel> get ocurrencias => List.unmodifiable(_ocurrencias);
  ResumenCompromisosMes get resumen => _resumen;
  bool get isLoading => _isLoading;
  int get selectedYear => _selectedYear;
  int get selectedMonth => _selectedMonth;

  /// Conjunto de `gasto_uuid` activos que nacieron de un gasto fijo registrado.
  Set<String> get fixedExpenseUuids {
    final result = <String>{};
    for (final occ in _ocurrencias) {
      if (!occ.esEliminado &&
          occ.estado == EstadoOcurrencia.pagado &&
          occ.gastoUuid != null &&
          occ.gastoUuid!.trim().isNotEmpty) {
        result.add(occ.gastoUuid!.trim());
      }
    }
    return result;
  }

  /// Sincroniza cambios desde `GastoProvider` y `SettingsProvider` sin llamar a
  /// `notifyListeners()` síncronamente durante `build()`.
  void syncFromDependencies({
    required int gastoMutationCount,
    required int selectedYear,
    required int selectedMonth,
    required double tasaUsd,
    required double tasaEur,
    required double tasaUsdt,
    required bool recordatoriosGlobalesActivos,
  }) {
    final bool needsReloadFromDb = gastoMutationCount != _lastGastoMutationCount;
    final bool remindersChanged =
        recordatoriosGlobalesActivos != _recordatoriosGlobalesActivos;
    final bool periodOrRatesChanged =
        selectedYear != _selectedYear ||
        selectedMonth != _selectedMonth ||
        tasaUsd != _tasaUsd ||
        tasaEur != _tasaEur ||
        tasaUsdt != _tasaUsdt;

    _lastGastoMutationCount = gastoMutationCount;
    _selectedYear = selectedYear;
    _selectedMonth = selectedMonth;
    _tasaUsd = tasaUsd;
    _tasaEur = tasaEur;
    _tasaUsdt = tasaUsdt;
    _recordatoriosGlobalesActivos = recordatoriosGlobalesActivos;

    if (needsReloadFromDb) {
      scheduleMicrotask(() {
        if (!_disposed) {
          cargarCompromisos();
        }
      });
    } else if (periodOrRatesChanged || remindersChanged) {
      scheduleMicrotask(() {
        if (_disposed) return;
        _recalcularResumen();
        notifyListeners();
        if (remindersChanged) {
          _reprogramarNotificaciones();
        }
      });
    }
  }

  Future<void> cargarCompromisos() async {
    final int rev = ++_loadRevision;
    _isLoading = true;
    try {
      await _repository.reconciliarConGastosEliminados(now: _now());
      final plantillas = await _repository.obtenerPlantillas();
      final ocurrencias = await _repository.obtenerOcurrencias();
      if (_disposed || rev != _loadRevision) return;

      _plantillas = plantillas;
      _ocurrencias = ocurrencias;
      _recalcularResumen();
      _isLoading = false;
      notifyListeners();
      await _reprogramarNotificaciones();
    } catch (e) {
      debugPrint('CommitmentsProvider: Error cargando compromisos: $e');
      if (!_disposed && rev == _loadRevision) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<GastoFijoModel> guardarPlantilla(GastoFijoModel plantilla) async {
    final saved = await _repository.guardarPlantilla(plantilla, now: _now());
    await cargarCompromisos();
    _solicitarSync();
    return saved;
  }

  Future<void> togglePausarPlantilla(GastoFijoModel plantilla) async {
    final updated = plantilla.copyWith(activo: !plantilla.activo);
    await _repository.guardarPlantilla(updated, now: _now());
    await cargarCompromisos();
    _solicitarSync();
  }

  Future<void> eliminarPlantilla(String uuid) async {
    await _repository.eliminarPlantilla(uuid, now: _now());
    await cargarCompromisos();
    _solicitarSync();
  }

  Future<void> omitirOcurrencia({
    required String plantillaUuid,
    required String fechaProgramada,
  }) async {
    await _repository.omitirOcurrencia(
      plantillaUuid: plantillaUuid,
      fechaProgramada: fechaProgramada,
      now: _now(),
    );
    await cargarCompromisos();
    _solicitarSync();
  }

  Future<void> reactivarOcurrencia(String clave) async {
    await _repository.reactivarOcurrencia(clave, now: _now());
    await cargarCompromisos();
    _solicitarSync();
  }

  Future<int> registrarPagoCompromiso({
    required GastoModel gasto,
    List<ItemGastoModel> items = const [],
    required String plantillaUuid,
    required String fechaProgramada,
  }) async {
    final id = await _repository.registrarPagoCompromiso(
      gasto: gasto,
      items: items,
      plantillaUuid: plantillaUuid,
      fechaProgramada: fechaProgramada,
      now: _now(),
    );
    await cargarCompromisos();
    _solicitarSync();
    return id;
  }

  void _recalcularResumen() {
    _resumen = RecurrenceEngine.evaluarMes(
      plantillas: _plantillas,
      ocurrencias: _ocurrencias,
      anio: _selectedYear,
      mes: _selectedMonth,
      hoy: _now(),
      tasaUsd: _tasaUsd,
      tasaEur: _tasaEur,
      tasaUsdt: _tasaUsdt,
    );
  }

  Future<void> _reprogramarNotificaciones() async {
    if (!_scheduleNotifications) return;
    try {
      await _notificationService.syncCommitmentReminders(
        plantillas: _plantillas,
        ocurrencias: _ocurrencias,
        enabledGlobal: _recordatoriosGlobalesActivos,
        currentDate: _now(),
      );
    } catch (e) {
      debugPrint('CommitmentsProvider: Error reprogramando notificaciones: $e');
    }
  }

  void _solicitarSync() {
    _syncCoordinator.requestDebounced(SyncTrigger.escritura);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
