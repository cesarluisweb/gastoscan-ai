// ==============================================================================
// workers/src/venezuela_context.js
// Contexto venezolano estructurado (AI-11 Etapa 1)
// Reglas estrictas: sin bonos, sin rumores, sin montos legales fijos.
// Cada entrada exige: id (ve_*), hecho, orientacion, fuente y vigente_hasta.
// Carnaval y Semana Santa se calculan por algoritmo de Pascua (Meeus/Jones/Butcher).
// ==============================================================================

function pad2(n) {
  return String(n).padStart(2, "0");
}

function toIsoDateUtc(date) {
  return `${date.getUTCFullYear()}-${pad2(date.getUTCMonth() + 1)}-${pad2(date.getUTCDate())}`;
}

function addDaysUtc(date, days) {
  const copy = new Date(date.getTime());
  copy.setUTCDate(copy.getUTCDate() + days);
  return copy;
}

/**
 * Calcula el Domingo de Pascua (UTC) para un año gregoriano dado
 * usando el algoritmo anónimo gregoriano (Meeus/Jones/Butcher).
 */
export function computeEasterSundayUtc(year) {
  const a = year % 19;
  const b = Math.floor(year / 100);
  const c = year % 100;
  const d = Math.floor(b / 4);
  const e = b % 4;
  const f = Math.floor((b + 8) / 25);
  const g = Math.floor((b - f + 1) / 3);
  const h = (19 * a + b - d - g + 15) % 30;
  const i = Math.floor(c / 4);
  const k = c % 4;
  const l = (32 + 2 * e + 2 * i - h - k) % 7;
  const m = Math.floor((a + 11 * h + 22 * l) / 451);
  const month = Math.floor((h + l - 7 * m + 114) / 31); // 3=Marzo, 4=Abril
  const day = ((h + l - 7 * m + 114) % 31) + 1;
  return new Date(Date.UTC(year, month - 1, day));
}

/**
 * Calcula el segundo domingo de mayo (Día de las Madres en Venezuela).
 */
export function computeMothersDayUtc(year) {
  const may1 = new Date(Date.UTC(year, 4, 1));
  const dow = may1.getUTCDay(); // 0=Domingo
  const firstSundayDay = dow === 0 ? 1 : 8 - dow;
  return new Date(Date.UTC(year, 4, firstSundayDay + 7));
}

export const VENEZUELA_CONTEXT_CATALOG = [
  {
    id: "ve_cuesta_enero",
    windowType: "fixed",
    startMonth: 1,
    startDay: 1,
    endMonth: 1,
    endDay: 20,
    hecho: "Tras los gastos de diciembre, enero suele concentrar pagos acumulados y reinicio de cuotas.",
    orientacion: "Separar gastos fijos de la primera quincena ayuda a recuperar el ritmo mensual sin sobresaltos.",
    fuente: "Calendario estacional comercial VE",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_carnaval",
    windowType: "easter_offset",
    startOffsetDays: -58, // 10 días antes del lunes de Carnaval (-48)
    endOffsetDays: -46,   // Miércoles de Ceniza
    hecho: "Se acerca el feriado bancario y asueto de Carnaval en Venezuela.",
    orientacion: "Conviene adelantar compras básicas o prever pagos que puedan retrasarse en días feriados bancarios.",
    fuente: "Calendario bancario SUDEBAN",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_semana_santa",
    windowType: "easter_offset",
    startOffsetDays: -17, // 10 días antes de Domingo de Ramos (-7)
    endOffsetDays: 0,     // Domingo de Resurrección
    hecho: "Llega la Semana Santa con días feriados bancarios y mayor movimiento en viajes y comidas fuera.",
    orientacion: "Revisar tu margen disponible antes del asueto evita que los gastos extras descuadren el cierre del mes.",
    fuente: "Calendario bancario SUDEBAN",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_dia_madres",
    windowType: "mothers_day",
    daysBefore: 10,
    hecho: "En mayo suele subir el gasto en regalos y comidas por el Día de las Madres.",
    orientacion: "Definir un tope aparte para ese detalle evita desviar tu presupuesto de compras del mes.",
    fuente: "Calendario comercial Venezuela",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_regreso_clases",
    windowType: "fixed",
    startMonth: 8,
    startDay: 20,
    endMonth: 9,
    endDay: 25,
    hecho: "Temporada de inicio del año escolar en Venezuela (útiles, uniformes y matrículas).",
    orientacion: "Comparar precios por producto y separar los gastos de Educación evita confundirlos con tu gasto mensual habitual.",
    fuente: "Calendario escolar MPPE",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_black_friday",
    windowType: "fixed",
    startMonth: 11,
    startDay: 15,
    endMonth: 11,
    endDay: 30,
    hecho: "Temporada de ofertas de noviembre y compras adelantadas de fin de año.",
    orientacion: "Usar tu comparador de precios antes de comprar en promoción ayuda a confirmar si el descuento es real.",
    fuente: "Calendario comercial Venezuela",
    vigente_hasta: "2027-12-31",
  },
  {
    id: "ve_diciembre_cierre",
    windowType: "fixed",
    startMonth: 12,
    startDay: 1,
    endMonth: 12,
    endDay: 31,
    hecho: "Diciembre concentra compras estacionales (hallacas, regalos, estrenos y reuniones).",
    orientacion: "Llevar las compras navideñas identificadas te permite disfrutar el mes sin perder de vista tus gastos fijos de enero.",
    fuente: "Calendario estacional comercial VE",
    vigente_hasta: "2027-12-31",
  },
];

/**
 * Selecciona de forma determinista el hito de contexto venezolano vigente para `fechaIso` (YYYY-MM-DD).
 * Retorna un objeto candidato listo para inyectar en `menu_candidatos` o `null` si no hay ninguno activo.
 */
export function selectActiveVenezuelanContext(fechaIso) {
  if (typeof fechaIso !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(fechaIso.trim())) {
    return null;
  }
  const cleanIso = fechaIso.trim();
  const [yStr, mStr, dStr] = cleanIso.split("-");
  const year = Number(yStr);
  const month = Number(mStr);
  const day = Number(dStr);
  if (!Number.isInteger(year) || !Number.isInteger(month) || !Number.isInteger(day)) {
    return null;
  }

  const easter = computeEasterSundayUtc(year);
  const mothersDay = computeMothersDayUtc(year);

  for (const item of VENEZUELA_CONTEXT_CATALOG) {
    if (!item.vigente_hasta || cleanIso > item.vigente_hasta) continue;

    let startIso = "";
    let endIso = "";

    if (item.windowType === "fixed") {
      startIso = `${year}-${pad2(item.startMonth)}-${pad2(item.startDay)}`;
      endIso = `${year}-${pad2(item.endMonth)}-${pad2(item.endDay)}`;
    } else if (item.windowType === "easter_offset") {
      startIso = toIsoDateUtc(addDaysUtc(easter, item.startOffsetDays));
      endIso = toIsoDateUtc(addDaysUtc(easter, item.endOffsetDays));
    } else if (item.windowType === "mothers_day") {
      startIso = toIsoDateUtc(addDaysUtc(mothersDay, -item.daysBefore));
      endIso = toIsoDateUtc(mothersDay);
    }

    if (startIso && endIso && cleanIso >= startIso && cleanIso <= endIso) {
      return {
        id: item.id,
        tipo: "contexto_venezolano",
        datos: {
          hecho: item.hecho,
          orientacion: item.orientacion,
          fuente: item.fuente,
          vigente_hasta: item.vigente_hasta,
        },
      };
    }
  }

  return null;
}
