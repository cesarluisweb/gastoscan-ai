import { test, describe } from "node:test";
import assert from "node:assert/strict";
import {
  buildPriceListSystemPrompt,
  sanitizePriceListResult,
  MAX_PRICE_LIST_ITEMS,
} from "../src/index.js";

describe("RADAR-04 — Extracción de listas de precios (Worker)", () => {
  test("el prompt exige punto decimal, monedas USD/VES y tope de 50 artículos", () => {
    const prompt = buildPriceListSystemPrompt({ isTextMode: false });
    assert.match(prompt, /PUNTO \(\.\) como separador decimal/);
    assert.match(prompt, /"USD"/);
    assert.match(prompt, /"VES"/);
    assert.match(prompt, /máximo 50 productos/);
    assert.match(prompt, /sin IVA/i);
  });

  test("sanitizePriceListResult limpia prefijos POS, descarta precios inválidos y conserva monedas mixtas", () => {
    const clean = sanitizePriceListResult({
      comercio_sugerido: "  Carnicería El Llano  ",
      moneda_predominante: "USD",
      precios_incluyen_iva: false,
      items: [
        { descripcion: "KG Pollo entero", precio: 3.8, moneda: "USD", unidad: "1 kg" },
        { descripcion: "Queso blanco duro", precio: "540,50", moneda: "VES", unidad: "1 kg" },
        { descripcion: "Agotado", precio: 0, moneda: "USD", unidad: null },
        { descripcion: "   ", precio: 2.5, moneda: "USD", unidad: null },
        { descripcion: "Huevos", precio: -1, moneda: "USD", unidad: "30 ud" },
        { descripcion: "Leche completa", precio: 1.9, moneda: "OTRA", unidad: " 1 L " },
      ],
    }, { isTextMode: false });

    assert.equal(clean.comercio_sugerido, "Carnicería El Llano");
    assert.equal(clean.moneda_predominante, "USD");
    assert.equal(clean.precios_incluyen_iva, false);
    assert.equal(clean.modo_procesamiento, "vision");
    assert.equal(clean.items.length, 3);
    assert.deepEqual(clean.items[0], {
      descripcion: "Pollo entero",
      precio: 3.8,
      moneda: "USD",
      unidad: "1 kg",
    });
    assert.deepEqual(clean.items[1], {
      descripcion: "Queso blanco duro",
      precio: 540.5,
      moneda: "VES",
      unidad: "1 kg",
    });
    assert.deepEqual(clean.items[2], {
      descripcion: "Leche completa",
      precio: 1.9,
      moneda: "USD",
      unidad: "1 L",
    });
  });

  test("sanitizePriceListResult respeta el tope máximo de 50 artículos", () => {
    const many = Array.from({ length: 65 }, (_, idx) => ({
      descripcion: `Producto ${idx + 1}`,
      precio: 1.5 + idx,
      moneda: "USD",
      unidad: "1 ud",
    }));
    const clean = sanitizePriceListResult({
      moneda_predominante: "USD",
      precios_incluyen_iva: true,
      items: many,
    }, { isTextMode: true });

    assert.equal(clean.items.length, MAX_PRICE_LIST_ITEMS);
    assert.equal(clean.modo_procesamiento, "texto");
  });
});
