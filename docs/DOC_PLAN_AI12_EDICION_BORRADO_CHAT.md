# Plan Técnico: AI-12 — Edición y Borrado Asistido desde el Asistente IA

**Estado:** Completada ✅ (Validada por César el 22/12/2026; CI verde: build `792`, run `51137709825`, SHA `5c58800`; Worker `adb5ee65-5d1a-444c-aa5f-8743dfa00890` en vivo; Panel Web HTTP 200)  
**Alcance:** Cloudflare Worker (`workers/src/index.js`) + App Móvil Flutter (`lib/`) + Panel Web (`landing/src/`)  
**Clasificación:** Tarea crítica (dinero, integridad fiscal AI-06, SQLite/Firestore y sincronización).

---

## 1. Objetivo y Principios de Seguridad Financiera

Permitir que el usuario edite o elimine gastos existentes desde el Asistente IA en 1 sola llamada a Gemini, manteniendo seguridad financiera estricta:

1. **Nunca silencioso:** Ninguna función de edición o borrado modifica SQLite ni Firestore al recibir la respuesta de Gemini. Todo cambio pasa por una **tarjeta interactiva de confirmación** en el chat.
2. **IA interpreta; código determinista resuelve y calcula:** El cliente pre-resuelve candidatos por `gasto_id` (`uuid`), valida complejidad fiscal, recalcula equivalentes RM-03 y verifica estado obsoleto antes de escribir.
3. **1 gasto por confirmación:** Si hay ambigüedad (2+ coincidencias), el chat muestra una tarjeta selectora compacta para elegir el gasto sin consumir otra llamada a Gemini.
4. **Reversible:** Toda edición o borrado confirmado bloquea la tarjeta en estado resuelto y muestra un `SnackBar` con **Deshacer**.

---

## 2. Matriz de Capacidades (Edición Directa vs. Derivación)

| Operación solicitada | Condición del gasto | Comportamiento |
|---|---|---|
| Editar `comercio` o `fecha` | Cualquier gasto | **Edición directa en tarjeta.** Conserva `tasaCambio`, `tasaUsdt` y `tasaEur` guardadas. |
| Editar `categoria` | Gasto sin ítems o con ítems de **una sola categoría** | **Edición directa en tarjeta.** Actualiza cabecera e ítems juntos para paridad con `Distribución de Gastos`. |
| Editar `categoria` | Gasto con ítems de **categorías mixtas** | **Derivación a `ReviewExpenseScreen` / `#modal-expense`.** Evita sobrescribir categorías por producto. |
| Editar `monto` (misma moneda) | Gasto simple: ≤ 1 ítem, sin IVA (`isTaxItem` falso, sin alícuota/subtotal fiscal) | **Edición directa en tarjeta.** Conserva tasas históricas y recalcula `totalOriginal`, `totalUsd`, `totalUsdt`, `totalEur` determinísticamente (RM-03). |
| Editar `monto` | Gasto con > 1 ítem o con IVA desglosado | **Derivación a `ReviewExpenseScreen` / `#modal-expense`.** Protege precios por artículo y cuadre fiscal AI-06. |
| Cambiar `moneda`, `tasa` o `metodo_liquidacion` | Cualquier gasto | **Derivación a `ReviewExpenseScreen` / `#modal-expense`.** |
| Eliminar gasto | Cualquier gasto | **Confirmación en tarjeta** con botón rojo **Eliminar**. Ejecuta soft-delete + sync y preserva foto local por si hay Deshacer. |

---

## 3. Arquitectura por Capas

```mermaid
flowchart LR
  U[Mensaje usuario] --> S[ChatSignalSelector]
  S -->|Intención editar/borrar| R[ChatExpenseCandidateResolver]
  R -->|SQLite / Estado Web: mes actual + mes citado o 60d| C[gastos_candidatos max 10]
  C --> W[Worker /chat-analyst]
  W -->|functionCall| H{Resolver determinista}
  H -->|2+ ambiguos| Sel[Tarjeta Selector]
  Sel -->|Usuario elige| Conf
  H -->|Complejo| Der[Tarjeta Derivación -> Abrir gasto]
  H -->|Simple o Borrado| Conf[Tarjeta Confirmación]
  Conf -->|Aplicar / Eliminar| V{Validar actualizadoEn}
  V -->|Obsoleto| Stale[Aviso + Abrir gasto]
  V -->|Vigente| DB[(SQLite + Sync / Firestore)]
  DB --> Undo[SnackBar con Deshacer]
```

### 3.1 Pre-resolución local de candidatos (1 sola llamada a Gemini)
- **`ChatSignalSelector` (`lib/services/chat_signal_selector.dart` y `landing/src/lib/ai-assistant.js`):**
  - Nuevo flag `includeExpenseCandidates` cuando el mensaje contiene intención de editar/corregir/cambiar/mover/borrar/eliminar un gasto existente (excluyendo frases de lista de compras).
- **`ChatExpenseCandidateResolver` (nuevo servicio puro en Dart + función homóloga en `ai-assistant.js`):**
  - Carga gastos del mes seleccionado + mes referenciado (si se mencionó uno) o los últimos 60 días en SQLite (`DatabaseHelper.getGastosByDateRange` o consultas por mes).
  - Filtra y ordena por relevancia (coincidencia de comercio normalizado, producto, fecha o monto mencionado; desempate por fecha descendente) y toma **máximo 10 candidatos**.
  - Cada candidato inyectado en `contextData['gastos_candidatos']` incluye únicamente campos compactos:
    - `gasto_id` (`uuid`)
    - `fecha` (`YYYY-MM-DD`)
    - `comercio` (nombre canónico)
    - `categoria`
    - `moneda`
    - `monto_original`
    - `total_usd`
    - `cantidad_items`
    - `tiene_iva` (`bool`)
    - `categorias_mixtas` (`bool`)
    - `resumen_items` (hasta 3 descripciones cortas sin impuestos)

### 3.2 Contrato del Cloudflare Worker (`workers/src/index.js`)
Añadir 2 nuevas `functionDeclarations` en `/chat-analyst` (solo en chat normal, **no** en `dictado_gasto` ni `insight_inicio`):

1. **`proponer_edicion_gasto`**
   - `gasto_id` (`string`, opcional si hay ambigüedad): `gasto_id` exacto de `gastos_candidatos`.
   - `gasto_ids_candidatos` (`array<string>`, opcional): lista de 2 a 5 `gasto_id` cuando el mensaje sea ambiguo.
   - `nuevo_comercio` (`string`, opcional)
   - `nueva_fecha` (`string` `YYYY-MM-DD`, opcional)
   - `nueva_categoria` (`string`, opcional, una de las 10 oficiales)
   - `nuevo_monto` (`number`, opcional)
   - `nueva_moneda` (`string`, opcional — fuerza derivación)
   - `requiere_revision_completa` (`boolean`, opcional)
   - `motivo_usuario` (`string`, opcional): resumen corto de 1 línea.

2. **`proponer_borrado_gasto`**
   - `gasto_id` (`string`, opcional si hay ambigüedad)
   - `gasto_ids_candidatos` (`array<string>`, opcional): 2 a 5 `gasto_id` si hay ambigüedad.
   - `motivo_usuario` (`string`, opcional)

**Reglas en el prompt del Worker:**
- Prohibido inventar `gasto_id`; usar exclusivamente IDs presentes en `gastos_candidatos`.
- Si ningún candidato coincide, responder en texto explicando que no encontró ese gasto en el período revisado.
- Si hay ambigüedad real entre varios candidatos, enviar `gasto_ids_candidatos` (2–5) sin adivinar.
- Nunca afirmar en texto que el gasto "ya fue editado" o "ya fue eliminado"; siempre hablar en propuesta.

### 3.3 Validador y ejecutor determinista en Cliente (Flutter + Web)
- **Evaluación de complejidad (determinista en cliente, independiente de lo que diga la IA):**
  - `esComplejoParaEdicionDirecta(gasto, propuesta)` retorna `true` si:
    - Cambia `moneda` o pide cambiar `tasa`.
    - Cambia `monto` y (`gasto.items.length > 1` o `tieneIvaDesglosado(gasto)`).
    - Cambia `categoria` y `tieneCategoriasMixtas(gasto)`.
    - No se especificó ningún campo modificable válido (ej. pidió editar un ítem individual de una factura larga).
- **Recálculo monetario al editar `monto` (misma moneda, gasto simple):**
  - Conserva `tasaCambio`, `tasaUsdt`, `tasaEur`, `fuenteTasaCambio`, `fechaTasaCambio`.
  - Recalcula `totalOriginal`, `totalUsd`, `totalUsdt`, `totalEur` con la misma matemática RM-03 de `ExpenseTuple` / `expense-money.js` y actualiza el ítem único (`precioUnitario` y `total` coherentes con `cantidad`).
- **Guarda de tarjeta obsoleta (*stale check*):**
  - La propuesta guarda `expectedActualizadoEn` (o `creadoEn` si `actualizadoEn` es nulo) del gasto al momento de crear la tarjeta.
  - Al pulsar `Aplicar` o `Eliminar`, vuelve a leer el gasto actual por `uuid`:
    - Si fue eliminado o su `actualizadoEn` cambió, cancela la escritura y marca la tarjeta como `staleBlocked` con botón `Abrir gasto` (si aún existe).
- **Deshacer (Undo):**
  - **Edición:** guarda copia `beforeGasto` + `beforeItems`; al tocar `Deshacer`, llama a `actualizarGasto(beforeGasto, beforeItems)` y reactiva el estado visual.
  - **Borrado:** guarda `deletedGasto`; al tocar `Deshacer`, restaura el registro (revirtiendo `eliminadoEn = null`, `synced = 0`, disparando sync y recargando mes).

### 3.4 UI de Tarjetas Interactivas
- Nuevo widget reutilizable `lib/ui/widgets/chat_expense_action_card.dart` (y su equivalente HTML/JS en `landing/src/pages/panel.astro` + `landing/src/lib/ai-assistant.js`).
- Estados soportados en `ChatProvider` (en el mapa del mensaje):
  - `pending`: muestra botones activos (`Aplicar`/`Eliminar`, `Abrir gasto`, `Cancelar`).
  - `selecting`: muestra hasta 5 candidatos tocables; al tocar uno, transiciona a `pending` para ese gasto exacto (evaluando complejidad al vuelo).
  - `applied` / `deleted` / `cancelled` / `staleBlocked`: tarjeta bloqueada con badge de estado.
- `ChatProvider.buildApiHistory`: incluye un resumen textual corto del resultado de la tarjeta (sin volcar objetos Dart) para que Gemini mantenga coherencia en turnos posteriores.

---

## 4. Archivos a Crear / Modificar

| Capa | Archivo | Cambio |
|---|---|---|
| **Worker** | `workers/src/index.js` | Declaraciones `proponer_edicion_gasto` y `proponer_borrado_gasto` + reglas de prompt. |
| **Worker Tests** | `workers/test/chat_analyst_prompt.test.js` (o test existente) | Pruebas de declaraciones y reglas de prompt AI-12. |
| **Flutter Servicios** | `lib/services/chat_signal_selector.dart` | Detección `includeExpenseCandidates`. |
| **Flutter Servicios** | `lib/services/chat_expense_action_service.dart` *(nuevo)* | Búsqueda de candidatos, evaluación de complejidad, recálculo RM-03, aplicación segura con *stale check* y Undo. |
| **Flutter Contexto** | `lib/services/chat_context_builder.dart` | Inyección opcional de `gastos_candidatos`. |
| **Flutter Provider** | `lib/providers/chat_provider.dart` | Actualización in-place del estado de mensajes con tarjeta (`updateMessageAt`). |
| **Flutter UI** | `lib/ui/widgets/chat_expense_action_card.dart` *(nuevo)* | Tarjetas de edición, borrado, derivación, selector y obsoleta (1:1 con maqueta HTML). |
| **Flutter UI** | `lib/ui/screens/chat_screen.dart` | Integración de pre-resolución, manejo de `functionCall`, `SnackBar` con Undo y navegación a `ReviewExpenseScreen`. |
| **Flutter Tests** | `test/unit/chat_expense_action_service_test.dart`, `test/widget/chat_screen_test.dart` | Cobertura unitaria (complejidad, RM-03, stale check, undo) y widget tests de todos los estados. |
| **Panel Web** | `landing/src/lib/ai-assistant.js`, `landing/src/pages/panel.astro` | Paridad completa: candidatos, evaluación de complejidad, tarjetas interactivas, stale check, soft-delete/edit en Firestore y Deshacer. |
| **Web Tests** | `landing/test/ai-assistant.test.mjs` | Pruebas unitarias de paridad web para AI-12. |

---

## 5. Guía de Pruebas en Dispositivo y Panel Web (Build `792` · SHA `5c58800`)

**Ruta en App móvil:** pestaña **Asistente IA** (`lib/ui/screens/chat_screen.dart:1441-1508` y `lib/ui/widgets/chat_expense_action_card.dart:1-460`).  
**Ruta en Panel Web:** `https://rindemas.cesarluis.com/panel` → botón **Asistente IA** (`landing/src/pages/panel.astro:4868-5240`).

| # | Prueba | Acción esperada |
|---|---|---|
| 1 | **Edición directa (gasto simple 1 ítem, sin IVA):** escribe *"Cambia el gasto de [comercio] a \$X y pásalo a Salud"* | Aparece tarjeta con badge amarillo `Confirmar edición` (sin marrón), diff Antes → Después y botones `Aplicar`, `Abrir gasto`, `Cancelar`. Al tocar `Aplicar`, actualiza SQLite/Firestore conservando tasa histórica y muestra `SnackBar` con **Deshacer**. |
| 2 | **Deshacer edición:** toca **Deshacer** en el `SnackBar` tras la prueba 1 | Revierte monto/categoría al valor anterior y reactiva la tarjeta. |
| 3 | **Borrado asistido + Deshacer:** escribe *"Borra el gasto de [comercio] de hoy"* | Aparece tarjeta con badge rojo `Confirmar eliminación` y botón rojo `Eliminar`. Nunca borra sin tocar `Eliminar`. Al confirmar, ejecuta soft-delete y ofrece **Deshacer** para restaurarlo. |
| 4 | **Ambigüedad:** escribe *"Borra el gasto de [comercio repetido]"* | Muestra tarjeta `Elige un gasto` con 2–5 coincidencias; al tocar una fila, pasa directo a la tarjeta de confirmación sin otra llamada a Gemini. |
| 5 | **Derivación compleja:** pide cambiar el monto de una factura con múltiples ítems o IVA desglosado | Muestra tarjeta `Requiere revisión completa` **sin botón `Aplicar`**; al tocar `Abrir gasto` abre `ReviewExpenseScreen` (App) o `#modal-expense` (Panel Web) con los datos cargados. |
| 6 | **Tarjeta obsoleta:** genera una tarjeta de edición en el chat, ve a **Gastos** y edita ese mismo gasto, regresa al chat y toca `Aplicar` | Bloquea la escritura, muestra `Gasto desactualizado` y ofrece `Abrir gasto`. |
