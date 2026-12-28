import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { buildChatSystemPrompt, buildInsightGenerationConfig } from "../src/index.js";

describe("AI-11 Etapa 0 — Prompt de /chat-analyst por modo", () => {
  test("chat normal incluye reglas de contexto temporal, proyeccion_confiable y cero ruido puntual", () => {
    const prompt = buildChatSystemPrompt({
      modo: undefined,
      contextData: {
        fecha_hoy: "2026-11-21",
        periodo_consultado: "2026-11",
        moneda_principal: "USD",
        gasto_proyectado_fin_mes: null,
        contexto_temporal: {
          proyeccion_confiable: false,
          motivo_sin_proyeccion: "inicio_de_mes"
        }
      },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-11-21"
    });

    assert.match(prompt, /REGLAS DE CONTEXTO TEMPORAL Y SEÑALES/);
    assert.match(prompt, /proyeccion_confiable/);
    assert.match(prompt, /resumen_mes_referenciado/);
    assert.match(prompt, /resumen_rango_historico/);
    assert.match(prompt, /mes_anterior_completo_usd/);
    assert.match(prompt, /comparativa_mes_anterior/);
    assert.match(prompt, /consulta puntual/);
    assert.match(prompt, /NUNCA afirmes ni recomiendes/);
    assert.match(prompt, /periodo_consultado/);
  });

  test("modo dictado_gasto NO incorpora reglas de chat ni contexto temporal (0 tokens extra)", () => {
    const prompt = buildChatSystemPrompt({
      modo: "dictado_gasto",
      contextData: { fecha_hoy: "2026-11-21", moneda_principal: "VES" },
      defaultMoneda: "VES",
      fechaReferenciaHoy: "2026-11-21"
    });

    assert.equal(prompt.includes("REGLAS DE CONTEXTO TEMPORAL Y SEÑALES"), false);
    assert.equal(prompt.includes("proyeccion_confiable"), false);
    assert.match(prompt, /registrar_gasto/);
    assert.match(prompt, /2026-11-21/);
  });

  test("modo insight_inicio conserva su contrato JSON estricto, disciplina sutil y pregunta de cierre ligada al dato", () => {
    const prompt = buildChatSystemPrompt({
      modo: "insight_inicio",
      contextData: { fecha_hoy: "2026-11-21", cantidad_compras_mes: 5 },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-11-21"
    });

    assert.equal(prompt.includes("REGLAS DE CONTEXTO TEMPORAL Y SEÑALES"), false);
    assert.match(prompt, /Disciplina sutil/);
    assert.match(prompt, /Pregunta de cierre para consultar/);
    assert.match(prompt, /preguntas genéricas de plantilla/);
    assert.match(prompt, /campo único "consejo"/);
  });

  test("fallback de fechaReferenciaHoy resuelve fecha ISO YYYY-MM-DD (UTC-4) sin lanzar ReferenceError", () => {
    const prompt = buildChatSystemPrompt({
      modo: "dictado_gasto",
      contextData: {}
    });

    assert.match(prompt, /La fecha de hoy es estrictamente "\d{4}-\d{2}-\d{2}"/);
  });

  test("modo dictado_gasto incluye regla de Otros artículos y prohíbe repartir el total general", () => {
    const prompt = buildChatSystemPrompt({
      modo: "dictado_gasto",
      contextData: { fecha_hoy: "2026-12-10", moneda_principal: "USD" },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-10"
    });

    assert.match(prompt, /Otros artículos/);
    assert.match(prompt, /y otras cosas/);
    assert.match(prompt, /precio_unitario = 0/);
    assert.match(prompt, /NUNCA repartas el total/);
  });

  test("chat normal incluye regla de Otros artículos y precio_unitario = 0 para compras con total general", () => {
    const prompt = buildChatSystemPrompt({
      modo: undefined,
      contextData: { fecha_hoy: "2026-12-10", moneda_principal: "USD" },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-10"
    });

    assert.match(prompt, /Otros artículos/);
    assert.match(prompt, /precio_unitario = 0/);
  });

  test("chat normal exige citar fechas y cantidades en diferencias_precios, honestidad de datos y reglas estrictas AI-12", () => {
    const prompt = buildChatSystemPrompt({
      modo: undefined,
      contextData: {
        fecha_hoy: "2026-12-15",
        periodo_consultado: "2026-12",
        diferencias_precios: [
          {
            tipo: "subida_mismo_comercio",
            producto: "Huevo Medio Cartón (E)",
            comercio: "Supermercado Hato Grill Lico",
            precio_reciente_usd: 2.49,
            fecha_reciente: "2026-12-10",
            cantidad_reciente: 1,
            precio_anterior_usd: 1.24,
            fecha_anterior: "2026-11-26",
            cantidad_anterior: 2,
            variacion_pct: 100
          }
        ]
      },
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-15"
    });

    assert.match(prompt, /fecha_anterior/);
    assert.match(prompt, /cantidad_anterior/);
    assert.match(prompt, /HONESTIDAD DE DATOS/);
    assert.match(prompt, /error de registro en el sistema/);
    assert.match(prompt, /REGLAS DE EDICIÓN Y BORRADO ASISTIDO \(AI-12/);
    assert.match(prompt, /proponer_edicion_gasto/);
    assert.match(prompt, /proponer_borrado_gasto/);
    assert.match(prompt, /gastos_candidatos/);
    assert.match(prompt, /gasto_ids_candidatos/);
    assert.match(prompt, /NUNCA ejecutan cambios silenciosos/);
    assert.match(prompt, /Salud es una categoría sensible y no discrecional/);
    assert.match(prompt, /habla SIEMPRE en segunda persona/);
  });

  test("AI-13: insight_inicio con menu_candidatos activa prompt v2 con razonamiento, candidato_id y schema de 450 tokens", () => {
    const contextV2 = {
      fecha_hoy: "2026-12-24",
      moneda_principal: "USD",
      menu_candidatos: [
        { id: "ant_expenses", tipo: "gastos_hormiga", cantidad_compras: 6, total_usd: 31.5 }
      ],
      ultimos_consejos: [
        { id: "price_diff_0", resumen: "Pagaste más por Café en Farmatodo" }
      ]
    };

    const prompt = buildChatSystemPrompt({
      modo: "insight_inicio",
      contextData: contextV2,
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-24"
    });

    assert.match(prompt, /CRITERIO DE ANÁLISIS/);
    assert.match(prompt, /razonamiento/);
    assert.match(prompt, /candidato_id/);
    assert.match(prompt, /Sensibilidad en Salud/);
    assert.match(prompt, /contexto_venezolano/);
    assert.match(prompt, /oferta de análisis/);
    assert.match(prompt, /segunda persona/);
    assert.match(prompt, /impacta positivamente en tu flujo mensual/);
    assert.equal(prompt.includes('campo único "consejo"'), false);

    const cfgV2 = buildInsightGenerationConfig({
      isInsightInicio: true,
      isDictadoGasto: false,
      contextData: contextV2
    });
    assert.equal(cfgV2.maxOutputTokens, 450);
    assert.deepEqual(cfgV2.responseSchema.required, ["razonamiento", "candidato_id", "consejo"]);
    assert.deepEqual(Object.keys(cfgV2.responseSchema.properties), ["razonamiento", "candidato_id", "consejo"]);
  });

  test("AI-13: insight_inicio sin menu_candidatos conserva contrato legacy v1 (APK 1.6.0) con 260 tokens y guarda de Salud", () => {
    const legacyCtx = { fecha_hoy: "2026-12-24", cantidad_compras_mes: 5 };
    const prompt = buildChatSystemPrompt({
      modo: "insight_inicio",
      contextData: legacyCtx,
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-24"
    });

    assert.match(prompt, /campo único "consejo"/);
    assert.match(prompt, /NUNCA felicites por gastar menos en Salud/);

    const cfgLegacy = buildInsightGenerationConfig({
      isInsightInicio: true,
      isDictadoGasto: false,
      contextData: legacyCtx
    });
    assert.equal(cfgLegacy.maxOutputTokens, 260);
    assert.deepEqual(cfgLegacy.responseSchema.required, ["consejo"]);
  });

  test("FIN-16: prompt de chat e insight_inicio distinguen compromisos_por_venir_mes de dinero ya gastado", () => {
    const ctx = {
      fecha_hoy: "2026-12-28",
      periodo_consultado: "2026-12",
      total_usd: 193.53,
      compromisos_por_venir_mes: {
        cantidad_pendientes: 2,
        total_por_pagar_usd: 60.0,
        items_pendientes: [{ comercio: "Internet Fibex", monto_usd: 35.0 }]
      }
    };
    const chatPrompt = buildChatSystemPrompt({
      modo: "chat",
      contextData: ctx,
      defaultMoneda: "USD",
      fechaReferenciaHoy: "2026-12-28"
    });
    assert.match(chatPrompt, /compromisos_por_venir_mes/);
    assert.match(chatPrompt, /NUNCA los confundas con dinero ya gastado/);
  });
});
