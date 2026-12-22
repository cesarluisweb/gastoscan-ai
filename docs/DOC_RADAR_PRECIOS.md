# Documento Técnico: RADAR-01 — Radar de Precios (Rinde Más)

## 1. Resumen Ejecutivo y Alcance
`RADAR-01` añade la pantalla dedicada **Radar de Precios** (`PriceRadarScreen`) en la aplicación Flutter, alimentada automáticamente desde todos los artículos válidos registrados en `items_gasto` (OCR, manual y voz) en los últimos 30–60 días, **sin migración de esquema SQLite**.

### Capacidades Implementadas
1. **Accesos directos:**
   - Nueva tarjeta horizontal **Radar de Precios** en `Más → Herramientas` (`MoreToolsGrid`).
   - Acceso contextual al tocar `_PriceComparisonLine` (`Radar ›`) dentro de `ReviewExpenseScreen`, abriendo el Radar enfocado en ese producto.
2. **Tablero inicial + Filtro rápido:**
   - Selector de ventana `30 d | 60 d` (`60 d` por defecto, priorizando los últimos 30 días para `Mejor precio registrado`).
   - Buscador rápido insensible a acentos/mayúsculas con chips de productos frecuentes.
   - Secciones `CAMBIOS RECIENTES` (variación temporal `▼` / `▲` entre última compra y anterior) y `TUS PRODUCTOS FRECUENTES`.
3. **Normalización por `kg/g/L/ml` y agrupación por nombre base:**
   - `PriceRadarEngine` extrae deterministamente medidas (`kg`, `kilo`, `g`, `gr`, `grs`, `L`, `lt`, `lts`, `ml`, `cc`, decimales `.` y `,`, multipacks como `6x355ml` y prefijos POS `KG`/`GR`).
   - Agrupa envases de distinto tamaño bajo el mismo nombre base (`Harina PAN 1kg` y `Harina PAN 500g`) y activa `Por kg`/`Por L` automáticamente cuando hay presentaciones distintas.
   - Si no hay unidad física clara, compara honestamente por `/ud` sin adivinar.
4. **Vista enfocada del producto:**
   - Tarjeta destacada `★ Mejor precio registrado` en USD (con tasa histórica y `shelfPriceTaxFactor` para normalizar IVA histórico de anaquel).
   - Doble fila de chips: orden (`Menor precio`, `Por kg`/`Por L`/`Por ud`, `Recientes`) + filtro dinámico por comercio (`Todos` + comercios).
   - Lista histórica con badge `Mejor precio`, diferencia `▲ $X.XX` contra el mejor precio, antigüedad `Hace X días` (`· Ref.` si > 30 días) y toque para abrir el gasto original en `ReviewExpenseScreen`.
5. **Filtros de ruido deterministas:**
   - Excluye gastos con `eliminado_en IS NOT NULL`, líneas fiscales (`IVA`/`IGTF`), descuentos, servicios/propinas, líneas resumen, `"Otros artículos"` y artículos con precio `<= 0`.

---

## 2. Arquitectura y Archivos
- **Dominio:**
  - `lib/domain/radar/price_radar_models.dart`: `RadarUnitKind`, `RadarSortMode`, `ParsedPackageMeasure`, `PriceRadarEntry`, `PriceRadarVariation`, `PriceRadarProductGroup`.
  - `lib/domain/radar/price_radar_engine.dart`: `PriceRadarEngine` (extracción de medidas, clave base, agrupación, mejor precio 0–30d / 31–60d, variación temporal y ordenamientos).
- **Datos:**
  - `lib/data/datasources/local/database_helper.dart`: `getPriceRadarEntries({diasVentana, referenceDate})` y `getGastoById(int gastoId)`.
- **Interfaz:**
  - `lib/ui/screens/price_radar_screen.dart`: `PriceRadarScreen` (tablero + vista enfocada + apertura de gasto original).
  - `lib/ui/widgets/more/more_tools_grid.dart`: tarjeta `more_menu_price_radar`.
  - `lib/ui/screens/more_screen.dart`: `MoreSubView.priceRadar` y `openPriceRadar()`.
  - `lib/ui/screens/review_expense_screen.dart`: `_PriceComparisonLine` tocable con badge `Radar ›`.
- **Pruebas:**
  - `test/domain/price_radar_engine_test.dart`
  - `test/datasources/database_helper_price_radar_test.dart`
  - `test/screens/price_radar_screen_test.dart`

---

## 3. Evidencia Archivo:Línea de Controles Visuales
- Tarjeta en `Más → Herramientas`: `lib/ui/widgets/more/more_tools_grid.dart:107` (`Key('more_menu_price_radar')`).
- Selector de ventana `30 d | 60 d`: `lib/ui/screens/price_radar_screen.dart:331` (`Key('price_radar_window_toggle')`).
- Campo de búsqueda rápida: `lib/ui/screens/price_radar_screen.dart:476` (`Key('price_radar_search_field')`).
- Tarjeta `Mejor precio registrado`: `lib/ui/screens/price_radar_screen.dart:863` (`Key('price_radar_best_price_card')`).
- Fila de chips de orden: `lib/ui/screens/price_radar_screen.dart:992` (`Key('price_radar_sort_chips_row')`).
- Fila de chips de comercio: `lib/ui/screens/price_radar_screen.dart:1024` (`Key('price_radar_commerce_chips_row')`).
- Línea tocable en `ReviewExpenseScreen`: `lib/ui/screens/review_expense_screen.dart:5296` (`ValueKey('price_comparison_tap_$clientKey')`).

---

## 4. Guía de Pruebas en Dispositivo Físico (*Rinde Más Dev*)
* **Artefacto a instalar:** `rindemas-dev-apk` del **build 788** (run `51134973465`, SHA `3c81df6`).

### Caso 1: Acceso desde `Más → Herramientas` y tablero inicial
1. Abrir *Rinde Más Dev* e ir a la pestaña **Más**.
2. En **HERRAMIENTAS**, tocar la tarjeta **Radar de Precios**.
3. **Verificación:** Abre `Radar de Precios` con `60 d` activo, campo de consulta y secciones `CAMBIOS RECIENTES` y `TUS PRODUCTOS FRECUENTES`.

### Caso 2: Agrupación de envases distintos y normalización por `kg`
1. Registrar dos compras recientes (últimos 15 días):
   - Compra A (Automercado Plaza): `Harina PAN 1kg`, Cant `1`, Precio `$1.25`.
   - Compra B (Farmatodo): `Harina PAN 500g`, Cant `1`, Precio `$0.85` (`$1.70/kg`).
2. Abrir **Radar de Precios** y tocar **Harina PAN**.
3. **Verificación:**
   - El chip `Por kg` queda seleccionado por defecto.
   - `★ Mejor precio registrado` muestra **Automercado Plaza** a `$1.25/kg`.
   - La fila de Farmatodo muestra `$1.70/kg`, subtítulo `$0.85 / envase` y pastilla roja `▲ $0.45/kg`.

### Caso 3: Ventana `30 d` vs `60 d` y filtro por comercio
1. En el detalle de un producto con compras en 2 comercios, tocar el chip de un comercio en la segunda fila.
2. **Verificación:** La lista filtra solo compras de ese comercio; al tocar `Todos` vuelven todas.
3. Alternar `30 d` y `60 d` en la esquina superior derecha y verificar que compras entre 31 y 60 días se ocultan en `30 d` y reaparecen en `60 d`.

### Caso 4: Tocar una fila abre el gasto original y acceso desde `ReviewExpenseScreen`
1. Tocar cualquier compra en el detalle del Radar.
2. **Verificación:** Abre `ReviewExpenseScreen` (Editar gasto) con ese ticket completo.
3. En `ReviewExpenseScreen`, cuando aparezca una línea de comparación de precio bajo un artículo, tocarla (`Radar ›`).
4. **Verificación:** Abre el Radar directamente en el detalle de ese producto.

---

## 5. Estado de Validación CI
- **Commit SHA:** `3c81df6` (implementación principal en `c41f348`)
- **Build CI:** `788` (run `51134973465`, workflow `Compilar APK Android`)
- **Estado:** `Pendiente de validación 🧪` *(esperando visto bueno de César en dispositivo físico)*
