import { test, describe } from "node:test";
import assert from "node:assert/strict";
import {
  buildReceiptSystemPrompt,
  stripLeadingPosUnitPrefix,
} from "../src/index.js";

describe("Extracción OCR — Limpieza de prefijos POS de unidad de medida", () => {
  test("el prompt instruye omitir prefijos POS iniciales conservando medidas de presentación", () => {
    const prompt = buildReceiptSystemPrompt({ isTextMode: true });
    assert.match(prompt, /Omite prefijos de unidad de medida de caja\/POS/);
    assert.match(prompt, /"IUM: KG MANZANA \(E\)" -> "Manzana"/);
    assert.match(prompt, /"150ml"/);
  });

  test("stripLeadingPosUnitPrefix limpia patrones reales de facturas NewMarket y POS venezolanos", () => {
    assert.equal(stripLeadingPosUnitPrefix("IUM: KG MANZANA (E)"), "MANZANA (E)");
    assert.equal(stripLeadingPosUnitPrefix("|UM: KG LECHUGA CRIOLLA (E)"), "LECHUGA CRIOLLA (E)");
    assert.equal(stripLeadingPosUnitPrefix("UM: UND SALSA INGLESA IBERIA 150ML (G)"), "SALSA INGLESA IBERIA 150ML (G)");
    assert.equal(stripLeadingPosUnitPrefix("IUM: UND 1/2 CARTON DE HUEVO (E)"), "1/2 CARTON DE HUEVO (E)");
    assert.equal(stripLeadingPosUnitPrefix("IUM: UND BOLSA NEW MARKET 15KG (G)"), "BOLSA NEW MARKET 15KG (G)");
    assert.equal(stripLeadingPosUnitPrefix("KG Manzana"), "Manzana");
    assert.equal(stripLeadingPosUnitPrefix("KG. Tomate"), "Tomate");
    assert.equal(stripLeadingPosUnitPrefix("KG - Cebolla"), "Cebolla");
    assert.equal(stripLeadingPosUnitPrefix("UND Crema Dental Colgate 100ml"), "Crema Dental Colgate 100ml");
    assert.equal(stripLeadingPosUnitPrefix("UNID. Leche Entera 1L"), "Leche Entera 1L");
    assert.equal(stripLeadingPosUnitPrefix("PZA Pollo Entero"), "Pollo Entero");
    assert.equal(stripLeadingPosUnitPrefix("LT Aceite Vegetal"), "Aceite Vegetal");
  });

  test("stripLeadingPosUnitPrefix no daña nombres válidos ni medidas al final", () => {
    assert.equal(stripLeadingPosUnitPrefix("Bolsa New Market 15KG"), "Bolsa New Market 15KG");
    assert.equal(stripLeadingPosUnitPrefix("Harina PAN 1KG"), "Harina PAN 1KG");
    assert.equal(stripLeadingPosUnitPrefix("Umbrella Paraguas"), "Umbrella Paraguas");
    assert.equal(stripLeadingPosUnitPrefix("Uni-ball Lapicero"), "Uni-ball Lapicero");
    assert.equal(stripLeadingPosUnitPrefix("Unicornio Peluche"), "Unicornio Peluche");
    assert.equal(stripLeadingPosUnitPrefix("KG"), "KG");
    assert.equal(stripLeadingPosUnitPrefix("   "), "");
  });
});
