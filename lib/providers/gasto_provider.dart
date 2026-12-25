import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_constants.dart';
import '../data/models/gasto_model.dart';
import '../data/models/item_gasto_model.dart';
import '../data/repositories/gasto_repository.dart';
import '../data/datasources/local/database_helper.dart';
import '../domain/finance/periodo_observado.dart';
import '../domain/finance/savings_health_models.dart';
import '../domain/finance/savings_health_calculator.dart';
import '../services/notification_service.dart';
import '../services/receipt_photo_registry.dart';
import '../services/sync_service.dart';
import '../services/sync_coordinator.dart';
import '../services/exchange_rate_service.dart';
import '../domain/monetary/rate_market.dart';
import '../domain/monetary/resumen_lente_monetario.dart';

/// Configuración presupuestaria completa proveniente de un mes parcial anterior
/// que requiere confirmación explícita del usuario antes de aplicarse al mes actual.
class PresupuestoPropuesto {
  final int anioOrigen;
  final int mesOrigen;
  final double general;
  final double metaAhorro;
  final String moneda;
  final Map<String, double> categorias;

  const PresupuestoPropuesto({
    required this.anioOrigen,
    required this.mesOrigen,
    required this.general,
    required this.metaAhorro,
    required this.moneda,
    required this.categorias,
  });

  bool get tieneContenido =>
      general > 0 || metaAhorro > 0 || categorias.isNotEmpty;
}

class GastoProvider with ChangeNotifier {
  final GastoRepository _repository;
  final SyncService _syncService;
  final SyncCoordinator _syncCoordinator;

  List<GastoModel> _gastos = [];
  bool _isLoading = false;
  bool _didInitialReceiptRecovery = false;
  String? _errorMessage;
  int _dataMutationCount = 0;
  String? _lastSavedActiveGastoFecha;

  int get dataMutationCount => _dataMutationCount;
  String? get lastSavedActiveGastoFecha => _lastSavedActiveGastoFecha;

  int _selectedYear = DateTime.now().year;
  int _selectedMonth = DateTime.now().month;

  double _totalMesUsd = 0.0;
  double _totalMesVes = 0.0;
  double _totalMesUsdt = 0.0;
  double _presupuestoGeneral = 0.0;
  double _metaAhorro = 0.0;
  String _monedaPresupuesto = 'USD';
  Map<String, double> _totalesPorCategoria = {};
  Map<String, double> _totalesPorCategoriaVes = {};
  Map<String, double> _totalesPorCategoriaUsdt = {};
  Map<String, double> _totalesPorCategoriaEur = {};
  double _totalMesEur = 0.0;
  ResumenLenteMonetario _resumenUsd = const ResumenLenteMonetario(monedaLente: 'USD');
  ResumenLenteMonetario _resumenVes = const ResumenLenteMonetario(monedaLente: 'VES');
  ResumenLenteMonetario _resumenUsdt = const ResumenLenteMonetario(monedaLente: 'USDT');
  ResumenLenteMonetario _resumenEur = const ResumenLenteMonetario(monedaLente: 'EUR');
  Map<String, double> _presupuestosPorCategoria = {};
  bool _presupuestoEsAdoptado = false;
  double _tasaUsd = 0.0;
  double _tasaEur = 0.0;
  bool _hasPendingReplaceBlock = false;
  Map<String, int>? _ultimoMesConGastos;
  PeriodoObservado? _periodoObservado;
  PeriodoObservado? _periodoObservadoMesAnterior;
  PresupuestoPropuesto? _presupuestoPropuesto;
  DateTime? _nowOverrideForTesting;
  List<String>? _frequentCommercesCache;
  int _frequentCommercesCacheEpoch = 0;
  DateTime _lastUserActivityTime = DateTime.now();

  bool get hasPendingReplaceBlock => _hasPendingReplaceBlock;
  Map<String, int>? get ultimoMesConGastos => _ultimoMesConGastos;
  PeriodoObservado? get periodoObservado => _periodoObservado;
  PeriodoObservado? get periodoObservadoMesAnterior => _periodoObservadoMesAnterior;
  PresupuestoPropuesto? get presupuestoPropuesto => _presupuestoPropuesto;

  @visibleForTesting
  set nowOverrideForTesting(DateTime? value) => _nowOverrideForTesting = value;

  void registrarInteraccion() {
    _lastUserActivityTime = DateTime.now();
  }

  /// Restablece el mes y año seleccionados al mes actual (DateTime.now())
  void resetearAMesActual() {
    final now = DateTime.now();
    if (_selectedYear != now.year || _selectedMonth != now.month) {
      cambiarMes(now.year, now.month);
    }
  }

  /// Verifica y reajusta al mes actual cuando la app reanuda desde segundo plano.
  /// Si pasaron más de 30 minutos desde la última interacción y el usuario estaba en un
  /// mes sin gastos o en un año histórico, regresa de forma transparente al mes en curso.
  void verificarReanudacionMesActual() {
    final now = DateTime.now();
    final minutosInactivo = now.difference(_lastUserActivityTime).inMinutes;
    final esMesActual = (_selectedYear == now.year && _selectedMonth == now.month);

    if (!esMesActual) {
      if (_gastos.isEmpty || _selectedYear < now.year || minutosInactivo >= 30) {
        cambiarMes(now.year, now.month);
      }
    }
    _lastUserActivityTime = now;
  }

  Future<void> checkPendingReplaceBlock() async {
    final user = _syncService.currentUser;
    if (user == null || user.isAnonymous) {
      _hasPendingReplaceBlock = false;
    } else {
      final prefs = await SharedPreferences.getInstance();
      _hasPendingReplaceBlock = prefs.getBool('sync_pending_replace_${user.uid}') == true;
    }
    notifyListeners();
  }

  Future<String?> retryPendingReplace() async {
    final error = await _syncService.retryPendingReplace();
    if (error == null) {
      _hasPendingReplaceBlock = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('presupuesto_mensual');
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
    }
    notifyListeners();
    return error;
  }

  void setTasasReferencia({double? tasaUsd, double? tasaEur}) {
    if (isValidMonetaryRate(tasaUsd)) _tasaUsd = (tasaUsd as num).toDouble();
    if (isValidMonetaryRate(tasaEur)) _tasaEur = (tasaEur as num).toDouble();
  }

  double get tasaUsd => _tasaUsd;
  double get tasaEur => _tasaEur;

  List<GastoModel> get gastos => _gastos;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  int get selectedYear => _selectedYear;
  int get selectedMonth => _selectedMonth;
  double get totalMesUsd => _totalMesUsd;
  double get totalMesVes => _totalMesVes;
  double get totalMesUsdt => _totalMesUsdt;
  double get totalMesEur => _totalMesEur;
  ResumenLenteMonetario get resumenUsd => _resumenUsd;
  ResumenLenteMonetario get resumenVes => _resumenVes;
  ResumenLenteMonetario get resumenUsdt => _resumenUsdt;
  ResumenLenteMonetario get resumenEur => _resumenEur;

  ResumenLenteMonetario getResumenLente(String lente) {
    switch (lente.toUpperCase().trim()) {
      case 'VES':
        return _resumenVes;
      case 'USDT':
        return _resumenUsdt;
      case 'EUR':
        return _resumenEur;
      case 'USD':
      default:
        return _resumenUsd;
    }
  }
  double get presupuestoGeneral => _presupuestoGeneral;
  double get metaAhorro => _metaAhorro;
  String get monedaPresupuesto => _monedaPresupuesto;
  bool get presupuestoEsAdoptado => _presupuestoEsAdoptado;
  Map<String, double> get totalesPorCategoria => _totalesPorCategoria;
  Map<String, double> get totalesPorCategoriaVes =>
      _totalesPorCategoriaVes.isNotEmpty ? _totalesPorCategoriaVes : _totalesPorCategoria;
  Map<String, double> get totalesPorCategoriaUsdt =>
      _totalesPorCategoriaUsdt.isNotEmpty ? _totalesPorCategoriaUsdt : _totalesPorCategoria;
  Map<String, double> get totalesPorCategoriaEur =>
      _totalesPorCategoriaEur.isNotEmpty ? _totalesPorCategoriaEur : _totalesPorCategoria;

  Map<String, double> get presupuestosPorCategoria => _presupuestosPorCategoria;

  SavingsHealthSnapshot get savingsSnapshot {
    final double gastoAcumulado;
    if (_monedaPresupuesto == 'VES') {
      gastoAcumulado = _totalMesVes;
    } else if (_monedaPresupuesto == 'USDT') {
      gastoAcumulado = _totalMesUsdt;
    } else if (_monedaPresupuesto == 'EUR') {
      gastoAcumulado = _totalMesEur;
    } else {
      gastoAcumulado = _totalMesUsd;
    }

    final now = _nowOverrideForTesting ?? DateTime.now();
    final isCurrentMonth = (now.year == _selectedYear && now.month == _selectedMonth);
    final totalDias = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
    final diaActual = isCurrentMonth ? now.day : totalDias;

    final periodo = _periodoObservado;
    if (periodo != null) {
      final double gastoEnVentana = periodo.esNormal
          ? gastoAcumulado
          : periodo.calcularGastoEnVentana(
              _gastos,
              moneda: _monedaPresupuesto,
              tasaUsd: _tasaUsd,
              tasaEur: _tasaEur,
            );
      return SavingsHealthCalculator.calculate(
        presupuestoGeneral: _presupuestoGeneral,
        metaAhorro: _metaAhorro,
        gastoAcumulado: gastoAcumulado,
        diaActual: diaActual,
        diasTotalesMes: totalDias,
        moneda: _monedaPresupuesto,
        periodoObservado: periodo,
        gastoEnVentana: gastoEnVentana,
      );
    }

    return SavingsHealthCalculator.calculate(
      presupuestoGeneral: _presupuestoGeneral,
      metaAhorro: _metaAhorro,
      gastoAcumulado: gastoAcumulado,
      diaActual: diaActual,
      diasTotalesMes: totalDias,
      moneda: _monedaPresupuesto,
    );
  }

  /// Calcula el gasto dentro de la ventana observada en la moneda del lente activo.
  double calcularGastoEnVentanaParaLente(
    String monedaLente, {
    required double totalMesEnLente,
    double? tasaUsd,
    double? tasaEur,
  }) {
    final periodo = _periodoObservado;
    if (periodo == null || periodo.esNormal) {
      return totalMesEnLente;
    }
    if (!periodo.esMesParcial) {
      return 0.0;
    }
    return periodo.calcularGastoEnVentana(
      _gastos,
      moneda: monedaLente,
      tasaUsd: tasaUsd ?? _tasaUsd,
      tasaEur: tasaEur ?? _tasaEur,
    );
  }

  GastoProvider({
    GastoRepository? repository,
    SyncService? syncService,
    SyncCoordinator? syncCoordinator,
    bool autoLoad = true,
  })  : _repository = repository ?? GastoRepository(),
        _syncService = syncService ?? SyncService(repository: repository ?? GastoRepository()),
        _syncCoordinator = syncCoordinator ?? SyncCoordinator.instance {
    _syncCoordinator.stateNotifier.addListener(_onSyncStateChanged);
    if (autoLoad) {
      cargarDatos();
    }
  }

  void _onSyncStateChanged() {
    if (_disposed || _isLoading) return;
    final periodo = _periodoObservado;
    if (periodo != null &&
        periodo.esDesconocido &&
        _syncCoordinator.lastSuccessfulSync != null) {
      cargarDatos();
    }
  }

  static String _formatIsoDay(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<PeriodoObservado?> _resolverPeriodoObservadoParaMes(
    int anio,
    int mes,
    List<GastoModel> gastosDelMes, {
    required bool esDesconocido,
    required DateTime? referenceNow,
  }) async {
    try {
      if (esDesconocido) {
        return PeriodoObservado.calcular(
          anio: anio,
          mes: mes,
          gastosMes: gastosDelMes,
          esDesconocido: true,
          currentDate: referenceNow,
        );
      }

      final startMonth = DateTime(anio, mes, 1);
      final endMonth = DateTime(anio, mes + 1, 0);
      final mesCandidatesStart = _formatIsoDay(
        startMonth.subtract(const Duration(days: 1)),
      );
      final mesCandidatesEnd = _formatIsoDay(
        endMonth.add(const Duration(days: 1)),
      );
      final prevCandidatesStart = _formatIsoDay(
        startMonth.subtract(
          const Duration(days: PeriodoObservado.kMaxBrechaContinuidadDias + 2),
        ),
      );
      final prevCandidatesEnd = _formatIsoDay(
        startMonth.add(const Duration(days: 1)),
      );

      final creadoEnMes = await _repository.obtenerCreadoEnEnRango(
        mesCandidatesStart,
        mesCandidatesEnd,
      );
      final creadoEnAnteriores = await _repository.obtenerCreadoEnEnRango(
        prevCandidatesStart,
        prevCandidatesEnd,
      );
      final tienePrevios = await _repository.tieneGastosActivosAntesDe(anio, mes);

      return PeriodoObservado.calcular(
        anio: anio,
        mes: mes,
        gastosMes: gastosDelMes,
        creadoEnCandidatosMes: creadoEnMes,
        creadoEnCandidatosAnteriores: creadoEnAnteriores,
        tieneGastosActivosPrevios: tienePrevios,
        esDesconocido: false,
        currentDate: referenceNow,
      );
    } catch (e) {
      debugPrint('GastoProvider: Error calculando PeriodoObservado($anio-$mes): $e');
      return null;
    }
  }

  SharedPreferences? _prefsInstance;
  @visibleForTesting
  set prefsInstance(SharedPreferences? prefs) => _prefsInstance = prefs;

  Future<void> cargarDatos() async {
    invalidarComerciosFrecuentesCache();
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      try {
        final prefs = _prefsInstance ?? await SharedPreferences.getInstance();
        final purgeResult = await ExchangeRateService.ensureCacheHistoricaPurgada(prefsInstance: prefs);
        if (purgeResult != -1) {
          double? cachedUsd;
          final rawEsManual = prefs.get('pref_es_tasa_manual_usd');
          final bool esTasaManual = rawEsManual is bool ? rawEsManual : false;
          final rawManual = prefs.get(AppConstants.prefTasaCambio);
          final rawAuto = prefs.get('cached_rate_usd');

          if (esTasaManual && isValidMonetaryRate(rawManual)) {
            // Tasa manual global prevalece al reiniciar mientras no haya conexión (D-05 / NEW-3b)
            cachedUsd = (rawManual as num).toDouble();
          } else if (isValidMonetaryRate(rawAuto)) {
            cachedUsd = (rawAuto as num).toDouble();
          } else if (isValidMonetaryRate(rawManual)) {
            cachedUsd = (rawManual as num).toDouble();
          }
          _tasaUsd = cachedUsd ?? 0.0;

          final rawEur = prefs.get('cached_rate_eur');
          _tasaEur = isValidMonetaryRate(rawEur) ? (rawEur as num).toDouble() : 0.0;
        } else {
          debugPrint('GastoProvider: Purga fallida (-1). Se omite caché local no verificada.');
          _tasaUsd = 0.0;
          _tasaEur = 0.0;
        }
      } catch (e) {
        debugPrint('GastoProvider: Error al cargar tasas desde SharedPreferences: $e');
        _tasaUsd = 0.0;
        _tasaEur = 0.0;
      }

      await checkPendingReplaceBlock();
      if (!_didInitialReceiptRecovery) {
        _didInitialReceiptRecovery = true;
        await ReceiptPhotoRegistry.reconcileMissingPhotos(repository: _repository);
      }
      _gastos = await _repository.obtenerGastosPorMes(_selectedYear, _selectedMonth);
      _ultimoMesConGastos = await _repository.obtenerUltimoMesConGastos();

      try {
        final user = _syncService.currentUser;
        final bool sesionAutenticada = user != null && !user.isAnonymous;
        final int totalActivosLocales = await _repository.obtenerConteoGastosActivos();
        final bool esDesconocido = sesionAutenticada &&
            totalActivosLocales == 0 &&
            _syncCoordinator.lastSuccessfulSync == null;

        _periodoObservado = await _resolverPeriodoObservadoParaMes(
          _selectedYear,
          _selectedMonth,
          _gastos,
          esDesconocido: esDesconocido,
          referenceNow: _nowOverrideForTesting,
        );

        final prevYear = _selectedMonth == 1 ? _selectedYear - 1 : _selectedYear;
        final prevMonth = _selectedMonth == 1 ? 12 : _selectedMonth - 1;
        final prevGastos = esDesconocido
            ? const <GastoModel>[]
            : await _repository.obtenerGastosPorMes(prevYear, prevMonth);
        _periodoObservadoMesAnterior = await _resolverPeriodoObservadoParaMes(
          prevYear,
          prevMonth,
          prevGastos,
          esDesconocido: esDesconocido,
          referenceNow: _nowOverrideForTesting,
        );
      } catch (e) {
        debugPrint('GastoProvider: Error evaluando periodos observados: $e');
        _periodoObservado = null;
        _periodoObservadoMesAnterior = null;
      }
      
      _resumenUsd = ResumenLenteMonetario.calcular(monedaLente: 'USD', gastos: _gastos);
      _resumenVes = ResumenLenteMonetario.calcular(monedaLente: 'VES', gastos: _gastos);
      _resumenUsdt = ResumenLenteMonetario.calcular(monedaLente: 'USDT', gastos: _gastos);
      _resumenEur = ResumenLenteMonetario.calcular(monedaLente: 'EUR', gastos: _gastos);

      _totalMesUsd = _resumenUsd.totalMostradoDisplay;
      _totalMesVes = _resumenVes.totalMostradoDisplay;
      _totalMesUsdt = _resumenUsdt.totalMostradoDisplay;
      _totalMesEur = _resumenEur.totalMostradoDisplay;

      _totalesPorCategoria = await _repository.obtenerTotalesPorCategoria(_selectedYear, _selectedMonth, moneda: 'USD');
      _totalesPorCategoriaVes = await _repository.obtenerTotalesPorCategoria(_selectedYear, _selectedMonth, moneda: 'VES');
      _totalesPorCategoriaUsdt = await _repository.obtenerTotalesPorCategoria(_selectedYear, _selectedMonth, moneda: 'USDT');
      _totalesPorCategoriaEur = await _repository.obtenerTotalesPorCategoria(_selectedYear, _selectedMonth, moneda: 'EUR');

      _presupuestoGeneral = await _repository.obtenerPresupuestoGeneralMes(_selectedYear, _selectedMonth);
      _metaAhorro = await _repository.obtenerMetaAhorroMes(_selectedYear, _selectedMonth);
      _monedaPresupuesto = await _repository.obtenerMonedaPresupuestoGeneralMes(_selectedYear, _selectedMonth);
      _presupuestosPorCategoria = await _repository.obtenerPresupuestosCategoriasMes(_selectedYear, _selectedMonth);
      _presupuestoEsAdoptado = false;
      _presupuestoPropuesto = null;

      // Si este mes no tiene registros de presupuesto en BD, adoptar en memoria la configuración
      // del presupuesto más reciente configurado previamente (sin escribir filas fantasmas en SQLite).
      // Si el mes origen fue un mes parcial tardío (o sin cobertura), exponer como propuesta explícita
      // en vez de adoptar/consolidar en silencio.
      if (_presupuestoGeneral == 0.0 && _metaAhorro == 0.0 && _presupuestosPorCategoria.isEmpty) {
        final ultimo = await _repository.obtenerUltimoPresupuestoConfigurado(
          antesDeAnio: _selectedYear,
          antesDeMes: _selectedMonth,
          estrictamenteAnterior: true,
        );

        if (ultimo != null) {
          final prevGeneral = (ultimo['presupuesto_general'] as num?)?.toDouble() ?? 0.0;
          final prevMeta = (ultimo['meta_ahorro'] as num?)?.toDouble() ?? 0.0;
          final prevMoneda = (ultimo['moneda'] as String?) ?? 'USD';
          final prevCats = (ultimo['categorias'] as Map<String, double>?) ?? {};
          final origAnio = (ultimo['anio'] as num?)?.toInt();
          final origMes = (ultimo['mes'] as num?)?.toInt();

          if (prevGeneral > 0 || prevMeta > 0 || prevCats.isNotEmpty) {
            bool requiereConfirmacion = false;
            if (origAnio != null && origMes != null && origAnio > 0 && origMes >= 1 && origMes <= 12) {
              PeriodoObservado? periodoOrigen;
              final prevPeriodo = _periodoObservadoMesAnterior;
              if (prevPeriodo != null &&
                  prevPeriodo.anio == origAnio &&
                  prevPeriodo.mes == origMes) {
                periodoOrigen = prevPeriodo;
              } else if (!(_periodoObservado?.esDesconocido ?? false)) {
                final gastosOrigen = await _repository.obtenerGastosPorMes(origAnio, origMes);
                periodoOrigen = await _resolverPeriodoObservadoParaMes(
                  origAnio,
                  origMes,
                  gastosOrigen,
                  esDesconocido: false,
                  referenceNow: _nowOverrideForTesting,
                );
              }
              if (periodoOrigen != null && periodoOrigen.requiereConfirmacionDeContinuidad) {
                requiereConfirmacion = true;
              }
            }

            if (requiereConfirmacion && origAnio != null && origMes != null) {
              bool descartada = false;
              try {
                final prefs = _prefsInstance ?? await SharedPreferences.getInstance();
                descartada = prefs.getBool(
                      'dismissed_budget_proposal_${_selectedYear}_$_selectedMonth',
                    ) ==
                    true;
              } catch (e) {
                debugPrint('GastoProvider: Error leyendo bandera de propuesta descartada: $e');
              }
              if (!descartada) {
                _presupuestoPropuesto = PresupuestoPropuesto(
                  anioOrigen: origAnio,
                  mesOrigen: origMes,
                  general: prevGeneral,
                  metaAhorro: prevMeta,
                  moneda: prevMoneda,
                  categorias: Map<String, double>.unmodifiable(prevCats),
                );
              }
            } else {
              _presupuestoGeneral = prevGeneral;
              _metaAhorro = prevMeta;
              _monedaPresupuesto = prevMoneda;
              _presupuestosPorCategoria = prevCats;
              _presupuestoEsAdoptado = true;
            }
          }
        }
      }
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al cargar los gastos: ${e.toString()}');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _consolidarPresupuestoAdoptadoSiAplica() async {
    if (!_presupuestoEsAdoptado) return;
    try {
      if (_presupuestoGeneral > 0 || _metaAhorro > 0) {
        await _repository.guardarPresupuestoGeneralMes(
          _selectedYear,
          _selectedMonth,
          _presupuestoGeneral,
          moneda: _monedaPresupuesto,
          metaAhorro: _metaAhorro,
        );
      }
      if (_presupuestosPorCategoria.isNotEmpty) {
        await _repository.guardarPresupuestosCategoriasMes(
          _selectedYear,
          _selectedMonth,
          _presupuestosPorCategoria,
          moneda: _monedaPresupuesto,
        );
      }
      _presupuestoEsAdoptado = false;
    } catch (e) {
      debugPrint('Error al consolidar presupuesto adoptado: $e');
    }
  }

  String _mapHumanFriendlyError(dynamic e, String defaultMessage) {
    final str = e.toString();
    if (str.contains('SocketException') || str.contains('Failed host lookup') || str.contains('ClientException')) {
      return 'No hay conexión a internet para sincronizar con la nube.';
    }
    if (str.contains('DatabaseException') || str.contains('sqflite')) {
      return 'Error al acceder a la base de datos local.';
    }
    return defaultMessage;
  }

  Future<int> repararTasasHistoricas({
    double tasaFallback = AppConstants.defaultTasaCambio,
    bool dryRun = true,
  }) async {
    final count = await _repository.repararTasasHistoricasIncompletas(
      tasaFallback: tasaFallback,
      dryRun: dryRun,
    );
    if (!dryRun && count > 0) {
      await cargarDatos();
    }
    return count;
  }

  Future<bool> agregarGasto(GastoModel gasto, List<ItemGastoModel> items, {List<int>? shoppingItemIds}) async {
    _errorMessage = null;
    try {
      await _consolidarPresupuestoAdoptadoSiAplica();
      final newId = await _repository.guardarGasto(gasto, items);
      if (gasto.rutaFotoLocal != null && gasto.rutaFotoLocal!.isNotEmpty) {
        await ReceiptPhotoRegistry.register(gasto.uuid, gasto.rutaFotoLocal!);
      }
      
      if (shoppingItemIds != null && shoppingItemIds.isNotEmpty) {
        final dbHelper = DatabaseHelper.instance;
        await dbHelper.markShoppingItemsAsPurchased(shoppingItemIds, newId);
      }

      final fechaParts = gasto.fecha.split('-');
      if (fechaParts.length >= 2) {
        final parsedYear = int.tryParse(fechaParts[0]);
        final parsedMonth = int.tryParse(fechaParts[1]);
        if (parsedYear != null &&
            parsedMonth != null &&
            parsedYear >= 2000 &&
            parsedMonth >= 1 &&
            parsedMonth <= 12) {
          _selectedYear = parsedYear;
          _selectedMonth = parsedMonth;
        }
      }

      _lastSavedActiveGastoFecha = gasto.fecha;
      _dataMutationCount++;
      await cargarDatos();
      _syncCoordinator.notifyLocalChange();
      NotificationService.instance.recordActivityAndReschedule();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al guardar el gasto: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  /// Elimina el archivo de la foto del comprobante en el teléfono y desvincula la ruta del gasto.
  /// El registro contable del gasto (montos, comercio, fecha, items) se conserva intacto.
  Future<bool> eliminarFotoComprobante(GastoModel gasto) async {
    try {
      if (gasto.rutaFotoLocal != null && gasto.rutaFotoLocal!.isNotEmpty) {
        final file = File(gasto.rutaFotoLocal!);
        if (await file.exists()) {
          await file.delete();
        }
      }
      if (gasto.id != null) {
        await _repository.eliminarRutaFotoLocal(gasto.id!);
      }
      await ReceiptPhotoRegistry.unregister(gasto.uuid);
      await cargarDatos();
      return true;
    } catch (e) {
      debugPrint('Error al eliminar foto del comprobante: $e');
      return false;
    }
  }

  /// Elimina en lote los archivos de fotos de comprobantes en el teléfono y desvincula las rutas.
  /// Los registros de gastos se conservan intactos.
  Future<int> eliminarFotosComprobantes(List<GastoModel> gastos) async {
    if (gastos.isEmpty) return 0;
    final List<int> idsToUpdate = [];
    int deletedCount = 0;

    for (final gasto in gastos) {
      if (gasto.rutaFotoLocal != null && gasto.rutaFotoLocal!.isNotEmpty) {
        try {
          final file = File(gasto.rutaFotoLocal!);
          if (await file.exists()) {
            await file.delete();
          }
        } catch (_) {}
      }
      if (gasto.id != null) {
        idsToUpdate.add(gasto.id!);
        deletedCount++;
      }
    }

    if (idsToUpdate.isNotEmpty) {
      await _repository.eliminarRutasFotosLocales(idsToUpdate);
    }
    await ReceiptPhotoRegistry.unregisterBatch(gastos.map((g) => g.uuid));
    await cargarDatos();
    return deletedCount;
  }

  Future<bool> actualizarGasto(GastoModel gasto, List<ItemGastoModel> items) async {
    _errorMessage = null;
    try {
      final gastoAActualizar = gasto.copyWith(
        actualizadoEn: DateTime.now().toIso8601String(),
        synced: 0
      ); 
      await _repository.actualizarGasto(gastoAActualizar, items);
      if (gastoAActualizar.rutaFotoLocal != null && gastoAActualizar.rutaFotoLocal!.isNotEmpty) {
        await ReceiptPhotoRegistry.register(gastoAActualizar.uuid, gastoAActualizar.rutaFotoLocal!);
      } else {
        await ReceiptPhotoRegistry.unregister(gastoAActualizar.uuid);
      }

      final fechaParts = gastoAActualizar.fecha.split('-');
      if (fechaParts.length >= 2) {
        final parsedYear = int.tryParse(fechaParts[0]);
        final parsedMonth = int.tryParse(fechaParts[1]);
        if (parsedYear != null &&
            parsedMonth != null &&
            parsedYear >= 2000 &&
            parsedMonth >= 1 &&
            parsedMonth <= 12) {
          _selectedYear = parsedYear;
          _selectedMonth = parsedMonth;
        }
      }

      _lastSavedActiveGastoFecha = gastoAActualizar.fecha;
      _dataMutationCount++;
      await cargarDatos();
      _syncCoordinator.notifyLocalChange();
      NotificationService.instance.recordActivityAndReschedule();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al actualizar el gasto: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<String?> vincularCuentaGoogle({bool descartarDatosLocales = false}) async {
    final error = await _syncService.vincularCuentaGoogle(descartarDatosLocales: descartarDatosLocales);
    if (error == null) {
      if (descartarDatosLocales) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('presupuesto_mensual');
        } catch (_) {}
      }
      await checkPendingReplaceBlock();
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos(); // Recargar tras sincronizar
      notifyListeners();
    } else {
      await checkPendingReplaceBlock();
    }
    return error;
  }

  Future<String?> vincularConEmail(String email, String password, {bool descartarDatosLocales = false}) async {
    final error = await _syncService.vincularConEmail(email, password, descartarDatosLocales: descartarDatosLocales);
    if (error == null) {
      if (descartarDatosLocales) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('presupuesto_mensual');
        } catch (_) {}
      }
      await checkPendingReplaceBlock();
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
      notifyListeners();
    } else {
      await checkPendingReplaceBlock();
    }
    return error;
  }

  Future<String?> iniciarSesionConEmail(String email, String password, {bool descartarDatosLocales = false}) async {
    final error = await _syncService.iniciarSesionConEmail(email, password, descartarDatosLocales: descartarDatosLocales);
    if (error == null) {
      if (descartarDatosLocales) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('presupuesto_mensual');
        } catch (_) {}
      }
      await checkPendingReplaceBlock();
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
      notifyListeners();
    } else {
      await checkPendingReplaceBlock();
    }
    return error;
  }

  Future<void> cerrarSesion() async {
    _errorMessage = null;
    try {
      await _syncService.cerrarSesion();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('presupuesto_mensual');
      } catch (_) {}
      await checkPendingReplaceBlock();
      _gastos = [];
      _presupuestoGeneral = 0.0;
      _metaAhorro = 0.0;
      _presupuestosPorCategoria = {};
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
      notifyListeners();
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al cerrar sesión: $e');
      notifyListeners();
    }
  }

  Future<String?> eliminarCuentaYDatos({String? reauthPassword, bool eliminarFotos = false}) async {
    _errorMessage = null;
    try {
      final error = await _syncService.eliminarCuentaYDatos(
        reauthPassword: reauthPassword,
        eliminarFotos: eliminarFotos,
      );
      if (error != null) {
        _errorMessage = error;
        notifyListeners();
        return error;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('presupuesto_mensual');
      } catch (_) {}
      await checkPendingReplaceBlock();
      _gastos = [];
      _presupuestoGeneral = 0.0;
      _metaAhorro = 0.0;
      _presupuestosPorCategoria = {};
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
      notifyListeners();
      return null;
    } catch (e) {
      final err = _mapHumanFriendlyError(e, 'Error al eliminar cuenta: $e');
      _errorMessage = err;
      notifyListeners();
      return err;
    }
  }

  SyncState get syncState => _syncCoordinator.state;
  ValueListenable<SyncState> get syncStateListenable => _syncCoordinator.stateNotifier;

  Future<void> sincronizarConFirestore() async {
    await _syncCoordinator.request(SyncTrigger.manual, forzar: true);
    await cargarDatos();
  }

  Future<bool> eliminarGasto(int id) async {
    _errorMessage = null;
    try {
      await _repository.eliminarGasto(id); // Ahora hace borrado lógico
      _lastSavedActiveGastoFecha = null;
      _dataMutationCount++;
      await cargarDatos();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al eliminar el gasto: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<bool> restaurarGasto(int id) async {
    _errorMessage = null;
    try {
      final restored = await _repository.restaurarGasto(id);
      if (restored <= 0) return false;
      _dataMutationCount++;
      await cargarDatos();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al restaurar el gasto: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  void cambiarMes(int year, int month) {
    _selectedYear = year;
    _selectedMonth = month;
    _lastUserActivityTime = DateTime.now();
    cargarDatos();
  }

  Future<List<GastoModel>> obtenerTodosParaExportar() async {
    return await _repository.obtenerGastos();
  }

  /// Retorna todos los gastos sin filtrar por mes para búsqueda global
  Future<List<GastoModel>> obtenerTodosLosGastos() async {
    try {
      return await _repository.obtenerGastos();
    } catch (_) {
      return _gastos;
    }
  }

  Future<Map<String, PriceHistory>> buscarHistorialPrecios(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async {
    try {
      return await _repository.buscarHistorialPrecios(
        descripcionesNormalizadas,
        excludeGastoId: excludeGastoId,
        comercioActual: comercioActual,
        diasVentana: diasVentana,
        referenceDate: referenceDate,
      );
    } catch (e) {
      debugPrint('Error en GastoProvider.buscarHistorialPrecios: $e');
      return const {};
    }
  }

  Future<Map<String, dynamic>?> buscarPrecioAnterior(String descripcion, {int? excludeGastoId}) async {
    return await _repository.buscarPrecioAnterior(descripcion, excludeGastoId: excludeGastoId);
  }

  void invalidarComerciosFrecuentesCache() {
    _frequentCommercesCache = null;
    _frequentCommercesCacheEpoch++;
  }

  /// Obtiene los comercios más frecuentes con caché en memoria.
  /// Se invalida automáticamente al recargar, guardar, editar, eliminar o sincronizar datos.
  Future<List<String>> obtenerComerciosFrecuentes({
    int limit = 8,
    int windowDays = 180,
    DateTime? referenceDate,
  }) async {
    final useDefaultCache = limit == 8 && windowDays == 180 && referenceDate == null;
    if (useDefaultCache && _frequentCommercesCache != null) {
      return _frequentCommercesCache!;
    }
    final epoch = _frequentCommercesCacheEpoch;
    try {
      final result = await _repository.obtenerComerciosFrecuentes(
        limit: limit,
        windowDays: windowDays,
        referenceDate: referenceDate,
      );
      if (useDefaultCache && epoch == _frequentCommercesCacheEpoch) {
        _frequentCommercesCache = List<String>.unmodifiable(result);
      }
      return result;
    } catch (e, stackTrace) {
      debugPrint('Error en GastoProvider.obtenerComerciosFrecuentes: $e\n$stackTrace');
      return const [];
    }
  }

  /// Confirma en un toque el presupuesto propuesto desde un mes parcial anterior,
  /// preservando general, meta de ahorro y todas las categorías.
  Future<bool> confirmarPresupuestoPropuesto() async {
    final propuesta = _presupuestoPropuesto;
    if (propuesta == null) return false;
    final ok = await guardarTodoElPresupuesto(
      propuesta.general,
      Map<String, double>.from(propuesta.categorias),
      moneda: propuesta.moneda,
      metaAhorro: propuesta.metaAhorro,
    );
    if (ok) {
      _presupuestoPropuesto = null;
      notifyListeners();
    }
    return ok;
  }

  /// Descarta el banner de presupuesto propuesto para el mes actualmente seleccionado.
  Future<void> descartarPresupuestoPropuesto() async {
    _presupuestoPropuesto = null;
    try {
      final prefs = _prefsInstance ?? await SharedPreferences.getInstance();
      await prefs.setBool(
        'dismissed_budget_proposal_${_selectedYear}_$_selectedMonth',
        true,
      );
    } catch (e) {
      debugPrint('GastoProvider: Error guardando descarte de propuesta: $e');
    }
    notifyListeners();
  }

  Future<bool> setPresupuestoGeneral(double monto, {String moneda = 'USD'}) async {
    _errorMessage = null;
    try {
      await _repository.guardarPresupuestoGeneralMes(_selectedYear, _selectedMonth, monto, moneda: moneda);
      _presupuestoGeneral = monto >= 0 ? monto : 0.0;
      _monedaPresupuesto = moneda;
      _presupuestoEsAdoptado = false;
      _presupuestoPropuesto = null;
      notifyListeners();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al guardar presupuesto general: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<bool> setPresupuestoCategoria(String categoria, double presupuesto, {String? moneda}) async {
    _errorMessage = null;
    // Herencia formal (auditoría 2): las categorías siempre usan la moneda del
    // presupuesto general, salvo que se indique otra explícitamente.
    final effectiveMoneda = moneda ?? _monedaPresupuesto;
    try {
      await _repository.guardarPresupuestoCategoriaMes(_selectedYear, _selectedMonth, categoria, presupuesto, moneda: effectiveMoneda);
      if (presupuesto <= 0) {
        _presupuestosPorCategoria.remove(categoria);
        _presupuestosPorCategoria.removeWhere((key, value) => key.toLowerCase().trim() == categoria.toLowerCase().trim());
      } else {
        _presupuestosPorCategoria[categoria] = presupuesto;
      }
      _presupuestoEsAdoptado = false;
      _presupuestoPropuesto = null;
      notifyListeners();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al guardar presupuesto: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<bool> guardarTodoElPresupuesto(
    double general,
    Map<String, double> categorias, {
    String moneda = 'USD',
    double metaAhorro = 0.0,
  }) async {
    _errorMessage = null;
    try {
      await _repository.guardarPresupuestoGeneralMes(
        _selectedYear,
        _selectedMonth,
        general,
        moneda: moneda,
        metaAhorro: metaAhorro,
      );
      await _repository.guardarPresupuestosCategoriasMes(_selectedYear, _selectedMonth, categorias, moneda: moneda);
      _presupuestoGeneral = general >= 0 ? general : 0.0;
      _metaAhorro = metaAhorro >= 0 ? metaAhorro : 0.0;
      _monedaPresupuesto = moneda;
      _presupuestosPorCategoria = Map.from(categorias)..removeWhere((key, value) => value <= 0);
      _presupuestoEsAdoptado = false;
      _presupuestoPropuesto = null;
      notifyListeners();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al guardar presupuestos: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<bool> setMetaAhorro(double meta) async {
    _errorMessage = null;
    try {
      await _repository.guardarPresupuestoGeneralMes(
        _selectedYear,
        _selectedMonth,
        _presupuestoGeneral,
        moneda: _monedaPresupuesto,
        metaAhorro: meta,
      );
      _metaAhorro = meta >= 0 ? meta : 0.0;
      _presupuestoEsAdoptado = false;
      _presupuestoPropuesto = null;
      notifyListeners();
      _syncCoordinator.notifyLocalChange();
      return true;
    } catch (e) {
      _errorMessage = _mapHumanFriendlyError(e, 'Error al guardar meta de ahorro: ${e.toString()}');
      notifyListeners();
      return false;
    }
  }

  Future<bool> eliminarPresupuestoCategoria(String categoria) async {
    return await setPresupuestoCategoria(categoria, 0.0);
  }

  double getPresupuestoCategoria(String categoria) {
    if (_presupuestosPorCategoria.containsKey(categoria)) {
      return _presupuestosPorCategoria[categoria]!;
    }
    for (final entry in _presupuestosPorCategoria.entries) {
      if (entry.key.toLowerCase().trim() == categoria.toLowerCase().trim()) {
        return entry.value;
      }
    }
    return 0.0;
  }

  double getSpentForCategory(String categoria, {String? moneda}) {
    final normMoneda = (moneda ?? 'USD').toUpperCase().trim();
    Map<String, double> map;
    double factor = 1.0;

    if (normMoneda == 'VES') {
      map = totalesPorCategoriaVes;
    } else if (normMoneda == 'USDT') {
      map = totalesPorCategoriaUsdt;
    } else if (normMoneda == 'EUR') {
      final double effEur = _tasaEur > 1.0 ? _tasaEur : 0.0;
      if (effEur > 1.0 && _totalesPorCategoriaVes.isNotEmpty) {
        map = _totalesPorCategoriaVes;
        factor = 1.0 / effEur;
      } else {
        map = totalesPorCategoriaEur;
      }
    } else {
      map = _totalesPorCategoria;
    }

    if (map.containsKey(categoria)) {
      return map[categoria]! * factor;
    }
    for (final entry in map.entries) {
      if (entry.key.toLowerCase().trim() == categoria.toLowerCase().trim()) {
        return entry.value * factor;
      }
    }
    return 0.0;
  }

  bool isCategoryOverBudget(String categoria, {String? moneda}) {
    final budget = getPresupuestoCategoria(categoria);
    if (budget <= 0) return false;
    final effectiveMoneda = moneda ?? _monedaPresupuesto;
    final spent = getSpentForCategory(categoria, moneda: effectiveMoneda);
    return spent > budget;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _syncCoordinator.stateNotifier.removeListener(_onSyncStateChanged);
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }
}
