import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
    ESTADO_DIA_HABITO,
    parseCreadoEnToVetIso,
    evaluarHabitos,
    formatHabitStripLabel,
    buildHistoryWindow,
} from '../src/lib/habitos-engine.js';

describe('habitos-engine.js (Paridad 1:1 con HabitoEngine Flutter)', () => {
    it('1. 03:30Z del panel web acredita 23:30 VET del dia anterior', () => {
        assert.equal(parseCreadoEnToVetIso('2026-12-19T03:30:00.000Z'), '2026-12-18');
        assert.equal(parseCreadoEnToVetIso('2026-12-19T09:15:00.000'), '2026-12-19');

        const snap = evaluarHabitos({
            gastos: [{ fecha: '2026-12-18', creado_en: '2026-12-19T03:30:00.000Z' }],
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-19',
            todayIso: '2026-12-19',
        });

        const vie18 = snap.ultimos7Dias.find((d) => d.fechaIso === '2026-12-18');
        assert.equal(vie18.estado, ESTADO_DIA_HABITO.REGISTRADO);
        assert.equal(snap.rachaActual, 1);
        assert.equal(snap.estadoHoy.estado, ESTADO_DIA_HABITO.VACIO);
    });

    it('2. Doble hecho: gasto de ayer guardado hoy cumple hoy y mantiene habilitado "Hoy no gaste nada"', () => {
        const snap1 = evaluarHabitos({
            gastos: [{ fecha: '2026-12-18', creado_en: '2026-12-19T09:00:00.000' }],
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-19',
            todayIso: '2026-12-19',
        });
        assert.equal(snap1.estadoHoy.cumpliDia, true);
        assert.equal(snap1.puedeConfirmarSinGastoHoy, true);

        const snap2 = evaluarHabitos({
            gastos: [
                { fecha: '2026-12-18', creado_en: '2026-12-19T09:00:00.000' },
                { fecha: '2026-12-19', creado_en: '2026-12-19T16:00:00.000' },
            ],
            registrosHabito: [{ fecha: '2026-12-19', sin_gasto: true }],
            freezeActivoDesdeIso: '2026-12-19',
            todayIso: '2026-12-19',
        });
        assert.equal(snap2.estadoHoy.sinGastoConfirmado, false);
        assert.equal(snap2.estadoHoy.cumpliDia, true);
    });

    it('3. Soft-delete no cuenta como compra ni infla la racha', () => {
        const snap = evaluarHabitos({
            gastos: [{
                fecha: '2026-12-19',
                creado_en: '2026-12-19T08:00:00.000',
                eliminado_en: '2026-12-19T09:00:00.000',
            }],
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-19',
            todayIso: '2026-12-19',
        });
        assert.equal(snap.estadoHoy.cumpliDia, false);
        assert.equal(snap.estadoHoy.tieneGastoCreadoEseDia, false);
        assert.equal(snap.rachaActual, 0);
        assert.equal(snap.puedeConfirmarSinGastoHoy, true);
    });

    it('4. Freeze no retroactivo, proteccion automatica y devolucion con puesta al dia', () => {
        const gastos = [];
        for (let d = 1; d <= 14; d++) {
            const iso = `2026-12-${String(d).padStart(2, '0')}`;
            gastos.push({ fecha: iso, creado_en: `${iso}T12:00:00.000` });
        }
        gastos.push({ fecha: '2026-12-16', creado_en: '2026-12-16T12:00:00.000' });

        const snapProt = evaluarHabitos({
            gastos,
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-01',
            todayIso: '2026-12-16',
        });
        assert.equal(snapProt.freezesDisponibles, 1);
        assert.equal(snapProt.rachaActual, 15);
        assert.equal(
            snapProt.ultimos7Dias.find((d) => d.fechaIso === '2026-12-15').estado,
            ESTADO_DIA_HABITO.PROTEGIDO,
        );

        const snapRec = evaluarHabitos({
            gastos,
            registrosHabito: [{
                fecha: '2026-12-15',
                sin_gasto: true,
                recuperado_modo: 'sin_gasto',
                recuperado_en: '2026-12-16',
            }],
            freezeActivoDesdeIso: '2026-12-01',
            todayIso: '2026-12-16',
        });
        assert.equal(snapRec.freezesDisponibles, 2);
        assert.equal(snapRec.rachaActual, 16);
    });

    it('5. Lunes con racha de 10 dias: ultimos7Dias con 6 dias previos llenos y buildHistoryWindow', () => {
        const gastos = [];
        for (let d = 11; d <= 20; d++) {
            const iso = `2026-12-${String(d).padStart(2, '0')}`;
            gastos.push({ fecha: iso, creado_en: `${iso}T10:00:00.000` });
        }
        const snap = evaluarHabitos({
            gastos,
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-11',
            todayIso: '2026-12-21', // Lunes
        });

        assert.equal(snap.ultimos7Dias.length, 7);
        assert.equal(formatHabitStripLabel(snap.ultimos7Dias[0]), 'Ma 15');
        assert.equal(formatHabitStripLabel(snap.ultimos7Dias[6]), 'Hoy');
        assert.ok(snap.ultimos7Dias.slice(0, 6).every((d) => d.estado === ESTADO_DIA_HABITO.REGISTRADO));

        const win0 = buildHistoryWindow(snap, 0);
        assert.equal(win0.rangeLabel, 'Últimos 7 días');
        assert.equal(win0.windowDesc[0].fechaIso, '2026-12-21');
        assert.equal(win0.canGoBack, true);
        assert.equal(win0.canGoForward, false);

        const win1 = buildHistoryWindow(snap, 7);
        assert.equal(win1.canGoForward, true);
        assert.equal(win1.canGoBack, false);
    });

    it('6. Usuario nuevo (2 dias): boton atras deshabilitado en Historial', () => {
        const snap = evaluarHabitos({
            gastos: [
                { fecha: '2026-12-20', creado_en: '2026-12-20T10:00:00.000' },
                { fecha: '2026-12-21', creado_en: '2026-12-21T10:00:00.000' },
            ],
            registrosHabito: [],
            freezeActivoDesdeIso: '2026-12-20',
            todayIso: '2026-12-21',
        });

        const win0 = buildHistoryWindow(snap, 0);
        assert.equal(win0.canGoBack, false);
        assert.equal(win0.canGoForward, false);
    });
});
