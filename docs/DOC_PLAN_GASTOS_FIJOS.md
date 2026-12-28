# Especificación Técnica y Plan de Implementación: Gastos Fijos y Compromisos (`FIN-16`)

> **Estado:** `Completada ✅` — Validada por César el 28/12/2026 (APK build `843` `cf71be1`, Web build `74` `4a02c87`, Reglas build `39` / prod `52330294670`, Worker `16d43ff4`).

Este documento define la arquitectura, el modelo de datos, las reglas financieras y el diseño visual de **Gastos Fijos / Recurrentes (`FIN-16`)** en **Rinde Más**, sentando una base reutilizable y sin conflictos para **Cashea y Compras en Cuotas (`FIN-15`)**.

---

## 1. Decisiones Arquitectónicas y de Producto

| # | Área | Definición oficial |
|---|---|---|
| 1 | **Aislamiento de `gastos`** | La tabla `gastos` guarda exclusivamente dinero **ya pagado**. Los gastos fijos viven en `gastos_fijos` y `gastos_fijos_ocurrencias`. Al confirmar un pago se crea el gasto real y se marca `PAGADO` en una sola transacción SQLite. |
| 2 | **Puente con Cashea (`FIN-15`)** | El motor común `CompromisosMes` (`lib/domain/commitments/`) expone una lista uniforme `CompromisoPendiente` con `origen`, `permiteOmitir` y `subtituloOrigen`. Cashea se conectará luego sin tocar la tabla `gastos` ni rehacer UI o notificaciones (ver [DOC_PLAN_CASHEA.md](./DOC_PLAN_CASHEA.md)). |
| 3 | **Modelo B en Presupuesto** | Fórmula única sin interruptor en Ajustes: `Disponible = max(0, Presupuesto − Ahorro − Gastado − Por pagar)`. Aplicado desde **Corte 1** en `SummaryCard`, `AnalysisScreen`, `SavingsHealthCalculator` y el saldo libre local de `AiInsightCard`. `CategoryChart` mide solo gasto ejecutado. Meses pasados no se alteran. |
| 4 | **Recurrencia y vencidos** | Motor genérico con ocurrencias **calculadas al vuelo** (clave `plantillaUuid_YYYY-MM-DD`). UI v1 con **Mensual** (día `1..31`, ajustado al último día en meses cortos) y **Semanal** (día `1..7`). `Cada 14 días` listo en motor para Cashea; `Diaria` fuera (se atiende con presupuesto de categoría). Nunca retroactivo antes de `fecha_inicio`. Arrastre de vencidos limitado al mes calendario inmediato anterior (máx. 5 en semanal), sumado en `Por pagar` del mes actual. |
| 5 | **Registro en 2 toques (`ReviewExpenseScreen`)** | Al tocar **`Registrar`** (nunca `"Pagar"`, para evitar connotación bancaria) se abre `ReviewExpenseScreen` prellenada con los datos de la plantilla y tasas de hoy, manteniendo habilitadas las 4 monedas (`USD`, `VES`, `USDT`, `EUR`), métodos de liquidación, Bs. editables, fechas pasadas/offline y **`Adjuntar comprobante`** (`ReceiptPhotoRegistry`). Cero código monetario duplicado y reutilizable 100 % por Cashea. |
| 6 | **Campo único y Radar limpio** | Un solo campo **`Nombre o comercio`** (`comercio` en `gastos_fijos`) que pasa directo a `gasto.comercio` con `items: []`, evitando fricción y sin contaminar el Radar de Precios (`PriceRadarEngine`). |
| 7 | **Despliegue en 2 Cortes** | **Corte 1:** App móvil + SQLite `v21` + Firestore + `firestore.rules` + respaldo `.zip` (`BACKUP-01`) + Notificaciones locales. **Corte 2:** Paridad Panel Web (`panel.astro`) + inyección en Asistente IA / Worker (`ChatContextBuilder` + `insight_inicio`). |
| 8 | **Notificaciones locales** | Canal compartido `Recordatorios de pagos`. Programa solo la **próxima ocurrencia** a las 9:00 AM hora local real (24 h antes + mismo día en mensuales; solo mismo día en semanales). Switch global en Ajustes + toggle por plantilla. |

---

## 2. Arquitectura Compartida (`CompromisosMes`)

```mermaid
flowchart TD
    GF["gastos_fijos + gastos_fijos_ocurrencias (FIN-16)"] --> CM["CompromisosMes (domain/commitments/)"]
    CA["planes_cuotas + cuotas (FIN-15 Cashea, futuro)"] -.-> CM
    CM -->|Proyección vía buildNewExpenseTuple| SC["SummaryCard (leyenda plana 1 línea) + AnalysisScreen + AiInsightCard"]
    CM -->|Solo vencidos / Hoy / Mañana| BN["Banner superior estilo Factura lista (Inicio)"]
    CM --> PC["CommitmentsScreen (Ocurrencias + Plantillas)"]
    CM --> NS["NotificationService (Canal Recordatorios de pagos)"]
    CM --> AI["ChatContextBuilder + Worker (Corte 2)"]
    PC -->|Botón Registrar| HQ["ReviewExpenseScreen prellenada (4 monedas + tasas + comprobante)"]
    HQ -->|Transacción SQLite atómica + gasto_uuid determinista| G["Tabla gastos (solo dinero ya pagado)"]
    HQ -->|Upsert PAGADO + gasto_uuid| GF
```

---

## 3. Reglas Monetarias y Matemáticas

1. **Matriz válida `(moneda, metodo_liquidacion)` (alineada con `lib/domain/monetary/expense_tuple.dart`):**
   - `USD`: `DIVISA`, `BS_BCV`, `BS_USDT`.
   - `VES`: solo `DIVISA` (`VES_DIRECTO`). Bloqueados `BS_BCV` y `BS_USDT`.
   - `USDT`: `DIVISA`, `BS_USDT` (`BS_BCV` permanece bloqueado hasta implementar `FIN-14`).
   - `EUR`: `DIVISA`, `BS_BCV` (`BS_USDT` bloqueado por invariante EUR).
   - Se valida en UI, dominio y `firestore.rules`.
2. **Proyección exacta sin saltos al pagar (`buildNewExpenseTuple`):**
   - Cada compromiso pendiente se proyecta a los 4 lentes (`USD`, `VES`, `USDT`, `EUR`) ejecutando la misma lógica determinista de `buildNewExpenseTuple` según su `(moneda, metodo_liquidacion)` y las tasas vigentes del día.
   - Así, un gasto fijo de `$300 USD (BS_BCV)` visualizado bajo el lente `USDT P2P` descuenta exactamente `(300 × tasaBcv) / tasaUsdt` mientras está pendiente y mantiene constante el `Disponible` al pasar a `PAGADO`.
3. **Atajo `Hacer fijo` en `ExpenseCard` con gastos indexados:**
   - Reutiliza el detector de indexación de `UX-21` en orden estricto `EUR → USDT → USD` (`.agents/rules/dinero-datos.md` §1) para reconstruir la moneda original y el método de liquidación real, evitando convertir un gasto indexado a USD en bolívares fijos.
4. **Reutilización de `ReviewExpenseScreen` (incluyendo fecha pasada y modo offline):**
   - Al tocar **`Registrar`**, se abre `ReviewExpenseScreen` prellenada con comercio, categoría, monto, moneda pactada y método de liquidación a tasas vigentes de hoy, con selector libre entre las 4 monedas (`USD`, `VES`, `USDT`, `EUR`), carga de tasa histórica (`ExchangeRateService.getRateForDate`), ajuste offline y `Adjuntar comprobante`.
   - El guardado invoca `DatabaseHelper.pagarCompromiso` de forma atómica en SQLite.

---

## 4. Esquema de Datos (SQLite `v21`, Firestore y `.zip`)

### 4.1. SQLite `v21` (`lib/data/datasources/local/database_helper.dart`)

**Tabla `gastos_fijos`:**

| Columna | Tipo | Regla |
|---|---|---|
| `uuid` | `TEXT PRIMARY KEY` | UUID v4 estable para sincronización y `.zip`. |
| `comercio` | `TEXT NOT NULL` | Campo único `Nombre o comercio` (≤ 120 chars). |
| `categoria` | `TEXT NOT NULL` | Categoría canónica de `AppConstants.categorias`. |
| `moneda` | `TEXT NOT NULL` | `'USD'`, `'VES'`, `'USDT'` o `'EUR'`. |
| `metodo_liquidacion` | `TEXT NOT NULL` | Según matriz §3.1 (`'DIVISA'`, `'BS_BCV'`, `'BS_USDT'`). |
| `monto_estimado` | `INTEGER NOT NULL` | Centavos enteros (`> 0`). |
| `frecuencia` | `TEXT NOT NULL` | `'MENSUAL'` o `'SEMANAL'`. |
| `dia_mes` | `INTEGER NULL` | `1..31` si `frecuencia == 'MENSUAL'`. |
| `dia_semana` | `INTEGER NULL` | `1..7` (lun–dom ISO) si `frecuencia == 'SEMANAL'`. |
| `fecha_inicio` | `TEXT NOT NULL` | `YYYY-MM-DD`; primera ocurrencia `>= fecha_inicio`. |
| `vigente_desde` | `TEXT NOT NULL` | `YYYY-MM-DD`; avanza a `hoy` al editar `frecuencia`/`dia_mes`/`dia_semana` para no fabricar vencidos retroactivos. |
| `recordatorio_activo` | `INTEGER NOT NULL DEFAULT 1` | `1` activo, `0` silenciado. |
| `activo` | `INTEGER NOT NULL DEFAULT 1` | `1` activa, `0` pausada. |
| `creado_en` | `TEXT NOT NULL` | ISO-8601. |
| `actualizado_en` | `TEXT NOT NULL` | ISO-8601. |
| `eliminado_en` | `TEXT NULL` | Soft-delete para sincronización. |
| `synced` | `INTEGER NOT NULL DEFAULT 0` | `0` pendiente, `1` sincronizado. |

**Tabla `gastos_fijos_ocurrencias`:**

| Columna | Tipo | Regla |
|---|---|---|
| `clave` | `TEXT PRIMARY KEY` | `${plantilla_uuid}_${fecha_programada}`. |
| `plantilla_uuid` | `TEXT NOT NULL` | FK lógica a `gastos_fijos.uuid`. |
| `fecha_programada` | `TEXT NOT NULL` | `YYYY-MM-DD`. |
| `estado` | `TEXT NOT NULL` | `'PAGADO'` u `'OMITIDO'`. Ausencia de fila activa = pendiente. |
| `gasto_uuid` | `TEXT NULL` | UUID del `GastoModel` creado al pagar. |
| `creado_en` | `TEXT NOT NULL` | ISO-8601. |
| `actualizado_en` | `TEXT NOT NULL` | ISO-8601. |
| `eliminado_en` | `TEXT NULL` | Soft-delete (marca reversión a `PENDIENTE`). |
| `synced` | `INTEGER NOT NULL DEFAULT 0` | `0` pendiente, `1` sincronizado. |

**Índices:** `idx_gastos_fijos_synced`, `idx_gfo_synced`, `idx_gfo_gasto_uuid`, `idx_gfo_plantilla_fecha`.

### 4.2. Reglas de Ciclo de Vida e Integridad
1. **Pago atómico y anti-duplicado offline:** `pagarCompromiso` ejecuta en una sola `db.transaction` el `insert` en `gastos` (`items: []`) y el `upsert` en `gastos_fijos_ocurrencias`. En el primer pago de una ocurrencia se deriva un `gasto_uuid` determinista (`gfo_<hash_clave>`) para que pagos offline concurrentes en dos teléfonos converjan al mismo documento de Firestore sin duplicar gastos. Si la ocurrencia fue revertida antes y se vuelve a pagar, genera un UUID nuevo.
2. **Reversión a `PENDIENTE` por las 4 rutas de borrado:**
   - Hook transaccional dentro de `DatabaseHelper.deleteGasto`.
   - Reconciliación defensiva al cargar compromisos y al cerrar cada pull de `SyncService`, borrados por lote o fusión `.zip`: toda ocurrencia `PAGADO` cuyo `gasto_uuid` esté eliminado (`eliminado_en IS NOT NULL`) o ausente en `gastos` se revierte automáticamente a `PENDIENTE`.
3. **Anti-doble-cobro al editar `dia_mes`:** En plantillas `MENSUAL`, si ya existe una ocurrencia activa (`PAGADO` u `OMITIDO`) para esa `plantilla_uuid` en el mismo `YYYY-MM`, el mes queda cubierto y el cambio de día aplica a partir del mes siguiente (`vigente_desde`).
4. **Sesión y borrado de cuenta:** Incluir ambas tablas en `_ejecutarReemplazoAtomico`, `limpiarDatosLocales` y `eliminarCuentaYDatos` (purga Firestore paginada `< 500` ops por `WriteBatch`), y cancelar las notificaciones locales de compromisos al cerrar sesión o borrar cuenta.

### 4.3. Firestore, `firestore.rules` y Respaldo `.zip` (`BACKUP-01`)
- Colecciones exactas bajo el usuario:
  - `/users/{uid}/gastos_fijos/{plantillaUuid}`
  - `/users/{uid}/gastos_fijos_ocurrencias/{clave}`
- Validaciones en `firestore.rules`: `hasOnly(...)`, `monto_estimado > 0 && monto_estimado <= 100000000000`, matriz `(moneda, metodo_liquidacion)` válida y `clave == plantilla_uuid + '_' + fecha_programada`.
- **Orden de despliegue:** `test_rules.yml` y `deploy_rules.yml` deben publicarse antes o junto con el APK de Corte 1.
- **Respaldo `.zip` (`BACKUP-01`):** exportar/importar `gastos_fijos` y `gastos_fijos_ocurrencias` en `backup_format.dart` y `BackupZipService`, preservando retrocompatibilidad total al restaurar archivos `.zip` anteriores a `v21`.

---

## 5. UX, Estados de `SummaryCard` y Notificaciones

1. **Estados de `SummaryCard` (Modelo B):**
   - **Normal / Precaución:** la barra conserva a la izquierda la reserva de ahorro (`AppColors.savingsReserve` `#065F46`) con su muesca, el saldo libre en verde (`#16A34A`) o ámbar (`#D97706` cuando `>= 85 %`), la **banda de compromisos en amarillo sólido de marca** (`#FACC15` con separador blanco de `2 dp` para nunca fundirse con el verde ni el ámbar ni usar tonos marrones) y el hueco gris del gasto ejecutado a la derecha.
   - **Compromisos exceden el límite sin sobregiro real (`Gastado <= Límite < Gastado + Por pagar`):** muestra `$0,00` disponible con aviso preventivo (*"Faltan \$X para cubrir compromisos"* o *"Compromisos tocan tu ahorro"*). El rojo negativo `Excedido del límite: -$X` queda reservado exclusivamente para gasto real ya ejecutado.
   - **Sin presupuesto:** muestra la leyenda plana `📅 Por pagar este mes · $X (N) ›` igualmente.
   - **Sin compromisos:** tarjeta idéntica a la actual (cero regresión).
   - **Día 0 con fijos configurados:** respeta `DESIGN.md` §6.7 mostrando la leyenda de compromisos (y el banner superior si vence hoy/mañana) sin ocultar los accesos de primera compra.
   - **Anatomía limpia en `Inicio` (Opción A aprobada):** barra inferior principal intacta (`Inicio | Gastos | + | Análisis | Más`). No se incrusta ninguna cajita tipo notificación dentro de `SummaryCard` ni se añade otra card fija debajo:
     1. **Arriba de `SummaryCard`:** banner accionable estilo `GlobalScanQueueBanner` (apilado en `Column` sin ocultar cola OCR, `DESIGN.md` §4.4) visible **únicamente** cuando hay compromisos `Vencidos`, de `Hoy` o de `Mañana`.
     2. **Dentro de `SummaryCard`:** una sola línea de leyenda plana (`12 sp`, mismo peso visual que `Ahorro protegido`) debajo de la barra: `📅 Por pagar este mes · $X (N) ›`, tocable cualquier día del mes para abrir `CommitmentsScreen`.
   - **Modo Privacidad (`UX-22`):** enmascara montos en el banner superior, `SummaryCard`, `AnalysisScreen` y `CommitmentsScreen`.
2. **Terminología no bancaria:** las acciones se rotulan **`Registrar`** (botón compacto junto a `Omitir`) y **`Registrar pago`**, nunca `"Pagar"`.
3. **`MoreToolsGrid`:** reorganizado a grilla limpia **3×2** (6 herramientas: Lista de Compras, Calculadora, Comprobantes, Asistente IA, Radar de Precios, Gastos Fijos).
4. **Notificaciones (`NotificationService`):**
   - Canal `Recordatorios de pagos`.
   - **Fix obligatorio de zona horaria:** construir `final localDt = DateTime(y, m, d, 9, 0)` y convertir con `tz.TZDateTime.from(localDt, tz.local)` para que suene a las **9:00 AM hora local** (evitando el desfase `tz.local == UTC` que disparaba a las 5:00 AM VET).
   - Omitir `zonedSchedule` si `localDt` ya pasó.
   - Persistir IDs de notificaciones de compromisos en `SharedPreferences` para cancelación selectiva (nunca `cancelAll()`).
   - Encolar `PendingLaunchAction` con payload dedicado para abrir `CommitmentsScreen` al tocar el aviso.

---

## 6. Plan de Ejecución

- **Fase 0:** Alineación documental (`DOC_PLAN_CASHEA.md`, `DOC_PLAN_DETECCION_DUPLICADOS.md`, `DOC_PLAN_GASTOS_FIJOS.md`) y validación de maqueta HTML interactiva (`360/390 dp`).
- **Corte 1 (App + SQLite v21 + Firestore + `.zip` + Notificaciones):** Dominio `lib/domain/commitments/`, migración SQLite v21, `SyncService` + `firestore.rules` + `BACKUP-01`, `CommitmentsProvider` + `NotificationService`, UI completa (`SummaryCard`, `AnalysisScreen`, `SavingsHealthCalculator`, `AiInsightCard`, `CommitmentsScreen`, integración transaccional en `ReviewExpenseScreen`, `MoreToolsGrid`, `ExpenseCard`), pruebas unitarias/widgets, auditoría `revisor-adversarial`, CI verde y validación física (`Pendiente de validación 🧪`).
- **Corte 2 (Panel Web + Chat IA / Worker):** Motor simétrico `landing/src/lib/commitments-engine.js`, integración en `landing/src/pages/panel.astro` (Modelo B + `Registrar`/`Omitir`), inyección de `compromisos_por_venir_mes` en `ChatContextBuilder` y `insight_inicio` (`workers/src/index.js`).

---

## 7. Guía de Pruebas en Dispositivo Físico y Panel Web

- **Artefactos en CI verde (Corte 1 + Corte 2 + Pulido Panel Web):**
  - APK Android: `build 843` (`run 52356346231`, SHA `cf71be1`).
  - Panel Web (`https://rindemas.cesarluis.com/panel`): `build 74` (`run 52363674085`, SHA `4a02c87`, HTTP 200, 57/57 tests OK).
  - Reglas de Firestore (emulador): `build 39` (`run 52363674246`, SHA `4a02c87`; publicadas en Firebase en `run 52330294670`).
  - Cloudflare Worker (`rindemas-gateway`): versión `16d43ff4-aacd-4f6f-b6ab-ad2234819083` (51/51 tests OK).
- **Prerrequisito para probar sincronización en nube y Panel Web:** ejecutar el workflow `deploy_rules.yml` (`DEPLOY`) en GitHub Actions para publicar las reglas de `/users/{uid}/gastos_fijos` y `/users/{uid}/gastos_fijos_ocurrencias` en Firebase.

### Recorrido de validación paso a paso

1. **Acceso desde `Más → Herramientas` (`3×2`) y creación de gastos fijos:**
   - Abre la pestaña `Más` y toca la tarjeta **`Gastos Fijos`** (`lib/ui/widgets/more/more_tools_grid.dart:126`): verifica que la pantalla se abre manteniendo visible la **barra de navegación inferior** (`MoreSubView.commitments`, igual que `Calculadora` y `Lista de Compras`), y que tocar `←` regresa a `Más` (o a la pestaña de origen si entraste desde `Inicio`, `Gastos` o `Análisis`).
   - En `Gastos fijos y compromisos`, toca **`+ Nuevo`** (`lib/ui/screens/commitments_screen.dart:204`).
   - Crea un gasto **Mensual** (ej. *Internet Fibex*, `$35`, `USD`, `En Bs. a tasa BCV`, día de hoy) y un gasto **Semanal** (ej. *Lavandería*, `$15`, `USD`, `En Bs. a tasa BCV`, sábado). Verifica que en `USDT` solo aparecen `En divisa` y `En Bs. a tasa USDT P2P` (nunca `BS_BCV`), y en `EUR` solo `En divisa` y `En Bs. a tasa BCV`.
2. **Anatomía en `Inicio` y coherencia en `Análisis` (Modelo B):**
   - Regresa a `Inicio`. Verifica el **banner superior** (`lib/ui/screens/dashboard_screen.dart:973`, `CommitmentUrgentBanner`) solo cuando hay vencidos o pagos de hoy/mañana; si hay varios pendientes, confirma que los agrupa (*"Tienes N pagos pendientes..."* o *"(+N más este mes)"*, igual que las notificaciones locales de las 9:00 AM en `NotificationService.buildGroupedCommitmentAlerts`).
   - En `SummaryCard`, verifica: (a) el `Disponible para gastar` resta el total pendiente (`Presupuesto − Ahorro − Gastado − Por pagar`), (b) la **banda sólida amarilla** (`#FACC15` con separador blanco de `2 dp`, `lib/ui/widgets/summary_card.dart:696`) se distingue limpiamente del verde y del ahorro esmeralda, y (c) debajo de la barra aparece la línea plana tocable **`Por pagar este mes · $X (N) ›`** (`lib/ui/widgets/summary_card.dart:788`).
   - Cambia a la pestaña **`Análisis`** y verifica que el tanque general refleja el mismo Modelo B y muestra la línea `Por pagar este mes` (`lib/ui/screens/analysis_screen.dart:804`).
   - Cambia el lente en `SummaryCard` a **`USDT P2P`** y anota el `Disponible`.
3. **Flujo `Registrar` (reutilizando `ReviewExpenseScreen` prellenada) y continuidad sin salto:**
   - Toca la línea `Por pagar este mes` (o el banner superior) para abrir `CommitmentsScreen`.
   - Expande el grupo semanal y toca **`Registrar`** (`lib/ui/screens/commitments_screen.dart:715` / `857`).
   - Verifica que se abre `ReviewExpenseScreen` con título **`Registrar pago`**, prellenada con comercio, fecha, **selector general de `Categoría` limpio** (`general_category_dropdown` en Información General sin ícono prefijo, mostrando solo ícono de color + nombre de la categoría de la plantilla), monto, moneda, liquidación y tasas de hoy, **sin la tarjeta de artículos** (`hideItemsSection: true`), permitiendo cambiar entre las 4 monedas (`USD | VES | USDT | EUR`), editar Bs. o adjuntar comprobante.
   - Toca **`Guardar Gasto`**. Verifica el aviso **`Pago registrado con éxito`** (no `"Gasto duplicado con éxito"`). Regresa a `Inicio` y verifica que en `USDT P2P` el **`Disponible` se mantuvo estable** (sin salto por brecha cambiaria).
4. **Insignia `Fijo`, filtro en `Gastos` y `ExpenseCard` en `Gastos fijos`:**
   - En **`Inicio`** y **`Gastos`**, verifica que el gasto recién registrado muestra la insignia discreta **`Fijo`** en gris neutro (`lib/ui/widgets/expense_card.dart:362`) y no muestra `Hacer fijo` en su menú `⋮`.
   - En **`Gastos`**, verifica: (a) el **buscador integrado siempre visible** arriba de los filtros (`lib/ui/screens/expense_history_screen.dart:387`), enfocado al tocar la lupa 🔍 del `AppBar`, separando resultados en **`En <Mes>`** y **`En otros meses`** + atajo a Radar de Precios; (b) el chip de filtro **`Fijos`** (`lib/ui/screens/expense_history_screen.dart:833`); y (c) la **card resumen de ancho completo debajo de los filtros** (`lib/ui/screens/expense_history_screen.dart:689`) en 2 columnas sin línea (`Total gastado` + pastilla tocable `Por pagar (N) ›`, o 1 sola fila de ancho completo cuando no hay pendientes).
   - En **`Gastos fijos`**, expande **`Registrados y omitidos este mes`** (`lib/ui/screens/commitments_screen.dart:515`): verifica que el pago usa la misma `ExpenseCard` oficial con menú `⋮` (`Editar`, `Duplicar`, `Eliminar`).
5. **Acción `Omitir` con `Deshacer` y reversión al borrar gasto:**
   - En `CommitmentsScreen`, toca **`Omitir`** y verifica el `SnackBar` amarillo con `Deshacer` y el aumento del `Disponible`.
   - Elimina el gasto registrado (desde `Gastos` o desde `Registrados y omitidos este mes` en `CommitmentsScreen`) y confirma que la ocurrencia vuelve automáticamente a **`PENDIENTE`**.
6. **Atajo `Hacer fijo` en gasto indexado y switch global de recordatorios:**
   - En **`Gastos`**, abre el menú `⋮` de un gasto normal liquidado en `Bs. a tasa BCV` y toca **`Hacer fijo`** (`lib/ui/widgets/expense_card.dart:486`): verifica que prellena `USD` + `En Bs. a tasa BCV` (no `VES` fijos).
   - En **`Más → Notificaciones`**, verifica el interruptor **`Recordatorios de pagos`** (`lib/ui/screens/more_screen.dart:2190`).
7. **Validación en Panel Web (`https://rindemas.cesarluis.com/panel`) y Asistente IA (Corte 2):**
   - Inicia sesión en `/panel` con tu cuenta sincronizada y verifica el botón **`📅 Gastos Fijos`** con contador, el **banner superior urgente** (si hay vencidos/hoy/mañana), el KPI **`Disponible`** / **`Margen por día`** en Modelo B y la **Batería General** con banda amarilla sólida (`#FACC15`) + línea clicable **`Por pagar este mes`**.
   - Abre **`Gastos Fijos`**, prueba **`+ Nuevo`**, **`Omitir`** y **`Registrar`** (abre `#modal-expense` prellenado y al guardar marca `PAGADO` y actualiza el disponible).
   - En **`Facturas del mes`**, verifica la insignia **`Fijo`**, el filtro **`Fijos`** y que eliminar una factura fija devuelve su ocurrencia a `PENDIENTE`.
   - En el **Asistente IA** (App y Panel Web), pregunta *"¿cuánto me queda libre este mes?"* o *"¿qué pagos fijos tengo pendientes?"* y verifica que toma en cuenta `compromisos_por_venir_mes` sin confundirlo con dinero ya gastado.
