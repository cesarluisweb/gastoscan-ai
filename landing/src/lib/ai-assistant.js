// Módulo puro del Asistente IA Financiero para el Panel Web de Rinde Más.
// Paridad matemática con lib/ui/screens/chat_screen.dart y lib/data/datasources/remote/gemini_service.dart.

import { computeMonthTotals, calculateSavingsHealth } from './expense-money.js';
import { clasificarCategoria, CATEGORIAS_OFICIALES } from './category-classifier.js';
import {
    isTaxItem,
    normalizeProductText,
    summarizeExpenseTaxContext,
    shelfPriceTaxFactor,
    formatCommerceDisplay,
    normalizeCommerce,
} from './price-comparator.js';
import { parseAmount } from './currency-calculator.js';

export const DEFAULT_GATEWAY_URL = 'https://rindemas-gateway.cesarluispuntocom.workers.dev';

export const OTROS_ARTICULOS_MARKER = 'Otros artículos';

export function isOtrosArticulosMarker(descripcion) {
    const clean = String(descripcion || '').trim().toLowerCase();
    return clean === 'otros artículos' || clean === 'otros articulos';
}

export const INITIAL_CHAT_GREETING =
    '¡Hola! Puedo analizar tus gastos del mes, darte consejos para estirar tu presupuesto o preparar compras para registrarlas. ¿Por dónde empezamos?';

export const SHOPPING_LIST_WEB_NOTICE =
    'La Lista de Compras por ahora se guarda únicamente en tu teléfono dentro de la app móvil Rinde Más. Desde el panel web puedo ayudarte a analizar tus gastos, comparar precios y preparar compras para registrarlas.';

export const DEFAULT_CHAT_SUGGESTIONS = Object.freeze([
    {
        id: 'small_expenses',
        label: '¿Qué gastos pequeños están sumando más de lo que parece?',
        icon: '🔍',
    },
    {
        id: 'cut_expenses',
        label: '¿Qué gastos podría reducir sin afectar lo esencial?',
        icon: '✂️',
    },
    {
        id: 'price_increases',
        label: '¿Qué productos o gastos me han subido de precio?',
        icon: '📈',
    },
]);

const SHOPPING_LIST_FUNCTION_NAMES = new Set([
    'agregar_items_lista_compras',
    'modificar_item_lista_compras',
    'eliminar_items_lista_compras',
    'marcar_items_lista_compras',
]);

/**
 * Devuelve la fecha de hoy en formato ISO YYYY-MM-DD en zona horaria America/Caracas (UTC-4).
 */
export function getVenezuelaTodayIso(now = new Date()) {
    try {
        return new Intl.DateTimeFormat('en-CA', {
            timeZone: 'America/Caracas',
            year: 'numeric',
            month: '2-digit',
            day: '2-digit',
        }).format(now);
    } catch {
        // Fallback determinista UTC-4 si Intl timeZone no estuviera disponible
        const vetMs = now.getTime() - 4 * 60 * 60 * 1000;
        return new Date(vetMs).toISOString().slice(0, 10);
    }
}

/**
 * Deriva la fecha por defecto (YYYY-MM-DD) para el formulario de gasto según el mes visible
 * y el calendario real de Venezuela (America/Caracas), sin depender del huso horario del navegador.
 */
export function getDefaultExpenseDateForMonth({ selectedYear, selectedMonth, todayCaracasIso }) {
    const todayIso = todayCaracasIso || getVenezuelaTodayIso();
    const [todayY, todayM, todayD] = todayIso.split('-').map(Number);
    const year = Number(selectedYear) || todayY;
    const month = Number(selectedMonth) || todayM;

    const isCurrentMonth = year === todayY && month === todayM;
    const daysInMonth = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const dayVal = isCurrentMonth ? todayD : Math.min(todayD, daysInMonth);

    return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(dayVal).padStart(2, '0')}`;
}

function formatUtcIsoDate(dateUtc) {
    const y = String(dateUtc.getUTCFullYear()).padStart(4, '0');
    const m = String(dateUtc.getUTCMonth() + 1).padStart(2, '0');
    const d = String(dateUtc.getUTCDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
}

function parseIsoToUtcDate(isoStr) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(isoStr || '').trim());
    if (!m) return null;
    const y = Number(m[1]);
    const mo = Number(m[2]);
    const d = Number(m[3]);
    if (y < 2000 || mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    const dt = new Date(Date.UTC(y, mo - 1, d));
    if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== mo - 1 || dt.getUTCDate() !== d) {
        return null;
    }
    return dt;
}

function subtractDaysIso(isoDate, days) {
    const dt = parseIsoToUtcDate(isoDate);
    if (!dt) return isoDate;
    dt.setUTCDate(dt.getUTCDate() - days);
    return formatUtcIsoDate(dt);
}

/**
 * Normaliza fechas provenientes de extracción IA: ISO ('2026-11-03') o formato
 * venezolano/latinoamericano ('03/11/2026', '03-11-26', '03.11.2026').
 * Port fiel de GeminiExtractionResult.parseExtractionDate.
 */
export function parseExtractionDate(raw, todayCaracasIso = getVenezuelaTodayIso()) {
    if (raw === null || raw === undefined) return todayCaracasIso;
    const str = String(raw).trim();
    if (!str) return todayCaracasIso;

    const isoMatch = /^(\d{4})-(\d{2})-(\d{2})/.exec(str);
    if (isoMatch) {
        const candidate = `${isoMatch[1]}-${isoMatch[2]}-${isoMatch[3]}`;
        if (parseIsoToUtcDate(candidate)) return candidate;
    }

    const dmyMatch = /^(\d{1,2})[\/\-.](\d{1,2})[\/\-.](\d{2,4})/.exec(str);
    if (dmyMatch) {
        const d = Number(dmyMatch[1]);
        const mo = Number(dmyMatch[2]);
        let y = Number(dmyMatch[3]);
        if (y < 100) y += 2000;
        const candidate = `${String(y).padStart(4, '0')}-${String(mo).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
        if (parseIsoToUtcDate(candidate)) return candidate;
    }

    return todayCaracasIso;
}

/**
 * Resuelve de forma determinista la fecha de un gasto mencionado en el chat.
 * Port fiel de GeminiService.resolveSpokenExpenseDate (gemini_service.dart:306-378).
 */
export function resolveSpokenExpenseDate(spokenText, rawAiFecha, todayCaracasIso = getVenezuelaTodayIso()) {
    const todayIso = parseIsoToUtcDate(todayCaracasIso) ? todayCaracasIso : getVenezuelaTodayIso();
    const todayUtc = parseIsoToUtcDate(todayIso);
    const lower = String(spokenText || '').toLowerCase();

    if (/\b(antier|anteayer)\b/.test(lower)) {
        return subtractDaysIso(todayIso, 2);
    }
    if (/\b(ayer|anoche)\b/.test(lower)) {
        return subtractDaysIso(todayIso, 1);
    }

    const haceDiasMatch = /\bhace\s+(\d+|un|una|dos|tres|cuatro|cinco|seis|siete)\s+d[ií]as?\b/.exec(lower);
    if (haceDiasMatch) {
        const wordsToNum = {
            un: 1,
            una: 1,
            dos: 2,
            tres: 3,
            cuatro: 4,
            cinco: 5,
            seis: 6,
            siete: 7,
        };
        const rawToken = haceDiasMatch[1];
        const days = /^\d+$/.test(rawToken) ? Number(rawToken) : (wordsToNum[rawToken] || 0);
        if (days > 0) {
            return subtractDaysIso(todayIso, days);
        }
    }

    const hasCalendarRef =
        /\b(lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo)\b/.test(lower) ||
        /\b(enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre)\b/.test(lower) ||
        /\b\d{1,2}[\/\-.]\d{1,2}(?:[\/\-.]\d{2,4})?\b/.test(lower) ||
        /\b\d{4}-\d{2}-\d{2}\b/.test(lower) ||
        /\bel\s+d[ií]a\s+\d{1,2}\b/.test(lower) ||
        /\bel\s+\d{1,2}\s+de\b/.test(lower);

    if (!hasCalendarRef) {
        return todayIso;
    }

    if (rawAiFecha === null || rawAiFecha === undefined || String(rawAiFecha).trim() === '') {
        return todayIso;
    }

    let parsedIso = parseExtractionDate(rawAiFecha, todayIso);
    const parsedUtc = parseIsoToUtcDate(parsedIso);
    if (!parsedUtc || !todayUtc) {
        return todayIso;
    }

    const hasExplicitFourDigitYear = /\b20\d{2}\b/.test(lower);
    if (!hasExplicitFourDigitYear && parsedUtc.getUTCFullYear() !== todayUtc.getUTCFullYear()) {
        const targetYear = todayUtc.getUTCFullYear();
        const targetMonth = parsedUtc.getUTCMonth() + 1;
        const maxDay = new Date(Date.UTC(targetYear, targetMonth, 0)).getUTCDate();
        const safeDay = Math.min(Math.max(1, parsedUtc.getUTCDate()), maxDay);
        parsedIso = `${String(targetYear).padStart(4, '0')}-${String(targetMonth).padStart(2, '0')}-${String(safeDay).padStart(2, '0')}`;
    }

    if (parsedIso > todayIso) {
        return todayIso;
    }
    return parsedIso;
}

/**
 * Normaliza un nombre de categoría al catálogo canónico de 10 categorías oficiales.
 */
export function normalizarCategoriaCanonica(cat) {
    if (!cat) return 'Otros';
    const trimmed = String(cat).trim();
    if (!trimmed) return 'Otros';

    const lower = trimmed.toLowerCase();
    const map = {
        alimentos: 'Alimentación',
        alimentacion: 'Alimentación',
        'alimentación': 'Alimentación',
        comida: 'Alimentación',
        salud: 'Salud',
        farmacia: 'Salud',
        medicina: 'Salud',
        higiene: 'Higiene',
        aseo: 'Higiene',
        'cuidado personal': 'Higiene',
        educacion: 'Educación',
        'educación': 'Educación',
        estudios: 'Educación',
        hogar: 'Hogar',
        casa: 'Hogar',
        servicios: 'Servicios',
        servicio: 'Servicios',
        transporte: 'Transporte',
        gasolina: 'Transporte',
        pasaje: 'Transporte',
        ropa: 'Ropa',
        vestimenta: 'Ropa',
        calzado: 'Ropa',
        zapatos: 'Ropa',
        entretenimiento: 'Entretenimiento',
        ocio: 'Entretenimiento',
        recreacion: 'Entretenimiento',
        'recreación': 'Entretenimiento',
        cine: 'Entretenimiento',
        salidas: 'Entretenimiento',
    };
    if (map[lower]) return map[lower];

    const exact = CATEGORIAS_OFICIALES.find((c) => c.toLowerCase() === lower);
    return exact || 'Otros';
}

/**
 * Normaliza sinónimos de moneda a 'USD' | 'VES' | 'EUR' | 'USDT'.
 */
export function normalizarMoneda(moneda, fallback = 'USD') {
    if (!moneda) return fallback;
    const trimmed = String(moneda).trim().toUpperCase();
    if (['VES', 'BS', 'BS.', 'BOLIVAR', 'BOLIVARES', 'BOLÍVAR', 'BOLÍVARES'].includes(trimmed)) return 'VES';
    if (['USD', 'DOLAR', 'DOLARES', 'DÓLAR', 'DÓLARES', '$'].includes(trimmed)) return 'USD';
    if (['EUR', 'EURO', 'EUROS', '€'].includes(trimmed)) return 'EUR';
    if (['USDT', 'TETHER'].includes(trimmed)) return 'USDT';
    if (['USD', 'VES', 'USDT', 'EUR'].includes(trimmed)) return trimmed;
    return fallback;
}

/**
 * Detecta la moneda explícita mencionada en texto en español venezolano.
 */
export function detectarMonedaDeTexto(texto, fallback = 'USD') {
    const lower = String(texto || '').toLowerCase();
    if (/\b(bol[ií]vares|bol[ií]var|bs\.?|ves)\b/i.test(lower)) return 'VES';
    if (/\b(d[oó]lares|d[oó]lar|usd)\b|\$/i.test(lower)) return 'USD';
    if (/\b(euros?|eur)\b|€/i.test(lower)) return 'EUR';
    if (/\b(usdt|tether)\b/i.test(lower)) return 'USDT';
    return fallback;
}

/**
 * Calcula la salud financiera y de ahorro estrictamente en la moneda del presupuesto
 * (paridad con GastoProvider.savingsSnapshot en lib/providers/gasto_provider.dart:156-181),
 * independientemente del lente visual seleccionado en el dashboard.
 */
export function buildSavingsHealthInBudgetCurrency({
    gastos = [],
    presupuesto = {},
    liveRates = {},
    selectedYear,
    selectedMonth,
    todayCaracasIso = getVenezuelaTodayIso(),
}) {
    const monthTotals = computeMonthTotals(gastos, liveRates);
    const monedaPresupuesto = normalizarMoneda(presupuesto?.moneda, 'USD');

    let gastoAcumulado;
    if (monedaPresupuesto === 'VES') {
        gastoAcumulado = monthTotals.sumVes;
    } else if (monedaPresupuesto === 'USDT') {
        gastoAcumulado = monthTotals.sumUsdt;
    } else if (monedaPresupuesto === 'EUR') {
        gastoAcumulado = monthTotals.sumEur;
    } else {
        gastoAcumulado = monthTotals.sumUsd;
    }

    const [todayY, todayM, todayD] = todayCaracasIso.split('-').map(Number);
    const year = Number(selectedYear) || todayY;
    const month = Number(selectedMonth) || todayM;
    const isCurrentMonth = year === todayY && month === todayM;
    const diasTotalesMes = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const diaActual = isCurrentMonth ? todayD : diasTotalesMes;

    const snapshot = calculateSavingsHealth({
        presupuestoGeneral: Number(presupuesto?.general || 0),
        metaAhorro: Number(presupuesto?.meta_ahorro || 0),
        gastoAcumulado,
        diaActual,
        diasTotalesMes,
    });

    return {
        monthTotals,
        monedaPresupuesto,
        snapshot,
    };
}

const MIN_DAYS_FOR_RELIABLE_PROJECTION = 3;
const MIN_EXPENSES_FOR_RELIABLE_PROJECTION = 3;
const TRAILING_FISCAL_SUFFIX_RE = /(?:\s*\([GERgerExX]+\)|\s*-(?:G|E|R))\s*$/i;

function normalizeSelectorText(input) {
    const lower = String(input || '').trim().toLowerCase();
    if (!lower) return '';
    return lower
        .replace(/á/g, 'a')
        .replace(/é/g, 'e')
        .replace(/í/g, 'i')
        .replace(/ó/g, 'o')
        .replace(/ú/g, 'u')
        .replace(/ü/g, 'u')
        .replace(/ñ/g, 'n')
        .replace(/ç/g, 'c')
        .replace(/[^a-z0-9\s]+/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
}

const SELECTOR_SHOPPING_LIST_CUE = /\b(lista de compras|mi lista|a la lista|en la lista|de la lista|tengo que comprar|falta por comprar|pendiente en mi lista|pendientes en mi lista)\b/;
const SELECTOR_SHOPPING_LIST_VERB = /^(agrega|agregar|anota|anotar|pon|poner|quita|quitar|elimina|eliminar|borra|borrar|marca|marcar|tacha|tachar|cambia|cambiar|renombra|renombrar)\b/;
const SELECTOR_RECORD_EXPENSE_VERB = /\b(compre|gaste|pague|acabo de comprar|acabo de pagar|acabo de gastar|registra|registrar)\b/;
const SELECTOR_QUESTION_CUE = /^(cuanto|cuantos|cuanta|cuantas|que|cual|cuales|donde|como|cuando|por que|estoy|voy|me alcanza|he gastado|llevo)\b/;
const SELECTOR_DIRECT_LOOKUP = /^(cuanto|cuanta)\s+(gaste|he gastado|llevo gastado|llevo|pague|compre)\s+(en|de|por)\b/;
const SELECTOR_PREV_MONTH = /\b(mes pasado|mes anterior|meses anteriores|respecto al mes|frente al mes|comparar|comparativa|comparacion|evolucion|mas que antes|menos que antes|mas que el mes|menos que el mes|he gastado mas|gastando mas|gastando menos|aumentando|aumentado|suelo comprar cada mes|aun no he comprado)\b/;
const SELECTOR_PRICES = /\b(mas barato|mas barata|mas caro|mas cara|precio|precios|subido de precio|subieron de precio|subio de precio|aumento de precio|aumentaron de precio|donde comprar|donde me salio|donde consigo|mejor precio|mejores precios|comparador|inflacion|comercios|comercio mas barato|supermercado mas barato)\b/;
const SELECTOR_PRODUCT_PRICE_WORD = /\b(caro|cara|barato|barata|subio|bajo|comercio|tienda|donde|mejor|costo|costaba|costara|cuesta|costar|valia|vale)\b/;
const SELECTOR_ANT_EXPENSES = /\b(hormiga|gastos pequenos|gasto pequeno|compras pequenas|compra pequena|fuga|fugas|chucheria|chucherias|snack|snacks|menores a|pocos dolares|sumando mas de lo que parece|gastos chiquitos)\b/;
const SELECTOR_FULL_ANALYSIS = /\b(ahorrar|ahorro|reducir|recortar|presupuesto|ritmo|en que se me va|en que se me esta yendo|se me fue el dinero|alcanza|alcanzara|proyeccion|cierro el mes|cerrar el mes|resumen|diagnostico|consejo|consejos|recomendacion|recomendaciones|como voy|organizar mis gastos|planificar|planificacion|fin de mes|dias o momentos del mes|suelo gastar mas|sin afectar lo esencial|compromet[a-z]*|estirar mi dinero|estirar el presupuesto)\b/;
const SELECTOR_SHORT_FOLLOWUP = /^(y\s+)?(por que|porque|dime mas|cuentame mas|explica|explicame|detalla|detallalo|cuales|cual|como asi|y eso|y el resto|mas detalle|a que se debe|donde|cuanto fue|que mas|y ahora)\b/;
const SELECTOR_VERIFICATION_CUE = /\b(en serio|seguro|segura|de verdad|revisar|revisa|verifica|verificar|confirmar|confirma|dudo|no creo|esta bien|es correcto|cual factura|que factura|de donde salio|de donde sacaste)\b/;

function classifyNormalizedMessage(normalized, rawMessage, knownProductNames) {
    if (!normalized) {
        return {
            includeAntExpenses: false,
            includePrevMonthComparison: false,
            includePriceFindings: false,
            includeTemporalContext: true,
            includeTopComercios: false,
            intentGroup: 'neutral',
        };
    }

    const isQuestion = String(rawMessage || '').includes('?') || SELECTOR_QUESTION_CUE.test(normalized);
    const wantsPrevMonth = SELECTOR_PREV_MONTH.test(normalized);
    const mentionsKnownPrice = SELECTOR_PRODUCT_PRICE_WORD.test(normalized) && (knownProductNames || []).some((rawName) => {
        const normProd = normalizeSelectorText(rawName);
        if (normProd.length < 4) return false;
        if (normalized.includes(normProd)) return true;
        const tokens = normProd.split(' ').filter((t) => t.length >= 2);
        if (tokens.length >= 2) {
            for (let i = 0; i < tokens.length - 1; i++) {
                const bigram = `${tokens[i]} ${tokens[i + 1]}`;
                if (bigram.length >= 8 && normalized.includes(bigram)) return true;
            }
        }
        return false;
    });
    const wantsPrices = SELECTOR_PRICES.test(normalized) || mentionsKnownPrice;
    const wantsAnt = SELECTOR_ANT_EXPENSES.test(normalized);
    const wantsFullAnalysis = SELECTOR_FULL_ANALYSIS.test(normalized);
    const hasAnalyticalCue = wantsPrevMonth || wantsPrices || wantsAnt || wantsFullAnalysis;

    if (!hasAnalyticalCue) {
        if (SELECTOR_SHOPPING_LIST_CUE.test(normalized) || SELECTOR_SHOPPING_LIST_VERB.test(normalized)) {
            return {
                includeAntExpenses: false,
                includePrevMonthComparison: false,
                includePriceFindings: false,
                includeTemporalContext: false,
                includeTopComercios: false,
                intentGroup: 'direct_or_action',
            };
        }
        if (SELECTOR_DIRECT_LOOKUP.test(normalized) || (!isQuestion && SELECTOR_RECORD_EXPENSE_VERB.test(normalized))) {
            return {
                includeAntExpenses: false,
                includePrevMonthComparison: false,
                includePriceFindings: false,
                includeTemporalContext: false,
                includeTopComercios: false,
                intentGroup: 'direct_or_action',
            };
        }
    }

    if (wantsFullAnalysis) {
        return {
            includeAntExpenses: true,
            includePrevMonthComparison: true,
            includePriceFindings: true,
            includeTemporalContext: true,
            includeTopComercios: true,
            intentGroup: 'analysis_or_budget',
        };
    }

    if (wantsPrevMonth || wantsPrices || wantsAnt) {
        let intentGroup = 'analysis_or_budget';
        if (wantsPrevMonth && !wantsPrices && !wantsAnt) intentGroup = 'prev_month';
        else if (wantsPrices && !wantsPrevMonth && !wantsAnt) intentGroup = 'prices';
        else if (wantsAnt && !wantsPrevMonth && !wantsPrices) intentGroup = 'ant_expenses';

        return {
            includeAntExpenses: wantsAnt,
            includePrevMonthComparison: wantsPrevMonth,
            includePriceFindings: wantsPrices,
            includeTemporalContext: wantsPrevMonth,
            includeTopComercios: wantsPrices,
            intentGroup,
        };
    }

    return {
        includeAntExpenses: false,
        includePrevMonthComparison: false,
        includePriceFindings: false,
        includeTemporalContext: true,
        includeTopComercios: false,
        intentGroup: 'neutral',
    };
}

const SPANISH_MONTH_NAMES = [
    '',
    'Enero',
    'Febrero',
    'Marzo',
    'Abril',
    'Mayo',
    'Junio',
    'Julio',
    'Agosto',
    'Septiembre',
    'Octubre',
    'Noviembre',
    'Diciembre',
];

const SELECTOR_WORD_NUMBERS = {
    un: 1,
    uno: 1,
    dos: 2,
    tres: 3,
    cuatro: 4,
    cinco: 5,
    seis: 6,
    siete: 7,
    ocho: 8,
    nueve: 9,
    diez: 10,
    once: 11,
    doce: 12,
};

const SELECTOR_SPANISH_MONTHS = {
    enero: 1,
    febrero: 2,
    marzo: 3,
    abril: 4,
    mayo: 5,
    junio: 6,
    julio: 7,
    agosto: 8,
    septiembre: 9,
    setiembre: 9,
    octubre: 10,
    noviembre: 11,
    diciembre: 12,
};

const SELECTOR_LAST_N_MONTHS = /\bultimos?\s+(\d+|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\s+meses\b/;
const SELECTOR_MONTHS_AGO = /\bhace\s+(\d+|un|uno|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\s+mes(?:es)?\b/;
const SELECTOR_TRIMESTRE = /\bultimo\s+trimestre\b/;
const SELECTOR_SEMESTRE = /\bultimo\s+semestre\b/;
const SELECTOR_THIS_YEAR = /\b(todo el ano|este ano|en el ano|lo que va de ano|lo que va del ano|durante el ano|en lo que va del ano)\b/;
const SELECTOR_LAST_YEAR = /\b(ano pasado|ano anterior)\b/;
const SELECTOR_MULTI_MONTH_GENERIC = /\b(todos los meses|mes a mes|por meses|historial completo|historico|meses anteriores|ultimos meses)\b/;
const SELECTOR_PREV_MONTH_REF = /\b(mes pasado|mes anterior|mes previo|pasado mes|respecto al mes|frente al mes|mas que el mes|menos que el mes|suelo comprar cada mes|aun no he comprado)\b/;
const SELECTOR_TWO_MONTHS_AGO = /\b(mes antepasado|antepasado)\b/;
const SELECTOR_EXPLICIT_YEAR = /\b(20\d{2})\b/;
const SELECTOR_NAMED_MONTH = /\b(enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre)(?:\s+(?:de\s+)?(20\d{2}))?\b/g;

function shiftYearMonth(year, month, deltaMonths) {
    const total = (year * 12 + (month - 1)) + deltaMonths;
    return { year: Math.floor(total / 12), month: (total % 12) + 1 };
}

function parseSmallNumberToken(raw) {
    if (/^\d+$/.test(String(raw || ''))) return Number(raw);
    return SELECTOR_WORD_NUMBERS[raw] ?? null;
}

/**
 * Detecta si la pregunta referencia un mes pasado puntual o un rango de varios meses.
 * Paridad 1:1 con ChatSignalSelector.detectHistoryRequest en Flutter.
 */
export function detectHistoryRequest({ normalizedMessage, referenceYear, referenceMonth }) {
    if (!normalizedMessage) return null;

    const lastNMatch = SELECTOR_LAST_N_MONTHS.exec(normalizedMessage);
    if (lastNMatch) {
        const rawN = parseSmallNumberToken(lastNMatch[1]);
        if (rawN !== null && rawN >= 2) {
            const count = Math.min(12, Math.max(2, rawN));
            return {
                kind: 'month_range',
                label: `ultimos_${count}_meses`,
                targets: Array.from({ length: count }, (_, i) => shiftYearMonth(referenceYear, referenceMonth, -i)),
                includeComparisonToCurrent: false,
            };
        }
    }

    if (SELECTOR_TRIMESTRE.test(normalizedMessage)) {
        return {
            kind: 'month_range',
            label: 'ultimos_3_meses',
            targets: Array.from({ length: 3 }, (_, i) => shiftYearMonth(referenceYear, referenceMonth, -i)),
            includeComparisonToCurrent: false,
        };
    }

    if (SELECTOR_SEMESTRE.test(normalizedMessage)) {
        return {
            kind: 'month_range',
            label: 'ultimos_6_meses',
            targets: Array.from({ length: 6 }, (_, i) => shiftYearMonth(referenceYear, referenceMonth, -i)),
            includeComparisonToCurrent: false,
        };
    }

    if (SELECTOR_LAST_YEAR.test(normalizedMessage)) {
        const targetYear = referenceYear - 1;
        return {
            kind: 'month_range',
            label: `anio_${targetYear}`,
            targets: Array.from({ length: 12 }, (_, i) => ({ year: targetYear, month: 12 - i })),
            includeComparisonToCurrent: false,
        };
    }

    if (SELECTOR_THIS_YEAR.test(normalizedMessage)) {
        return {
            kind: 'month_range',
            label: `anio_${referenceYear}`,
            targets: Array.from({ length: referenceMonth }, (_, i) => ({ year: referenceYear, month: referenceMonth - i })),
            includeComparisonToCurrent: false,
        };
    }

    const namedMatches = Array.from(normalizedMessage.matchAll(SELECTOR_NAMED_MONTH));
    if (namedMatches.length > 0) {
        const resolved = [];
        for (const m of namedMatches) {
            const monthNum = SELECTOR_SPANISH_MONTHS[m[1]];
            const explicitYear = m[2] ? Number(m[2]) : null;
            const targetYear = explicitYear !== null
                ? explicitYear
                : (monthNum > referenceMonth ? referenceYear - 1 : referenceYear);
            if (!resolved.some((t) => t.year === targetYear && t.month === monthNum)) {
                resolved.push({ year: targetYear, month: monthNum });
            }
        }
        if (resolved.length >= 2) {
            resolved.sort((a, b) => (b.year - a.year) || (b.month - a.month));
            return {
                kind: 'month_range',
                label: 'meses_seleccionados',
                targets: resolved.slice(0, 12),
                includeComparisonToCurrent: false,
            };
        }
        const single = resolved[0];
        if (single.year !== referenceYear || single.month !== referenceMonth) {
            const prev = shiftYearMonth(referenceYear, referenceMonth, -1);
            const isPrev = single.year === prev.year && single.month === prev.month;
            return {
                kind: 'single_month',
                label: `${String(single.year).padStart(4, '0')}-${String(single.month).padStart(2, '0')}`,
                targets: [single],
                includeComparisonToCurrent: isPrev,
            };
        }
    }

    const monthsAgoMatch = SELECTOR_MONTHS_AGO.exec(normalizedMessage);
    if (monthsAgoMatch) {
        const n = parseSmallNumberToken(monthsAgoMatch[1]);
        if (n !== null && n >= 1) {
            const clamped = Math.min(12, Math.max(1, n));
            return {
                kind: 'single_month',
                label: clamped === 1 ? 'mes_anterior' : `hace_${clamped}_meses`,
                targets: [shiftYearMonth(referenceYear, referenceMonth, -clamped)],
                includeComparisonToCurrent: clamped === 1,
            };
        }
    }

    if (SELECTOR_TWO_MONTHS_AGO.test(normalizedMessage)) {
        return {
            kind: 'single_month',
            label: 'hace_2_meses',
            targets: [shiftYearMonth(referenceYear, referenceMonth, -2)],
            includeComparisonToCurrent: false,
        };
    }

    if (SELECTOR_PREV_MONTH_REF.test(normalizedMessage)) {
        return {
            kind: 'single_month',
            label: 'mes_anterior',
            targets: [shiftYearMonth(referenceYear, referenceMonth, -1)],
            includeComparisonToCurrent: true,
        };
    }

    if (SELECTOR_MULTI_MONTH_GENERIC.test(normalizedMessage)) {
        return {
            kind: 'month_range',
            label: 'ultimos_6_meses',
            targets: Array.from({ length: 6 }, (_, i) => shiftYearMonth(referenceYear, referenceMonth, -i)),
            includeComparisonToCurrent: false,
        };
    }

    const yearMatch = SELECTOR_EXPLICIT_YEAR.exec(normalizedMessage);
    if (yearMatch) {
        const explicitYear = Number(yearMatch[1]);
        if (explicitYear >= 2020 && explicitYear <= referenceYear) {
            const maxMonth = explicitYear === referenceYear ? referenceMonth : 12;
            return {
                kind: 'month_range',
                label: `anio_${explicitYear}`,
                targets: Array.from({ length: maxMonth }, (_, i) => ({ year: explicitYear, month: maxMonth - i })),
                includeComparisonToCurrent: false,
            };
        }
    }

    return null;
}

/**
 * Selector determinista de señales para el Asistente IA (paridad 1:1 con ChatSignalSelector en Flutter).
 */
export function selectChatSignals({
    currentMessage = '',
    previousUserMessage = '',
    activeInsightContext = '',
    forceAllSignals = false,
    knownProductNames = [],
    referenceYear = null,
    referenceMonth = null,
} = {}) {
    const todayIso = getVenezuelaTodayIso();
    const [todayY, todayM] = todayIso.split('-').map(Number);
    const refY = Number(referenceYear) || todayY;
    const refM = Number(referenceMonth) || todayM;

    if (forceAllSignals) {
        return {
            includeAntExpenses: true,
            includePrevMonthComparison: true,
            includePriceFindings: true,
            includeTemporalContext: true,
            includeTopComercios: true,
            intentGroup: 'analysis_or_budget',
            historyRequest: {
                kind: 'single_month',
                label: 'mes_anterior',
                targets: [shiftYearMonth(refY, refM, -1)],
                includeComparisonToCurrent: true,
            },
        };
    }

    const normalized = normalizeSelectorText(currentMessage);
    if (!normalized) {
        return {
            includeAntExpenses: false,
            includePrevMonthComparison: false,
            includePriceFindings: false,
            includeTemporalContext: true,
            includeTopComercios: false,
            includeExpenseCandidates: false,
            intentGroup: 'neutral',
            historyRequest: null,
        };
    }

    const currentHistory = detectHistoryRequest({
        normalizedMessage: normalized,
        referenceYear: refY,
        referenceMonth: refM,
    });

    if (detectsExpenseEditOrDeleteIntent(currentMessage)) {
        return {
            includeAntExpenses: false,
            includePrevMonthComparison: false,
            includePriceFindings: false,
            includeTemporalContext: false,
            includeTopComercios: false,
            includeExpenseCandidates: true,
            intentGroup: 'direct_or_action',
            historyRequest: currentHistory,
        };
    }

    const wordCount = normalized.split(' ').length;
    const isShortFollowup = wordCount <= 5 && SELECTOR_SHORT_FOLLOWUP.test(normalized);
    const isVerificationFollowup = wordCount <= 25 && SELECTOR_VERIFICATION_CUE.test(normalized);
    const isExplicitAction = SELECTOR_SHOPPING_LIST_CUE.test(normalized)
        || SELECTOR_SHOPPING_LIST_VERB.test(normalized)
        || (!String(currentMessage || '').includes('?')
            && !SELECTOR_QUESTION_CUE.test(normalized)
            && SELECTOR_RECORD_EXPENSE_VERB.test(normalized));

    if (!isExplicitAction && (isShortFollowup || isVerificationFollowup) && previousUserMessage && String(previousUserMessage).trim()) {
        const prevNorm = normalizeSelectorText(previousUserMessage);
        const prevHistory = detectHistoryRequest({
            normalizedMessage: prevNorm,
            referenceYear: refY,
            referenceMonth: refM,
        });
        const prevSel = classifyNormalizedMessage(prevNorm, previousUserMessage, knownProductNames);
        const effHistory = currentHistory || prevHistory;
        if (prevSel.includeAntExpenses || prevSel.includePrevMonthComparison || prevSel.includePriceFindings || Boolean(effHistory)) {
            return {
                ...prevSel,
                includeTemporalContext: prevSel.includeTemporalContext || Boolean(effHistory),
                includePrevMonthComparison: prevSel.includePrevMonthComparison || Boolean(effHistory?.includeComparisonToCurrent),
                intentGroup: 'followup_inherited',
                historyRequest: effHistory,
            };
        }
    }

    if (!isExplicitAction && (isShortFollowup || isVerificationFollowup) && activeInsightContext && String(activeInsightContext).trim()) {
        return {
            includeAntExpenses: true,
            includePrevMonthComparison: true,
            includePriceFindings: true,
            includeTemporalContext: true,
            includeTopComercios: true,
            intentGroup: 'followup_inherited',
            historyRequest: currentHistory || {
                kind: 'single_month',
                label: 'mes_anterior',
                targets: [shiftYearMonth(refY, refM, -1)],
                includeComparisonToCurrent: true,
            },
        };
    }

    const baseSel = classifyNormalizedMessage(normalized, currentMessage, knownProductNames);
    const isQuestion = String(currentMessage || '').includes('?') || SELECTOR_QUESTION_CUE.test(normalized);
    if (!isQuestion && SELECTOR_RECORD_EXPENSE_VERB.test(normalized) && baseSel.intentGroup === 'direct_or_action') {
        return { ...baseSel, historyRequest: null };
    }
    if (currentHistory) {
        const wantsPrevComp = baseSel.includePrevMonthComparison || Boolean(currentHistory.includeComparisonToCurrent);
        const group = (baseSel.intentGroup === 'direct_or_action' || baseSel.intentGroup === 'neutral')
            ? (currentHistory.kind === 'month_range' ? 'historical_range' : 'prev_month')
            : baseSel.intentGroup;
        return {
            ...baseSel,
            includePrevMonthComparison: wantsPrevComp,
            includeTemporalContext: true,
            intentGroup: group,
            historyRequest: currentHistory,
        };
    }

    return { ...baseSel, historyRequest: null };
}

/**
 * Construye el bloque `contexto_temporal` con guarda `proyeccion_confiable`
 * (paridad 1:1 con ChatContextBuilder.buildTemporalContext en Flutter).
 */
export function buildTemporalContext({
    selectedYear,
    selectedMonth,
    cantidadComprasMes,
    snapshot,
    monedaPresupuesto = 'USD',
    todayCaracasIso = getVenezuelaTodayIso(),
}) {
    const [todayY, todayM, todayD] = todayCaracasIso.split('-').map(Number);
    const year = Number(selectedYear) || todayY;
    const month = Number(selectedMonth) || todayM;
    const isCurrentMonth = year === todayY && month === todayM;
    const diasTotalesMes = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const diasTranscurridos = isCurrentMonth
        ? Math.min(Math.max(1, todayD), diasTotalesMes)
        : diasTotalesMes;
    const diasRestantes = isCurrentMonth
        ? Math.max(0, diasTotalesMes - diasTranscurridos)
        : 0;
    const porcentajeMes = Math.min(
        100,
        Math.max(0, Math.round((diasTranscurridos / diasTotalesMes) * 100))
    );
    const gastoAcumulado = Number(snapshot?.gastoAcumulado || 0);
    const gastoDiarioRaw = diasTranscurridos > 0 ? gastoAcumulado / diasTranscurridos : 0;

    let motivoSinProyeccion = null;
    if (!isCurrentMonth) {
        motivoSinProyeccion = 'mes_cerrado';
    } else if (diasTranscurridos <= MIN_DAYS_FOR_RELIABLE_PROJECTION) {
        motivoSinProyeccion = 'inicio_de_mes';
    } else if (Number(cantidadComprasMes || 0) < MIN_EXPENSES_FOR_RELIABLE_PROJECTION) {
        motivoSinProyeccion = 'pocos_gastos';
    }

    const proyeccionConfiable = motivoSinProyeccion === null;
    const gastoProyectadoFinMes = proyeccionConfiable
        ? Number((gastoDiarioRaw * diasTotalesMes).toFixed(2))
        : null;

    return {
        fecha_hoy_ve: todayCaracasIso,
        periodo_consultado: `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}`,
        es_mes_actual: isCurrentMonth,
        dias_transcurridos: diasTranscurridos,
        dias_totales_mes: diasTotalesMes,
        porcentaje_mes_transcurrido: porcentajeMes,
        dias_restantes_mes: diasRestantes,
        es_cierre_de_mes: isCurrentMonth && diasRestantes <= 3,
        cantidad_compras_mes: Number(cantidadComprasMes || 0),
        moneda_presupuesto: monedaPresupuesto,
        gasto_diario_promedio: Number(gastoDiarioRaw.toFixed(2)),
        proyeccion_confiable: proyeccionConfiable,
        gasto_proyectado_fin_mes: gastoProyectadoFinMes,
        motivo_sin_proyeccion: motivoSinProyeccion,
    };
}

function computeCategoryTotalsWeb(gastosList) {
    const raw = {};
    for (const g of gastosList || []) {
        const targetTotal = Number(g?.total_usd || 0) / 100.0;
        const gastoCat = normalizarCategoriaCanonica(g?.categoria);
        const items = Array.isArray(g?.items) ? g.items : [];
        if (items.length === 0) {
            raw[gastoCat] = (raw[gastoCat] || 0) + targetTotal;
        } else {
            let sumItems = 0;
            for (const it of items) sumItems += Number(it?.total || 0) / 100.0;
            for (const it of items) {
                const rawItemCat = typeof it?.categoria === 'string' ? it.categoria.trim() : '';
                const cat = normalizarCategoriaCanonica(rawItemCat || gastoCat);
                const itTotal = Number(it?.total || 0) / 100.0;
                const ratio = sumItems > 0 ? (itTotal / sumItems) : (1.0 / items.length);
                raw[cat] = (raw[cat] || 0) + (targetTotal * ratio);
            }
        }
    }
    const out = {};
    for (const [k, v] of Object.entries(raw)) out[k] = Number(v.toFixed(2));
    return out;
}

function buildAntExpensesSummaryWeb(gastosList, totalUsd) {
    let smallCount = 0;
    let smallTotalUsd = 0;
    const commerceCounts = new Map();

    for (const g of gastosList || []) {
        const usd = Number(g?.total_usd || 0) / 100.0;
        if (usd <= 0 || usd >= 10.0) continue;
        const items = Array.isArray(g?.items) ? g.items : [];
        const hasNonTax = items.length === 0 || items.some((it) => !isTaxItem(it?.descripcion));
        if (!hasNonTax) continue;
        smallCount += 1;
        smallTotalUsd += usd;
        const com = formatCommerceDisplay(g?.comercio);
        const lower = com.toLowerCase();
        if (com && lower !== 'varios' && lower !== 'otro comercio') {
            commerceCounts.set(com, (commerceCounts.get(com) || 0) + 1);
        }
    }
    if (smallCount === 0) return null;

    let topCom = null;
    let topVisits = 0;
    for (const [c, v] of commerceCounts.entries()) {
        if (v > topVisits) {
            topVisits = v;
            topCom = c;
        }
    }
    const pct = totalUsd > 0 ? Math.min(100, Math.max(1, Math.round((smallTotalUsd / totalUsd) * 100))) : 0;
    const res = {
        cantidad_compras: smallCount,
        total_usd: Number(smallTotalUsd.toFixed(2)),
        porcentaje_del_mes: pct,
        umbral_usd: 10.0,
        moneda: 'USD',
    };
    if (topCom && topVisits >= 2) res.comercio_mas_repetido = topCom;
    return res;
}

export function buildSingleMonthSummary({ year, month, gastos = [] }) {
    const list = Array.isArray(gastos) ? gastos.filter(Boolean) : [];
    let totalUsd = 0;
    let totalVes = 0;
    const productMap = new Map();
    const comerciosMap = new Map();

    for (const g of list) {
        const usd = Number(g.total_usd || 0) / 100.0;
        totalUsd += usd;
        if (normalizarMoneda(g.moneda, 'USD') === 'VES') {
            totalVes += Number(g.total_original || 0) / 100.0;
        } else if (Number(g.tasa_cambio || 0) > 0) {
            totalVes += usd * Number(g.tasa_cambio);
        }

        const items = Array.isArray(g.items) ? g.items : [];
        const gTotalOrigCents = Number(g.total_original || 0);
        const gTotalUsdCents = Number(g.total_usd || 0);
        const taxCtx = summarizeExpenseTaxContext(items, { totalsInCents: true });
        for (const item of items) {
            const rawName = String(item?.descripcion || '').trim();
            if (!rawName || isTaxItem(rawName) || isOtrosArticulosMarker(rawName) || Number(item?.total || 0) <= 0) continue;
            const key = normalizeProductText(rawName) || rawName.toLowerCase();
            const display = rawName.replace(TRAILING_FISCAL_SUFFIX_RE, '').trim() || rawName;
            const hasBase = item?.base_imponible_original !== null && item?.base_imponible_original !== undefined;
            const rawFactor = hasBase ? 1.0 : shelfPriceTaxFactor({
                descripcion: rawName,
                taxCents: taxCtx.taxCents,
                gravadoBaseCents: taxCtx.gravadoBaseCents,
                gravadoItemCount: taxCtx.gravadoItemCount,
                reducidoBaseCents: taxCtx.reducidoBaseCents,
                reducidoItemCount: taxCtx.reducidoItemCount,
            });
            const factor = rawFactor === null ? 1.0 : rawFactor;
            const itemUsd = (gTotalOrigCents > 0
                ? (Number(item.total || 0) / gTotalOrigCents) * (gTotalUsdCents / 100.0)
                : Number(item.total || 0) / 100.0) * factor;
            const prev = productMap.get(key) || { producto: display, veces: 0, total_usd: 0 };
            prev.veces += 1;
            prev.total_usd += itemUsd;
            productMap.set(key, prev);
        }

        const normCom = normalizeCommerce(g.comercio);
        const comDisplay = formatCommerceDisplay(g.comercio);
        if (normCom && comDisplay && comDisplay.toLowerCase() !== 'varios' && comDisplay.toLowerCase() !== 'otro comercio') {
            const entry = comerciosMap.get(normCom) || { comercio: comDisplay, visitas: 0, total_usd: 0 };
            entry.visitas += 1;
            entry.total_usd += usd;
            comerciosMap.set(normCom, entry);
        }
    }

    return {
        periodo: `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}`,
        mes: SPANISH_MONTH_NAMES[month] || String(month),
        anio: year,
        cantidad_compras: list.length,
        total_usd: Number(totalUsd.toFixed(2)),
        total_ves: Number(totalVes.toFixed(2)),
        totales_categoria: computeCategoryTotalsWeb(list),
        top_productos: Array.from(productMap.values())
            .sort((a, b) => b.total_usd - a.total_usd)
            .slice(0, 5)
            .map((p) => ({ producto: p.producto, veces: p.veces, total_usd: Number(p.total_usd.toFixed(2)) })),
        top_comercios: Array.from(comerciosMap.values())
            .sort((a, b) => b.total_usd - a.total_usd)
            .slice(0, 3)
            .map((c) => ({ comercio: c.comercio, visitas: c.visitas, total_usd: Number(c.total_usd.toFixed(2)) })),
        gastos_hormiga: buildAntExpensesSummaryWeb(list, totalUsd),
    };
}

export function buildAlwaysOnPrevMonthComparison({
    selectedYear,
    selectedMonth,
    currentGastos = [],
    prevMonthGastos = [],
    todayCaracasIso = getVenezuelaTodayIso(),
}) {
    const [todayY, todayM, todayD] = todayCaracasIso.split('-').map(Number);
    const year = Number(selectedYear) || todayY;
    const month = Number(selectedMonth) || todayM;
    const prev = shiftYearMonth(year, month, -1);
    const isCurrentMonth = year === todayY && month === todayM;
    const curLastDay = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const prevLastDay = new Date(Date.UTC(prev.year, prev.month, 0)).getUTCDate();
    const curCutDay = isCurrentMonth ? Math.min(Math.max(1, todayD), curLastDay) : curLastDay;
    const prevCutDay = Math.min(curCutDay, prevLastDay);

    const extractDay = (fecha) => {
        const s = String(fecha || '');
        if (s.length >= 10) {
            const d = Number(s.slice(8, 10));
            if (Number.isFinite(d) && d >= 1 && d <= 31) return d;
        }
        return 1;
    };

    const prevToDate = isCurrentMonth
        ? prevMonthGastos.filter((g) => extractDay(g?.fecha) <= prevCutDay)
        : prevMonthGastos;

    const curTotalUsd = currentGastos.reduce((s, g) => s + Number(g?.total_usd || 0) / 100.0, 0);
    const prevToDateUsd = prevToDate.reduce((s, g) => s + Number(g?.total_usd || 0) / 100.0, 0);
    const prevFullUsd = prevMonthGastos.reduce((s, g) => s + Number(g?.total_usd || 0) / 100.0, 0);
    const variacionPct = prevToDateUsd > 0 ? Math.round(((curTotalUsd - prevToDateUsd) / prevToDateUsd) * 100) : null;

    const pad2 = (n) => String(n).padStart(2, '0');
    const res = {
        mes_anterior: SPANISH_MONTH_NAMES[prev.month] || String(prev.month),
        periodo_actual: `${year}-${pad2(month)}-01..${year}-${pad2(month)}-${pad2(curCutDay)}`,
        periodo_anterior: `${prev.year}-${pad2(prev.month)}-01..${prev.year}-${pad2(prev.month)}-${pad2(prevCutDay)}`,
        dia_corte: curCutDay,
        comparacion_parcial: isCurrentMonth,
        moneda: 'USD',
        actual_a_la_fecha_usd: Number(curTotalUsd.toFixed(2)),
        anterior_a_la_fecha_usd: Number(prevToDateUsd.toFixed(2)),
        mes_anterior_completo_usd: Number(prevFullUsd.toFixed(2)),
        mes_anterior_cantidad_compras: prevMonthGastos.length,
    };
    if (variacionPct !== null) res.variacion_total_pct = variacionPct;
    return res;
}

export function buildMultiMonthRangeSummary({ label, monthsData = [] }) {
    const allGastos = [];
    const desgloseMensual = [];
    let totalAcumuladoUsd = 0;
    let mesesConDatos = 0;

    for (const entry of monthsData) {
        const list = Array.isArray(entry.gastos) ? entry.gastos.filter(Boolean) : [];
        const monthUsd = list.reduce((s, g) => s + Number(g?.total_usd || 0) / 100.0, 0);
        if (list.length > 0) {
            mesesConDatos += 1;
            allGastos.push(...list);
        }
        totalAcumuladoUsd += monthUsd;
        desgloseMensual.push({
            periodo: `${String(entry.year).padStart(4, '0')}-${String(entry.month).padStart(2, '0')}`,
            mes: SPANISH_MONTH_NAMES[entry.month] || String(entry.month),
            anio: entry.year,
            cantidad_compras: list.length,
            total_usd: Number(monthUsd.toFixed(2)),
        });
    }

    const promedioMensualUsd = mesesConDatos > 0 ? totalAcumuladoUsd / mesesConDatos : 0;
    const aggSummary = buildSingleMonthSummary({ year: 0, month: 1, gastos: allGastos });

    return {
        rango: label,
        cantidad_meses: monthsData.length,
        meses_con_datos: mesesConDatos,
        cantidad_compras_total: allGastos.length,
        total_acumulado_usd: Number(totalAcumuladoUsd.toFixed(2)),
        promedio_mensual_usd: Number(promedioMensualUsd.toFixed(2)),
        totales_categoria_rango: aggSummary.totales_categoria,
        top_productos_rango: aggSummary.top_productos,
        top_comercios_rango: aggSummary.top_comercios,
        gastos_hormiga_rango: aggSummary.gastos_hormiga,
        desglose_mensual: desgloseMensual,
    };
}

/**
 * Construye el contexto JSON enviado a POST /chat-analyst.
 * Paridad matemática con ChatContextBuilder.buildSemanticChatContext (Etapa 0).
 */
export function buildSemanticChatContext({
    gastos = [],
    allGastos = null,
    presupuesto = {},
    liveRates = {},
    selectedYear,
    selectedMonth,
    todayCaracasIso = getVenezuelaTodayIso(),
    currentMessage = null,
    previousUserMessage = '',
    selection = null,
    compromisosResumen = null,
}) {
    const list = Array.isArray(gastos) ? gastos.filter(Boolean) : [];
    const { monthTotals, monedaPresupuesto, snapshot } = buildSavingsHealthInBudgetCurrency({
        gastos: list,
        presupuesto,
        liveRates,
        selectedYear,
        selectedMonth,
        todayCaracasIso,
    });

    const temporalContext = buildTemporalContext({
        selectedYear,
        selectedMonth,
        cantidadComprasMes: list.length,
        snapshot,
        monedaPresupuesto,
        todayCaracasIso,
    });

    const tasaUsd = Number(liveRates?.usd || 0);
    const tasaEur = Number(liveRates?.eur || 0);
    const tasaUsdt = Number(liveRates?.usdt || 0);

    // 1. Totales acumulados por categoría en USD (prorrateo por ítems en paridad con Distribución de Gastos)
    const totalesCategoriaRaw = {};
    for (const g of list) {
        const targetTotal = Number(g.total_usd || 0) / 100.0;
        const gastoCat = normalizarCategoriaCanonica(g.categoria);
        const items = Array.isArray(g.items) ? g.items : [];
        if (items.length === 0) {
            totalesCategoriaRaw[gastoCat] = (totalesCategoriaRaw[gastoCat] || 0) + targetTotal;
        } else {
            let sumItems = 0;
            for (const it of items) {
                sumItems += Number(it?.total || 0) / 100.0;
            }
            for (const it of items) {
                const rawItemCat = typeof it?.categoria === 'string' ? it.categoria.trim() : '';
                const cat = normalizarCategoriaCanonica(rawItemCat || gastoCat);
                const itTotal = Number(it?.total || 0) / 100.0;
                const ratio = sumItems > 0 ? (itTotal / sumItems) : (1.0 / items.length);
                const allocated = ratio * targetTotal;
                totalesCategoriaRaw[cat] = (totalesCategoriaRaw[cat] || 0) + allocated;
            }
        }
    }
    const totalesCategoria = {};
    for (const [k, v] of Object.entries(totalesCategoriaRaw)) {
        totalesCategoria[k] = Number(v.toFixed(2));
    }

    // 2. Top 10 productos normalizados (AI-06) ordenados por impacto en USD (excluyendo impuestos)
    const productMap = new Map();
    const knownProductNames = [];
    for (const g of list) {
        const items = Array.isArray(g.items) ? g.items : [];
        const gTotalOrigCents = Number(g.total_original || 0);
        const gTotalUsdCents = Number(g.total_usd || 0);
        const taxCtx = summarizeExpenseTaxContext(items, { totalsInCents: true });

        for (const item of items) {
            const rawName = String(item?.descripcion || '').trim();
            if (!rawName || isTaxItem(rawName) || isOtrosArticulosMarker(rawName) || Number(item?.total || 0) <= 0) continue;

            knownProductNames.push(rawName);
            const norm = normalizeProductText(rawName);
            const key = norm || rawName.toLowerCase();
            const cleanedDisplay = rawName.replace(TRAILING_FISCAL_SUFFIX_RE, '').trim() || rawName;
            const existing = productMap.get(key) || {
                producto: cleanedDisplay,
                cantidad: 0,
                total_usd: 0,
                veces_comprado: 0,
            };

            const cant = Number(item.cantidad) || 1.0;
            const itemTotalCents = Number(item.total || 0);
            const hasBaseImponible =
                item?.base_imponible_original !== null &&
                item?.base_imponible_original !== undefined;
            const rawFactor = hasBaseImponible
                ? 1.0
                : shelfPriceTaxFactor({
                      descripcion: rawName,
                      taxCents: taxCtx.taxCents,
                      gravadoBaseCents: taxCtx.gravadoBaseCents,
                      gravadoItemCount: taxCtx.gravadoItemCount,
                      reducidoBaseCents: taxCtx.reducidoBaseCents,
                      reducidoItemCount: taxCtx.reducidoItemCount,
                  });
            const taxFactor = rawFactor === null ? 1.0 : rawFactor;
            const rawItemUsd = gTotalOrigCents > 0
                ? (itemTotalCents / gTotalOrigCents) * (gTotalUsdCents / 100.0)
                : itemTotalCents / 100.0;
            const itemUsd = rawItemUsd * taxFactor;

            existing.cantidad += cant;
            existing.total_usd += itemUsd;
            existing.veces_comprado += 1;
            productMap.set(key, existing);
        }
    }

    const top10Productos = Array.from(productMap.values())
        .sort((a, b) => (b.total_usd - a.total_usd) || (b.cantidad - a.cantidad))
        .slice(0, 10)
        .map((p) => ({
            producto: p.producto,
            cantidad: Number(p.cantidad.toFixed(1)),
            total_usd: Number(p.total_usd.toFixed(2)),
            veces_comprado: p.veces_comprado,
        }));

    // 2.1 Mapa canónico de comercios (grafía formateada más frecuente, desempate por compra más reciente)
    const variantsByNorm = new Map();
    for (const g of list) {
        const normKey = normalizeCommerce(g.comercio);
        if (!normKey) continue;
        const formatted = formatCommerceDisplay(g.comercio);
        const lower = formatted.toLowerCase();
        if (!formatted || lower === 'varios' || lower === 'otro comercio') continue;
        let variants = variantsByNorm.get(normKey);
        if (!variants) {
            variants = new Map();
            variantsByNorm.set(normKey, variants);
        }
        const fechaStr = String(g.fecha || '');
        const existingVar = variants.get(formatted);
        if (!existingVar) {
            variants.set(formatted, { display: formatted, count: 1, latestFecha: fechaStr });
        } else {
            existingVar.count += 1;
            if (fechaStr.localeCompare(existingVar.latestFecha) > 0) {
                existingVar.latestFecha = fechaStr;
            }
        }
    }
    const canonicalCommerceMap = new Map();
    for (const [normKey, variants] of variantsByNorm.entries()) {
        const sortedVars = Array.from(variants.values()).sort(
            (a, b) =>
                (b.count - a.count) ||
                b.latestFecha.localeCompare(a.latestFecha) ||
                a.display.localeCompare(b.display)
        );
        if (sortedVars.length > 0) {
            canonicalCommerceMap.set(normKey, sortedVars[0].display);
        }
    }
    const resolveCommerceDisplay = (rawComercio) => {
        const normKey = normalizeCommerce(rawComercio);
        if (normKey && canonicalCommerceMap.has(normKey)) {
            return canonicalCommerceMap.get(normKey);
        }
        const trimmed = String(rawComercio || '').trim();
        return trimmed || 'Compra general';
    };

    // 2.2 Top 3 comercios del mes unificados
    const comerciosMap = new Map();
    for (const g of list) {
        const normKey = normalizeCommerce(g.comercio);
        if (!normKey) continue;
        const comName = canonicalCommerceMap.get(normKey) || formatCommerceDisplay(g.comercio);
        const lower = comName.toLowerCase();
        if (!comName || lower === 'varios' || lower === 'otro comercio') continue;
        const entry = comerciosMap.get(normKey) || { comercio: comName, visitas: 0, total_usd: 0 };
        entry.visitas += 1;
        entry.total_usd += Number(g.total_usd || 0) / 100.0;
        comerciosMap.set(normKey, entry);
    }
    const topComercios = Array.from(comerciosMap.values())
        .sort((a, b) => b.total_usd - a.total_usd)
        .slice(0, 3)
        .map((c) => ({
            comercio: c.comercio,
            visitas: c.visitas,
            total_usd: Number(c.total_usd.toFixed(2)),
        }));

    // 3. Últimas 5 compras del mes ordenadas por fecha descendente (con comercio canónico unificado)
    const ultimasCompras = [...list]
        .sort((a, b) => String(b.fecha || '').localeCompare(String(a.fecha || '')))
        .slice(0, 5)
        .map((g) => ({
            fecha: String(g.fecha || ''),
            comercio: resolveCommerceDisplay(g.comercio),
            categoria: normalizarCategoriaCanonica(g.categoria),
            moneda: normalizarMoneda(g.moneda, 'USD'),
            monto_original: Number((Number(g.total_original || 0) / 100.0).toFixed(2)),
            total_usd: Number((Number(g.total_usd || 0) / 100.0).toFixed(2)),
            total_usdt: Number((Number(g.total_usdt ?? g.total_usd ?? 0) / 100.0).toFixed(2)),
        }));

    const { sumUsd, sumVes, sumUsdt } = monthTotals;

    const totalEurBcv = (tasaEur > 0 && sumVes > 0)
        ? Number((sumVes / tasaEur).toFixed(2))
        : (tasaEur > 0
            ? Number(((sumUsd * tasaUsd) / tasaEur).toFixed(2))
            : Number(sumUsd.toFixed(2)));

    const [todayY, todayM] = todayCaracasIso.split('-').map(Number);
    const effYear = Number(selectedYear) || todayY;
    const effMonth = Number(selectedMonth) || todayM;

    const effectiveSelection = selection
        || (currentMessage !== null
            ? selectChatSignals({
                  currentMessage,
                  previousUserMessage,
                  knownProductNames,
                  referenceYear: effYear,
                  referenceMonth: effMonth,
              })
            : { includeTemporalContext: true, includeTopComercios: true, historyRequest: null });

    const estadoMetaEfectivo = (!temporalContext.proyeccion_confiable && snapshot.status === 'enRiesgo')
        ? 'protegida'
        : snapshot.status;

    const contextMap = {
        fecha_hoy: todayCaracasIso,
        periodo_consultado: temporalContext.periodo_consultado,
        moneda_principal: monedaPresupuesto,
        tasa_bcv_usd: tasaUsd,
        tasa_bcv_eur: tasaEur,
        tasa_usdt: tasaUsdt,
        totales_categoria: totalesCategoria,
        top_productos_mes: top10Productos,
        ultimas_compras: ultimasCompras,
        total_usd: Number(sumUsd.toFixed(2)),
        total_usd_bcv: Number(sumUsd.toFixed(2)),
        total_usdt_p2p: Number(sumUsdt.toFixed(2)),
        total_eur_bcv: totalEurBcv,
        total_ves: Number(sumVes.toFixed(2)),
        presupuesto_general: Number(presupuesto?.general || 0),
        meta_ahorro: Number(presupuesto?.meta_ahorro || 0),
        limite_para_gastar: Number(snapshot.limiteParaGastar.toFixed(2)),
        gasto_proyectado_fin_mes: temporalContext.gasto_proyectado_fin_mes,
        estado_meta_ahorro: estadoMetaEfectivo,
        moneda_presupuesto: monedaPresupuesto,
        presupuestos_categoria: presupuesto?.categorias || {},
        lista_compras: null,
        lista_compras_disponible: false,
    };

    if (effectiveSelection.includeTemporalContext) {
        contextMap.contexto_temporal = temporalContext;
    }
    if (effectiveSelection.includeTopComercios && topComercios.length > 0) {
        contextMap.top_comercios = topComercios;
    }
    if (compromisosResumen && compromisosResumen.cantidad_pendientes > 0) {
        contextMap.compromisos_por_venir_mes = compromisosResumen;
    }

    if (Array.isArray(allGastos)) {
        const filterByYearMonth = (y, m) => {
            if (y === effYear && m === effMonth) return list;
            const prefix = `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}`;
            return allGastos.filter((g) => g && !g.eliminado_en && String(g.fecha || '').startsWith(prefix));
        };

        const historyReq = effectiveSelection.historyRequest;
        if (historyReq && Array.isArray(historyReq.targets) && historyReq.targets.length > 0) {
            if (historyReq.kind === 'single_month') {
                const target = historyReq.targets[0];
                const targetGastos = filterByYearMonth(target.year, target.month);
                contextMap.resumen_mes_referenciado = buildSingleMonthSummary({
                    year: target.year,
                    month: target.month,
                    gastos: targetGastos,
                });
                if (historyReq.includeComparisonToCurrent) {
                    contextMap.comparativa_mes_anterior = buildAlwaysOnPrevMonthComparison({
                        selectedYear: effYear,
                        selectedMonth: effMonth,
                        currentGastos: list,
                        prevMonthGastos: targetGastos,
                        todayCaracasIso,
                    });
                }
            } else {
                const monthsData = historyReq.targets.map((t) => ({
                    year: t.year,
                    month: t.month,
                    gastos: filterByYearMonth(t.year, t.month),
                }));
                contextMap.resumen_rango_historico = buildMultiMonthRangeSummary({
                    label: historyReq.label,
                    monthsData,
                });
            }
        } else if (effectiveSelection.includePrevMonthComparison) {
            const prev = shiftYearMonth(effYear, effMonth, -1);
            const prevGastos = filterByYearMonth(prev.year, prev.month);
            contextMap.resumen_mes_referenciado = buildSingleMonthSummary({
                year: prev.year,
                month: prev.month,
                gastos: prevGastos,
            });
            contextMap.comparativa_mes_anterior = buildAlwaysOnPrevMonthComparison({
                selectedYear: effYear,
                selectedMonth: effMonth,
                currentGastos: list,
                prevMonthGastos: prevGastos,
                todayCaracasIso,
            });
        }
        if (effectiveSelection.includeExpenseCandidates) {
            const rawPool = [...list];
            const loadedMonths = new Set([`${effYear}-${effMonth}`]);
            if (historyReq && Array.isArray(historyReq.targets)) {
                for (const t of historyReq.targets.slice(0, 3)) {
                    const k = `${t.year}-${t.month}`;
                    if (!loadedMonths.has(k)) {
                        loadedMonths.add(k);
                        rawPool.push(...filterByYearMonth(t.year, t.month));
                    }
                }
            }
            const prev = shiftYearMonth(effYear, effMonth, -1);
            const prevKey = `${prev.year}-${prev.month}`;
            if (!loadedMonths.has(prevKey)) {
                loadedMonths.add(prevKey);
                rawPool.push(...filterByYearMonth(prev.year, prev.month));
            }
            const selectedCandidates = selectExpenseCandidatesForChat({
                pool: rawPool,
                userMessage: currentMessage || '',
            });
            if (selectedCandidates.length > 0) {
                contextMap.gastos_candidatos = serializeExpenseCandidatesForPrompt(selectedCandidates);
            }
        }
    }

    return contextMap;
}

/**
 * Detecta si la consulta o llamada de función corresponde a la Lista de Compras
 * (no disponible en web hasta el Bloque 2).
 */
export function isShoppingListQuery(userText = '', functionCallName = '') {
    if (functionCallName && SHOPPING_LIST_FUNCTION_NAMES.has(functionCallName)) {
        return true;
    }
    const lower = String(userText || '').toLowerCase();
    return /\blista\s+de\s+compras\b/.test(lower) ||
        /\b(agrega|anota|a[ñn]ade|pon|quita|elimina|borra|marca|tacha)\b.*\b(a\s+la\s+lista|en\s+la\s+lista|de\s+la\s+lista|por\s+comprar)\b/.test(lower) ||
        /\bqu[eé]\s+(tengo|hay)\s+en\s+(mi\s+)?lista\b/.test(lower);
}

function inferMetodoLiquidacion(monedaGasto, rawMethod, rawUserText) {
    const textLower = String(rawUserText || '').toLowerCase();
    const hasExplicitDivisa =
        textLower.includes('efectivo') ||
        textLower.includes('billete') ||
        textLower.includes('cash') ||
        textLower.includes('zelle') ||
        textLower.includes('wally') ||
        textLower.includes('zinli') ||
        textLower.includes('paypal') ||
        textLower.includes('divisa');

    const upperArg = rawMethod ? String(rawMethod).trim().toUpperCase() : '';
    let metodo = ['BS_BCV', 'BS_USDT', 'DIVISA'].includes(upperArg) ? upperArg : null;

    if (monedaGasto === 'USD' || monedaGasto === 'EUR') {
        if (metodo === 'DIVISA' && !hasExplicitDivisa) {
            metodo = 'BS_BCV';
        }
        if (!metodo) {
            if (hasExplicitDivisa) {
                metodo = 'DIVISA';
            } else if (
                textLower.includes('bcv') ||
                textLower.includes('banco central') ||
                textLower.includes('oficial') ||
                textLower.includes('pago movil') ||
                textLower.includes('pago móvil') ||
                textLower.includes('punto') ||
                textLower.includes('debito') ||
                textLower.includes('débito') ||
                textLower.includes('biopago') ||
                textLower.includes('en bolivares') ||
                textLower.includes('en bolívares') ||
                textLower.includes('en bs')
            ) {
                metodo = 'BS_BCV';
            } else if (
                textLower.includes('paralelo') ||
                textLower.includes('usdt') ||
                textLower.includes('binance') ||
                textLower.includes('p2p')
            ) {
                metodo = 'BS_USDT';
            } else {
                metodo = 'BS_BCV';
            }
        }
    }

    // Regla estricta de negocio: EUR nunca se liquida a BS_USDT (review_expense_screen.dart:461-466)
    if (monedaGasto === 'EUR' && metodo === 'BS_USDT') {
        metodo = 'BS_BCV';
    }
    if (monedaGasto === 'VES' || monedaGasto === 'USDT') {
        metodo = null;
    }

    return metodo;
}

function mapSingleGastoToPrefill({ gastoData, rawUserText, liveRates, todayCaracasIso }) {
    const totalUsd = parseAmount(gastoData?.total_usd) ?? 0;
    const montoOriginalArg = parseAmount(gastoData?.monto_original) ?? 0;
    const comercioRaw = String(gastoData?.comercio || '').trim();
    const comercio = comercioRaw || 'General';
    const fecha = resolveSpokenExpenseDate(rawUserText, gastoData?.fecha, todayCaracasIso);
    const categoriaGasto = normalizarCategoriaCanonica(gastoData?.categoria || 'Otros');

    const monedaArg = String(gastoData?.moneda || '').trim();
    const isBinancePay = String(rawUserText || '').toLowerCase().includes('binance pay');
    const monedaGasto = isBinancePay
        ? 'USDT'
        : normalizarMoneda(
            monedaArg || null,
            detectarMonedaDeTexto(rawUserText, 'USD')
        );

    const rateUsd = Number(liveRates?.usd || 0);
    const rateEur = Number(liveRates?.eur || 0);
    const tasaChat = monedaGasto === 'EUR'
        ? (rateEur > 0 ? rateEur : (rateUsd > 0 ? rateUsd : 0))
        : (rateUsd > 0 ? rateUsd : 0);

    let totalOrigVal;
    if (monedaGasto === 'VES') {
        totalOrigVal = montoOriginalArg > 0
            ? montoOriginalArg
            : (totalUsd > 0 ? totalUsd * (tasaChat > 0 ? tasaChat : 1.0) : 0);
    } else {
        totalOrigVal = montoOriginalArg > 0 ? montoOriginalArg : totalUsd;
    }

    const rawItems = Array.isArray(gastoData?.items) ? gastoData.items : [];
    const validRawItems = rawItems.filter((it) => it && typeof it === 'object');
    const items = validRawItems.map((it) => {
            const desc = String(it.descripcion || '').trim() || 'Artículo';
            const isOtherMarker = isOtrosArticulosMarker(desc);
            const cantRaw = parseAmount(it.cantidad);
            const cant = cantRaw !== null && cantRaw > 0 ? cantRaw : 1.0;

            const precioArg = parseAmount(it.precio_unitario);
            let precioUnit = precioArg !== null && precioArg >= 0 ? precioArg : null;
            if (precioUnit === null) {
                precioUnit = (validRawItems.length === 1 && !isOtherMarker)
                    ? (cant > 0 ? totalOrigVal / cant : totalOrigVal)
                    : 0;
            }
            const itemTotal = precioUnit * cant;
            const precioFinal = cant > 0 ? itemTotal / cant : itemTotal;

            const catClasificada = isOtherMarker ? null : clasificarCategoria(desc);
            const catItem = it.categoria
                ? normalizarCategoriaCanonica(it.categoria)
                : (catClasificada || categoriaGasto);

            return {
                descripcion: desc,
                cantidad: cant,
                precio: precioFinal.toFixed(2),
                total: itemTotal.toFixed(2),
                categoria: catItem,
                categoriaManual: false,
            };
        });

    if (items.length === 0) {
        items.push({
            descripcion: `Compra en ${comercio}`,
            cantidad: 1,
            precio: totalOrigVal.toFixed(2),
            total: totalOrigVal.toFixed(2),
            categoria: categoriaGasto,
            categoriaManual: false,
        });
    }

    const metodoLiquidacion = inferMetodoLiquidacion(
        monedaGasto,
        gastoData?.metodo_liquidacion ?? gastoData?.metodoLiquidacion,
        rawUserText
    );

    return {
        __isExpensePrefill: true,
        source: 'ai_chat',
        comercio,
        fecha,
        moneda: monedaGasto,
        categoria: categoriaGasto,
        totalOriginal: totalOrigVal,
        totalOriginalFixed: totalOrigVal.toFixed(2),
        metodoLiquidacion,
        tasaCambioDetectada: tasaChat > 0 ? tasaChat : null,
        tasaCobrada: null,
        rateOverride: null,
        customRateLocked: false,
        items,
    };
}

/**
 * Procesa una llamada `registrar_gasto` del Worker (simple o múltiples comercios en `args.gastos`).
 * Paridad con chat_screen.dart:602-689 (Criterios 4, 15 y 16).
 */
export function prepareChatExtractions({
    callArgs = {},
    rawUserText = '',
    liveRates = {},
    todayCaracasIso = getVenezuelaTodayIso(),
}) {
    const gastosList = Array.isArray(callArgs?.gastos)
        ? callArgs.gastos.filter((g) => g && typeof g === 'object')
        : [];

    if (gastosList.length > 0) {
        const prefills = gastosList.map((g) =>
            mapSingleGastoToPrefill({ gastoData: g, rawUserText, liveRates, todayCaracasIso })
        );
        return {
            type: 'extractions',
            prefills,
            clarificationText: null,
        };
    }

    const montoOriginal = parseAmount(callArgs?.monto_original) ?? 0;
    const totalUsd = parseAmount(callArgs?.total_usd) ?? 0;
    const hasExplicitPrice = montoOriginal > 0 || totalUsd > 0;
    const userLower = String(rawUserText || '').toLowerCase();
    const hasExplicitNumber = /\d+/.test(userLower);
    const hasExpenseKeyword =
        userLower.includes('gast') ||
        userLower.includes('compr') ||
        userLower.includes('pagu') ||
        userLower.includes('cost');

    if (!hasExplicitPrice || (!hasExplicitNumber && !hasExpenseKeyword)) {
        if (hasExpenseKeyword) {
            const comercio = String(callArgs?.comercio || '').trim();
            const items = Array.isArray(callArgs?.items) ? callArgs.items : [];
            const itemDesc = items.length > 0 && items[0]?.descripcion
                ? String(items[0].descripcion).trim()
                : 'tu compra';
            const comStr = comercio && comercio !== 'Varios' && comercio !== 'Compra general'
                ? ` en ${comercio}`
                : '';
            return {
                type: 'clarification',
                prefills: [],
                clarificationText: `Entendido, antes de registrar ${itemDesc}${comStr}, dime: ¿cuánto te costó en total?`,
            };
        }
        return {
            type: 'clarification',
            prefills: [],
            clarificationText: '¿Deseas agregarlo a tu lista de compras o registrarlo como un gasto realizado?',
        };
    }

    const prefill = mapSingleGastoToPrefill({
        gastoData: callArgs,
        rawUserText,
        liveRates,
        todayCaracasIso,
    });

    return {
        type: 'extractions',
        prefills: [prefill],
        clarificationText: null,
    };
}

/**
 * Crea la cola estructurada de extracciones con estados explícitos:
 * 'pending' | 'opened' | 'saved' | 'discarded' (Criterio 2 y 5).
 */
export function createExtractionQueue(prefills = [], batchId = 'batch') {
    const list = Array.isArray(prefills) ? prefills : [];
    const total = list.length;
    return list.map((prefill, idx) => ({
        id: `${batchId}_${idx + 1}`,
        index: idx + 1,
        total,
        status: 'pending',
        savedGastoId: null,
        prefill: {
            ...prefill,
            queueItemId: `${batchId}_${idx + 1}`,
        },
    }));
}

/**
 * Ejecuta una transición determinista sobre la cola de extracciones sin mutar el arreglo original.
 * Doble guarda (Criterio 2 / B2): 'close_without_save' SOLO afecta ítems en estado 'opened';
 * los ítems en 'saved' o 'discarded' permanecen inmutables.
 */
export function transitionExtractionItem(queue = [], itemId, action, payload = {}) {
    const current = Array.isArray(queue) ? queue : [];
    let nextQueue = current.map((item) => ({ ...item }));

    if (action === 'open') {
        nextQueue = nextQueue.map((item) => {
            if (item.id === itemId && (item.status === 'pending' || item.status === 'opened')) {
                return { ...item, status: 'opened' };
            }
            if (item.id !== itemId && item.status === 'opened') {
                return { ...item, status: 'pending' };
            }
            return item;
        });
    } else if (action === 'close_without_save') {
        nextQueue = nextQueue.map((item) => {
            if (item.id === itemId && item.status === 'opened') {
                return { ...item, status: 'pending' };
            }
            return item;
        });
    } else if (action === 'save') {
        nextQueue = nextQueue.map((item) => {
            if (item.id === itemId && item.status !== 'discarded') {
                return {
                    ...item,
                    status: 'saved',
                    savedGastoId: payload?.gastoId || item.savedGastoId || null,
                };
            }
            return item;
        });
    } else if (action === 'discard') {
        nextQueue = nextQueue.map((item) => {
            if (item.id === itemId && item.status !== 'saved') {
                return { ...item, status: 'discarded' };
            }
            return item;
        });
    }

    const nextPendingItem = nextQueue.find((item) => item.status === 'pending') || null;
    return { queue: nextQueue, nextPendingItem };
}

export const MAX_CHAT_API_MESSAGES = 20;
export const MAX_CHAT_API_CHARS = 8000;

/**
 * Ventana acotada por cantidad y tamaño en el contrato exacto que consume
 * workers/src/index.js -> [{ role: 'user' | 'assistant', text: string }] (Criterio 3 / B3).
 *
 * Recorre desde el mensaje más reciente hacia atrás y se detiene al alcanzar
 * `maxCount` o al superar `maxChars`. El mensaje más reciente siempre se incluye.
 * Omite el saludo inicial y los textos vacíos. Conserva el orden cronológico.
 */
export function sliceRecentChatMessages(
    messages = [],
    maxCount = MAX_CHAT_API_MESSAGES,
    maxChars = MAX_CHAT_API_CHARS
) {
    const list = Array.isArray(messages) ? messages : [];
    const selected = [];
    let usedChars = 0;

    for (let i = list.length - 1; i >= 0; i--) {
        if (selected.length >= maxCount) break;

        const text = String(list[i]?.text ?? '').trim();
        if (!text || text === INITIAL_CHAT_GREETING) continue;

        if (selected.length > 0 && usedChars + text.length > maxChars) break;

        selected.push({
            role: list[i]?.role === 'assistant' ? 'assistant' : 'user',
            text,
        });
        usedChars += text.length;
    }

    return selected.reverse();
}

/**
 * Escapa caracteres peligrosos HTML para prevenir XSS.
 */
export function escapeHtml(str) {
    return String(str ?? '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

/**
 * Formatea un mensaje de texto del asistente a HTML seguro:
 * 1. Escapa estrictamente todo HTML.
 * 2. Convierte únicamente **negrita** en <strong> y saltos de línea en <br>.
 */
export function formatAssistantMessageHtml(rawText) {
    const safe = escapeHtml(rawText);
    return safe
        .replace(/\*\*([^*\n]+)\*\*/g, '<strong class="font-bold text-slate-900">$1</strong>')
        .replace(/\n/g, '<br>');
}

/**
 * Traduce códigos HTTP del Worker o errores de red/timeout a mensajes amigables en español venezolano.
 */
export function mapChatHttpError(status, errorBody = null, { isAbort = false } = {}) {
    if (isAbort) {
        return 'El asistente tardó demasiado en responder (más de 45 s). Revisa tu conexión e intenta nuevamente.';
    }
    if (status === 401) {
        return 'Tu sesión ha caducado. Recarga la página o vuelve a iniciar sesión para usar el asistente.';
    }
    if (status === 413) {
        return 'La conversación excedió el tamaño permitido. Reinicia el chat para continuar.';
    }
    if (status === 429) {
        if (errorBody && errorBody.dailyLimitReached === true) {
            return (
                (typeof errorBody.error === 'string' && errorBody.error.trim()) ||
                'Has alcanzado el límite diario de 50 consultas compartidas entre la app móvil y el panel web. Tus consultas se renovarán automáticamente mañana.'
            );
        }
        return 'Estás enviando mensajes muy rápido. Espera unos segundos e intenta de nuevo.';
    }
    if (status === 504) {
        return 'El asistente no pudo conectarse a tiempo. Revisa tu conexión e intenta nuevamente.';
    }
    if (status === 502 || status === 503) {
        return 'El asistente está experimentando alta demanda en este momento. Intenta nuevamente en unos minutos.';
    }
    if (errorBody && typeof errorBody.error === 'string' && errorBody.error.trim()) {
        return errorBody.error.trim();
    }
    return `Error al comunicarse con el asistente (${status || 'red'}). Intenta nuevamente.`;
}


// ============================================================================
// AI-12: Edición y Borrado Asistido de Gastos desde el Chat (Paridad Flutter)
// ============================================================================

const AI12_EDIT_DELETE_VERB = /\b(edita|editar|corrige|corregir|modifica|modificar|cambia|cambiar|cambiale|pasalo|pasala|muevelo|muevela|actualiza|actualizar|borra|borrar|elimina|eliminar|quita|quitar|deshaz|deshacer|equivoc|duplicad)\b/;
const AI12_EXPENSE_NOUN_CUE = /\b(gasto|gastos|compra|compras|factura|facturas|recibo|recibos|ticket|comprobante|pago|pagos|categoria|monto|precio|fecha|comercio)\b/;
const AI12_MONEY_OR_DATE = /\d+|ayer|antier|hoy|lunes|martes|miercoles|jueves|viernes|sabado|domingo|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre|mes pasado|reciente|ultimo|ultima/;
const AI12_EDIT_ONLY_VERB = /\b(edita|editar|corrige|corregir|modifica|modificar|cambiale|pasalo|pasala|muevelo|muevela|actualiza|actualizar|equivoc|duplicad)\b/;
const AI12_ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const AI12_STOP_WORDS = new Set([
    'que', 'del', 'los', 'las', 'por', 'para', 'con', 'una', 'uno', 'ese', 'esa',
    'este', 'esta', 'gasto', 'gastos', 'compra', 'compras', 'factura', 'borra',
    'borrar', 'elimina', 'eliminar', 'edita', 'editar', 'cambia', 'cambiar',
    'corrige', 'corregir', 'pasalo', 'pasala',
]);

export function detectsExpenseEditOrDeleteIntent(rawMessage = '') {
    const normalized = normalizeSelectorText(rawMessage);
    if (!normalized) return false;
    if (SELECTOR_SHOPPING_LIST_CUE.test(normalized)) return false;
    if (!AI12_EDIT_DELETE_VERB.test(normalized)) return false;
    return (
        AI12_EXPENSE_NOUN_CUE.test(normalized) ||
        AI12_MONEY_OR_DATE.test(normalized) ||
        AI12_EDIT_ONLY_VERB.test(normalized)
    );
}

export function candidateIdForExpense(gasto) {
    if (!gasto) return '';
    const u = String(gasto.uuid || '').trim();
    if (u) return u;
    return String(gasto.id || '').trim();
}

export function versionTokenForExpense(gasto) {
    if (!gasto) return '';
    const updated = String(gasto.actualizado_en || '').trim();
    if (updated) return updated;
    return String(gasto.creado_en || '').trim();
}

export function isExpenseStillFresh(currentGasto, expectedVersionToken) {
    if (!currentGasto) return false;
    if (currentGasto.eliminado_en) return false;
    if (!expectedVersionToken) return true;
    return versionTokenForExpense(currentGasto) === expectedVersionToken;
}

export function hasExpenseTaxBreakdown(gasto) {
    const items = Array.isArray(gasto?.items) ? gasto.items : [];
    return items.some((it) => isTaxItem(it?.descripcion || ''));
}

export function hasMixedExpenseCategories(gasto) {
    const items = Array.isArray(gasto?.items) ? gasto.items : [];
    if (items.length < 2) return false;
    const cats = new Set();
    const fallbackCat = normalizarCategoriaCanonica(gasto?.categoria);
    for (const it of items) {
        if (isTaxItem(it?.descripcion || '')) continue;
        const rawCat = String(it?.categoria || '').trim();
        cats.add(normalizarCategoriaCanonica(rawCat || fallbackCat));
        if (cats.size >= 2) return true;
    }
    return false;
}

export function evaluateExpenseEditComplexity(gasto, patch = {}) {
    if (patch.requiereRevisionCompleta) {
        return {
            requiresFullReview: true,
            reason: 'Este cambio requiere abrir la ventana de edición para ajustar los detalles con precisión.',
        };
    }

    if (
        patch.nuevaMoneda &&
        normalizarMoneda(patch.nuevaMoneda) !== normalizarMoneda(gasto?.moneda, 'USD')
    ) {
        return {
            requiresFullReview: true,
            reason: 'Cambiar la moneda requiere validar la tasa de cambio en la ventana de edición.',
        };
    }

    const items = Array.isArray(gasto?.items) ? gasto.items : [];
    if (patch.nuevoMonto !== null && patch.nuevoMonto !== undefined) {
        if (!(Number(patch.nuevoMonto) > 0)) {
            return {
                requiresFullReview: true,
                reason: 'El monto debe ser mayor a cero. Abre el gasto para ajustarlo manualmente.',
            };
        }
        if (hasExpenseTaxBreakdown(gasto)) {
            return {
                requiresFullReview: true,
                reason: 'Esta compra tiene IVA desglosado. Ábrela para ajustar el monto sin descuadrar los impuestos.',
            };
        }
        if (items.length > 1) {
            return {
                requiresFullReview: true,
                reason: `Esta compra tiene ${items.length} artículos. Ábrela para ajustar el monto sin descuadrar los precios por producto.`,
            };
        }
    }

    if (patch.nuevaCategoria && hasMixedExpenseCategories(gasto)) {
        return {
            requiresFullReview: true,
            reason: 'Esta compra tiene artículos en varias categorías. Ábrela para recategorizar cada artículo.',
        };
    }

    const hasAnyDirectField = Boolean(
        (patch.nuevoComercio && String(patch.nuevoComercio).trim()) ||
        (patch.nuevaFecha && AI12_ISO_DATE.test(String(patch.nuevaFecha).trim())) ||
        (patch.nuevaCategoria && String(patch.nuevaCategoria).trim()) ||
        (patch.nuevoMonto !== null && patch.nuevoMonto !== undefined && Number(patch.nuevoMonto) > 0)
    );

    if (!hasAnyDirectField) {
        return {
            requiresFullReview: true,
            reason: 'Abre el gasto para realizar este ajuste directamente en el formulario.',
        };
    }

    return { requiresFullReview: false, reason: null };
}

export function buildUpdatedExpenseForChat(original, patch = {}) {
    const nextComercio = patch.nuevoComercio && String(patch.nuevoComercio).trim()
        ? String(patch.nuevoComercio).trim()
        : original.comercio;
    const nextFecha = patch.nuevaFecha && AI12_ISO_DATE.test(String(patch.nuevaFecha).trim())
        ? String(patch.nuevaFecha).trim()
        : original.fecha;
    const nextCategoria = patch.nuevaCategoria && String(patch.nuevaCategoria).trim()
        ? normalizarCategoriaCanonica(patch.nuevaCategoria)
        : original.categoria;

    const origTotal = Number(original.total_original || 0);
    const origUsd = Number(original.total_usd || 0);
    const origUsdt = original.total_usdt !== null && original.total_usdt !== undefined ? Number(original.total_usdt) : null;
    const origEur = original.total_eur !== null && original.total_eur !== undefined ? Number(original.total_eur) : null;
    const tasaCambio = Number(original.tasa_cambio || 0);
    const tasaUsdt = Number(original.tasa_usdt || 0);
    const tasaEur = Number(original.tasa_eur || 0);

    let nextTotalOriginal = origTotal;
    let nextTotalUsd = origUsd;
    let nextTotalUsdt = origUsdt;
    let nextTotalEur = origEur;

    const changedAmount = patch.nuevoMonto !== null && patch.nuevoMonto !== undefined && Number(patch.nuevoMonto) > 0;
    if (changedAmount) {
        nextTotalOriginal = Math.round(Number(patch.nuevoMonto) * 100);
        const currency = normalizarMoneda(original.moneda, 'USD');
        const ratio = origTotal > 0 ? nextTotalOriginal / origTotal : 0;

        if (currency === 'USD') {
            nextTotalUsd = nextTotalOriginal;
            if (tasaCambio > 0 && tasaUsdt > 0) {
                nextTotalUsdt = Math.round((nextTotalOriginal * tasaCambio) / tasaUsdt);
            } else if (origUsdt !== null && ratio > 0) {
                nextTotalUsdt = Math.round(origUsdt * ratio);
            } else {
                nextTotalUsdt = nextTotalOriginal;
            }
            if (tasaCambio > 0 && tasaEur > 0) {
                nextTotalEur = Math.round((nextTotalOriginal * tasaCambio) / tasaEur);
            } else if (origEur !== null && ratio > 0) {
                nextTotalEur = Math.round(origEur * ratio);
            }
        } else if (currency === 'VES') {
            nextTotalUsd = tasaCambio > 0
                ? Math.round(nextTotalOriginal / tasaCambio)
                : (ratio > 0 ? Math.round(origUsd * ratio) : origUsd);
            if (tasaUsdt > 0) {
                nextTotalUsdt = Math.round(nextTotalOriginal / tasaUsdt);
            } else if (origUsdt !== null && ratio > 0) {
                nextTotalUsdt = Math.round(origUsdt * ratio);
            }
            if (tasaEur > 0) {
                nextTotalEur = Math.round(nextTotalOriginal / tasaEur);
            } else if (origEur !== null && ratio > 0) {
                nextTotalEur = Math.round(origEur * ratio);
            }
        } else if (currency === 'EUR') {
            nextTotalEur = nextTotalOriginal;
            const ves = tasaEur > 0 ? nextTotalOriginal * tasaEur : null;
            if (ves !== null && tasaCambio > 0) {
                nextTotalUsd = Math.round(ves / tasaCambio);
            } else if (ratio > 0) {
                nextTotalUsd = Math.round(origUsd * ratio);
            }
            if (ves !== null && tasaUsdt > 0) {
                nextTotalUsdt = Math.round(ves / tasaUsdt);
            } else if (origUsdt !== null && ratio > 0) {
                nextTotalUsdt = Math.round(origUsdt * ratio);
            }
        } else if (currency === 'USDT') {
            nextTotalUsdt = nextTotalOriginal;
            const ves = tasaUsdt > 0 ? nextTotalOriginal * tasaUsdt : null;
            if (ves !== null && tasaCambio > 0) {
                nextTotalUsd = Math.round(ves / tasaCambio);
            } else if (ratio > 0) {
                nextTotalUsd = Math.round(origUsd * ratio);
            } else {
                nextTotalUsd = nextTotalOriginal;
            }
            if (ves !== null && tasaEur > 0) {
                nextTotalEur = Math.round(ves / tasaEur);
            } else if (origEur !== null && ratio > 0) {
                nextTotalEur = Math.round(origEur * ratio);
            }
        }
    }

    const changedCategory = Boolean(patch.nuevaCategoria && String(patch.nuevaCategoria).trim());
    const origItems = Array.isArray(original.items) ? original.items : [];
    const nextItems = origItems.map((it) => {
        const cant = Number(it.cantidad || 1);
        let nextPrecio = Number(it.precio_unitario || 0);
        let nextTotal = Number(it.total || 0);
        if (changedAmount && origItems.length === 1) {
            nextTotal = nextTotalOriginal;
            nextPrecio = cant > 0 ? Math.round(nextTotalOriginal / cant) : nextTotalOriginal;
        }
        return {
            ...it,
            precio_unitario: nextPrecio,
            total: nextTotal,
            categoria: changedCategory ? nextCategoria : it.categoria,
        };
    });

    return {
        ...original,
        comercio: nextComercio,
        fecha: nextFecha,
        categoria: nextCategoria,
        total_original: nextTotalOriginal,
        total_usd: nextTotalUsd,
        total_usdt: nextTotalUsdt,
        total_eur: nextTotalEur,
        items: nextItems,
    };
}

export function selectExpenseCandidatesForChat({ pool = [], userMessage = '', maxCandidates = 10 } = {}) {
    if (!Array.isArray(pool) || pool.length === 0) return [];
    const byId = new Map();
    for (const g of pool) {
        if (!g || g.eliminado_en) continue;
        const id = candidateIdForExpense(g);
        if (id) byId.set(id, g);
    }

    const normalizedMsg = normalizeSelectorText(userMessage);
    const tokens = new Set(
        normalizedMsg.split(' ').filter((t) => t.length >= 3 && !AI12_STOP_WORDS.has(t))
    );
    const mentionedAmounts = [...String(userMessage || '').matchAll(/\d+(?:[.,]\d+)?/g)]
        .map((m) => Number(m[0].replace(',', '.')))
        .filter((n) => Number.isFinite(n) && n > 0);

    const scored = [...byId.values()].map((g) => {
        let score = 0;
        const normCom = normalizeSelectorText(g.comercio || '');
        const normCat = normalizeSelectorText(g.categoria || '');

        if (normCom.length >= 3 && normalizedMsg.includes(normCom)) {
            score += 10;
        } else {
            for (const t of tokens) {
                if (normCom.includes(t)) score += 4;
                if (normCat.includes(t)) score += 2;
            }
        }

        const items = Array.isArray(g.items) ? g.items : [];
        for (const it of items) {
            if (isTaxItem(it?.descripcion || '')) continue;
            const normItem = normalizeSelectorText(it?.descripcion || '');
            if (normItem.length >= 3 && normalizedMsg.includes(normItem)) {
                score += 8;
                break;
            }
            for (const t of tokens) {
                if (normItem.includes(t)) {
                    score += 3;
                    break;
                }
            }
        }

        const origDisplay = Number(g.total_original || 0) / 100;
        const usdDisplay = Number(g.total_usd || 0) / 100;
        for (const numVal of mentionedAmounts) {
            if (Math.abs(origDisplay - numVal) <= 0.05 || Math.abs(usdDisplay - numVal) <= 0.05) {
                score += 6;
                break;
            }
        }

        return { gasto: g, score };
    });

    scored.sort((a, b) => {
        if (b.score !== a.score) return b.score - a.score;
        return String(b.gasto.fecha || '').localeCompare(String(a.gasto.fecha || ''));
    });

    return scored.slice(0, maxCandidates).map((s) => s.gasto);
}

export function serializeExpenseCandidatesForPrompt(candidates = []) {
    return candidates.map((g) => {
        const items = Array.isArray(g.items) ? g.items : [];
        const resumenItems = items
            .filter((it) => !isTaxItem(it?.descripcion || ''))
            .slice(0, 3)
            .map((it) => String(it?.descripcion || '').trim())
            .filter(Boolean);
        return {
            gasto_id: candidateIdForExpense(g),
            fecha: g.fecha,
            comercio: formatCommerceDisplay(g.comercio || ''),
            categoria: g.categoria || 'Otros',
            moneda: g.moneda || 'USD',
            monto_original: Number((Number(g.total_original || 0) / 100).toFixed(2)),
            total_usd: Number((Number(g.total_usd || 0) / 100).toFixed(2)),
            cantidad_items: items.length,
            tiene_iva: hasExpenseTaxBreakdown(g),
            categorias_mixtas: hasMixedExpenseCategories(g),
            ...(resumenItems.length > 0 ? { resumen_items: resumenItems } : {}),
        };
    });
}

export function buildExpenseProposalForTarget({ kind, target, patch = {} }) {
    const expectedVersionToken = versionTokenForExpense(target);
    if (kind === 'delete') {
        return {
            kind: 'delete',
            status: 'pending',
            targetGasto: target,
            candidates: [],
            patch,
            requiresFullReview: false,
            fullReviewReason: null,
            expectedVersionToken,
            updatedGastoPreview: null,
        };
    }

    const complexity = evaluateExpenseEditComplexity(target, patch);
    if (complexity.requiresFullReview) {
        return {
            kind: 'edit',
            status: 'pending',
            targetGasto: target,
            candidates: [],
            patch,
            requiresFullReview: true,
            fullReviewReason: complexity.reason,
            expectedVersionToken,
            updatedGastoPreview: null,
        };
    }

    const updated = buildUpdatedExpenseForChat(target, patch);
    return {
        kind: 'edit',
        status: 'pending',
        targetGasto: target,
        candidates: [],
        patch,
        requiresFullReview: false,
        fullReviewReason: null,
        expectedVersionToken,
        updatedGastoPreview: updated,
    };
}

export function buildExpenseActionProposal({
    callName,
    args = {},
    candidatesPool = [],
    rawUserText = '',
    todayCaracasIso = getVenezuelaTodayIso(),
} = {}) {
    const isEdit = callName === 'proponer_edicion_gasto';
    const isDelete = callName === 'proponer_borrado_gasto';
    if (!isEdit && !isDelete) return null;

    const byId = new Map();
    for (const g of candidatesPool) {
        if (!g || g.eliminado_en) continue;
        const id = candidateIdForExpense(g);
        if (id) byId.set(id, g);
    }

    const nonEmpty = (v) => {
        if (v === null || v === undefined) return null;
        const s = String(v).trim();
        return s || null;
    };

    const rawFecha = nonEmpty(args.nueva_fecha);
    let nuevaFecha = null;
    if (rawFecha) {
        const resolved = resolveSpokenExpenseDate(rawUserText, rawFecha, todayCaracasIso);
        if (AI12_ISO_DATE.test(resolved)) nuevaFecha = resolved;
    }

    let nuevoMonto = null;
    if (typeof args.nuevo_monto === 'number' && Number.isFinite(args.nuevo_monto)) {
        nuevoMonto = args.nuevo_monto;
    } else if (typeof args.nuevo_monto === 'string' && args.nuevo_monto.trim()) {
        const parsed = parseAmount(args.nuevo_monto);
        if (Number.isFinite(parsed) && parsed > 0) nuevoMonto = parsed;
    }

    const patch = isEdit
        ? {
            nuevoComercio: nonEmpty(args.nuevo_comercio),
            nuevaFecha,
            nuevaCategoria: nonEmpty(args.nueva_categoria)
                ? normalizarCategoriaCanonica(args.nueva_categoria)
                : null,
            nuevoMonto,
            nuevaMoneda: nonEmpty(args.nueva_moneda)
                ? normalizarMoneda(args.nueva_moneda)
                : null,
            requiereRevisionCompleta: args.requiere_revision_completa === true,
            motivoUsuario: nonEmpty(args.motivo_usuario),
        }
        : { motivoUsuario: nonEmpty(args.motivo_usuario) };

    const resolvedCandidates = [];
    if (Array.isArray(args.gasto_ids_candidatos)) {
        const seen = new Set();
        for (const rawId of args.gasto_ids_candidatos) {
            const id = String(rawId || '').trim();
            if (id && !seen.has(id) && byId.has(id)) {
                seen.add(id);
                resolvedCandidates.push(byId.get(id));
            }
            if (resolvedCandidates.length >= 5) break;
        }
    }

    if (resolvedCandidates.length >= 2) {
        return {
            kind: isEdit ? 'edit' : 'delete',
            status: 'selecting',
            targetGasto: null,
            candidates: resolvedCandidates,
            patch,
            requiresFullReview: false,
            fullReviewReason: null,
            expectedVersionToken: null,
            updatedGastoPreview: null,
        };
    }

    const singleId = String(args.gasto_id || '').trim();
    const target = byId.get(singleId) || (resolvedCandidates.length === 1 ? resolvedCandidates[0] : null);
    if (!target) return null;

    return buildExpenseProposalForTarget({
        kind: isEdit ? 'edit' : 'delete',
        target,
        patch,
    });
}
