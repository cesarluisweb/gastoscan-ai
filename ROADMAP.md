# Roadmap de Desarrollo: Rinde Más

Este documento centraliza las iniciativas y mejoras activas de **Rinde Más**, ordenadas por prioridad, impacto de valor para el usuario venezolano y viabilidad técnica.

> 📜 **Histórico de Hitos Completados:** Para consultar el detalle técnico y la bitácora de todas las fases y tareas finalizadas, consulta [ROADMAP_HISTORICO.md](docs/archive/2026-Q4/ROADMAP_HISTORICO.md).

---

## Principios de Ejecución y Entrega de Valor
1. **Impacto de Negocio sobre Complejidad:** Priorizar funciones con alto impacto cotidiano y retención sobre desarrollos complejos de bajo uso.
2. **Filosofía Local-First y Anti-Microgestión:** Cero conciliaciones bancarias complejas ni gestión de múltiples cuentas; enfoque en presupuestos bimonetarios (VES/USD) y tasas oficiales en vivo.
3. **Los Datos son el Producto:** Captura precisa, normalización y cálculo exacto de compras (precios, productos, IVA, tasa BCV) como base del sistema.
4. **Monetización como Producto Independiente:** La monetización requiere su propio embudo de conversión y propuesta de valor, sin degradar la experiencia base gratuita.
5. **Regla de Oro de IA:** La inteligencia artificial interpreta; el código determinista calcula.

---

## Estados Oficiales de Tareas
- `Pendiente`: Tarea planificada no iniciada.
- `Implementada 🔧`: Código commiteado en `main` y CI en curso o pendiente de verificación.
- `Pendiente de validación 🧪`: CI en verde (`conclusion: success`); pendiente de validación en dispositivo físico por César.
- `Completada ✅`: Verificada y aprobada (las tareas críticas requieren aprobación explícita de César).

---

## Tareas en Validación Activa por César (`Pendiente de validación 🧪` / `Implementada 🔧`)

*Sin cierres administrativos pendientes. Ver `BACKUP-01` (build `784`) en Fase 6.2 Bloque E.*

---

## Decisiones Estratégicas y Restricciones Vigentes

> **Documento canónico de análisis:** [`consejo_arquitectura_rinde_mas.md`](file:///c:/Users/cesar/.gemini/antigravity/brain/76540cb9-a8d1-4d3f-8230-6bc5cb272025/consejo_arquitectura_rinde_mas.md)

### 🟢 Acción Completada ✅
- **Rotación de la clave de subida (upload key — `REL-05`):** Completada y validada por César el 22/12/2026 (CI verde: run `50967576219`, build `775`, SHA `a7ad11a`; nueva upload key activa en Play Console, SHA-1 vieja eliminada en Firebase, `google-services.json` regenerado, 4 secretos de GitHub y guardas SHA actualizados, AAB validado en Prueba interna, Google Sign-In verificado en `Rinde Más Dev` y repo pasado a Privado). Ver [`docs/DOC_ROTACION_UPLOAD_KEY.md`](docs/DOC_ROTACION_UPLOAD_KEY.md).

### 🟢 Qué NO Implementar (Condicionado a métricas)
- **Búsqueda FTS5:** No conectar a ciegas; migrar a SQL indexado únicamente si las métricas en dispositivo superan 300 ms.
- **Prohibido refactorizar o dividir `DatabaseHelper` o `ReviewExpenseScreen`** durante la evaluación de Google Play.

---

## Fase 5: Marketing, Lanzamiento y Tracción (En Progreso 🔄)
- `REL-03` **Advertencia `android.hardware.screen.portrait` y salto a `v1.6.0` (Actualización #2 Prueba Cerrada):** `Completada ✅` *(CI verde: run `45626426264`, build `738`, SHA `e1303bb`)*. Inyección idempotente de `<uses-feature android:name="android.hardware.screen.portrait" android:required="false" />` en `AndroidManifest.xml` desde `.github/workflows/build_apk.yml` sobre `v1.6.0+5`.
- `REL-04` **Infraestructura de Aviso de Actualización sin Bugs de *Throttle*:** `Completada ✅` *(CI verde: run `45626426264`, build `738`, Web build `35`, SHA `e1303bb`)*. Caché persistente en `UpdateService`, aviso único no bloqueante en `MainScreen`, píldora y `Comprobar actualizaciones` en `Más`, y `Cache-Control: no-cache` para `/version.json` en `firebase.json` (`version.json` se mantiene en `1.0.0 / 1` hasta Producción abierta por `ci-distribucion.md:30`).
- `REL-05` **Salida Pública a Producción y Cierre Post-Aprobación:** `Completada ✅` *(Validada por César el 22/12/2026 — versión `749 / 1.6.0` **PUBLICADA en Producción el 16/12/2026 9:01 a. m.** en 20 países de América)*. Cerrado al 100 %: landing `rindemas.cesarluis.com` enlazada a Google Play (`4c33db6`, `78f21c0`), `version.json` activo en `1.6.0 / 749` (`HTTP 200`), `DAILY_RATES_TOPIC = "tasa_diaria"` desplegado en Worker (`cfa66d73`) y rotación de `upload key` P0 validada (CI build `775`, Prueba interna, `Rinde Más Dev` y repo Privado; [`docs/DOC_ROTACION_UPLOAD_KEY.md`](docs/DOC_ROTACION_UPLOAD_KEY.md)).
- `REL-06` **Requisitos de Producto Google Play (Plazo 15/02/2027):** `Pendiente` Verificar en *Explorador de App Bundles* si el código DEX supera 10 MB (requisito ≥ 25% optimización) y auditar métricas P90 de memoria en Android vitals antes del 15/02/2027.
- **Código QR de Descarga en Landing (Desktop):** `Completada ✅` *(Commit `818bde5`, live en `rindemas.cesarluis.com`)*. Tarjeta con código QR apuntando a la ficha oficial de Google Play.
- **Correo de Bienvenida Automatizado:** `Completada ✅` *(Validada por César el 21/12/2026; CI verde: APK build `770` run `50804960933` SHA `8385906`, Web build `52` run `50804960955`, Reglas build `18`, Worker `476c46f7-6203-4108-88ea-c33f297fc4bf` en vivo con D1 `0002_welcome_emails.sql` y Resend en `avisos.rindemas.cesarluis.com`, 44/44 tests locales OK)*. Correo único de bienvenida con logo oficial, foco en la app, íconos sociales PNG, deduplicación HMAC-SHA256 en D1, purga `DELETE /welcome-email` al borrar cuenta y `privacidad.astro`/`eliminar-cuenta.astro` actualizados. Ver [`docs/DOC_CORREO_BIENVENIDA.md`](docs/DOC_CORREO_BIENVENIDA.md).
- **Ejecución del Plan de Crecimiento (Primeros 100 Usuarios):** `Pendiente` Según `docs/DOC_BITACORA_MARKETING.md` y `.agents/skills/growth-first-100-users/SKILL.md`:
  - *Post de Victoria en Reddit:* Lanzamiento en `r/vzla` y `r/AskVenezuela` con el enlace oficial de Google Play.
  - *Outreach a Micro-Creadores:* Acercamiento directo a creadores de comparativas de supermercado y gestión del hogar.
  - *Videos Formato F (Dilema del Bolívar):* Capitalizar búsquedas orgánicas de TikTok (*"cómo ahorrar si uno gana en bolívares"*).

---

## Fase 6.1 (Remanente): Catálogo de Categorías
- **Revisión y Expansión de Categorías por Defecto:** `Pendiente` Evaluar nuevas categorías predeterminadas (ej. 'Vestimenta' / 'Ropa') coordinando UI, `AppConstants.normalizarCategoria`, Cloudflare Worker y panel web.

---

## Fase 6.2: Refinamiento UX y Nuevas Herramientas Financieras (Planificada 📋)

### Bloque B: Finanzas Bimonetarias y Flujos de Captura
- `UX-15` **Selector y Autocompletado de Comercios Frecuentes:** `Completada ✅` *(CI verde: APK build `746` run `47034372453` SHA `3ee856b`, Web build `38` run `47033756630` HTTP 200, Reglas build `11` SHA `c4de2a5`)*. Chips horizontales filtrables bajo `¿Dónde gastaste? (opcional)` en `ReviewExpenseScreen` (`FrequentCommerceChips`, agrupando variantes con `DatabaseHelper.getFrequentCommerces` y caché invalidable en `GastoProvider`) y `<datalist>` de comercios frecuentes en `panel.astro`.
- `UX-16` **Sistema Ligero de Etiquetas (Tags) para Gastos:** `Pendiente` Etiquetas opcionales (`#tags`) en captura y filtro de historial sin alterar las categorías canónicas.
- `UX-17` **Botón y Flujo de Referidos Simple ("Compartir Rinde Más por WhatsApp"):** `Completada ✅` *(CI verde el 19/12/2026: APK build `765` run `50523147294`, Web build `50` run `50523147157`, Reglas build `17` run `50523147086`, SHA `3d38810`)*. Fila **Recomienda Rinde Más** en `MoreScreen` (`wa.me` + fallback `SharePlus`, enlace directo a Google Play Store, 3 pruebas en `more_screen_test.dart`), botón en header + pie del Panel Web (`panel.astro`) y franja + footer en Landing (`index.astro`). Ver [`docs/DOC_PLAN_UX17_COMPARTIR_WHATSAPP.md`](docs/DOC_PLAN_UX17_COMPARTIR_WHATSAPP.md).
- `UX-18` **Evolución Mensual y Comparativa Temporal (Pantalla Análisis):** `Pendiente` Gráfica consolidada de los últimos 6 a 12 meses con selector `Diario | Semanal | Mensual`, chip comparativo `vs. mes anterior` al mismo corte de días y vista rápida `Últimos 7 días` con categoría dominante (`Top`) y gasto de `Hoy`.
- `UX-19` **(Idea en evaluación) Simplificación del Registro Manual:** `Pendiente` Evaluar agilización de gastos sueltos sin lista de ítems detallados, preservando el método de liquidación (`MetodoLiquidacion`) y chips frecuentes (`UX-15`).
- `UX-21` **Duplicar Gasto en Móvil y Panel Web (`ReviewExpenseScreen` + `panel.astro`):** `Completada ✅` *(Validada por César el 26/11/2026; CI verde: run `45626426264`, build `738`, Web build `35`, SHA `e1303bb`)*. Acción **Duplicar** en menú `⋮` de `ExpenseCard` (Inicio/Historial) y tarjeta web, abriendo `ReviewExpenseScreen` / `#modal-expense` con fecha y tasas de hoy, sin foto heredada, nuevo `uuid` y `SnackBar` con **Deshacer**. Ver [`docs/DOC_UX21_DUPLICAR_GASTO.md`](docs/DOC_UX21_DUPLICAR_GASTO.md).
- `UX-22` **Modo Privacidad (Ocultar Montos desde AppBar y Panel Web):** `Completada ✅` *(App validada por César — APK build `785`, run `51125518074`, SHA `9843956`; Panel Web build `60`, run `51223084655`, SHA `d3ea364`)*. Botón rápido (`AppBarPrivacyButton` en Inicio/Gastos/Análisis + `#btn-toggle-privacy` en `panel.astro`) con estado persistente (`modo_privacidad` / `rindemas_privacy_mode_v1`) para ocultar/mostrar montos (`Bs. ••••` / `\$ ••••` / `€ ••••` / `•••• USDT`) sin alterar los datos. También se retiró el botón duplicado `Mis hábitos →` en la tarjeta de racha web dejando `Historial →`.
- `UX-23` **Vista Calendario en Historial de Gastos (`Calendario | Lista`):** `Pendiente` Selector superior en `ExpensesScreen` para alternar entre lista y calendario mensual con monto gastado por día, contador de `Días con gastos` y filtro de compras al tocar cualquier fecha.

### Bloque C: Percepción con IA
- `AI-07` **Refinamiento de UX en Chat del Asistente (Sugerencias Verticales y Botón Dinámico):** `Completada ✅` *(CI verde el 22/12/2026: APK build `786` run `51129206219`, Web build `58` run `51129206050`, Reglas build `28` run `51129205591`, SHA `a2b271a`)*. 3 sugerencias verticales en el estado inicial dentro del flujo del chat (App Flutter y `AiChatDrawer` en Panel Web) que desaparecen al iniciar la conversación, más compositor estilo WhatsApp con botón circular dinámico (micrófono / detener rojo / enviar) y banner compacto de grabación en `ChatScreen`.
- `AI-09` **Detección Preventiva de Fotos y Facturas Duplicadas:** `Pendiente` Control en dos capas para evitar duplicados en la cola de escaneo (por hash SHA-256) y alertas semánticas en revisión/guardado (mismo comercio, fecha y monto) con opción de descarte inmediato. Ver [`docs/DOC_PLAN_DETECCION_DUPLICADOS.md`](docs/DOC_PLAN_DETECCION_DUPLICADOS.md).
- `AI-11` **Evolución del Asistente IA Contextual (3 Etapas):** `Etapa 0 Completada ✅ / Etapa 1 Pendiente` *(Etapa 0 validada por César el 18/12/2026; CI verde: APK build `754` run `47408668984` SHA `b3b6002`, Panel Web SHA `caa273f`, Worker `796cec3a`)* Mejora progresiva del Asistente priorizando primero datos locales reales y luego contexto venezolano verificado (sin búsqueda web en vivo en el chat, sin bonos al inicio y sin D1/KV/RAG en v1):
  - **Etapa 0 (Inteligencia local — `Completada ✅`):** Unificadas señales `AI-08` entre Inicio y Chat normal con selector determinista por intención (`ChatSignalSelector`), historial multi-mes y rangos bajo demanda (`resumen_mes_referenciado`, `resumen_rango_historico`), comparativa siempre activa al inicio de mes, borrador persistente (`ChatProvider`/`sessionStorage`), coherencia fiscal `AI-06` y orden `total_usd` en `top_productos_mes` (`ChatContextBuilder`), `contexto_temporal` en hora VE (`UTC-4`), guarda `proyeccion_confiable`, reglas en Worker y paridad en Panel Web (sin `brecha_capturada`). Doc y guía de pruebas en [`docs/DOC_PLAN_ASISTENTE_CONTEXTUAL_E0.md`](docs/DOC_PLAN_ASISTENTE_CONTEXTUAL_E0.md).
  - **Etapa 1 (Contexto venezolano estructurado — `Pendiente de validación 🧪`):** *(CI verde el 24/12/2026: APK build `806`, run `51635549367`, SHA `224901c`; Worker `044662d3`, 50/50 tests OK)* Activado en `insight_inicio` y `Consultar ->` (`origen_consulta: "insight_deep_dive"`) mediante `workers/src/venezuela_context.js` (7 hitos oficiales/estacionales con `hecho`, `orientacion`, `fuente` y `vigente_hasta`, sin bonos ni montos legales, con Carnaval y Semana Santa calculados por Pascua).
  - **Etapa 2 (Investigadora asistida — post-Google Play con usuarios activos):** GitHub Action semanal sobre fuentes oficiales fijas (sin bonos ni rumores) que abre Pull Request para revisión humana antes de publicar.
- `AI-11` **Alertas Automáticas de Reportes en `ai_reports`:** `Pendiente` Notificar a César cuando llegue un nuevo reporte de respuesta de IA sin salir de Firebase Spark (Opción A: `POST` al Cloudflare Worker `rindemas-gateway` con aviso instantáneo por Telegram o Resend; Opción B: GitHub Action diario consultando `ai_reports` sin tocar la app).
- `AI-13` **Asistente Inteligente en Inicio (Criterio, Descubrimiento y Contexto VE):** `Pendiente de validación 🧪` *(Fases 1, 2 y 3 implementadas; CI verde el 24/12/2026: APK build `806`, run `51635549367`, SHA `224901c`; Worker `044662d3`, 50/50 tests OK)* Evolución de `insight_inicio` a menú de candidatos verificados con razonamiento oculto (`razonamiento` + `candidato_id` + `consejo`), validación estructural en cliente, exclusión de `Salud` como ahorro, categorías recurrentes vs. episódicas, caché `v4` con memoria de 3 consejos, `FeatureDiscoveryService` (3 funciones con backfill y enfriamiento de 7 días + botón de acción directa en `AiInsightCard`) e integración con `AI-11 Etapa 1`. Ver [`docs/DOC_ASISTENTE_INTELIGENTE_INICIO.md`](docs/DOC_ASISTENTE_INTELIGENTE_INICIO.md).
- `AI-12` **Edición y Borrado Asistido de Gastos desde el Asistente IA (App + Worker + Panel Web):** `Completada ✅` *(Validada por César el 22/12/2026; CI verde: APK build `792`, run `51137709825`, SHA `5c58800`; Worker `adb5ee65` en vivo; Panel Web HTTP 200, 51/51 tests)* Permitir que el usuario corrija o elimine gastos desde el chat con seguridad financiera estricta: (1) pre-resolución local determinista de candidatos (`gastos_candidatos`, máx. 10 en 1 llamada a Gemini) en SQLite/Firestore; (2) **nunca silencioso**: tarjeta interactiva de confirmación en el chat con resumen exacto (Antes → Después), botones `Aplicar` / `Abrir gasto` / `Cancelar` (o `Eliminar` en rojo con soft-delete y sync), selector compacto ante ambigüedad, validación de vigencia (*stale check*) y `SnackBar` con **Deshacer**; (3) derivación automática a `ReviewExpenseScreen` / `#modal-expense` cuando haya IVA desglosado, múltiples ítems al cambiar monto, categorías mixtas o cambio de moneda/tasa. Ver [`docs/DOC_PLAN_AI12_EDICION_BORRADO_CHAT.md`](docs/DOC_PLAN_AI12_EDICION_BORRADO_CHAT.md).

### Bloque D: Nuevas Herramientas Financieras
- `FIN-14` **Flexibilidad y Opciones de Liquidación en Gastos Registrados en USDT:** `Pendiente` Habilitar `BS_BCV`, `BS_USDT` y `DIVISA` al registrar en `USDT`, almacenando contravalor con `tasaUsdt` de la fecha.
- `FIN-15` **Soporte Nativo para Cashea y Compras en Cuotas:** `Pendiente` Selector `[ Contado | ⚡ Cashea / Cuotas ]`, cuotas cada 14 días como compromisos `'PENDIENTE'`, liquidación en 1 toque, notificaciones, bloque `Próximos pagos` (`Hoy / Mañana`), suma de `Compromisos por venir` en la tarjeta principal y paridad IA/Web. Ver [`docs/DOC_PLAN_CASHEA.md`](docs/DOC_PLAN_CASHEA.md).
- `FIN-16` **Gastos Fijos / Recurrentes Mensuales:** `Pendiente` Plantillas y recordatorios de pagos fijos mensuales (alquiler, internet, servicios) con registro en un toque, suma de `Compromisos por venir` del mes y acción rápida `Omitir` cuando un gasto habitual no ocurra ese período.

### Bloque E: Inteligencia de Precios y Antiinflación (Post-Play)
- `RADAR-01` **Radar de Precios e Historial de Variación:** `Completada ✅` *(Validada por César el 22/12/2026; CI verde: build `788`, run `51134973465`, SHA `3c81df6`, implementación `c41f348`)*. Pantalla dedicada (`PriceRadarScreen`) alimentada automáticamente desde `items_gasto` sobre los últimos 30–60 días en USD sin migración SQLite. Incluye acceso en `Más → Herramientas` y desde `_PriceComparisonLine` en `ReviewExpenseScreen`, tablero inicial con `Cambios recientes` y productos frecuentes, selector `30 d / 60 d`, agrupación por nombre base sin medida, tarjeta `Mejor precio registrado`, doble fila de chips (`Menor precio`, `Por kg/L/ud`, `Recientes` + filtro dinámico por comercio), pastillas de variación (`▼`/`▲`) con antigüedad (`Hace X días`) y extracción determinista por regex (`kg`, `g`, `L`, `ml`, `cc`, multipacks y prefijos POS `KG`/`GR`). Ver [`docs/DOC_RADAR_PRECIOS.md`](docs/DOC_RADAR_PRECIOS.md).
- `RADAR-02` **Ajuste Manual de Unidad/Envase en el Radar (`Medida ▾` + Fix Pesados `/kg`):** `Pendiente de validación 🧪` *(CI verde: build `797`, run `51223762232`, SHA `99adf47`)*. Diccionario personal ligero persistido en `SharedPreferences` (`radar_measure_overrides_v1`, sin migración SQLite/Firestore y fuera de `.zip`/Panel Web en v1) accesible desde el detalle de un producto en `PriceRadarScreen` mediante hoja `Medida ▾` (`Pesado (/kg)` con `normalizedQuantity = 1.0` / `isWeighedPos: true` sugerido ante cantidades fraccionarias, `Envase con contenido` en `g/kg/ml/L` y `Automático (quitar ajuste)`). Reglas: lo explícito en la descripción siempre gana (el ajuste solo llena huecos sin medida), lógica en `PriceRadarEngine.buildProductGroups`, y corrección visual para productos 100% pesados (sufijo `/kg` y orden por defecto `Por kg`, nunca `/ud`). Ver [`docs/DOC_RADAR_PRECIOS_02.md`](docs/DOC_RADAR_PRECIOS_02.md).
- `RADAR-03` **Integraciones Cotidianas del Radar (`Gastos`, `Lista de Compras` y `Análisis`):** `Pendiente de validación 🧪` *(CI verde: build `800`, run `51232098117`, SHA `27d5859`)*. Atajo `Comparar "<término>" en Radar de Precios` en búsqueda de `ExpenseHistoryScreen`, referencia de mejor precio tocable (`Radar ›`) en ítems pendientes de `ShoppingListScreen` (`PriceRadarEngine.findBestMatchForShoppingItem`), y tarjeta `PriceRadarHighlightsCard` en `AnalysisScreen` con soporte para Modo Privacidad (`UX-22`). Ver [`docs/DOC_RADAR_PRECIOS_03.md`](docs/DOC_RADAR_PRECIOS_03.md).

### Bloque E: Respaldo y Soberanía de Datos (Local-First Backup)
- `BACKUP-01` **Exportación e Importación Completa con Comprobantes (.zip):** `Pendiente de validación 🧪` *(CI verde: `build 784 · run #779`, run `50976098020`, SHA `19519d9`, `v1.7.0+5`, SQLite `v20`)*. Empaquetado JSON versionado con streaming en Isolate, SHA-256, fotos `recibo_*.jpg`, pausa de `SyncCoordinator` y fusión idempotente con hábitos; panel web fuera de alcance en v1. Ver [`docs/DOC_RESPALDO_E_IMPORTACION.md`](docs/DOC_RESPALDO_E_IMPORTACION.md).
- `BACKUP-02` **Importación Masiva y Migración desde Otras Apps (MyMoney Pro / CSV / Excel):** `Pendiente` Plantilla oficial, detector de MyMoney Pro, cálculo histórico de tasas BCV desde 2023 y vista previa por lotes.
- `BACKUP-03` **Respaldo Opcional de Comprobantes en Google Drive del Usuario (`drive.appdata`):** `Pendiente` *(Prioridad baja)* Sincronización opcional de fotos comprimidas (`gasto.uuid`) en la carpeta privada `appDataFolder` del Google Drive del propio usuario (costo \$0 de almacenamiento para Rinde Más), con cola offline, reintentos y manejo de cuota llena/revocación. Requiere verificación OAuth en Google Cloud, actualización de `privacidad.astro` y declaración en Google Play Console → Seguridad de datos.

### Bloque F: Retención, Hábitos y Gamificación
- `RET-01` **Sistema de Hábitos Financieros, Rachas Protegidas y Puntos Rinde:** `Entrega 1 Completada ✅` *(Validada por César el 22/12/2026 — App y Panel Web con ventana móvil de 7 días; CI verde: APK build `772` run `50963975361`, Web build `53` run `50963975483`, Reglas build `20` run `50963975558`, SHA `569c753`)*. **Entrega 1:** tarjeta limpia en Inicio y Panel Web con ventana móvil de últimos 7 días (`L 21`/`Hoy`, 4 estados sin placeholders futuros), hoja/modal `"Mis hábitos"` con navegador `‹ Últimos 7 días ›` y chip `Volver a hoy`, `"Hoy no gasté nada"`, *Freeze* no retroactivo cada 7 días (máx. 2), puesta al día semanal y respaldo en cuenta Google (`v20` + `/users/{uid}/habitos/{docId}`); sin puntos visibles ni tokens de escaneo. **Corte 1B** (recordatorio nocturno opcional), **Entrega 2** (billetera en Worker) y **Entrega 3** (canje por días Pro tras Billing) diferidos. Ver [`docs/DOC_HABITOS_RET01.md`](docs/DOC_HABITOS_RET01.md) y [`docs/DOC_PLAN_HABITOS_RET01.md`](docs/DOC_PLAN_HABITOS_RET01.md).
- `RET-02` **Notificación Diaria Automática de Tasa de Cambio (L–V 8:30 AM VET):** `Completada ✅` *(Validada por César el 22/12/2026; CI verde: run `45450349971`, build `737`, SHA `47f661f`; Worker en vivo con `DAILY_RATES_TOPIC = "tasa_diaria"` desde 18/12/2026)*. Cron en Cloudflare Worker (`30 12 * * 1-5`) que consulta `USD BCV` y `USDT P2P`, deduplica en D1 y envía push vía FCM HTTP v1 con switch propio en `Más → Preferencias y datos → Notificaciones y avisos` (`v1.6.0`) y apertura directa de `CurrencyCalculatorScreen`. Ver [`docs/DOC_NOTIFICACION_TASA_DIARIA.md`](docs/DOC_NOTIFICACION_TASA_DIARIA.md).
- `RET-03` **Resumen Mensual Compartible ("Tu mes en Rinde Más"):** `Pendiente` Tarjeta/historias gratuitas al cierre de mes (categoría top, días bajo presupuesto, ahorro detectado en precios) con modo sin montos exactos (solo `%` y logros) lista para compartir en WhatsApp e Instagram junto a `UX-17`.

---

## Fase 7: Arquitectura de Producción, Confiabilidad y Deuda Técnica

### Bloque A: Seguridad y Deuda Técnica Pendiente

| Ítem / Área | Prioridad | Estado | Detalle |
| :--- | :---: | :---: | :--- |
| **Búsqueda histórica eficiente (tabla normalizada)** | P2 | `Pendiente` | Condicionado a métricas en dispositivo > 300 ms. |
| **Crear `ShoppingListProvider` / Repository** | P2 | `Pendiente de validación 🧪` | Implementado en `6e64239` (build `791`/`792`): `ShoppingListRepository` + `ShoppingListProvider` registrados en `main.dart`; `ShoppingListScreen`, `MoreScreen` y `ChatScreen` desacoplados de llamadas directas de lista a `DatabaseHelper`. |
| **Eliminar binarios locales y `fix.py`** | P3 | `Completada ✅` | Cerrada el 22/12/2026: verificado que no existen `app-release.apk`, `scratch/*.apk` ni `fix.py` en disco. |

### Bloque B: Infraestructura y Capacidades de Producción (Bank-Grade)
- **Evaluación de Firebase AI Logic (`firebase_vertexai`):** `Pendiente` Evaluar migración e integración con App Check y Remote Config.
- **Despliegue Dinámico y Configuración Remota (Firebase Remote Config):** `Pendiente` Cuotas, textos y parámetros desde servidor sin nuevo APK.
- **Manejo de Casos Borde en Facturas Locales:** `Pendiente` Facturas térmicas dobladas, comprobantes mixtos Bs/USD y marcadores de IVA.
- **Procesamiento Background Nativo:** `Pendiente` Migrar cola local a WorkManager / Cloud Tasks.
- **Extracción Asistida por Confianza (Confidence Scores):** `Pendiente` Nivel de confianza por dato con alerta "⚠️ Revisar" y diccionario personal.
- **Cifrado de Extremo a Extremo en Nube (E2EE / Zero-Knowledge Sync):** `Pendiente` Cifrado AES-256 local antes de persistir en Firestore.

---

## Fase 8: Ecosistema Web y Red Colaborativa (Largo Plazo 🔭)
- **Dashboard Web de Escritorio en Flutter Web:** Estadísticas avanzadas y subida masiva de facturas desde PC.
- **Crowdsourcing de Precios (El Waze de las compras):** Base de datos anónima de precios recopilada colaborativamente en Venezuela.
- **Comparativa por Unidad de Medida:** Comparación inteligente de precios normalizados (ej. Arroz \$2.00/kg vs \$1.60/kg).
- **Buscador de Ofertas Locales:** Consulta de comercios cercanos con mejores precios en las últimas 48 horas.
- **Historial Interactivo de Tasas BCV:** Gráfico histórico de tasas oficiales y brecha cambiaria.
- **Cross-Selling de Ecosistema:** Reutilización de módulos para nuevas herramientas financieras.

---

## Fase 9: Modelo de Monetización y Suscripción Premium (Rinde Más Pro)
- **Cuota Gratuita Base y Prevención del Anti-patrón Rial:** Escaneo abierto protegido por límite anti-abuso de 50 peticiones/día por UID en Cloudflare Gateway (`SEC-13`). Registro manual y por voz 100% ilimitados y gratuitos.
- **Publicidad en Transiciones Naturales:** Anuncios discretos tras guardar gastos cumpliendo Better Ads Standards.
- **Rinde Más Pro (\$1,99/mes o \$19,99/año):**
  - Cero Publicidad, categorías personalizadas ilimitadas, exportación contable avanzada (PDF/Excel), respaldo de fotos en la nube, consultas analíticas profundas al Asistente IA, Modo Contable/Fiscal y soporte BYOK (*Bring Your Own Key*).
- **Optimización del Embudo de Conversión (Funnel):** Eventos en Firebase Analytics y paywalls contextuales no invasivos.
- **Métrica de Validación Financiera:** Meta de primeros \$50 USD en 30–60 días con 500–1.000 usuarios activos.
- **Alertas Proactivas de Inflación y Desvío:** Notificaciones cuando productos frecuentes suban de precio o el ritmo de gasto comprometa el mes.
