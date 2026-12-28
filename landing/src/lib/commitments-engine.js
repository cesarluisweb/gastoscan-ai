// Motor puro de Gastos Fijos y Compromisos para el Panel Web de Rinde Más (FIN-16 / puente FIN-15).
// Paridad matemática exacta con lib/domain/commitments/recurrence_engine.dart y commitment_models.dart.

export const CANONICAL_CURRENCIES = Object.freeze(['USD', 'VES', 'USDT', 'EUR']);

export const VALID_METHODS_BY_CURRENCY = Object.freeze({
    USD: Object.freeze(['DIVISA', 'BS_BCV', 'BS_USDT']),
    VES: Object.freeze(['DIVISA']),
    USDT: Object.freeze(['DIVISA', 'BS_USDT']),
    EUR: Object.freeze(['DIVISA', 'BS_BCV']),
});

export const MAX_WEEKLY_CARRY_OVER = 5;

export function normalizeMoneda(raw) {
    const up = String(raw || 'USD').trim().toUpperCase();
    return CANONICAL_CURRENCIES.includes(up) ? up : 'USD';
}

export function validMethodsForCurrency(moneda) {
    const m = normalizeMoneda(moneda);
    return VALID_METHODS_BY_CURRENCY[m] || VALID_METHODS_BY_CURRENCY.USD;
}

export function normalizeMetodoForCurrency(moneda, metodo) {
    const up = String(metodo || '').trim().toUpperCase();
    const valid = validMethodsForCurrency(moneda);
    return valid.includes(up) ? up : valid[0];
}

export function isValidCurrencyMethod(moneda, metodo) {
    const m = String(moneda || '').trim().toUpperCase();
    const met = String(metodo || '').trim().toUpperCase();
    if (!CANONICAL_CURRENCIES.includes(m)) return false;
    const valid = VALID_METHODS_BY_CURRENCY[m];
    return Array.isArray(valid) && valid.includes(met);
}

export function lastDayOfMonth(anio, mes) {
    return new Date(Date.UTC(anio, mes, 0)).getUTCDate();
}

export function formatIsoDateUtc(dateUtc) {
    const y = String(dateUtc.getUTCFullYear()).padStart(4, '0');
    const m = String(dateUtc.getUTCMonth() + 1).padStart(2, '0');
    const d = String(dateUtc.getUTCDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
}

export function parseIsoDateUtc(raw) {
    if (!raw) return null;
    const s = String(raw).trim();
    if (s.length < 10) return null;
    const parts = s.substring(0, 10).split('-');
    if (parts.length !== 3) return null;
    const y = Number(parts[0]);
    const m = Number(parts[1]);
    const d = Number(parts[2]);
    if (!Number.isInteger(y) || !Number.isInteger(m) || !Number.isInteger(d)) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    const dt = new Date(Date.UTC(y, m - 1, d));
    if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d) {
        return null;
    }
    return dt;
}

export function diffDaysIso(fromIso, toIso) {
    const a = parseIsoDateUtc(fromIso);
    const b = parseIsoDateUtc(toIso);
    if (!a || !b) return 0;
    return Math.round((b.getTime() - a.getTime()) / 86400000);
}

/**
 * Día de la semana ISO (1 = Lunes .. 7 = Domingo) a partir de una fecha UTC.
 */
export function isoWeekday(dateUtc) {
    const dow = dateUtc.getUTCDay(); // 0 = Domingo .. 6 = Sábado
    return dow === 0 ? 7 : dow;
}

export function nombreDiaSemana(diaSemana) {
    const names = {
        1: 'Lunes',
        2: 'Martes',
        3: 'Miércoles',
        4: 'Jueves',
        5: 'Viernes',
        6: 'Sábado',
        7: 'Domingo',
    };
    return names[diaSemana] || 'Lunes';
}

export function buildOccurrenceKey(plantillaUuid, fechaProgramada) {
    return `${plantillaUuid}_${fechaProgramada}`;
}

/**
 * Deriva un `gasto_uuid` determinista (<= 64 chars) idéntico a
 * `CommitmentHelpers.buildDeterministicGastoUuid` en Dart.
 */
export function buildDeterministicGastoUuid(occurrenceKey) {
    const sanitized = String(occurrenceKey || '').replace(/[^A-Za-z0-9_-]/g, '_');
    const direct = `gfo_${sanitized}`;
    if (direct.length <= 64) {
        return direct;
    }
    let h1 = 0x811c9dc5 >>> 0;
    let h2 = 0x01000193 >>> 0;
    for (let i = 0; i < occurrenceKey.length; i++) {
        const c = occurrenceKey.charCodeAt(i);
        h1 = Math.imul(h1 ^ c, 0x01000193) >>> 0;
        h2 = Math.imul(h2 ^ (c + i), 0x85ebca6b) >>> 0;
    }
    return `gfo_${h1.toString(16).padStart(8, '0')}_${h2.toString(16).padStart(8, '0')}`;
}

/**
 * Proyecta un compromiso pendiente a los 4 lentes (`USD`, `VES`, `USDT`, `EUR`)
 * con la misma fórmula de `buildNewExpenseTuple` (sin salto al registrar pago).
 * La paridad 1:1 `USD/USDT` solo aplica cuando `metodoLiquidacion === 'DIVISA'`.
 */
export function projectCommitmentAmount({
    montoCentavos,
    moneda,
    metodoLiquidacion,
    tasaUsd,
    tasaEur,
    tasaUsdt,
}) {
    const amount = Math.max(0, Number(montoCentavos || 0) / 100.0);
    const cur = normalizeMoneda(moneda);
    const met = normalizeMetodoForCurrency(cur, metodoLiquidacion);
    const safeUsd = Number(tasaUsd) > 0 ? Number(tasaUsd) : 1.0;
    const safeEur = Number(tasaEur) > 0 ? Number(tasaEur) : safeUsd;
    const safeUsdt = Number(tasaUsdt) > 0 ? Number(tasaUsdt) : safeUsd;

    let usd = amount;
    let ves = amount * safeUsd;
    let usdt = amount;
    let eur = safeEur > 0 ? (ves / safeEur) : amount;

    if (cur === 'VES') {
        ves = amount;
        usd = ves / safeUsd;
        usdt = ves / safeUsdt;
        eur = ves / safeEur;
    } else if (cur === 'USD') {
        if (met === 'BS_BCV') {
            ves = amount * safeUsd;
            usd = amount;
            usdt = ves / safeUsdt;
            eur = ves / safeEur;
        } else if (met === 'BS_USDT') {
            ves = amount * safeUsdt;
            usd = ves / safeUsd;
            usdt = amount;
            eur = ves / safeEur;
        } else {
            // DIVISA directa: paridad 1:1 USD = USDT
            usd = amount;
            usdt = amount;
            ves = amount * safeUsd;
            eur = ves / safeEur;
        }
    } else if (cur === 'USDT') {
        if (met === 'BS_USDT') {
            ves = amount * safeUsdt;
            usd = ves / safeUsd;
            usdt = amount;
            eur = ves / safeEur;
        } else {
            // DIVISA directa: paridad 1:1 USDT = USD
            usdt = amount;
            usd = amount;
            ves = amount * safeUsdt;
            eur = ves / safeEur;
        }
    } else if (cur === 'EUR') {
        if (met === 'BS_BCV') {
            ves = amount * safeEur;
            eur = amount;
            usd = ves / safeUsd;
            usdt = ves / safeUsdt;
        } else {
            eur = amount;
            ves = amount * safeEur;
            usd = ves / safeUsd;
            usdt = ves / safeUsdt;
        }
    }

    return {
        usd: Math.round(usd * 100) / 100,
        ves: Math.round(ves * 100) / 100,
        usdt: Math.round(usdt * 100) / 100,
        eur: Math.round(eur * 100) / 100,
    };
}

export function amountInLens(projected, lente) {
    const l = normalizeMoneda(lente);
    if (l === 'VES') return projected.ves || 0;
    if (l === 'USDT') return projected.usdt || 0;
    if (l === 'EUR') return projected.eur || 0;
    return projected.usd || 0;
}

function getEffectiveMinDateIso(plantilla) {
    const fi = String(plantilla.fecha_inicio || '').trim().substring(0, 10);
    const vd = String(plantilla.vigente_desde || '').trim().substring(0, 10);
    if (!fi) return vd;
    if (!vd) return fi;
    return vd > fi ? vd : fi;
}

function isPlantillaActive(plantilla) {
    if (!plantilla) return false;
    if (plantilla.eliminado_en) return false;
    return plantilla.activo === true || plantilla.activo === 1;
}

function isOccurrenceActive(occ) {
    if (!occ) return false;
    if (occ.eliminado_en) return false;
    return occ.estado === 'PAGADO' || occ.estado === 'OMITIDO';
}

function yearMonthPrefix(anio, mes) {
    return `${String(anio).padStart(4, '0')}-${String(mes).padStart(2, '0')}`;
}

function enumerateMonthDatesForPlantilla(plantilla, anio, mes) {
    const freq = String(plantilla.frecuencia || 'MENSUAL').toUpperCase();
    const lastDay = lastDayOfMonth(anio, mes);
    const minIso = getEffectiveMinDateIso(plantilla);
    const results = [];

    if (freq === 'SEMANAL') {
        const targetDow = Math.min(7, Math.max(1, Number(plantilla.dia_semana || 1)));
        for (let day = 1; day <= lastDay; day++) {
            const dt = new Date(Date.UTC(anio, mes - 1, day));
            if (isoWeekday(dt) === targetDow) {
                const iso = formatIsoDateUtc(dt);
                if (!minIso || iso >= minIso) {
                    results.push(iso);
                }
            }
        }
    } else {
        const rawDia = Math.min(31, Math.max(1, Number(plantilla.dia_mes || 1)));
        const clampedDay = Math.min(rawDia, lastDay);
        const dt = new Date(Date.UTC(anio, mes - 1, clampedDay));
        const iso = formatIsoDateUtc(dt);
        if (!minIso || iso >= minIso) {
            results.push(iso);
        }
    }
    return results;
}

/**
 * Calcula el estado consolidado de compromisos del mes `(anio, mes)`.
 * Paridad exacta con `RecurrenceEngine.calcularResumenMes` en Flutter.
 */
export function computeMonthlyCommitments({
    plantillas = [],
    ocurrencias = [],
    anio,
    mes,
    todayIso,
    tasaUsd = 1,
    tasaEur = 1,
    tasaUsdt = 1,
}) {
    const todayDate = parseIsoDateUtc(todayIso) || new Date();
    const todayY = todayDate.getUTCFullYear();
    const todayM = todayDate.getUTCMonth() + 1;
    const todayKey = formatIsoDateUtc(todayDate);

    const selectedYmNum = anio * 12 + mes;
    const currentYmNum = todayY * 12 + todayM;
    const esMesActual = selectedYmNum === currentYmNum;
    const esMesPasado = selectedYmNum < currentYmNum;
    const ymPrefix = yearMonthPrefix(anio, mes);

    const activeOccByKey = new Map();
    const paidOrOmittedMonthSet = new Set(); // `${plantilla_uuid}_${YYYY-MM}`
    const resueltosMes = [];
    const fixedExpenseUuids = new Set();

    for (const occ of ocurrencias) {
        if (!isOccurrenceActive(occ)) continue;
        if (occ.clave) activeOccByKey.set(occ.clave, occ);
        const fecha = String(occ.fecha_programada || '').substring(0, 10);
        const occYm = fecha.substring(0, 7);
        if (occ.plantilla_uuid && occYm) {
            paidOrOmittedMonthSet.add(`${occ.plantilla_uuid}_${occYm}`);
        }
        if (occYm === ymPrefix) {
            resueltosMes.push(occ);
        }
        if (occ.estado === 'PAGADO' && occ.gasto_uuid && String(occ.gasto_uuid).trim()) {
            fixedExpenseUuids.add(String(occ.gasto_uuid).trim());
        }
    }

    if (esMesPasado) {
        return {
            anio,
            mes,
            esMesActual,
            esMesPasado,
            pendientes: [],
            urgentes: [],
            resueltosMes,
            fixedExpenseUuids,
            totales: { usd: 0, ves: 0, usdt: 0, eur: 0 },
            cantidadPendientes: 0,
            tienePendientes: false,
            tieneUrgentes: false,
        };
    }

    const pendientes = [];
    const seenKeys = new Set();

    const addPending = (plantilla, fechaIso) => {
        const clave = buildOccurrenceKey(plantilla.uuid, fechaIso);
        if (seenKeys.has(clave)) return;
        if (activeOccByKey.has(clave)) return;

        const freq = String(plantilla.frecuencia || 'MENSUAL').toUpperCase();
        const occYm = fechaIso.substring(0, 7);
        // Anti-doble-cobro mensual al editar dia_mes
        if (freq === 'MENSUAL' && paidOrOmittedMonthSet.has(`${plantilla.uuid}_${occYm}`)) {
            return;
        }

        seenKeys.add(clave);
        const diasRestantes = diffDaysIso(todayKey, fechaIso);
        const esVencido = diasRestantes < 0;
        const proj = projectCommitmentAmount({
            montoCentavos: plantilla.monto_estimado,
            moneda: plantilla.moneda,
            metodoLiquidacion: plantilla.metodo_liquidacion,
            tasaUsd,
            tasaEur,
            tasaUsdt,
        });

        const subtituloOrigen = freq === 'SEMANAL'
            ? `Semanal · ${nombreDiaSemana(Number(plantilla.dia_semana || 1))}`
            : `Mensual · Día ${Number(plantilla.dia_mes || 1)}`;

        pendientes.push({
            clave,
            origen: 'gasto_fijo',
            plantillaUuid: plantilla.uuid,
            comercio: String(plantilla.comercio || '').trim() || 'Gasto fijo',
            categoria: String(plantilla.categoria || 'Otros').trim() || 'Otros',
            montoCentavos: Number(plantilla.monto_estimado || 0),
            moneda: normalizeMoneda(plantilla.moneda),
            metodoLiquidacion: normalizeMetodoForCurrency(plantilla.moneda, plantilla.metodo_liquidacion),
            fechaProgramada: fechaIso,
            esVencido,
            diasRestantes,
            permiteOmitir: true,
            subtituloOrigen,
            frecuencia: freq,
            montoUsd: proj.usd,
            montoVes: proj.ves,
            montoUsdt: proj.usdt,
            montoEur: proj.eur,
        });
    };

    const prevMonthYear = mes === 1 ? anio - 1 : anio;
    const prevMonthNum = mes === 1 ? 12 : mes - 1;

    for (const plantilla of plantillas) {
        if (!isPlantillaActive(plantilla)) continue;

        // 1. Ocurrencias del mes seleccionado
        const datesMonth = enumerateMonthDatesForPlantilla(plantilla, anio, mes);
        for (const iso of datesMonth) {
            addPending(plantilla, iso);
        }

        // 2. Arrastre de vencidos del mes anterior (solo en mes actual, <= 31 días, máx 5 semanales)
        if (esMesActual) {
            const prevDates = enumerateMonthDatesForPlantilla(plantilla, prevMonthYear, prevMonthNum);
            const freq = String(plantilla.frecuencia || 'MENSUAL').toUpperCase();
            let weeklyCarryCount = 0;
            for (const iso of prevDates) {
                const daysAgo = diffDaysIso(iso, todayKey);
                if (daysAgo <= 0 || daysAgo > 31) continue;
                if (freq === 'SEMANAL') {
                    if (weeklyCarryCount >= MAX_WEEKLY_CARRY_OVER) continue;
                    const clave = buildOccurrenceKey(plantilla.uuid, iso);
                    if (!activeOccByKey.has(clave)) {
                        weeklyCarryCount++;
                    }
                }
                addPending(plantilla, iso);
            }
        }
    }

    pendientes.sort((a, b) => {
        if (a.fechaProgramada !== b.fechaProgramada) {
            return a.fechaProgramada.localeCompare(b.fechaProgramada);
        }
        return a.comercio.localeCompare(b.comercio);
    });

    const urgentes = esMesActual
        ? pendientes.filter((c) => c.esVencido || c.diasRestantes <= 1)
        : [];

    const totales = pendientes.reduce(
        (acc, c) => {
            acc.usd += c.montoUsd;
            acc.ves += c.montoVes;
            acc.usdt += c.montoUsdt;
            acc.eur += c.montoEur;
            return acc;
        },
        { usd: 0, ves: 0, usdt: 0, eur: 0 }
    );
    totales.usd = Math.round(totales.usd * 100) / 100;
    totales.ves = Math.round(totales.ves * 100) / 100;
    totales.usdt = Math.round(totales.usdt * 100) / 100;
    totales.eur = Math.round(totales.eur * 100) / 100;

    return {
        anio,
        mes,
        esMesActual,
        esMesPasado,
        pendientes,
        urgentes,
        resueltosMes,
        fixedExpenseUuids,
        totales,
        cantidadPendientes: pendientes.length,
        tienePendientes: pendientes.length > 0,
        tieneUrgentes: urgentes.length > 0,
    };
}

/**
 * Aritmética centralizada del Modelo B (paridad con `CommitmentBudgetModelB` en Flutter).
 * Disponible = max(0, Presupuesto − Ahorro − Gastado − Por pagar).
 */
export function computeBudgetModelB({
    presupuesto = 0,
    metaAhorro = 0,
    gastado = 0,
    porPagar = 0,
}) {
    const p = Math.max(0, Number(presupuesto || 0));
    const ahorro = Math.max(0, Number(metaAhorro || 0));
    const g = Math.max(0, Number(gastado || 0));
    const pp = Math.max(0, Number(porPagar || 0));

    const limiteParaGastar = Math.max(0, p - ahorro);
    const haySobregiroReal = limiteParaGastar > 0 && g > limiteParaGastar;
    const disponible = Math.max(0, limiteParaGastar - g - pp);
    const compromisosExcedenLimite =
        limiteParaGastar > 0 && !haySobregiroReal && pp > 0 && (g + pp) > limiteParaGastar;
    const faltanteCompromisos = compromisosExcedenLimite
        ? Math.round(((g + pp) - limiteParaGastar) * 100) / 100
        : 0;
    const compromisosTocanAhorro = compromisosExcedenLimite && ahorro > 0;

    return {
        presupuesto: p,
        metaAhorro: ahorro,
        limiteParaGastar,
        gastado: g,
        porPagar: pp,
        disponible: Math.round(disponible * 100) / 100,
        haySobregiroReal,
        compromisosExcedenLimite,
        compromisosTocanAhorro,
        faltanteCompromisos,
    };
}

/**
 * Construye el bloque compacto `compromisos_por_venir_mes` para el Asistente IA (Web y Worker).
 * Mantiene el payload acotado (< 10 ítems) y nunca mezcla compromisos con dinero ya gastado.
 */
export function buildCommitmentsAiSummary(resumen, monedaLente = 'USD') {
    if (!resumen || !resumen.tienePendientes) {
        return null;
    }
    const lente = normalizeMoneda(monedaLente);
    const totalLente = amountInLens(resumen.totales, lente);
    const vencidos = resumen.pendientes.filter((c) => c.esVencido);
    const proximos7d = resumen.pendientes.filter((c) => !c.esVencido && c.diasRestantes <= 7);

    return {
        cantidad_pendientes: resumen.cantidadPendientes,
        cantidad_vencidos: vencidos.length,
        cantidad_proximos_7d: proximos7d.length,
        total_por_pagar_usd: resumen.totales.usd,
        total_por_pagar_ves: resumen.totales.ves,
        total_por_pagar_usdt: resumen.totales.usdt,
        total_por_pagar_eur: resumen.totales.eur,
        moneda_lente: lente,
        total_por_pagar_lente: totalLente,
        items_pendientes: resumen.pendientes.slice(0, 8).map((c) => ({
            comercio: c.comercio,
            categoria: c.categoria,
            fecha: c.fechaProgramada,
            es_vencido: c.esVencido,
            dias_restantes: c.diasRestantes,
            frecuencia: c.frecuencia,
            monto_usd: c.montoUsd,
        })),
    };
}
