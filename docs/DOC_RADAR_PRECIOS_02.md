# Documento Técnico: RADAR-02 — Ajuste Manual de Medida (`Medida ▾`) y Fix Pesados `/kg`

## 1. Resumen Ejecutivo y Alcance
`RADAR-02` permite ajustar manualmente la unidad o envase de productos sin medida explícita directamente dentro de `PriceRadarScreen`, sin añadir fricción al formulario de registro (`ReviewExpenseScreen`) y sin migrar SQLite ni Firestore.

### Reglas y Contratos Técnicos Implementados
1. **`Pesado por kilo (/kg)` vs. `Envase con contenido`:**
   - En `Pesado (/kg)` (`RadarMeasureOverrideMode.weighedKg`), `PriceRadarEntry.unitPriceUsd` ya representa `total / cantidad` con `cantidad` en kilos; por tanto se construye con `normalizedQuantity = 1.0` y `isWeighedPos: true` (nunca multiplica ni divide por la cantidad fraccionaria).
   - La hoja sugiere `Pesado por kilo (/kg)` cuando el producto tiene cantidades decimales y advierte explícitamente que solo aplica si la cantidad registrada ya está en kilos.
   - En `Envase con contenido` (`g`, `kg`, `ml`, `L`), se convierte a `kg` o `L` (`900 g → 0.9 kg`) y se muestra vista previa en vivo antes de guardar.
2. **Precedencia estricta (lo explícito gana):**
   - El ajuste manual por `baseKey` **solo** aplica a compras cuya descripción no tenga medida explícita (`entry.measure == null`).
   - Las compras con medida explícita (ej. `Harina PAN 1kg`) se respetan intactas; las compras ajustadas muestran la etiqueta discreta `Ajustada`.
   - `Automático (quitar ajuste)` elimina la preferencia guardada para volver al estado automático (`/ud`).
3. **Lógica en dominio y persistencia local versionada:**
   - `PriceRadarEngine.buildProductGroups` recibe `Map<String, RadarMeasureOverride> measureOverrides`.
   - `PriceRadarOverrideStore` persiste un JSON versionado en `SharedPreferences` (`radar_measure_overrides_v1`) con manejo defensivo y `debugPrint` ante errores o JSON corrupto.
   - **Trade-offs aceptados explícitamente en v1:** los ajustes viven solo en el dispositivo (`SharedPreferences`); no se incluyen en el respaldo `.zip`, no se sincronizan con el Panel Web y no se transfieren al reinstalar o cambiar de teléfono.
4. **Fix visual en productos 100% pesados:**
   - Cuando todas las entradas de un producto son pesadas (`allWeighed == true`, ya sea por prefijo POS `KG` o por ajuste `Pesado (/kg)`), `defaultSortMode` es `RadarSortMode.perUnit` y `usesNormalizedDisplay(...)` devuelve `true` incluso en `Menor precio` o `Recientes`, mostrando siempre `/kg` (nunca `/ud`).

---

## 2. Evidencia Archivo:Línea de Controles Visuales
- Botón `Medida ▾` en AppBar del detalle: `lib/ui/screens/price_radar_screen.dart:411` (`Key('price_radar_measure_btn')`).
- Superficie de la hoja inferior: `lib/ui/widgets/price_radar_measure_sheet.dart:152` (`Key('sheet_surface_radar_measure')`).
- Sugerencia por cantidades decimales: `lib/ui/widgets/price_radar_measure_sheet.dart:195` (`Key('radar_measure_fractional_hint')`).
- Opción `Pesado por kilo (/kg)`: `lib/ui/widgets/price_radar_measure_sheet.dart:219` (`Key('radar_measure_option_weighed')`).
- Opción `Envase con contenido` + campo cantidad y pills `g/kg/ml/L`: `lib/ui/widgets/price_radar_measure_sheet.dart:232` (`Key('radar_measure_option_package')`, `Key('radar_measure_qty_field')`, `Key('radar_measure_unit_*')`).
- Botones `Guardar medida` y `Automático (quitar ajuste)`: `lib/ui/widgets/price_radar_measure_sheet.dart:356` (`Key('radar_measure_save_btn')`) y `:378` (`Key('radar_measure_clear_btn')`).

---

## 3. Guía de Pruebas en Dispositivo Físico (*Rinde Más Dev*)
* **Artefacto a instalar:** `rindemas-dev-apk` del **build 802** (run `51494448214`, SHA `be4a0fd`, incluye `RADAR-02` + `RADAR-03` + fix `_unitPriceUsd` para cantidades `< 0.5` en USD y centrado vertical de chips rápidos).

### Caso 1: Producto pesado sin `KG` en el nombre (`Queso blanco`)
1. Registrar un gasto con `Queso blanco`, Cant `0.45`, Precio `$7.50` (total `$3.38`).
2. Abrir **Más → Radar de Precios → Queso blanco**.
3. Tocar **`Medida ▾`** arriba a la derecha.
4. **Verificación:** Aparece el aviso de cantidades decimales y `Pesado por kilo (/kg)` preseleccionado. Al tocar **Guardar medida**, el botón cambia a `Medida: kg ▾`, las tarjetas muestran `$7.50/kg` (no `$7.50/ud` ni `$16.67/kg`) con etiqueta `Ajustada`.

### Caso 2: Precedencia explícito > ajuste (`Harina PAN`)
1. Tener una compra `Harina PAN 1kg` (`$1.25`) y otra `Harina PAN` sin medida (`$1.20`).
2. Abrir **Radar de Precios → Harina PAN → `Medida ▾`**.
3. Elegir **Envase con contenido**, escribir `900`, tocar `g` y pulsar **Guardar medida**.
4. **Verificación:** Solo la compra sin medida pasa a `$1.33/kg` (`900 g`, etiqueta `Ajustada`); la compra `Harina PAN 1kg` sigue en `$1.25/kg` sin etiqueta `Ajustada`.
5. Reabrir `Medida: 900 g ▾` y tocar **Automático (quitar ajuste)** para verificar que revierte.

### Caso 3: Fix visual en producto 100% pesado (`KG Tomate`)
1. Abrir un producto con prefijo `KG` (o `Queso blanco` ajustado a `Pesado (/kg)`).
2. Tocar el chip **Menor precio**.
3. **Verificación:** El sufijo en `★ Mejor precio registrado` y en las filas sigue siendo `/kg` (nunca `/ud`).

---

## 4. Estado de Validación CI
- **Commit SHA:** `be4a0fd` (base `RADAR-02`: `99adf47`)
- **Build CI:** `802` (run `51494448214`, workflow `Compilar APK Android`)
- **Estado:** `Completada ✅` *(Validada por César el 26/12/2026 en dispositivo físico)*
