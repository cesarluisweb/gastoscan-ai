import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import '../data/repositories/habito_repository.dart';
import '../domain/habitos/habito_engine.dart';
import '../domain/habitos/habito_models.dart';
import '../services/sync_coordinator.dart';

/// Proveedor de estado para Hábitos Financieros y Rachas Protegidas (`RET-01`).
class HabitosProvider extends ChangeNotifier {
  final HabitoRepository _repository;
  final SyncCoordinator? _syncCoordinator;
  final DateTime Function() _clock;
  final bool _enableMidnightTimer;

  HabitoSnapshot? _snapshot;
  bool _isLoading = false;
  int _revision = 0;
  int _lastObservedGastoMutation = -1;
  bool _disposed = false;
  Timer? _midnightTimer;
  SyncStatus? _lastSyncStatus;

  HabitosProvider({
    HabitoRepository? repository,
    SyncCoordinator? syncCoordinator,
    DateTime Function()? clock,
    bool autoLoad = true,
    bool enableMidnightTimer = true,
  })  : _repository = repository ?? HabitoRepository(),
        _syncCoordinator = syncCoordinator ?? (autoLoad ? SyncCoordinator.instance : null),
        _clock = clock ?? DateTime.now,
        _enableMidnightTimer = enableMidnightTimer {
    _syncCoordinator?.stateNotifier.addListener(_onSyncCoordinatorChanged);
    if (autoLoad) {
      unawaited(cargarDatos());
    }
    if (_enableMidnightTimer && autoLoad) {
      _programarCambioDeDia();
    }
  }

  HabitoSnapshot? get snapshot => _snapshot;
  bool get isLoading => _isLoading;

  /// Indica si el usuario tiene sesión vinculada con cuenta Google/email (no anónima).
  bool get isSignedInAccount {
    try {
      if (Firebase.apps.isEmpty) return false;
      final user = FirebaseAuth.instance.currentUser;
      return user != null && !user.isAnonymous;
    } catch (e) {
      debugPrint('HabitosProvider: Error consultando sesión de FirebaseAuth: $e');
      return false;
    }
  }

  void _onSyncCoordinatorChanged() {
    final coord = _syncCoordinator;
    if (coord == null || _disposed) return;
    final currentStatus = coord.state.status;
    if (currentStatus == SyncStatus.completada && _lastSyncStatus != SyncStatus.completada) {
      unawaited(cargarDatos());
    }
    _lastSyncStatus = currentStatus;
  }

  /// Sincroniza cambios provenientes de `GastoProvider` (guardado, edición, borrado o cambio de cuenta).
  void syncFromGastoProvider(
    int mutationCount, {
    String? lastSavedActiveGastoFecha,
  }) {
    if (_disposed) return;
    if (_lastObservedGastoMutation == -1) {
      _lastObservedGastoMutation = mutationCount;
      return;
    }
    if (mutationCount == _lastObservedGastoMutation) return;
    _lastObservedGastoMutation = mutationCount;

    // Diferir en microtask para nunca disparar notifyListeners() sincrónicamente durante build()
    scheduleMicrotask(() {
      if (_disposed) return;
      if (lastSavedActiveGastoFecha != null && lastSavedActiveGastoFecha.isNotEmpty) {
        unawaited(onGastoActivoGuardadoEnFecha(lastSavedActiveGastoFecha));
      } else {
        unawaited(cargarDatos());
      }
    });
  }

  Future<void> onGastoActivoGuardadoEnFecha(
    String fechaGastoIso, {
    DateTime? currentDate,
  }) async {
    try {
      final revoked = await _repository.revocarSinGastoSiExiste(
        fechaGastoIso,
        now: currentDate ?? _clock(),
      );
      if (revoked) {
        _syncCoordinator?.notifyLocalChange();
      }
    } catch (e) {
      debugPrint('HabitosProvider: Error revocando sin_gasto al guardar gasto: $e');
    }
    await cargarDatos(currentDate: currentDate);
  }

  Future<void> cargarDatos({DateTime? currentDate}) async {
    if (_disposed) return;
    final int myRevision = ++_revision;
    _isLoading = true;
    if (_snapshot == null) {
      notifyListeners();
    }

    try {
      final now = currentDate ?? _clock();
      final freezeDesde = await _repository.obtenerOInicializarFreezeActivoDesde(
        currentDate: now,
      );
      if (_disposed || myRevision != _revision) return;

      final gastosInputs = await _repository.obtenerInputsGastos();
      if (_disposed || myRevision != _revision) return;

      final registros = await _repository.obtenerRegistrosHabito();
      if (_disposed || myRevision != _revision) return;

      _snapshot = HabitoEngine.evaluar(
        gastos: gastosInputs,
        registrosHabito: registros,
        freezeActivoDesdeIso: freezeDesde,
        currentDate: now,
      );
    } catch (e) {
      debugPrint('HabitosProvider: Error al cargar hábitos: $e');
    } finally {
      if (!_disposed && myRevision == _revision) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Confirma `"Hoy no gasté nada"` para el día actual.
  Future<bool> confirmarSinGastoHoy({DateTime? currentDate}) async {
    try {
      final now = currentDate ?? _clock();
      final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));

      if (_snapshot == null || _snapshot!.hoyIso != hoyIso) {
        await cargarDatos(currentDate: now);
      }
      final snap = _snapshot;
      if (snap == null || !snap.puedeConfirmarSinGastoHoy) {
        return false;
      }

      await _repository.confirmarSinGasto(hoyIso, now: now);
      await cargarDatos(currentDate: now);
      _syncCoordinator?.notifyLocalChange();
      return true;
    } catch (e) {
      debugPrint('HabitosProvider: Error confirmando sin gasto hoy: $e');
      return false;
    }
  }

  /// Retira la confirmación `"Hoy no gasté nada"` del día actual (Deshacer / Quitar).
  Future<bool> revocarSinGastoHoy({DateTime? currentDate}) async {
    try {
      final now = currentDate ?? _clock();
      final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));
      final revoked = await _repository.revocarSinGastoSiExiste(hoyIso, now: now);
      if (!revoked) return false;
      await cargarDatos(currentDate: now);
      _syncCoordinator?.notifyLocalChange();
      return true;
    } catch (e) {
      debugPrint('HabitosProvider: Error revocando sin gasto hoy: $e');
      return false;
    }
  }

  /// Puesta al día semanal: confirma que no hubo gastos en un día reciente (`fechaTarget`).
  Future<bool> registrarRecuperacionSinGasto(
    String fechaTarget, {
    DateTime? currentDate,
  }) async {
    try {
      final now = currentDate ?? _clock();
      final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));

      if (_snapshot == null || _snapshot!.hoyIso != hoyIso) {
        await cargarDatos(currentDate: now);
      }
      final snap = _snapshot;
      if (snap == null || !snap.puestaAlDiaDisponibleEstaSemana) return false;

      final esRecuperable = snap.diasRecuperables.any((d) => d.fechaIso == fechaTarget);
      if (!esRecuperable) return false;

      await _repository.registrarRecuperacion(
        fechaTarget: fechaTarget,
        modo: HabitoDiaRecord.modoSinGasto,
        recuperadoEnIso: hoyIso,
        now: now,
      );
      await cargarDatos(currentDate: now);
      _syncCoordinator?.notifyLocalChange();
      return true;
    } catch (e) {
      debugPrint('HabitosProvider: Error en puesta al día sin gasto ($fechaTarget): $e');
      return false;
    }
  }

  /// Puesta al día semanal: vincula un gasto recién guardado en `ReviewExpenseScreen` al día recuperado.
  Future<bool> registrarRecuperacionConGasto({
    required String fechaTarget,
    required String gastoUuid,
    DateTime? currentDate,
  }) async {
    try {
      final now = currentDate ?? _clock();
      final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));

      if (_snapshot == null || _snapshot!.hoyIso != hoyIso) {
        await cargarDatos(currentDate: now);
      }
      final snap = _snapshot;
      if (snap == null || !snap.puestaAlDiaDisponibleEstaSemana) return false;
      final esRecuperable = snap.diasRecuperables.any((d) => d.fechaIso == fechaTarget);
      if (!esRecuperable) return false;

      await _repository.registrarRecuperacion(
        fechaTarget: fechaTarget,
        modo: HabitoDiaRecord.modoGasto,
        recuperadoEnIso: hoyIso,
        gastoUuid: gastoUuid,
        now: now,
      );
      await cargarDatos(currentDate: now);
      _syncCoordinator?.notifyLocalChange();
      return true;
    } catch (e) {
      debugPrint('HabitosProvider: Error en puesta al día con gasto ($fechaTarget): $e');
      return false;
    }
  }

  /// Verifica si el reloj local cruzó medianoche al reanudar la app.
  void verificarCambioDeDia() {
    if (_disposed) return;
    final now = _clock();
    final hoyIso = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));
    if (_snapshot == null || _snapshot!.hoyIso != hoyIso) {
      unawaited(cargarDatos(currentDate: now));
    }
    if (_enableMidnightTimer) {
      _programarCambioDeDia();
    }
  }

  void _programarCambioDeDia() {
    _midnightTimer?.cancel();
    if (_disposed) return;
    final now = _clock();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 2);
    final delay = nextMidnight.difference(now);
    final safeDelay = delay.isNegative ? const Duration(seconds: 5) : delay;
    _midnightTimer = Timer(safeDelay, () {
      if (_disposed) return;
      unawaited(cargarDatos());
      _programarCambioDeDia();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _midnightTimer?.cancel();
    _syncCoordinator?.stateNotifier.removeListener(_onSyncCoordinatorChanged);
    super.dispose();
  }
}
