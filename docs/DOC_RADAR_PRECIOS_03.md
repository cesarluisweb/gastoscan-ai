# Documento Técnico: RADAR-03 — Integraciones Cotidianas del Radar de Precios

## 1. Resumen Ejecutivo y Alcance
`RADAR-03` conecta el **Radar de Precios** (`RADAR-01` + `RADAR-02`) con los tres flujos diarios de mayor frecuencia en la app móvil Flutter, sin migración SQLite ni fricción en la captura:

1. **Atajo desde la búsqueda en `Gastos` (`ExpenseHistoryScreen`):**
   - Cuando el usuario busca un texto (`>= 2` caracteres) en el historial, aparece una franja tocable arriba de los resultados: `Comparar "<término>" en Radar de Precios ›`.
   - Tocarla abre `PriceRadarScreen` pre-filtrado en ese término sin alterar el comportamiento normal de `ExpenseCard`.
2. **Referencia de mejor precio en `Lista de Compras` (`ShoppingListScreen`):**
   - `PriceRadarEngine.findBestMatchForShoppingItem` empareja deterministamente cada ítem pendiente de la lista con el historial del Radar (respetando overrides manuales de `RADAR-02`).
   - Debajo del ítem pendiente coincidente se muestra `Mejor: $X.XX/kg · Comercio (hace Xd)` + pastilla `Radar ›`; al tocarlo abre el detalle del producto en el Radar y al volver refresca las referencias.
3. **Tarjeta de cambios recientes en `Análisis` (`PriceRadarHighlightsCard`):**
   - Muestra hasta 3 productos con variación reciente de precio (últimos 60 días) con acceso `Ver todo ›` y toque individual por producto.
   - Respeta el **Modo Privacidad** (`hideAmounts` → `$••••`) y se oculta (`SizedBox.shrink`) cuando el usuario aún no tiene productos en el Radar.

---

## 2. Evidencia Archivo:Línea de Controles Visuales
- Franja en búsqueda de `Gastos`: `lib/ui/screens/expense_history_screen.dart:344` (`Key('expense_history_radar_shortcut')`).
- Subtítulo tocable en `Lista de Compras`: `lib/ui/screens/shopping_list_screen.dart:307` (`ValueKey('shopping_item_radar_${item.id ?? index}')`).
- Tarjeta en `Análisis`: `lib/ui/widgets/price_radar_highlights_card.dart:121` (`Key('analysis_radar_highlights_card')`) y `lib/ui/screens/analysis_screen.dart:269`.

---

## 3. Guía de Pruebas en Dispositivo Físico (*Rinde Más Dev*)
* **Artefacto a instalar:** `rindemas-dev-apk` del **build 800** (run `51232098117`, SHA `27d5859`). *(Incluye también `RADAR-02` del build 797).*

### Caso 1: Búsqueda en `Gastos` → Radar
1. Ir a **Gastos**, tocar la lupa 🔍 y escribir `harina`.
2. **Verificación:** Aparece la franja `Comparar "harina" en Radar de Precios ›` arriba de las facturas. Al tocarla abre `PriceRadarScreen` filtrado en `harina`.

### Caso 2: Referencia en `Lista de Compras`
1. Ir a **Más → Lista de Compras** y añadir `Harina Pan`.
2. **Verificación:** Debajo del ítem pendiente aparece `Mejor: $X.XX/kg · [Comercio] (hace Xd)` con pastilla `Radar ›`. Al marcar el ítem como comprado (tachado), la línea se oculta. Al tocar `Radar ›` abre el detalle de `Harina PAN`.

### Caso 3: Tarjeta en `Análisis` y Modo Privacidad
1. Ir a **Análisis** y bajar hasta el final de las tarjetas.
2. **Verificación:** Aparece la tarjeta **Radar de Precios** con los cambios recientes y `Ver todo ›`. Al activar el botón del ojo (`UX-22`), los montos se ocultan como `$••••`.

---

## 4. Estado de Validación CI
- **Commit SHA:** `27d5859`
- **Build CI:** `800` (run `51232098117`, workflow `Compilar APK Android`)
- **Estado:** `Pendiente de validación 🧪` *(esperando visto bueno de César en dispositivo físico)*
