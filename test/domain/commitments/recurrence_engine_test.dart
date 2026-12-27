import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/commitments/commitment_models.dart';
import 'package:gastoscan_ai/domain/commitments/recurrence_engine.dart';
import 'package:gastoscan_ai/domain/monetary/expense_tuple.dart';
import 'package:gastoscan_ai/domain/monetary/metodo_liquidacion.dart';
import 'package:gastoscan_ai/domain/monetary/rate_market.dart';
import 'package:gastoscan_ai/domain/monetary/rate_quote_input.dart';

void main() {
  GastoFijoModel buildTemplate({
    String uuid = 'tpl_1',
    String comercio = 'Internet Fibex',
    String categoria = 'Servicios',
    String moneda = 'USD',
    MetodoLiquidacion metodo = MetodoLiquidacion.bsBcv,
    int montoEstimado = 3500,
    FrecuenciaCompromiso frecuencia = FrecuenciaCompromiso.mensual,
    int? diaMes = 5,
    int? diaSemana,
    String fechaInicio = '2027-01-01',
    String? vigenteDesde,
    bool recordatorioActivo = true,
    bool activo = true,
    String? eliminadoEn,
  }) {
    return GastoFijoModel(
      uuid: uuid,
      comercio: comercio,
      categoria: categoria,
      moneda: moneda,
      metodoLiquidacion: metodo,
      montoEstimado: montoEstimado,
      frecuencia: frecuencia,
      diaMes: diaMes,
      diaSemana: diaSemana,
      fechaInicio: fechaInicio,
      vigenteDesde: vigenteDesde ?? fechaInicio,
      recordatorioActivo: recordatorioActivo,
      activo: activo,
      creadoEn: '2027-01-01T08:00:00.000Z',
      actualizadoEn: '2027-01-01T08:00:00.000Z',
      eliminadoEn: eliminadoEn,
    );
  }

  group('CommitmentValidation', () {
    test('respeta matriz estricta moneda y metodo_liquidacion', () {
      expect(CommitmentValidation.isValidCurrencyMethod('USD', 'DIVISA'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('USD', 'BS_BCV'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('USD', 'BS_USDT'), isTrue);

      expect(CommitmentValidation.isValidCurrencyMethod('VES', 'DIVISA'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('VES', 'BS_BCV'), isFalse);
      expect(CommitmentValidation.isValidCurrencyMethod('VES', 'BS_USDT'), isFalse);

      expect(CommitmentValidation.isValidCurrencyMethod('USDT', 'DIVISA'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('USDT', 'BS_USDT'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('USDT', 'BS_BCV'), isFalse);

      expect(CommitmentValidation.isValidCurrencyMethod('EUR', 'DIVISA'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('EUR', 'BS_BCV'), isTrue);
      expect(CommitmentValidation.isValidCurrencyMethod('EUR', 'BS_USDT'), isFalse);
    });

    test('buildDeterministicGastoUuid produce id <= 64 chars valido y estable', () {
      final key = CommitmentValidation.buildOccurrenceKey(
        '550e8400-e29b-41d4-a716-446655440000',
        '2027-01-05',
      );
      final id1 = CommitmentValidation.buildDeterministicGastoUuid(key);
      final id2 = CommitmentValidation.buildDeterministicGastoUuid(key);
      expect(id1, equals(id2));
      expect(id1.length, lessThanOrEqualTo(64));
      expect(RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id1), isTrue);

      final longKey = '${'a' * 70}_2027-01-05';
      final longId = CommitmentValidation.buildDeterministicGastoUuid(longKey);
      expect(longId.length, lessThanOrEqualTo(64));
      expect(RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(longId), isTrue);
    });
  });

  group('RecurrenceEngine - fechasEnMes', () {
    test('ajusta dia 31 al ultimo dia de febrero bisiesto y no bisiesto', () {
      final tpl = buildTemplate(diaMes: 31, fechaInicio: '2027-01-01');
      expect(RecurrenceEngine.fechasEnMes(tpl, 2027, 2), ['2027-02-28']);
      expect(RecurrenceEngine.fechasEnMes(tpl, 2028, 2), ['2028-02-29']);
      expect(RecurrenceEngine.fechasEnMes(tpl, 2027, 4), ['2027-04-30']);
    });

    test('genera 4 o 5 ocurrencias semanales respetando fechaInicio', () {
      // Enero 2027 tiene 5 sabados: 2, 9, 16, 23, 30
      final tpl = buildTemplate(
        frecuencia: FrecuenciaCompromiso.semanal,
        diaMes: null,
        diaSemana: DateTime.saturday,
        fechaInicio: '2027-01-01',
      );
      expect(
        RecurrenceEngine.fechasEnMes(tpl, 2027, 1),
        ['2027-01-02', '2027-01-09', '2027-01-16', '2027-01-23', '2027-01-30'],
      );

      // Si se crea el 15 de enero, nunca es retroactivo
      final tplLate = tpl.copyWith(fechaInicio: '2027-01-15', vigenteDesde: '2027-01-15');
      expect(
        RecurrenceEngine.fechasEnMes(tplLate, 2027, 1),
        ['2027-01-16', '2027-01-23', '2027-01-30'],
      );
    });
  });

  group('RecurrenceEngine - evaluarMes y reglas anti-bugs', () {
    test('anti-doble-cobro mensual si se edita diaMes tras pagar el mismo mes', () {
      // Pagado el dia 5 de enero, luego el usuario edita diaMes a 20
      final tplEditada = buildTemplate(
        uuid: 'tpl_net',
        diaMes: 20,
        fechaInicio: '2027-01-01',
        vigenteDesde: '2027-01-15',
      );
      final occPagada = GastoFijoOcurrenciaModel(
        clave: 'tpl_net_2027-01-05',
        plantillaUuid: 'tpl_net',
        fechaProgramada: '2027-01-05',
        estado: EstadoOcurrencia.pagado,
        gastoUuid: 'gfo_tpl_net_2027-01-05',
        creadoEn: '2027-01-05T10:00:00.000Z',
        actualizadoEn: '2027-01-05T10:00:00.000Z',
      );

      final res = RecurrenceEngine.evaluarMes(
        plantillas: [tplEditada],
        ocurrencias: [occPagada],
        anio: 2027,
        mes: 1,
        hoy: DateTime(2027, 1, 15),
        tasaUsd: 51.80,
        tasaEur: 54.40,
        tasaUsdt: 64.75,
      );
      expect(res.pendientes, isEmpty);
      expect(res.totalPendienteUsd, 0.0);

      // En febrero si aparece el dia 20
      final resFeb = RecurrenceEngine.evaluarMes(
        plantillas: [tplEditada],
        ocurrencias: [occPagada],
        anio: 2027,
        mes: 2,
        hoy: DateTime(2027, 2, 1),
        tasaUsd: 51.80,
        tasaEur: 54.40,
        tasaUsdt: 64.75,
      );
      expect(resFeb.pendientes.length, 1);
      expect(resFeb.pendientes.first.fechaProgramada, '2027-02-20');
    });

    test('arrastra vencidos del mes anterior en mes actual y nunca altera meses pasados', () {
      final tpl = buildTemplate(
        uuid: 'tpl_alq',
        comercio: 'Alquiler',
        diaMes: 28,
        montoEstimado: 20000,
        fechaInicio: '2026-12-01',
      );

      // En enero 2027 (mes actual) arrastra el 28 dic vencido + el 28 ene
      final resEne = RecurrenceEngine.evaluarMes(
        plantillas: [tpl],
        ocurrencias: const [],
        anio: 2027,
        mes: 1,
        hoy: DateTime(2027, 1, 2),
        tasaUsd: 51.80,
        tasaEur: 54.40,
        tasaUsdt: 64.75,
      );
      expect(resEne.pendientes.length, 2);
      expect(resEne.pendientes.first.fechaProgramada, '2026-12-28');
      expect(resEne.pendientes.first.esVencido, isTrue);
      expect(resEne.urgentes.length, 1);

      // En diciembre 2026 (mes pasado respecto a hoy = 2 ene 2027) devuelve 0 pendientes
      final resDicPasado = RecurrenceEngine.evaluarMes(
        plantillas: [tpl],
        ocurrencias: const [],
        anio: 2026,
        mes: 12,
        hoy: DateTime(2027, 1, 2),
        tasaUsd: 51.80,
        tasaEur: 54.40,
        tasaUsdt: 64.75,
      );
      expect(resDicPasado.esMesPasado, isTrue);
      expect(resDicPasado.pendientes, isEmpty);
      expect(resDicPasado.totalPendienteUsd, 0.0);
    });

    test('proyeccion en USDT P2P para USD BS_BCV coincide exacto con buildNewExpenseTuple (0 salto al pagar)', () {
      const double tasaBcv = 51.80;
      const double tasaUsdt = 64.75; // 25% brecha
      const double tasaEur = 54.40;

      final tpl = buildTemplate(
        montoEstimado: 30000, // $300 USD
        moneda: 'USD',
        metodo: MetodoLiquidacion.bsBcv,
        fechaInicio: '2027-01-01',
      );

      final res = RecurrenceEngine.evaluarMes(
        plantillas: [tpl],
        ocurrencias: const [],
        anio: 2027,
        mes: 1,
        hoy: DateTime(2027, 1, 2),
        tasaUsd: tasaBcv,
        tasaEur: tasaEur,
        tasaUsdt: tasaUsdt,
      );

      final tupleResult = buildNewExpenseTuple(
        monedaOriginal: 'USD',
        montoOriginalCentavos: 30000,
        metodo: MetodoLiquidacion.bsBcv,
        fechaGasto: '2027-01-02',
        cotizacionUsd: const RateQuoteInput(
          mercado: RateMarket.usdOficial,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'test',
          valor: tasaBcv,
          fechaSolicitada: '2027-01-02',
          fechaEfectiva: '2027-01-02',
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
        cotizacionEur: const RateQuoteInput(
          mercado: RateMarket.eurOficial,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'test',
          valor: tasaEur,
          fechaSolicitada: '2027-01-02',
          fechaEfectiva: '2027-01-02',
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
        cotizacionUsdt: const RateQuoteInput(
          mercado: RateMarket.usdtP2p,
          sourceId: RateSourceId.manualUsuario,
          endpointOrField: 'test',
          valor: tasaUsdt,
          fechaSolicitada: '2027-01-02',
          fechaEfectiva: '2027-01-02',
          esExacta: false,
          esReferencia: false,
          confirmadaPorUsuario: true,
        ),
      );
      final paidTuple = (tupleResult as TupleBuildSuccess).tuple;

      // Exacto al centimo: 240.00 USDT (no 300.00!)
      expect(res.totalPendienteUsdt, closeTo(paidTuple.totalUsdtDisplay, 0.001));
      expect(res.totalPendienteUsdt, closeTo(240.0, 0.01));
    });

    test('proximaOcurrenciaParaRecordatorio salta mes ya pagado y apunta al siguiente', () {
      final tpl = buildTemplate(uuid: 'tpl_r', diaMes: 5, fechaInicio: '2027-01-01');
      final occ = GastoFijoOcurrenciaModel(
        clave: 'tpl_r_2027-01-05',
        plantillaUuid: 'tpl_r',
        fechaProgramada: '2027-01-05',
        estado: EstadoOcurrencia.pagado,
        gastoUuid: 'g1',
        creadoEn: '2027-01-03T10:00:00.000Z',
        actualizadoEn: '2027-01-03T10:00:00.000Z',
      );
      expect(
        RecurrenceEngine.proximaOcurrenciaParaRecordatorio(tpl, [occ], DateTime(2027, 1, 3)),
        '2027-02-05',
      );
    });
  });

  group('CommitmentBudgetModelB', () {
    test('calcula disponible libre, estado preventivo sin sobregiro real y sobregiro real', () {
      // Ejemplo Cesar: $1000 presupuesto, $200 gastado, $300 por pagar -> $500 disponible
      final normal = CommitmentBudgetModelB.calcular(
        presupuesto: 1000,
        metaAhorro: 0,
        gastado: 200,
        porPagar: 300,
      );
      expect(normal.disponibleLibre, 500);
      expect(normal.esSobregiroReal, isFalse);
      expect(normal.compromisosExcedenLimite, isFalse);

      // Preventivo: limite 450, gastado 200 (<= 450), por pagar 300 -> $0 disponible, sin rojo real
      final prev = CommitmentBudgetModelB.calcular(
        presupuesto: 600,
        metaAhorro: 150,
        gastado: 200,
        porPagar: 300,
      );
      expect(prev.disponibleLibre, 0);
      expect(prev.esSobregiroReal, isFalse);
      expect(prev.compromisosExcedenLimite, isTrue);
      expect(prev.faltanteCompromisos, 50);
      expect(prev.compromisosTocanAhorro, isTrue);

      // Sobregiro real: limite 450, gastado 510 -> rojo real -$60
      final real = CommitmentBudgetModelB.calcular(
        presupuesto: 600,
        metaAhorro: 150,
        gastado: 510,
        porPagar: 300,
      );
      expect(real.esSobregiroReal, isTrue);
      expect(real.excesoReal, 60);
      expect(real.compromisosExcedenLimite, isFalse);
    });
  });
}
