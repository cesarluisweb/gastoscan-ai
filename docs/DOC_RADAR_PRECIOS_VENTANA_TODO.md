# Radar de Precios — Ventana `Todo` y Guardarraíl de Referencia Histórica

- **Estado:** `Completada ✅` (validada por César el 28/12/2026; CI verde: APK build `835`, run `52306049756`, SHA `7161af6` — incluye fix de botón Atrás de Android desde el detalle hacia el tablero del Radar)
- **Alcance:** App Flutter (`PriceRadarEngine`, `PriceRadarModels`, `DatabaseHelper`, `PriceRadarScreen`). Sin cambios de esquema SQLite ni en consumidores de 60 días (`PriceRadarHighlightsCard`, `ShoppingListScreen`).

## 1. Resumen del cambio
1. **Ventana `Todo` (`30 d · 60 d · Todo`):**
   - El selector del `AppBar` en `lib/ui/screens/price_radar_screen.dart` suma el chip `Todo` (`Key('price_radar_window_all')`) con ajuste compacto para `360 dp`.
   - Carga bajo demanda y caché en memoria: al abrir la pantalla solo consulta 60 días; al tocar `Todo` por primera vez consulta `diasVentana: 0` (`LIMIT 2000`, ordenado por fecha descendente) y reutiliza el resultado al alternar ventanas.
2. **Escalera de 3 pasos en `_pickBestEntry` (`lib/domain/radar/price_radar_engine.dart`):**
   - Paso 1: si hay compras `≤ 30 días`, gana la de menor precio entre `≤ 30 días`.
   - Paso 2: si no, y hay compras `≤ 60 días`, gana la de menor precio entre `≤ 60 días` (evita que una compra barata de hace 8 meses desplace una referencia válida de hace 45 días).
   - Paso 3: si todas las compras tienen `> 60 días`, `hasRecentBestPrice = false`; se muestra la compra más reciente como **Última referencia** sin medalla `★ Mejor precio` ni píldoras `▲ $X`, y el detalle abre en **Recientes**.
3. **Variación temporal (`_computeTemporalVariation`):**
   - Solo calcula variación si tanto la última compra como la anterior tienen `≤ 60 días`. Así los productos antiguos y las brechas temporales largas no contaminan `CAMBIOS RECIENTES`.
4. **Rendimiento y legibilidad:**
   - `DatabaseHelper.getPriceRadarEntries` agrupa el cálculo de IVA en un único `LEFT JOIN ... GROUP BY gasto_id` en vez de 4 subconsultas correlacionadas por fila.
   - El tablero usa `CustomScrollView` + `SliverList.builder` (virtualizado).
   - `_formatAge` muestra `Hace X meses` (`60–364 d`) y `Hace X año(s)` (`≥ 365 d`).
   - En búsqueda sin resultados en `60 d`, ofrece el botón `Buscar en todo el historial`.

## 2. Guía de pruebas en dispositivo

### Ruta de acceso
- Pestaña **Más** → tarjeta **Radar de Precios** (`lib/ui/widgets/more/more_tools_grid.dart`) → `PriceRadarScreen` (`lib/ui/screens/price_radar_screen.dart`).

### Casos a verificar
1. **AppBar a 360 dp (`lib/ui/screens/price_radar_screen.dart` · `_buildAppBar`, `_buildWindowToggle`):**
   - Verificar que `Radar de Precios` y el toggle `[30 d | 60 d | Todo]` se lean completos sin desbordamiento.
2. **Carga bajo demanda de `Todo` (`_selectWindow`):**
   - Tocar `Todo`. Debe aparecer brevemente la barra de progreso superior y cambiar el encabezado del tablero a `TODO TU HISTORIAL` (`Más recientes primero`).
   - Volver a `60 d` y regresar a `Todo`: el cambio debe ser instantáneo (caché en memoria).
3. **Producto solo con compras `> 60 d` (`_buildBoardProductCard`, `_buildDetailView`):**
   - Buscar un artículo comprado hace más de 2 meses.
   - En el tablero debe mostrar `Última: <comercio> · Hace X meses`, etiqueta gris `Ref. vieja` y sin flecha `▲/▼`.
   - Al abrir el detalle debe mostrar la tarjeta neutra **Última referencia**, el chip **Recientes** activo, la etiqueta **Más reciente** en la compra superior y **sin** medalla `★ Mejor precio` ni píldoras `▲ $X`.
4. **Rescate desde búsqueda vacía en `60 d` (`_buildEmptySearchState`):**
   - En `60 d`, escribir el nombre de un producto comprado hace > 60 días.
   - Debe aparecer el botón amarillo **Buscar en todo el historial**; al tocarlo, cambia a `Todo` y muestra el resultado.
5. **Consumidores intactos (`AnalysisScreen` y `ShoppingListScreen`):**
   - Verificar que `PriceRadarHighlightsCard` y los precios sugeridos en `Lista de compras` siguen operando sobre 60 días sin mostrar productos obsoletos.
