// Motor puro de Hábitos Financieros y Rachas Protegidas (RET-01) para el Panel Web.
// Paridad matemática 1:1 con lib/domain/habitos/habito_engine.dart.

export const HABITO_HITOS = Object.freeze([3, 7, 14, 30, 60, 100, 180, 365]);
export const DIAS_POR_FREEZE = 7;
export const MAX_FREEZES = 2;
export const MAX_DIAS_PUESTA_AL_DIA_POR_SEMANA = 2;
export const VENTANA_PUESTA_AL_DIA_DIAS = 7;

export const ESTADO_DIA_HABITO = Object.freeze({
    REGISTRADO: 'registrado',
    SIN_GASTO: 'sin_gasto',
    PROTEGIDO: 'protegido',
    VACIO: 'vacio',
});

const VENEZUELA_OFFSET_MS = 4 * 60 * 60 * 1000;
const EXPLICIT_TZ_REGEX = /(Z|[+-]\d{2}:?\d{2})$/i;
const ISO_DATE_REGEX = /^(\d{4})-(\d{2})-(\d{2})$/;

const DOW_LETTER_MONDAY_FIRST = ['Lu', 'Ma', 'Mi', 'Ju', 'Vi', 'Sá', 'Do'];
const DOW_SHORT_MONDAY_FIRST = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
const DOW_FULL_MONDAY_FIRST = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const MONTH_SHORT = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const MONTH_FULL = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

/**
 * Parsea YYYY-MM-DD a coordenadas UTC puras (inmune a DST y zona horaria del navegador).
 */
export function parseIsoDateParts(raw) {
    if (typeof raw !== 'string') return null;
    const match = ISO_DATE_REGEX.exec(raw.trim().slice(0, 10));
    if (!match) return null;
    const year = Number(match[1]);
    const month = Number(match[2]);
    const day = Number(match[3]);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    const utcMs = Date.UTC(year, month - 1, day);
    const check = new Date(utcMs);
    if (check.getUTCFullYear() !== year || check.getUTCMonth() !== month - 1 || check.getUTCDate() !== day) {
        return null;
    }
    return { year, month, day, utcMs };
}

export function formatUtcMsToIso(utcMs) {
    const d = new Date(utcMs);
    const y = String(d.getUTCFullYear()).padStart(4, '0');
    const m = String(d.getUTCMonth() + 1).padStart(2, '0');
    const day = String(d.getUTCDate()).padStart(2, '0');
    return `${y}-${m}-${day}`;
}

export function addDaysIso(iso, deltaDays) {
    const parts = parseIsoDateParts(iso);
    if (!parts) return null;
    return formatUtcMsToIso(parts.utcMs + deltaDays * 86400000);
}

/**
 * Devuelve 1..7 (Lunes=1 .. Domingo=7), igual que DateTime.weekday en Dart.
 */
export function getWeekdayMondayFirst(iso) {
    const parts = parseIsoDateParts(iso);
    if (!parts) return 1;
    const jsDow = new Date(parts.utcMs).getUTCDay(); // 0=Dom..6=Sáb
    return jsDow === 0 ? 7 : jsDow;
}

/**
 * Parsea `creado_en` con paridad exacta a `PeriodoObservado.parseCreadoEnChronological`:
 * - Timestamps con sufijo 'Z' u offset explícito (o Firestore Timestamp): convierte a VET (UTC-4).
 * - Timestamps locales naive sin zona (Flutter): preserva exactamente la fecha guardada.
 */
export function parseCreadoEnToVetIso(raw) {
    if (raw == null) return null;

    // Firestore Timestamp object
    if (typeof raw === 'object' && typeof raw.toDate === 'function') {
        const dt = raw.toDate();
        if (dt instanceof Date && !Number.isNaN(dt.getTime())) {
            return formatUtcMsToIso(dt.getTime() - VENEZUELA_OFFSET_MS);
        }
        return null;
    }

    if (raw instanceof Date) {
        if (Number.isNaN(raw.getTime())) return null;
        return formatUtcMsToIso(raw.getTime() - VENEZUELA_OFFSET_MS);
    }

    if (typeof raw !== 'string') return null;
    const trimmed = raw.trim();
    if (!trimmed) return null;

    if (trimmed.includes('T') && EXPLICIT_TZ_REGEX.test(trimmed)) {
        const ms = Date.parse(trimmed);
        if (Number.isNaN(ms)) return null;
        return formatUtcMsToIso(ms - VENEZUELA_OFFSET_MS);
    }

    const parts = parseIsoDateParts(trimmed);
    return parts ? formatUtcMsToIso(parts.utcMs) : null;
}

export function calcularSiguienteHito(rachaActual) {
    for (const hito of HABITO_HITOS) {
        if (rachaActual < hito) return hito;
    }
    return HABITO_HITOS[HABITO_HITOS.length - 1];
}

/**
 * Evalúa el estado completo de hábitos financieros y rachas protegidas.
 */
export function evaluarHabitos({
    gastos = [],
    registrosHabito = [],
    freezeActivoDesdeIso,
    todayIso,
}) {
    const hoyParts = parseIsoDateParts(todayIso);
    if (!hoyParts) {
        throw new Error(`todayIso inválido: ${todayIso}`);
    }
    const hoyIsoNorm = formatUtcMsToIso(hoyParts.utcMs);
    const freezeParts = parseIsoDateParts(freezeActivoDesdeIso);
    const freezeStartIso = freezeParts ? formatUtcMsToIso(freezeParts.utcMs) : hoyIsoNorm;

    const diasConGastoCreado = new Set();
    const diasConGastoActivoEnFecha = new Set();
    let earliestIso = null;
    let earliestActiveIso = null;

    const trackEarliest = (iso) => {
        if (!iso || iso > hoyIsoNorm) return;
        if (!earliestIso || iso < earliestIso) earliestIso = iso;
    };
    const trackEarliestActive = (iso) => {
        if (!iso || iso > hoyIsoNorm) return;
        if (!earliestActiveIso || iso < earliestActiveIso) earliestActiveIso = iso;
    };

    for (const g of gastos) {
        if (!g) continue;
        const creadoIso = parseCreadoEnToVetIso(g.creadoEn ?? g.creado_en);
        if (creadoIso && creadoIso <= hoyIsoNorm) {
            diasConGastoCreado.add(creadoIso);
            trackEarliest(creadoIso);
            trackEarliestActive(creadoIso);
        }

        const isDeleted = Boolean(g.eliminado || (typeof g.eliminado_en === 'string' && g.eliminado_en.trim().length > 0));
        if (!isDeleted) {
            const fechaParts = parseIsoDateParts(g.fecha);
            if (fechaParts) {
                const fechaIso = formatUtcMsToIso(fechaParts.utcMs);
                if (fechaIso <= hoyIsoNorm) {
                    diasConGastoActivoEnFecha.add(fechaIso);
                }
            }
        }
    }

    const habitoPorDia = new Map();
    for (const rec of registrosHabito) {
        if (!rec) continue;
        const deleted = typeof rec.eliminado_en === 'string' && rec.eliminado_en.trim().length > 0;
        if (deleted) continue;
        const recParts = parseIsoDateParts(rec.fecha);
        if (!recParts) continue;
        const key = formatUtcMsToIso(recParts.utcMs);
        if (key > hoyIsoNorm) continue;
        habitoPorDia.set(key, {
            fecha: key,
            sinGasto: rec.sin_gasto === true || rec.sin_gasto === 1 || rec.sinGasto === true,
            recuperadoModo: rec.recuperado_modo || rec.recuperadoModo || null,
            recuperadoEn: rec.recuperado_en || rec.recuperadoEn || null,
            gastoUuid: rec.gasto_uuid || rec.gastoUuid || null,
        });
        trackEarliest(key);
        trackEarliestActive(key);
    }

    const weekdayHoy = getWeekdayMondayFirst(hoyIsoNorm);
    const lunesSemanaIso = addDaysIso(hoyIsoNorm, -(weekdayHoy - 1));
    const domingoSemanaIso = addDaysIso(lunesSemanaIso, 6);
    const inicioVentanaRecuperacionIso = addDaysIso(hoyIsoNorm, -VENTANA_PUESTA_AL_DIA_DIAS);

    trackEarliest(lunesSemanaIso);
    trackEarliest(inicioVentanaRecuperacionIso);
    const startIso = earliestIso || inicioVentanaRecuperacionIso;

    let streak = 0;
    let bestStreak = 0;
    let freezeStock = 0;
    let freezeProgress = 0;
    const evaluadosPorDia = new Map();

    let cursorIso = startIso;
    while (cursorIso <= hoyIsoNorm) {
        const esHoy = cursorIso === hoyIsoNorm;
        const hasCreated = diasConGastoCreado.has(cursorIso);
        const hasActiveOnDate = diasConGastoActivoEnFecha.has(cursorIso);
        const rec = habitoPorDia.get(cursorIso) || null;

        const isRecoveredRec = Boolean(rec && rec.recuperadoEn);
        const esRecuperadoConGasto = Boolean(rec && isRecoveredRec && rec.recuperadoModo === 'gasto');
        const sinGastoEfectivo = Boolean(rec && rec.sinGasto && !hasActiveOnDate);
        const cumpliDia = hasCreated || esRecuperadoConGasto || sinGastoEfectivo;
        const fueRecuperado = Boolean(rec && isRecoveredRec && (esRecuperadoConGasto || sinGastoEfectivo));
        const avanzaFreeze = hasCreated || (sinGastoEfectivo && !isRecoveredRec);

        let estado;
        if (cumpliDia) {
            streak += 1;
            if (streak > bestStreak) bestStreak = streak;
            if (avanzaFreeze && cursorIso >= freezeStartIso) {
                if (freezeStock < MAX_FREEZES) {
                    freezeProgress += 1;
                    if (freezeProgress >= DIAS_POR_FREEZE) {
                        freezeStock += 1;
                        freezeProgress = 0;
                    }
                }
            }
            estado = (hasCreated || esRecuperadoConGasto)
                ? ESTADO_DIA_HABITO.REGISTRADO
                : ESTADO_DIA_HABITO.SIN_GASTO;
        } else if (esHoy) {
            estado = ESTADO_DIA_HABITO.VACIO;
        } else if (cursorIso >= freezeStartIso && streak > 0 && freezeStock > 0) {
            freezeStock -= 1;
            freezeProgress = 0;
            estado = ESTADO_DIA_HABITO.PROTEGIDO;
        } else {
            streak = 0;
            freezeProgress = 0;
            estado = ESTADO_DIA_HABITO.VACIO;
        }

        evaluadosPorDia.set(cursorIso, {
            fechaIso: cursorIso,
            estado,
            esHoy,
            cumpliDia,
            sinGastoConfirmado: sinGastoEfectivo,
            tieneGastoActivoEnFecha: hasActiveOnDate,
            tieneGastoCreadoEseDia: hasCreated,
            fueRecuperado,
            recuperadoModo: fueRecuperado && rec ? rec.recuperadoModo : null,
            esRecuperable: false,
        });

        cursorIso = addDaysIso(cursorIso, 1);
    }

    let diasRecuperadosEstaSemana = 0;
    for (const rec of habitoPorDia.values()) {
        if (!rec.recuperadoEn) continue;
        const recParts = parseIsoDateParts(rec.recuperadoEn);
        if (!recParts) continue;
        const recIso = formatUtcMsToIso(recParts.utcMs);
        if (recIso >= lunesSemanaIso && recIso <= domingoSemanaIso) {
            diasRecuperadosEstaSemana += 1;
        }
    }
    const puestaAlDiaDisponibleEstaSemana = diasRecuperadosEstaSemana < MAX_DIAS_PUESTA_AL_DIA_POR_SEMANA;

    const diasRecuperables = [];
    for (let offset = 1; offset <= VENTANA_PUESTA_AL_DIA_DIAS; offset++) {
        const iso = addDaysIso(hoyIsoNorm, -offset);
        const evalDia = evaluadosPorDia.get(iso);
        if (!evalDia) continue;
        if (evalDia.estado === ESTADO_DIA_HABITO.VACIO || evalDia.estado === ESTADO_DIA_HABITO.PROTEGIDO) {
            const marked = { ...evalDia, esRecuperable: puestaAlDiaDisponibleEstaSemana };
            evaluadosPorDia.set(iso, marked);
            diasRecuperables.push(marked);
        }
    }

    const historial = [];
    let hCursor = startIso;
    while (hCursor <= hoyIsoNorm) {
        historial.push(evaluadosPorDia.get(hCursor));
        hCursor = addDaysIso(hCursor, 1);
    }

    const ultimos7Dias = historial.length >= 7 ? historial.slice(historial.length - 7) : [...historial];
    const estadoHoy = evaluadosPorDia.get(hoyIsoNorm);
    const siguienteHito = calcularSiguienteHito(streak);
    const diasParaSiguienteHito = Math.max(0, siguienteHito - streak);

    return {
        hoyIso: hoyIsoNorm,
        rachaActual: streak,
        mejorRacha: bestStreak,
        siguienteHito,
        diasParaSiguienteHito,
        freezesDisponibles: freezeStock,
        progresoFreezeDias: freezeStock >= MAX_FREEZES ? 0 : freezeProgress,
        freezeActivoDesde: freezeStartIso,
        historial,
        ultimos7Dias,
        primerDiaActivoIso: earliestActiveIso,
        estadoHoy,
        puedeConfirmarSinGastoHoy: !estadoHoy.tieneGastoActivoEnFecha && !estadoHoy.sinGastoConfirmado,
        puestaAlDiaDisponibleEstaSemana,
        diasRecuperadosEstaSemana,
        diasRecuperables,
    };
}

export function formatHabitStripLabel(dia) {
    if (dia.esHoy) return 'Hoy';
    const parts = parseIsoDateParts(dia.fechaIso);
    if (!parts) return dia.fechaIso;
    const letter = DOW_LETTER_MONDAY_FIRST[getWeekdayMondayFirst(dia.fechaIso) - 1];
    return `${letter} ${parts.day}`;
}

export function formatHabitAriaLabel(dia) {
    const parts = parseIsoDateParts(dia.fechaIso);
    if (!parts) return dia.fechaIso;
    const dow = DOW_FULL_MONDAY_FIRST[getWeekdayMondayFirst(dia.fechaIso) - 1];
    const month = MONTH_FULL[parts.month - 1];
    const estadoLabel = {
        [ESTADO_DIA_HABITO.REGISTRADO]: 'registrado',
        [ESTADO_DIA_HABITO.SIN_GASTO]: 'sin gasto',
        [ESTADO_DIA_HABITO.PROTEGIDO]: 'protegido con Freeze',
        [ESTADO_DIA_HABITO.VACIO]: dia.esHoy ? 'en curso' : 'vacío',
    }[dia.estado] || 'vacío';
    return `${dow} ${parts.day} de ${month} · ${estadoLabel}`;
}

export function formatHabitRowLabel(dia) {
    const parts = parseIsoDateParts(dia.fechaIso);
    if (!parts) return dia.fechaIso;
    const dow = DOW_SHORT_MONDAY_FIRST[getWeekdayMondayFirst(dia.fechaIso) - 1];
    const mon = MONTH_SHORT[parts.month - 1];
    const base = `${dow} ${parts.day} ${mon}`;
    return dia.esHoy ? `${base} (Hoy)` : base;
}

export function formatHabitRangeLabel(firstIso, lastIso) {
    const a = parseIsoDateParts(firstIso);
    const b = parseIsoDateParts(lastIso);
    if (!a || !b) return `${firstIso} – ${lastIso}`;
    const monA = MONTH_SHORT[a.month - 1];
    const monB = MONTH_SHORT[b.month - 1];
    if (a.month === b.month && a.year === b.year) {
        return `${a.day}–${b.day} ${monB}`;
    }
    return `${a.day} ${monA} – ${b.day} ${monB}`;
}

/**
 * Calcula la ventana de 7 días para el navegador de Historial en el modal "Mis hábitos".
 */
export function buildHistoryWindow(snapshot, offsetDias = 0) {
    const hist = snapshot?.historial || [];
    if (hist.length === 0) {
        return {
            windowDesc: [],
            rangeLabel: 'Últimos 7 días',
            canGoBack: false,
            canGoForward: false,
            clampedOffset: 0,
        };
    }

    const maxOffset = Math.max(0, hist.length - 1);
    const clampedOffset = Math.max(0, Math.min(Number(offsetDias) || 0, maxOffset));
    const endIdx = Math.max(0, Math.min(hist.length - 1 - clampedOffset, hist.length - 1));
    const startIdx = Math.max(0, endIdx - 6);
    const windowAsc = hist.slice(startIdx, endIdx + 1);
    const windowDesc = [...windowAsc].reverse();

    let firstActiveIdx = hist.length;
    if (snapshot.primerDiaActivoIso) {
        const idx = hist.findIndex((d) => d.fechaIso === snapshot.primerDiaActivoIso);
        if (idx !== -1) firstActiveIdx = idx;
    }

    const canGoBack = startIdx > firstActiveIdx;
    const canGoForward = clampedOffset > 0;
    const rangeLabel = clampedOffset === 0
        ? 'Últimos 7 días'
        : formatHabitRangeLabel(windowAsc[0].fechaIso, windowAsc[windowAsc.length - 1].fechaIso);

    return {
        windowDesc,
        rangeLabel,
        canGoBack,
        canGoForward,
        clampedOffset,
    };
}
