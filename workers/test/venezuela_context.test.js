import { test, describe } from "node:test";
import assert from "node:assert/strict";
import {
  computeEasterSundayUtc,
  computeMothersDayUtc,
  selectActiveVenezuelanContext,
  VENEZUELA_CONTEXT_CATALOG,
} from "../src/venezuela_context.js";
import { buildChatSystemPrompt } from "../src/index.js";

describe("AI-11 Etapa 1 — Contexto Venezolano Estructurado", () => {
  test("todas las entradas del catálogo tienen campos obligatorios y prefijo ve_", () => {
    assert.ok(VENEZUELA_CONTEXT_CATALOG.length >= 5 && VENEZUELA_CONTEXT_CATALOG.length <= 10);
    for (const item of VENEZUELA_CONTEXT_CATALOG) {
      assert.match(item.id, /^ve_/);
      assert.ok(typeof item.hecho === "string" && item.hecho.length > 10);
      assert.ok(typeof item.orientacion === "string" && item.orientacion.length > 10);
      assert.ok(typeof item.fuente === "string" && item.fuente.length > 3);
      assert.match(item.vigente_hasta, /^\d{4}-\d{2}-\d{2}$/);
    }
  });

  test("calcula Pascua y Día de las Madres con precisión para 2026 y 2027", () => {
    assert.equal(computeEasterSundayUtc(2026).toISOString().slice(0, 10), "2026-04-05");
    assert.equal(computeEasterSundayUtc(2027).toISOString().slice(0, 10), "2027-03-28");
    assert.equal(computeMothersDayUtc(2026).toISOString().slice(0, 10), "2026-05-10");
  });

  test("selecciona Carnaval, Semana Santa, Regreso a Clases y Diciembre en fechas vigentes", () => {
    assert.equal(selectActiveVenezuelanContext("2026-01-10")?.id, "ve_cuesta_enero");
    assert.equal(selectActiveVenezuelanContext("2026-02-15")?.id, "ve_carnaval");
    assert.equal(selectActiveVenezuelanContext("2026-03-29")?.id, "ve_semana_santa");
    assert.equal(selectActiveVenezuelanContext("2026-05-05")?.id, "ve_dia_madres");
    assert.equal(selectActiveVenezuelanContext("2026-09-02")?.id, "ve_regreso_clases");
    assert.equal(selectActiveVenezuelanContext("2026-11-22")?.id, "ve_black_friday");
    assert.equal(selectActiveVenezuelanContext("2026-12-24")?.id, "ve_diciembre_cierre");
    // Fuera de ventanas (ej. mediados de junio) -> null
    assert.equal(selectActiveVenezuelanContext("2026-06-15"), null);
    // Vencido tras vigente_hasta -> null
    assert.equal(selectActiveVenezuelanContext("2028-12-24"), null);
  });

  test("buildChatSystemPrompt inyecta contexto VE en insight_inicio v2 y en deep-dive de Consultar ->", () => {
    const promptInicio = buildChatSystemPrompt({
      modo: "insight_inicio",
      contextData: {
        fecha_hoy: "2026-12-24",
        menu_candidatos: [{ id: "top_commerce", tipo: "concentracion_comercio", datos: {} }],
      },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-24",
    });
    assert.match(promptInicio, /ve_diciembre_cierre/);

    const promptDeepDive = buildChatSystemPrompt({
      modo: undefined,
      contextData: {
        fecha_hoy: "2026-12-24",
        origen_consulta: "insight_deep_dive",
      },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-24",
    });
    assert.match(promptDeepDive, /contexto_venezolano_vigente/);
    assert.match(promptDeepDive, /ve_diciembre_cierre/);

    // Chat normal sin origen_consulta no inyecta contexto VE (0 ruido)
    const promptNormal = buildChatSystemPrompt({
      modo: undefined,
      contextData: { fecha_hoy: "2026-12-24" },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-24",
    });
    assert.equal(promptNormal.includes("contexto_venezolano_vigente"), false);
  });
});
