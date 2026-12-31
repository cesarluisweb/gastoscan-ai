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

## Tareas en Validación Activa por César (`Pendiente de validación 🧪`)

| Código | Tarea | Build / Run | SHA | Guía de pruebas |
| :--- | :--- | :---: | :---: | :--- |
| `UX-24` | Captura Ultra-Rápida desde Fuera de la App (Paso 1: Share Intent + App Shortcuts) | `build 851 · run #846` (`1.8.0`) | `3e4bafd` | [`DOC_CAPTURA_RAPIDA_UX24.md`](docs/DOC_CAPTURA_RAPIDA_UX24.md) |
| `RADAR-04` | Escaneo de Listas de Precios para el Radar v3 (cola global/borradores/múltiples fotos, placeholder voz, 2 desplegables a la izquierda, `Por unidad`, SQLite `v23`) | `run #863` (`CI 53003802308`) | `69f5549` | [`DOC_RADAR_LISTA_PRECIOS.md`](docs/DOC_RADAR_LISTA_PRECIOS.md) |

---

## Decisiones Estratégicas y Restricciones Vigentes

> **Documento canónico de análisis:** [`consejo_arquitectura_rinde_mas.md`](file:///c:/Users/cesar/.gemini/antigravity/brain/76540cb9-a8d1-4d3f-8230-6bc5cb272025/consejo_arquitectura_rinde_mas.md)

### 🟢 Qué NO Implementar (Condicionado a métricas)
- **Búsqueda FTS5:** No conectar a ciegas; migrar a SQL indexado únicamente si las métricas en dispositivo superan 300 ms.

---

## Fase 5: Marketing, Lanzamiento y Tracción (En Progreso 🔄)
- `REL-06` **Requisitos de Producto Google Play (Plazo 15/02/2027):** `Pendiente` Confirmado en *Explorador de App Bundles* (`1.7.0 / 848`, 28/12/2026): **16 KB OK**, **SDK 36 OK**, pero **DEX sin comprimir = `12.4 MB` (> 10 MB)** con **0 % optimización/ofuscación** (`Baja`). Requiere reemplazar `-dontoptimize`/`-dontobfuscate` globales por reglas `-keep` finas de R8 (≥ 25 % optimización DEX) validadas en *Prueba interna* y auditar memoria P90 en Android vitals antes del 15/02/2027.
- `REL-07` **Sistema de Actualización In-App Persistente y Push Segmentado por Versión (Prioridad alta · `1.8.0`):** `Pendiente` *(A hacer pronto)* Reemplazar el `SnackBar` único de 6 s por un **banner superior fijo en `Inicio`** (estilo avisos existentes, visible hasta actualizar, con `✕` para posponer 48–72 h salvo `isMajor: true`, y toque directo a Google Play); bajar `throttleDuration` de `UpdateService` de `4 h` a `1 h` con `force: true` en *pull-to-refresh* y al abrir desde push; suscribir a un tema FCM por versión menor (ej. `version_1_7`, desuscribiendo la previa sin `firebase_analytics`) y añadir payload `open_update` en `MainScreen` para abrir Play Store directo solo si hay actualización pendiente. *(Opcional futuro: evaluar `in_app_update` flexible de Google Play).*
- **Ejecución del Plan de Crecimiento (Primeros 100 Usuarios):** `Pendiente` Según `docs/DOC_BITACORA_MARKETING.md` y `.agents/skills/growth-first-100-users/SKILL.md`:
  - *Post de Victoria en Reddit:* Lanzamiento en `r/vzla` y `r/AskVenezuela` con el enlace oficial de Google Play.
  - *Outreach a Micro-Creadores:* Acercamiento directo a creadores de comparativas de supermercado y gestión del hogar.
  - *Videos Formato F (Dilema del Bolívar):* Capitalizar búsquedas orgánicas de TikTok (*"cómo ahorrar si uno gana en bolívares"*).

---

## Fase 6.1 (Remanente): Catálogo de Categorías
- **Revisión y Expansión de Categorías por Defecto:** `Pendiente` Evaluar nuevas categorías predeterminadas (ej. 'Vestimenta' / 'Ropa') coordinando UI, `AppConstants.normalizarCategoria`, Cloudflare Worker y panel web.

---

## Fase 6.2: Refinamiento UX y Nuevas Herramientas Financieras (En Progreso 🔄)

### Bloque B: Finanzas Bimonetarias y Flujos de Captura
- `UX-16` **Sistema Ligero de Etiquetas (Tags) para Gastos:** `Pendiente` Etiquetas opcionales (`#tags`) en captura y filtro de historial sin alterar las categorías canónicas.
- `UX-18` **Evolución Mensual y Comparativa Temporal (Pantalla Análisis):** `Pendiente` Gráfica consolidada de los últimos 6 a 12 meses con selector `Diario | Semanal | Mensual`, chip comparativo `vs. mes anterior` al mismo corte de días y vista rápida `Últimos 7 días` con categoría dominante (`Top`) y gasto de `Hoy`.
- `UX-19` **(Idea en evaluación) Simplificación del Registro Manual:** `Pendiente` Evaluar agilización de gastos sueltos sin lista de ítems detallados, preservando el método de liquidación (`MetodoLiquidacion`) y chips frecuentes (`UX-15`).
- `UX-23` **Vista Calendario en Historial de Gastos (`Calendario | Lista`):** `Pendiente` Selector superior en `ExpensesScreen` para alternar entre lista y calendario mensual con monto gastado por día, contador de `Días con gastos` y filtro de compras al tocar cualquier fecha.
- `UX-24` **Captura Ultra-Rápida desde Fuera de la App (Foto, Voz y Compartir):**
  - **Paso 1 (`Pendiente de validación 🧪`):** *(CI verde `52438231213`: `build 851 · run #846`, `1.8.0+5`, SHA `3e4bafd`, 1.108/1.108 tests OK)* Recepción nativa de imágenes compartidas (`Share Intent`: capturas de Pago Móvil, WhatsApp, Binance o galería directo a `ScanQueueProvider`) y accesos directos de ícono (`App Shortcuts`: *Escanear factura* y *Dictar gasto*, anclables al escritorio en 1 toque), sin dependencias externas. Ver [`docs/DOC_CAPTURA_RAPIDA_UX24.md`](docs/DOC_CAPTURA_RAPIDA_UX24.md).
  - **Paso 2 (`Pendiente`):** Widget de pantalla de inicio (`Home Widget`) con botones directos `[📷 Foto]`, `[🎙️ Voz]` y tasa BCV del día, más botón opcional en Ajustes Rápidos (`Quick Settings Tile`).

### Bloque C: Percepción con IA
- `AI-09` **Detección Preventiva de Fotos y Facturas Duplicadas:** `Pendiente` Control en dos capas para evitar duplicados en la cola de escaneo (por hash SHA-256) y alertas semánticas en revisión/guardado (mismo comercio, fecha y monto) con opción de descarte inmediato. Ver [`docs/DOC_PLAN_DETECCION_DUPLICADOS.md`](docs/DOC_PLAN_DETECCION_DUPLICADOS.md).
- `AI-11` **Evolución del Asistente IA Contextual (Etapas 1 y 2):** *(Etapa 0 completada en histórico)* Mejora progresiva del Asistente con contexto venezolano verificado (sin búsqueda web en vivo en el chat, sin bonos al inicio y sin D1/KV/RAG en v1):
  - **Etapa 1 (Contexto venezolano estructurado — `Completada ✅`):** *(Validada por César el 25/12/2026; CI verde: APK build `807`, run `51646322625`, SHA `f5a9269`; Worker `4e9901f3`, 50/50 tests OK)* Activado en `insight_inicio` y `Consultar ->` (`origen_consulta: "insight_deep_dive"`) mediante `workers/src/venezuela_context.js` (7 hitos oficiales/estacionales con `hecho`, `orientacion`, `fuente` y `vigente_hasta`, sin bonos ni montos legales, con Carnaval y Semana Santa calculados por Pascua).
  - **Etapa 2 (Investigadora asistida — `Pendiente`):** GitHub Action semanal sobre fuentes oficiales fijas (sin bonos ni rumores) que abre Pull Request para revisión humana antes de publicar.
- `AI-11` **Alertas Automáticas de Reportes en `ai_reports`:** `Pendiente` Notificar a César cuando llegue un nuevo reporte de respuesta de IA sin salir de Firebase Spark (Opción A: `POST` al Cloudflare Worker `rindemas-gateway` con aviso instantáneo por Telegram o Resend; Opción B: GitHub Action diario consultando `ai_reports` sin tocar la app).
- `AI-13` **Asistente Inteligente en Inicio (Criterio, Descubrimiento y Contexto VE):** `Completada ✅` *(Validada por César el 25/12/2026; Fases 1, 2 y 3 + fix 2.ª persona; CI verde: APK build `807`, run `51646322625`, SHA `f5a9269`; Worker `4e9901f3`, 50/50 tests OK)* Evolución de `insight_inicio` a menú de candidatos verificados con razonamiento oculto (`razonamiento` + `candidato_id` + `consejo`), validación estructural en cliente, exclusión de `Salud` como ahorro, categorías recurrentes vs. episódicas, caché `v4` con memoria de 3 consejos, `FeatureDiscoveryService` (3 funciones con backfill y enfriamiento de 7 días + botón de acción directa en `AiInsightCard`) e integración con `AI-11 Etapa 1`. Ver [`docs/DOC_ASISTENTE_INTELIGENTE_INICIO.md`](docs/DOC_ASISTENTE_INTELIGENTE_INICIO.md).

### Bloque D: Nuevas Herramientas Financieras
- `FIN-14` **Flexibilidad y Opciones de Liquidación en Gastos Registrados en USDT:** `Pendiente` Habilitar `BS_BCV`, `BS_USDT` y `DIVISA` al registrar en `USDT`, almacenando contravalor con `tasaUsdt` de la fecha.
- `FIN-15` **Soporte Nativo para Cashea y Compras en Cuotas:** `Pendiente` Selector `[ Contado | ⚡ Cashea / Cuotas ]`, cuotas cada 14 días como compromisos `'PENDIENTE'`, liquidación en 1 toque, notificaciones, bloque `Próximos pagos` (`Hoy / Mañana`), suma de `Compromisos por venir` en la tarjeta principal y paridad IA/Web. Ver [`docs/DOC_PLAN_CASHEA.md`](docs/DOC_PLAN_CASHEA.md).
- `FIN-16` **Gastos Fijos / Recurrentes (`Mensual` y `Semanal`):** `Completada ✅` *(Validada por César el 28/12/2026; movida a [`ROADMAP_HISTORICO.md`](docs/archive/2026-Q4/ROADMAP_HISTORICO.md) — APK build `843` `cf71be1`, Web build `74` `4a02c87`, Reglas build `39` / prod `52330294670`, Worker `16d43ff4`)*. Ver [`docs/DOC_PLAN_GASTOS_FIJOS.md`](docs/DOC_PLAN_GASTOS_FIJOS.md).

### Bloque E: Inteligencia de Precios y Antiinflación
- *`RADAR-01`, `RADAR-02`, `RADAR-03` y Ventana `Todo` completadas y movidas a [`ROADMAP_HISTORICO.md`](docs/archive/2026-Q4/ROADMAP_HISTORICO.md).*
- `RADAR-04` **Escaneo de Listas de Precios para el Radar (Foto / Voz / Manual → Radar sin Gasto):** `Pendiente de validación 🧪` *(CI verde `53003802308`: `run #863`, SHA `69f5549`, SQLite `v23`, Worker `6864e244`, 1.134/1.134 tests Flutter OK + 54/54 tests Worker OK)* `+ Precios` en AppBar unificado con `MainScreen.showAddMenu`, dictado por voz reutilizando `VoiceExpenseSheet` (incluyendo placeholder de precios), cola global `ScanQueueProvider` con múltiples fotos (`pickMultiImage`), banner superior (*"Lista de precios por revisar"*), notificación en segundo plano y diálogo `¿Guardar como borrador?` al salir de `ReviewPriceListScreen`, 2 desplegables a la izquierda (`Todos ▾` y `60 d ▾`) sin chips de búsqueda, lista completa por comercio (`PriceListDetailScreen`) y opción **`Por unidad (/ud)`** en `PriceRadarMeasureSheet`. Ver [`docs/DOC_RADAR_LISTA_PRECIOS.md`](docs/DOC_RADAR_LISTA_PRECIOS.md).

### Bloque F: Respaldo y Soberanía de Datos (Local-First Backup)
- `BACKUP-01` **Exportación e Importación Completa con Comprobantes (.zip):** `Completada ✅` *(Validada por César el 28/12/2026; movida a [`ROADMAP_HISTORICO.md`](docs/archive/2026-Q4/ROADMAP_HISTORICO.md) — CI verde `build 788 · run #783`, `v1.7.0+5`, SQLite `v20`, incluida en release `1.7.0 (848)`)* Ver [`docs/DOC_RESPALDO_E_IMPORTACION.md`](docs/DOC_RESPALDO_E_IMPORTACION.md).
- `BACKUP-02` **Importación Masiva y Migración desde Otras Apps (MyMoney Pro / CSV / Excel):** `Pendiente` Plantilla oficial, detector de MyMoney Pro, cálculo histórico de tasas BCV desde 2023 y vista previa por lotes.
- `BACKUP-03` **Respaldo Opcional de Comprobantes en Google Drive del Usuario (`drive.appdata`):** `Pendiente` *(Prioridad baja)* Sincronización opcional de fotos comprimidas (`gasto.uuid`) en la carpeta privada `appDataFolder` del Google Drive del propio usuario (costo \$0 de almacenamiento para Rinde Más), con cola offline, reintentos y manejo de cuota llena/revocación. Requiere verificación OAuth en Google Cloud, actualización de `privacidad.astro` y declaración en Google Play Console → Seguridad de datos.

### Bloque G: Retención, Hábitos y Gamificación
- `RET-01` **Sistema de Hábitos Financieros — Entregas Posteriores (Corte 1B, Entrega 2 y Entrega 3):** `Pendiente` *(Entrega 1 completada en histórico)*. Remanente diferido: **Corte 1B** (recordatorio nocturno opcional), **Entrega 2** (billetera de Puntos Rinde en Worker) y **Entrega 3** (canje por días Pro tras activar Google Play Billing). Ver [`docs/DOC_PLAN_HABITOS_RET01.md`](docs/DOC_PLAN_HABITOS_RET01.md).
- `RET-03` **Resumen Mensual Compartible ("Tu mes en Rinde Más"):** `Pendiente` Tarjeta/historias gratuitas al cierre de mes (categoría top, días bajo presupuesto, ahorro detectado en precios) con modo sin montos exactos (solo `%` y logros) lista para compartir en WhatsApp e Instagram junto a `UX-17`.

---

## Fase 7: Arquitectura de Producción, Confiabilidad y Deuda Técnica

### Bloque A: Seguridad y Deuda Técnica Pendiente

| Ítem / Área | Prioridad | Estado | Detalle |
| :--- | :---: | :---: | :--- |
| **Búsqueda histórica eficiente (tabla normalizada)** | P2 | `Pendiente` | Condicionado a métricas en dispositivo > 300 ms. |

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
