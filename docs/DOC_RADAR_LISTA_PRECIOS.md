# Plan Técnico: RADAR-04 — Escaneo de Listas de Precios para el Radar

- **Estado:** `Pendiente de validación 🧪` *(CI verde `53003802308`, `run #863`, SHA `69f5549`, SQLite `v23`, Worker `6864e244`, 1.134/1.134 tests Flutter OK + 54/54 tests Worker OK; incluye cola global/borradores/múltiples fotos, placeholder de voz, 2 desplegables a la izquierda sin chips de búsqueda y opción `Por unidad` en `PriceRadarMeasureSheet`)*
- **Relación con otras tareas:** Extiende `RADAR-01` / `RADAR-02` / `RADAR-03` (`PriceRadarScreen`, `PriceRadarEngine`), reutiliza chips de comercios frecuentes (`UX-15`) y el gateway IA (`rindemas-gateway`). Prepara la base de datos de observaciones para la Fase 8 (*Crowdsourcing de precios*).
- **Principio central:** Los precios de una lista son **cotizaciones observadas**, nunca gastos. No afectan presupuesto, balance, racha ni reportes de egresos.

---

## 1. Problema y Propuesta de Valor

En Venezuela, carnicerías, charcuterías, panaderías, fruterías, bodegones y farmacias muchas veces no entregan factura detallada por ítem, pero sí muestran **pizarras, habladores, listas impresas o catálogos en WhatsApp**.

Hoy el Radar de Precios solo aprende **después** de registrar una compra. `RADAR-04` permite fotografiar o importar una lista de precios y guardar hasta 40–50 precios de referencia en segundos para comparar antes de comprar.

---

## 2. Flujo de Usuario y Puntos de Entrada

### 2.1 Entrada principal (v1): Desde `PriceRadarScreen`
- Botón compacto **`Escanear lista`** en la parte superior del tablero de `PriceRadarScreen` (junto al buscador o como acción destacada en el encabezado).
- Al tocarlo, abre una hoja inferior ligera con dos opciones:
  1. **Tomar foto** (pizarra, cartel o lista impresa).
  2. **Elegir de galería** (captura de lista enviada por WhatsApp o estado de Instagram).
- Mientras la IA extrae los artículos, se muestra un indicador de progreso limpio (sin ensuciar la cola de facturas de `ScanQueueProvider`).

### 2.2 Pantalla de Revisión en Lote (`ReviewPriceListScreen`)
Una pizarra puede traer 15–30 artículos. La pantalla prioriza revisión rápida sin fatiga:
1. **Cabecera de comercio y contexto:**
   - Campo **Comercio** (obligatorio para guardar, con chips de comercios frecuentes de `UX-15` y valor sugerido por IA si aparece en el cartel).
   - Fecha de observación (por defecto **Hoy**, editable) y selector compacto de IVA: `Precios finales` (por defecto) o `Sin IVA (+16 %)` para listas mayoristas/anaquel.
2. **Lista compacta con *checkboxes*:**
   - Todos los artículos válidos vienen marcados por defecto.
   - Cada fila muestra: checkbox, nombre del producto, medida/unidad (`1 kg`, `500 g`, `1 ud`) y precio en USD equivalente (y moneda original si vino en Bs.).
   - Toque en una fila abre edición rápida inline o mini-hoja para corregir nombre, precio, moneda (`USD` / `VES`) o unidad (`kg`, `g`, `L`, `ml`, `ud`).
   - Botón `Desmarcar todo` / `Marcar todo` y contador visible (`7 seleccionados`).
3. **Barra inferior fija:**
   - Botón principal amarillo con texto negro (`AppColors.primary` + `Colors.black`): **`Guardar N precios en Radar`**.
   - Al guardar, vuelve a `PriceRadarScreen` con `SnackBar` amarillo/negro: *"N precios guardados en tu Radar."*

### 2.3 Integración visual en `PriceRadarScreen`
- **Distinción de origen:** cada entrada muestra su origen cuando es cotización mediante una pastilla neutra discreta **`Lista`** (sin marrón ni amarillo chillón), mientras las compras reales mantienen su apariencia actual.
- **Filtro de origen:** fila compacta opcional (`Todos | Compras | Listas`) cuando existan observaciones guardadas.
- **Prioridad sin ruido:** en la sección `TUS PRODUCTOS FRECUENTES` del tablero inicial, los productos provenientes solo de listas no desplazan a las compras habituales del usuario, pero sí aparecen al buscar o al filtrar por `Listas`.
- **Acción al tocar una fila de `Lista`:** como no tiene `gastoId`, abre una hoja inferior con detalles de la cotización y acciones **`Editar precio`** y **`Eliminar del Radar`**.

### 2.4 Decisión abierta para Share Intent (`UX-24`)
Hoy compartir una imagen desde WhatsApp a Rinde Más la encola en 1 toque como factura/comprobante sin preguntas. Para no frenar ese flujo rápido:
- **Recomendación v1:** mantener `Share Intent` exclusivo para comprobantes y usar `PriceRadarScreen → Escanear lista → Galería` para listas de WhatsApp.
- **Opción v2 (si César lo prefiere):** evaluar un selector ligero al compartir desde WhatsApp o un segundo destino en el menú compartir de Android (`Registrar en Radar de Precios`).

---

## 3. Arquitectura de Datos (Local-First)

### 3.1 Nueva tabla SQLite: `radar_observaciones`
> **Nota de migración:** `FIN-16` usa `v21` y `AI-09` tiene reservada `v22`. `RADAR-04` usará la siguiente versión correlativa al momento de implementarse (`v22` o `v23`). Requiere aprobación explícita de César antes de modificar el esquema.

```sql
CREATE TABLE radar_observaciones (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  uuid TEXT NOT NULL UNIQUE,
  descripcion TEXT NOT NULL,
  descripcion_norm TEXT NOT NULL,
  comercio TEXT NOT NULL,
  comercio_norm TEXT NOT NULL,
  fecha TEXT NOT NULL,              -- YYYY-MM-DD (UTC-4)
  precio_original REAL NOT NULL,    -- Monto leído/editado en moneda_original
  moneda_original TEXT NOT NULL,    -- 'USD' | 'VES'
  tasa_bcv REAL NOT NULL,           -- Tasa BCV aplicada al guardar
  precio_usd REAL NOT NULL,         -- Equivalente determinista en USD (con IVA si aplica)
  incluye_iva INTEGER NOT NULL DEFAULT 1,
  unidad_texto TEXT,                -- Ej. '1 kg', '500 g', '1 L', '1 ud'
  creado_en TEXT NOT NULL,
  eliminado_en TEXT                 -- Soft delete para consistencia futura
);

CREATE INDEX idx_radar_obs_fecha ON radar_observaciones(fecha DESC);
CREATE INDEX idx_radar_obs_comercio ON radar_observaciones(comercio_norm);
```

### 3.2 Modelos de Dominio (`PriceRadarEntry`)
Se extiende `PriceRadarEntry` en `lib/domain/radar/price_radar_models.dart` sin romper compatibilidad con las compras existentes:
- `enum RadarEntrySource { purchase, priceList }`
- `final RadarEntrySource source;` *(por defecto `RadarEntrySource.purchase`)*
- `final int? observacionId;` *(poblado cuando `source == RadarEntrySource.priceList`; `gastoId` será `0`)*

`DatabaseHelper.getPriceRadarEntries({diasVentana, referenceDate})` consultará `items_gasto` (activos) **más** `radar_observaciones` (`eliminado_en IS NULL`), ordenando ambos por fecha descendente y alimentando sin cambios mayores a `PriceRadarEngine.buildProductGroups(...)`.

### 3.3 Respaldo y Sincronización
- **v1 (Local-First puro):** incluir `radar_observaciones` en la exportación/importación `.zip` de `BACKUP-01` para no perder precios al cambiar de teléfono. Sin colecciones nuevas en Firestore en v1 (cero costo adicional en Firebase Spark).
- **Futuro (Fase 8):** la tabla ya lleva `uuid`, `comercio_norm`, `fecha` y `precio_usd`, lista para sincronización opcional o envío anónimo al *crowdsourcing* de precios.

---

## 4. Contrato IA en Cloudflare Worker (`rindemas-gateway`)

### 4.1 Regla de Oro de IA
La IA **solo extrae** texto, montos visibles, moneda aparente y unidad. **Flutter calcula** el equivalente en USD BCV, el ajuste de IVA (+16 % si el usuario marca `Sin IVA`) y la normalización por `/kg` o `/L` mediante `PriceRadarEngine`.

### 4.2 Modo dedicado `lista_precios`
- Consume 1 petición de la cuota diaria existente (`SEC-13`: 50 req/día en cuota compartida; ilimitado en BYOK).
- Usa el modelo explícito Flash-Lite configurado en el gateway (`docs/GATEWAY.md`).
- **Tope seguro:** instruir al modelo a extraer hasta **50 artículos** ordenados de arriba a abajo para mantener respuestas JSON rápidas y acotadas.
- **Respuesta JSON esperada:**
```json
{
  "comercio_sugerido": "Carnicería El Llano",
  "moneda_predominante": "USD",
  "precios_incluyen_iva": true,
  "items": [
    {
      "descripcion": "Pollo entero",
      "precio": 3.80,
      "moneda": "USD",
      "unidad": "1 kg"
    },
    {
      "descripcion": "Queso blanco duro",
      "precio": 540.00,
      "moneda": "VES",
      "unidad": "1 kg"
    }
  ]
}
```
- **Validación en cliente:** descartar ítems con `precio <= 0`, nombres vacíos o líneas no numéricas (`"Consultar"`, `"Agotado"`). Si no se detecta ningún ítem válido, mostrar mensaje claro en español sin exponer errores técnicos.

---

## 5. Casos Borde y Riesgos Mitigados

1. **Lista con precios mezclados (unos en Bs. y otros en USD):** cada ítem conserva su propia `moneda_original`, pero el usuario puede cambiarla individualmente al editar la fila.
2. **Precios en Bs. sin conexión al escanear:** la app usa la última tasa BCV cacheada localmente (con aviso discreto de la tasa aplicada).
3. **Cartel borroso o con ofertas "2 x \$5":** el usuario puede editar precio/unidad en 1 toque o desmarcar la fila dudosa antes de guardar.
4. **Limpieza de foto temporal:** tras extraer la lista, eliminar el archivo temporal de caché igual que en el flujo de OCR (`.agents/rules/ia-ocr-voz.md`). No se almacena la foto de la pizarra en galería de comprobantes.
5. **Contraste y 360 dp:** todos los textos largos truncan con `ellipsis`, los chips fluyen en `Wrap` o scroll horizontal sin `RenderFlex overflow`, y todos los botones amarillos llevan texto negro (`DESIGN.md`).

---

## 6. Plan de Pruebas (Cuando se Implemente)

- **Worker (`workers/test/`):** validación de schema `lista_precios`, saneamiento de ítems inválidos y tope de 50 artículos.
- **Dominio (`test/domain/price_radar_engine_test.dart`):** agrupación mixta `purchase` + `priceList`, cálculo de mejor precio con ambos orígenes, y preservación de `source`.
- **SQLite (`test/datasources/database_helper_price_radar_test.dart`):** migración de tabla `radar_observaciones`, inserción en lote, soft-delete y lectura combinada en `getPriceRadarEntries`.
- **Widgets (`test/screens/review_price_list_screen_test.dart` y `price_radar_price_list_flow_test.dart`):** selección/deselección de checkboxes, edición inline, validación de comercio obligatorio, filtro `Todos | Compras | Listas`, badge `Lista` y borrado de observación.

---

## 7. Evidencia Archivo:Línea de Controles Visuales

- Tarjeta `Escanear lista de precios`: `lib/ui/screens/price_radar_screen.dart:1291` (`Key('price_radar_scan_list_btn')`).
- Fila de filtros `Todos | Compras | Listas`: `lib/ui/screens/price_radar_screen.dart:1365` (`Key('price_radar_source_filter_row')`).
- Botón `Eliminar del Radar` (hoja de observación): `lib/ui/screens/price_radar_screen.dart:443` (`Key('price_radar_delete_obs_btn')`).
- Campo `Comercio` en revisión en lote: `lib/ui/screens/review_price_list_screen.dart:335` (`Key('price_list_commerce_field')`).
- Selector `+16 % IVA` en revisión en lote: `lib/ui/screens/review_price_list_screen.dart:420` (`Key('price_list_iva_extra')`).
- Botón inferior `Guardar N precios en Radar`: `lib/ui/screens/review_price_list_screen.dart:637` (`Key('price_list_save_btn')`).

---

## 8. Guía de Pruebas en Dispositivo Físico (*Rinde Más Dev*)

- **Artefacto a instalar:** `rindemas-dev-apk` del **run `#863`** (CI `53003802308`, SHA `69f5549`) · Worker `rindemas-gateway` versión `6864e244`.

### Caso 1: Escanear pizarra o catálogo desde `Radar de Precios`
1. Ir a **Más → Herramientas → Radar de Precios**.
2. Tocar la tarjeta **Escanear lista de precios** y elegir **Tomar foto** o **Elegir de galería** (ej. foto de pizarra de carnicería o imagen de lista de precios de WhatsApp).
3. **Verificación:** abre **Revisar lista de precios** (con pastilla `Sin gasto`), muestra los artículos detectados marcados, comercio sugerido/chips frecuentes y precios equivalentes en USD BCV.

### Caso 2: Edición rápida, `+16 % IVA` y guardado sin afectar presupuesto
1. Tocar cualquier artículo para ajustar nombre, precio, moneda (`USD` / `Bs.`) o unidad y pulsar **Aplicar**.
2. Probar alternar **Precio final** / **+16 % IVA** y desmarcar un artículo.
3. Escribir o elegir un comercio y pulsar **Guardar N precios en Radar**.
4. **Verificación:** regresa al Radar con `SnackBar` amarillo/negro *"N precios guardados en tu Radar"*. Ir a **Inicio** y **Gastos** para confirmar que no se creó ningún gasto ni cambió el presupuesto.

### Caso 3: Filtro `Lista` vs. `Compra` y borrado de observación
1. En **Radar de Precios**, probar los chips **Todos**, **Compras** y **Listas (N)**.
2. Entrar a un producto cargado desde lista y confirmar el badge neutro **`Lista`** y el texto **`Ver detalle ›`**.
3. Tocar la fila de lista → abre la hoja con origen *"Lista de precios (no es un gasto)"* → tocar **Eliminar del Radar** y confirmar que desaparece del Radar.
