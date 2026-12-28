import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

import {
    isValidCurrencyMethod,
    projectCommitmentAmount,
    computeMonthlyCommitments,
    computeBudgetModelB,
    buildDeterministicGastoUuid,
    buildCommitmentsAiSummary,
} from '../src/lib/commitments-engine.js';

describe('commitments-engine (FIN-16 Web Parity)', () => {
    it('valida matriz estricta (moneda, metodo_liquidacion)', () => {
        assert.equal(isValidCurrencyMethod('USD', 'DIVISA'), true);
        assert.equal(isValidCurrencyMethod('USD', 'BS_BCV'), true);
        assert.equal(isValidCurrencyMethod('USD', 'BS_USDT'), true);

        assert.equal(isValidCurrencyMethod('VES', 'DIVISA'), true);
        assert.equal(isValidCurrencyMethod('VES', 'BS_BCV'), false);
        assert.equal(isValidCurrencyMethod('VES', 'BS_USDT'), false);

        assert.equal(isValidCurrencyMethod('USDT', 'DIVISA'), true);
        assert.equal(isValidCurrencyMethod('USDT', 'BS_USDT'), true);
        assert.equal(isValidCurrencyMethod('USDT', 'BS_BCV'), false);

        assert.equal(isValidCurrencyMethod('EUR', 'DIVISA'), true);
        assert.equal(isValidCurrencyMethod('EUR', 'BS_BCV'), true);
        assert.equal(isValidCurrencyMethod('EUR', 'BS_USDT'), false);
    });

    it('proyecta USD BS_BCV al lente USDT sin salto por brecha cambiaria (no 1:1)', () => {
        const proj = projectCommitmentAmount({
            montoCentavos: 30000, // $300
            moneda: 'USD',
            metodoLiquidacion: 'BS_BCV',
            tasaUsd: 50.0,
            tasaEur: 54.0,
            tasaUsdt: 62.5, // brecha 25%
        });
        assert.equal(proj.usd, 300);
        assert.equal(proj.ves, 15000);
        assert.equal(proj.usdt, 240); // (300 * 50) / 62.5 = 240 USDT (sin salto al pagar)
    });

    it('mantiene paridad 1:1 USD/USDT solo cuando metodoLiquidacion === DIVISA', () => {
        const proj = projectCommitmentAmount({
            montoCentavos: 10000,
            moneda: 'USD',
            metodoLiquidacion: 'DIVISA',
            tasaUsd: 50.0,
            tasaEur: 54.0,
            tasaUsdt: 62.5,
        });
        assert.equal(proj.usd, 100);
        assert.equal(proj.usdt, 100);
    });

    it('aplica anti-doble-cobro mensual cuando ya existe ocurrencia PAGADO en el mismo YYYY-MM', () => {
        const plantillas = [
            {
                uuid: 'tpl_net',
                comercio: 'Internet Fibex',
                categoria: 'Servicios',
                moneda: 'USD',
                metodo_liquidacion: 'BS_BCV',
                monto_estimado: 3500,
                frecuencia: 'MENSUAL',
                dia_mes: 20, // Editado del 5 al 20
                fecha_inicio: '2026-12-01',
                vigente_desde: '2026-12-01',
                activo: true,
                eliminado_en: null,
            },
        ];
        const ocurrencias = [
            {
                clave: 'tpl_net_2026-12-05',
                plantilla_uuid: 'tpl_net',
                fecha_programada: '2026-12-05',
                estado: 'PAGADO',
                gasto_uuid: 'gfo_tpl_net_2026-12-05',
                eliminado_en: null,
            },
        ];

        const res = computeMonthlyCommitments({
            plantillas,
            ocurrencias,
            anio: 2026,
            mes: 12,
            todayIso: '2026-12-15',
            tasaUsd: 51.8,
            tasaEur: 54.4,
            tasaUsdt: 64.75,
        });

        assert.equal(res.cantidadPendientes, 0);
        assert.equal(res.resueltosMes.length, 1);
        assert.equal(res.fixedExpenseUuids.has('gfo_tpl_net_2026-12-05'), true);
    });

    it('Modelo B: marca estado preventivo sin sobregiro real cuando compromisos tocan ahorro', () => {
        const m = computeBudgetModelB({
            presupuesto: 600,
            metaAhorro: 150,
            gastado: 200,
            porPagar: 300,
        });
        assert.equal(m.limiteParaGastar, 450);
        assert.equal(m.disponible, 0);
        assert.equal(m.haySobregiroReal, false);
        assert.equal(m.compromisosExcedenLimite, true);
        assert.equal(m.compromisosTocanAhorro, true);
        assert.equal(m.faltanteCompromisos, 50);
    });

    it('genera gasto_uuid determinista <= 64 chars y resumen compacto para IA', () => {
        const shortUuid = buildDeterministicGastoUuid('tpl_1_2027-01-05');
        assert.equal(shortUuid, 'gfo_tpl_1_2027-01-05');
        const longUuid = buildDeterministicGastoUuid(`${'a'.repeat(70)}_2027-01-05`);
        assert.ok(longUuid.length <= 64);
        assert.ok(longUuid.startsWith('gfo_'));

        const res = computeMonthlyCommitments({
            plantillas: [
                {
                    uuid: 'tpl_1',
                    comercio: 'Alquiler',
                    categoria: 'Hogar',
                    moneda: 'USD',
                    metodo_liquidacion: 'DIVISA',
                    monto_estimado: 25000,
                    frecuencia: 'MENSUAL',
                    dia_mes: 30,
                    fecha_inicio: '2026-12-01',
                    vigente_desde: '2026-12-01',
                    activo: true,
                    eliminado_en: null,
                },
            ],
            ocurrencias: [],
            anio: 2026,
            mes: 12,
            todayIso: '2026-12-28',
            tasaUsd: 51.8,
            tasaEur: 54.4,
            tasaUsdt: 64.75,
        });
        const ai = buildCommitmentsAiSummary(res, 'USD');
        assert.equal(ai.cantidad_pendientes, 1);
        assert.equal(ai.total_por_pagar_usd, 250);
        assert.equal(ai.items_pendientes[0].comercio, 'Alquiler');
    });
});
