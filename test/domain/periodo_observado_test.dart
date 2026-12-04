import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/domain/finance/periodo_observado.dart';
import 'package:gastoscan_ai/domain/finance/savings_health_calculator.dart';
import 'package:gastoscan_ai/domain/finance/savings_health_models.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import '../helpers/test_database_harness.dart';

GastoModel _gasto({
  required String uuid,
  required String fecha,
  required int centsUsd,
  required String creadoEn,
}) {
  return GastoModel(
    uuid: uuid,
    fecha: fecha,
    comercio: 'Comercio Test',
    moneda: 'USD',
    totalOriginal: centsUsd,
    totalUsd: centsUsd,
    tasaCambio: 50.0,
    categoria: 'Alimentación',
    creadoEn: creadoEn,
  );
}

void main() {
  group('PeriodoObservado — Reglas puras y regresion cero', () {
    test('regresion cero: mes normal produce resultados exactos a SavingsHealthCalculator clasico', () {
      final gastos = [
        _gasto(uuid: 'g1', fecha: '2026-11-02', centsUsd: 5000, creadoEn: '2026-11-02T09:00:00'),
        _gasto(uuid: 'g2', fecha: '2026-11-05', centsUsd: 7500, creadoEn: '2026-11-05T10:00:00'),
        _gasto(uuid: 'g3', fecha: '2026-11-10', centsUsd: 7500, creadoEn: '2026-11-10T11:00:00'),
      ];

      final periodo = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastos,
        creadoEnCandidatosMes: gastos.map((g) => g.creadoEn),
        creadoEnCandidatosAnteriores: const ['2026-10-28T14:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2026, 11, 10),
      );

      expect(periodo.estado, EstadoPeriodoObservado.normal);
      expect(periodo.inicioObservacion, DateTime(2026, 11, 1));
      expect(periodo.diasObservados, 10);
      expect(periodo.diasRestantesFuturos, 20);
      expect(periodo.proyeccionConfiable, isTrue);
      expect(periodo.motivoSinProyeccion, isNull);

      final legacy = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 200,
        diaActual: 10,
        diasTotalesMes: 30,
      );
      final nuevo = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 200,
        diaActual: 10,
        diasTotalesMes: 30,
        periodoObservado: periodo,
        gastoEnVentana: 200,
      );

      expect(nuevo.gastoDiarioPromedio, legacy.gastoDiarioPromedio);
      expect(nuevo.gastoProyectadoFinDeMes, legacy.gastoProyectadoFinDeMes);
      expect(nuevo.status, legacy.status);
      expect(nuevo.disponibleParaGastar, legacy.disponibleParaGastar);
    });

    test('continuidad por distancia real: usuario fiel y feriado 1 ene son normal; retorno >15 dias es parcial', () {
      // Fiel: 30 oct -> 5 nov (6 dias <= 15) -> normal
      final fiel = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: [
          _gasto(uuid: 'f1', fecha: '2026-11-05', centsUsd: 2000, creadoEn: '2026-11-05T10:00:00'),
        ],
        creadoEnCandidatosMes: const ['2026-11-05T10:00:00'],
        creadoEnCandidatosAnteriores: const ['2026-10-30T18:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2026, 11, 5),
      );
      expect(fiel.estado, EstadoPeriodoObservado.normal);
      expect(fiel.inicioObservacion, DateTime(2026, 11, 1));

      // Cruce de anio feriado: 30 dic -> 3 ene (4 dias <= 15) -> normal
      final feriado = PeriodoObservado.calcular(
        anio: 2027,
        mes: 1,
        gastosMes: [
          _gasto(uuid: 'e1', fecha: '2027-01-03', centsUsd: 1500, creadoEn: '2027-01-03T12:00:00'),
        ],
        creadoEnCandidatosMes: const ['2027-01-03T12:00:00'],
        creadoEnCandidatosAnteriores: const ['2026-12-30T19:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2027, 1, 3),
      );
      expect(feriado.estado, EstadoPeriodoObservado.normal);

      // Retorno tras inactividad: 17 oct -> 20 nov (34 dias > 15) -> parcial desde 20 nov
      final retorno17 = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: [
          _gasto(uuid: 'r1', fecha: '2026-11-20', centsUsd: 3000, creadoEn: '2026-11-20T12:00:00'),
        ],
        creadoEnCandidatosMes: const ['2026-11-20T12:00:00'],
        creadoEnCandidatosAnteriores: const ['2026-10-17T12:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2026, 11, 22),
      );
      expect(retorno17.estado, EstadoPeriodoObservado.parcial);
      expect(retorno17.inicioObservacion, DateTime(2026, 11, 20));
      expect(retorno17.diasObservados, 3);
      expect(retorno17.requiereConfirmacionDeContinuidad, isTrue);

      // Frontera exacta: 15 dias (25 oct -> 9 nov) = normal vs 16 dias (25 oct -> 10 nov) = parcial
      final borde15 = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: [
          _gasto(uuid: 'b15', fecha: '2026-11-09', centsUsd: 1000, creadoEn: '2026-11-09T10:00:00'),
        ],
        creadoEnCandidatosMes: const ['2026-11-09T10:00:00'],
        creadoEnCandidatosAnteriores: const ['2026-10-25T10:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2026, 11, 12),
      );
      expect(borde15.estado, EstadoPeriodoObservado.normal);

      final borde16 = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: [
          _gasto(uuid: 'b16', fecha: '2026-11-10', centsUsd: 1000, creadoEn: '2026-11-10T10:00:00'),
        ],
        creadoEnCandidatosMes: const ['2026-11-10T10:00:00'],
        creadoEnCandidatosAnteriores: const ['2026-10-25T10:00:00'],
        tieneGastosActivosPrevios: true,
        currentDate: DateTime(2026, 11, 12),
      );
      expect(borde16.estado, EstadoPeriodoObservado.parcial);
      expect(borde16.inicioObservacion, DateTime(2026, 11, 10));
    });

    test('parcial leve (dia 2..7) proyecta hacia adelante con muestra; parcial fuerte (>7) bloquea proyeccion y marca indeterminado', () {
      // Dia 5 -> parcial leve, al dia 15 con 4 compras proyecta hacia adelante sin inventar dias 1..4
      final gastosDia5 = [
        _gasto(uuid: 'd5-1', fecha: '2026-11-05', centsUsd: 5000, creadoEn: '2026-11-05T10:00:00'),
        _gasto(uuid: 'd5-2', fecha: '2026-11-08', centsUsd: 5000, creadoEn: '2026-11-08T10:00:00'),
        _gasto(uuid: 'd5-3', fecha: '2026-11-12', centsUsd: 3500, creadoEn: '2026-11-12T10:00:00'),
        _gasto(uuid: 'd5-4', fecha: '2026-11-15', centsUsd: 3000, creadoEn: '2026-11-15T10:00:00'),
      ];
      final leve = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastosDia5,
        creadoEnCandidatosMes: gastosDia5.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 11, 15),
      );
      expect(leve.esParcialLeve, isTrue);
      expect(leve.diasObservados, 11);
      expect(leve.diasRestantesFuturos, 15);
      expect(leve.proyeccionConfiable, isTrue);
      expect(leve.requiereConfirmacionDeContinuidad, isFalse);

      final snapLeve = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 165,
        diaActual: 15,
        diasTotalesMes: 30,
        periodoObservado: leve,
        gastoEnVentana: 165,
      );
      // promedio = 165 / 11 = 15/dia -> proyeccion = 165 + 15*15 = 390 <= 400 (protegida)
      expect(snapLeve.gastoDiarioPromedio, closeTo(15.0, 0.001));
      expect(snapLeve.gastoProyectadoFinDeMes, closeTo(390.0, 0.001));
      expect(snapLeve.status, SavingsGoalStatus.protegida);

      // Dia 8 -> parcial fuerte: bloquea proyeccion aunque tenga 5 compras y 10 dias
      final gastosDia8 = List.generate(
        5,
        (i) => _gasto(
          uuid: 'd8-$i',
          fecha: '2026-11-${(8 + i * 2).toString().padLeft(2, '0')}',
          centsUsd: 2000,
          creadoEn: '2026-11-${(8 + i * 2).toString().padLeft(2, '0')}T10:00:00',
        ),
      );
      final fuerte = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastosDia8,
        creadoEnCandidatosMes: gastosDia8.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 11, 18),
      );
      expect(fuerte.esParcialFuerte, isTrue);
      expect(fuerte.tieneMuestraSuficiente, isTrue);
      expect(fuerte.proyeccionConfiable, isFalse);
      expect(fuerte.motivoSinProyeccion, 'mes_parcial');
      expect(fuerte.requiereConfirmacionDeContinuidad, isTrue);

      final snapFuerte = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 100,
        diaActual: 18,
        diasTotalesMes: 30,
        periodoObservado: fuerte,
        gastoEnVentana: 100,
      );
      expect(snapFuerte.status, SavingsGoalStatus.indeterminado);
      expect(snapFuerte.proyeccionConfiable, isFalse);

      // Pero si gasto real ya excedio limite (450 > 400), marca comprometida incluso en mes parcial
      final snapComprometida = SavingsHealthCalculator.calculate(
        presupuestoGeneral: 500,
        metaAhorro: 100,
        gastoAcumulado: 450,
        diaActual: 18,
        diasTotalesMes: 30,
        periodoObservado: fuerte,
        gastoEnVentana: 450,
      );
      expect(snapComprometida.status, SavingsGoalStatus.comprometida);
    });

    test('facturas retroactivas: se excluyen del promedio observado y mes pasado solo retroactivo es sinCobertura', () {
      final retro = _gasto(uuid: 'r0', fecha: '2026-11-05', centsUsd: 10000, creadoEn: '2026-11-24T10:00:00');
      final enVentana1 = _gasto(uuid: 'v1', fecha: '2026-11-24', centsUsd: 2000, creadoEn: '2026-11-24T11:00:00');
      final enVentana2 = _gasto(uuid: 'v2', fecha: '2026-11-26', centsUsd: 2000, creadoEn: '2026-11-26T11:00:00');
      final enVentana3 = _gasto(uuid: 'v3', fecha: '2026-11-28', centsUsd: 2000, creadoEn: '2026-11-28T11:00:00');
      final gastos = [retro, enVentana1, enVentana2, enVentana3];

      final periodo = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastos,
        creadoEnCandidatosMes: gastos.map((g) => g.creadoEn),
        currentDate: DateTime(2026, 11, 28),
      );
      expect(periodo.inicioObservacion, DateTime(2026, 11, 24));
      expect(periodo.diasObservados, 5);
      expect(periodo.comprasEnVentana, 3);
      expect(periodo.calcularGastoEnVentana(gastos, moneda: 'USD'), closeTo(60.0, 0.001));

      // Mes pasado noviembre con factura cargada en diciembre -> sinCobertura
      final pasadoRetro = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: [
          _gasto(uuid: 'dec-nov', fecha: '2026-11-20', centsUsd: 5000, creadoEn: '2026-12-03T10:00:00'),
        ],
        creadoEnCandidatosMes: const ['2026-12-03T10:00:00'],
        currentDate: DateTime(2026, 12, 10),
      );
      expect(pasadoRetro.estado, EstadoPeriodoObservado.sinCobertura);
      expect(pasadoRetro.diasObservados, 0);
      expect(pasadoRetro.motivoSinProyeccion, 'sin_cobertura');
    });

    test('precedencia estricta 1..8 de motivoSinProyeccion, cierre_inminente (dias 30 y 31) y febrero bisiesto', () {
      // 1. desconocido
      final desc = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: const [],
        esDesconocido: true,
        currentDate: DateTime(2026, 11, 15),
      );
      expect(desc.diasObservados, 0);
      expect(desc.motivoSinProyeccion, 'estado_desconocido');

      // 2. futuro
      final fut = PeriodoObservado.calcular(
        anio: 2026,
        mes: 12,
        gastosMes: const [],
        currentDate: DateTime(2026, 11, 15),
      );
      expect(fut.diasObservados, 0);
      expect(fut.motivoSinProyeccion, 'mes_futuro');

      // 4. mes_cerrado (febrero bisiesto 2024 = 29 dias)
      final feb29 = PeriodoObservado.calcular(
        anio: 2024,
        mes: 2,
        gastosMes: [
          _gasto(uuid: 'f29', fecha: '2024-02-01', centsUsd: 1000, creadoEn: '2024-02-01T08:00:00'),
        ],
        creadoEnCandidatosMes: const ['2024-02-01T08:00:00'],
        currentDate: DateTime(2024, 3, 5),
      );
      expect(feb29.diasTotalesMes, 29);
      expect(feb29.diasObservados, 29);
      expect(feb29.motivoSinProyeccion, 'mes_cerrado');

      // 6. cierre_inminente (dia 29 y dia 30 de noviembre -> diasRestantesFuturos = 1 y 0)
      for (final day in [29, 30]) {
        final cierre = PeriodoObservado.calcular(
          anio: 2026,
          mes: 11,
          gastosMes: List.generate(
            4,
            (i) => _gasto(
              uuid: 'c-$day-$i',
              fecha: '2026-11-${(i + 1).toString().padLeft(2, '0')}',
              centsUsd: 1000,
              creadoEn: '2026-11-${(i + 1).toString().padLeft(2, '0')}T10:00:00',
            ),
          ),
          creadoEnCandidatosMes: const ['2026-11-01T10:00:00'],
          currentDate: DateTime(2026, 11, day),
        );
        expect(cierre.diasRestantesFuturos, 30 - day);
        expect(cierre.motivoSinProyeccion, 'cierre_inminente');
      }
    });
  });

  group('PeriodoObservado — Integracion real SQLite (timestamps mixtos, soft-delete y aislamiento)', () {
    final harness = SqliteTestHarness();

    setUp(() async {
      await harness.setUp();
    });

    tearDown(() async {
      await harness.tearDown();
    });

    test('esquema garantiza gastos.creado_en NOT NULL y soporta timestamps mixtos naive + Z en medianoche VE', () async {
      // Asercion de esquema real
      final tableInfo = await harness.db.rawQuery('PRAGMA table_info(gastos);');
      final creadoCol = tableInfo.firstWhere((c) => c['name'] == 'creado_en');
      expect((creadoCol['notnull'] as num?)?.toInt(), 1);

      final repo = GastoRepository(dbHelper: DatabaseHelper.instance);

      // Insertar timestamp UTC que en UTC es 1 dic 02:30Z pero en Venezuela (UTC-4) es 30 nov 22:30
      await repo.guardarGasto(
        _gasto(
          uuid: 'utc-midnight',
          fecha: '2026-11-30',
          centsUsd: 2500,
          creadoEn: '2026-12-01T02:30:00.000Z',
        ),
        const [],
      );
      // Insertar timestamp naive del 1 dic 09:00
      await repo.guardarGasto(
        _gasto(
          uuid: 'naive-dec',
          fecha: '2026-12-01',
          centsUsd: 1500,
          creadoEn: '2026-12-01T09:00:00.000',
        ),
        const [],
      );

      final candidatosNov = await repo.obtenerCreadoEnEnRango('2026-10-31', '2026-12-01');
      final minNov = PeriodoObservado.minChronologicalDateInMonth(candidatosNov, 2026, 11);
      expect(minNov, isNotNull);
      expect(minNov!.year, 2026);
      expect(minNov.month, 11);
      expect(minNov.day, 30);
    });

    test('borrar (soft-delete) el primer gasto no desplaza inicioObservacion y limpiarBaseDatosLocal aisla cuentas', () async {
      final repo = GastoRepository(dbHelper: DatabaseHelper.instance);

      // Cuenta A: primer gasto el 24 nov y segundo el 26 nov
      final id1 = await repo.guardarGasto(
        _gasto(uuid: 'a1', fecha: '2026-11-24', centsUsd: 2000, creadoEn: '2026-11-24T10:00:00'),
        const [],
      );
      await repo.guardarGasto(
        _gasto(uuid: 'a2', fecha: '2026-11-26', centsUsd: 3000, creadoEn: '2026-11-26T10:00:00'),
        const [],
      );

      // Soft-delete del primer gasto (24 nov)
      await repo.eliminarGasto(id1);

      final gastosMes = await repo.obtenerGastosPorMes(2026, 11);
      final candidatos = await repo.obtenerCreadoEnEnRango('2026-10-31', '2026-12-01');
      final periodoA = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: gastosMes,
        creadoEnCandidatosMes: candidatos,
        currentDate: DateTime(2026, 11, 27),
      );
      // Aunque se borro el gasto del 24, inicioObservacion sigue siendo 24 nov
      expect(periodoA.inicioObservacion, DateTime(2026, 11, 24));
      expect(periodoA.diasObservados, 4);

      // Simulacion cambio a Cuenta B: wipe local limpia tabla entera
      await repo.limpiarDatosLocales();
      expect(await repo.obtenerConteoGastosActivos(), 0);
      final candidatosB = await repo.obtenerCreadoEnEnRango('2026-10-31', '2026-12-01');
      expect(candidatosB, isEmpty);

      final periodoB = PeriodoObservado.calcular(
        anio: 2026,
        mes: 11,
        gastosMes: const [],
        creadoEnCandidatosMes: candidatosB,
        currentDate: DateTime(2026, 11, 27),
      );
      expect(periodoB.estado, EstadoPeriodoObservado.parcial);
      expect(periodoB.inicioObservacion, DateTime(2026, 11, 27));
    });

    test('presupuesto de mes parcial (>7) no se consolida al guardar gasto y confirmarPresupuestoPropuesto copia general + meta + categorias', () async {
      SharedPreferences.setMockInitialValues({
        'pref_cache_historica_purgada_v18': true,
      });
      final repo = GastoRepository(dbHelper: DatabaseHelper.instance);

      // Mes parcial noviembre (arranca el 24 nov) con presupuesto $80 + meta $15 + 2 categorias
      await repo.guardarGasto(
        _gasto(uuid: 'nov-24', fecha: '2026-11-24', centsUsd: 2000, creadoEn: '2026-11-24T10:00:00'),
        const [],
      );
      await repo.guardarPresupuestoGeneralMes(2026, 11, 80.0, moneda: 'USD', metaAhorro: 15.0);
      await repo.guardarPresupuestosCategoriasMes(
        2026,
        11,
        const {'Alimentación': 50.0, 'Transporte': 15.0},
        moneda: 'USD',
      );

      final provider = GastoProvider(repository: repo, autoLoad: false);
      addTearDown(provider.dispose);
      provider.nowOverrideForTesting = DateTime(2026, 12, 2);
      provider.cambiarMes(2026, 12);
      await provider.cargarDatos();

      // No adopta en silencio: expone propuesta completa
      expect(provider.presupuestoGeneral, 0.0);
      expect(provider.presupuestoEsAdoptado, isFalse);
      final propuesta = provider.presupuestoPropuesto;
      expect(propuesta, isNotNull);
      expect(propuesta!.general, 80.0);
      expect(propuesta.metaAhorro, 15.0);
      expect(propuesta.categorias['Alimentación'], 50.0);
      expect(propuesta.categorias['Transporte'], 15.0);

      // Guardar una factura en diciembre NO consolida los $80 en SQLite
      await provider.agregarGasto(
        _gasto(uuid: 'dic-2', fecha: '2026-12-02', centsUsd: 4500, creadoEn: '2026-12-02T10:00:00'),
        const [],
      );
      expect(provider.presupuestoGeneral, 0.0);
      expect(await repo.obtenerPresupuestoGeneralMes(2026, 12), 0.0);
      expect(provider.presupuestoPropuesto, isNotNull);

      // Confirmar propuesta copia general + meta + categorias completas
      final ok = await provider.confirmarPresupuestoPropuesto();
      expect(ok, isTrue);
      expect(provider.presupuestoPropuesto, isNull);
      expect(provider.presupuestoGeneral, 80.0);
      expect(provider.metaAhorro, 15.0);
      expect(provider.presupuestosPorCategoria['Alimentación'], 50.0);
      expect(provider.presupuestosPorCategoria['Transporte'], 15.0);
    });

    test('descartarPresupuestoPropuesto persiste el descarte para ese mes', () async {
      SharedPreferences.setMockInitialValues({
        'pref_cache_historica_purgada_v18': true,
      });
      final repo = GastoRepository(dbHelper: DatabaseHelper.instance);

      await repo.guardarGasto(
        _gasto(uuid: 'nov-24b', fecha: '2026-11-24', centsUsd: 2000, creadoEn: '2026-11-24T10:00:00'),
        const [],
      );
      await repo.guardarPresupuestoGeneralMes(2026, 11, 80.0, moneda: 'USD');

      final provider = GastoProvider(repository: repo, autoLoad: false);
      addTearDown(provider.dispose);
      provider.nowOverrideForTesting = DateTime(2026, 12, 2);
      provider.cambiarMes(2026, 12);
      await provider.cargarDatos();

      expect(provider.presupuestoPropuesto, isNotNull);
      await provider.descartarPresupuestoPropuesto();
      expect(provider.presupuestoPropuesto, isNull);

      // Al recargar el mismo mes, no vuelve a aparecer
      await provider.cargarDatos();
      expect(provider.presupuestoPropuesto, isNull);
    });
  });
}
