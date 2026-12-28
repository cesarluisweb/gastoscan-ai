# Histórico de Desarrollo y Hitos Completados: Rinde Más

Este documento recopila el registro histórico y técnico de todas las fases, hitos y optimizaciones completadas en **Rinde Más**. Su propósito es servir de bitácora de ingeniería, consulta técnica para arquitectura y base documental para materiales de marketing y comunicación de producto.

Para consultar las tareas activas, en progreso y la visión futura, dirígete a [ROADMAP.md](../../../ROADMAP.md).

---

## Índice Histórico de Fases Completadas
1. [Fase 1: Correcciones Críticas (MVP Inicial)](#fase-1-correcciones-críticas-mvp-inicial)
2. [Fase 2: Usabilidad, Diseño y Marca](#fase-2-usabilidad-diseño-y-marca)
3. [Fase 3: Infraestructura SaaS y Asistente IA Base](#fase-3-infraestructura-saas-y-asistente-ia-base)
4. [Fase 4: Asistente IA Proactivo y UX Avanzada](#fase-4-asistente-ia-proactivo-y-ux-avanzada)
5. [Fase 5: Infraestructura de Lanzamiento y Notificaciones](#fase-5-infraestructura-de-lanzamiento-y-notificaciones)
6. [Fase 6: Pulido, Navegación y Experiencia Recurrente](#fase-6-pulido-navegación-y-experiencia-recurrente)
7. [Fase 6.1: Hitos de Feedback de Comunidad y Resiliencia](#fase-61-hitos-de-feedback-de-comunidad-y-resiliencia)
8. [Fase 6.2: Consistencia Visual, Refinamiento UX y Herramientas](#fase-62-consistencia-visual-refinamiento-ux-y-herramientas)
9. [Fase 7.1: Auditoría Integral y Blindaje para Google Play](#fase-71-auditoría-integral-y-blindaje-para-google-play)
10. [Fase 7: Arquitectura de Producción, Confiabilidad y DevOps](#fase-7-arquitectura-de-producción-confiabilidad-y-devops)
11. [Fase 8.1: Modernización y Paridad del Panel Web](#fase-81-modernización-y-paridad-del-panel-web)
12. [Auditoría Argon y Calidad de Sincronización](#auditoría-argon-y-calidad-de-sincronización)
13. [Fase 0 (RM-03): Integridad Financiera y Multimoneda](#fase-0-rm-03-integridad-financiera-y-multimoneda)
14. [Hitos Recientes: IA por Voz, Seguridad, Reproducibilidad e Higiene](#hitos-recientes-ia-por-voz-seguridad-reproducibilidad-e-higiene)
15. [Lanzamiento a Producción, UX, IA, Radar y Retención (Nov–Dic 2026)](#lanzamiento-a-producción-ux-ia-radar-y-retención-novdic-2026)

---

## Fase 1: Correcciones Críticas (MVP Inicial)
*Correcciones indispensables de bajo esfuerzo y alto impacto inicial:*
- **Edición de gastos guardados:** Capacidad de modificar comercios, fechas y categorías de gastos registrados previamente.
- **Exportación mensual:** Generación y descarga de resúmenes de gastos delimitados por mes.
- **Precio unitario editable:** Ajuste fino manual de precios unitarios por producto en facturas.

---

## Fase 2: Usabilidad, Diseño y Marca
*Transformación de identidad visual y retención de usuarios cotidianos:*
- **Rediseño a "Rinde Más":** Adopción de la identidad visual tipo billetera digital clara (amarillo `#F5C518` / blanco / carbón), Bottom Navigation Bar y botón central flotante (FAB) para agregar gastos mediante escaneo o registro manual.
- **Lista de Compras Inteligente:** Check-list interactivo de compras con auto-tachado automático al escanear facturas coincidentes.
- **Empty States y Confirmaciones:** Estados visuales informativos cuando no hay transacciones y diálogos de confirmación para acciones destructivas.

---

## Fase 3: Infraestructura SaaS y Asistente IA Base
*Pilares de retención, identidad de usuario y sincronización inicial:*
- **Registro de Usuarios y Autenticación:** Inicio de sesión silencioso automático como usuario Anónimo al abrir la app por primera vez, con opción de vinculación con cuenta de Google.
- **Sincronización en la Nube:** Respaldo y persistencia en Cloud Firestore.
- **Analista Financiero IA (Chatbot Básico):** Primera versión del chat conversacional para responder preguntas sobre el balance y gastos mensuales.

---

## Fase 4: Asistente IA Proactivo y UX Avanzada
*Capacidades offline y resiliencia de percepción:*
- **Cola Offline de Escaneo y UX Unificada:** Persistencia temprana en SQLite local, banner global reactivo único sin duplicidad visual, microcopy empático ("Guardada sin conexión" en lugar de errores técnicos), auto-reanudación transparente mediante `connectivity_plus` y observador del ciclo de vida (`AppLifecycleState.resumed`).

---

## Fase 5: Infraestructura de Lanzamiento y Notificaciones
- **Landing Page (`https://rindemas.cesarluis.com`):** Desarrollada con Astro + Tailwind CSS, alojada en Firebase Hosting, con diseño responsive, propuesta de valor, captura interactiva de smartphone y guía de instalación.
- **Canal Directo de Soporte:** Integración de tarjeta en la pestaña "Más" con acción directa para abrir chat oficial de asistencia técnica vía WhatsApp.
- **Playbook de Crecimiento Inicial (100 Usuarios):** Estrategia documentada en `marketing_plan.md` y `.agents/skills/growth-first-100-users/SKILL.md`.
- `REL-01` **Transición a Google Play y Silenciamiento de Actualizaciones Fantasma:** Silenciados popups automáticos en `DashboardScreen` y `MainScreen`. El botón de versión en `MoreScreen` abre la ficha de la tienda de Google Play. El APK directo en landing se mantiene hasta producción pública.
- `REL-02` **Compatibilidad Edge-to-Edge (Android 15+) y Adaptabilidad a Pantallas Grandes (Android 16):** Habilitado Edge-to-Edge nativo en `MainActivity.kt` (`WindowCompat.setDecorFitsSystemWindows`) y estilos transparentes en `styles.xml`. Invocado `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` en Flutter. Aplicado contenedor responsivo con ancho máximo centrado (`maxWidth: 600`) en pantallas y modales principales para evitar deformaciones en tablets y rotación horizontal (CI build 525).
- `NOTIF-01` **Sistema de Notificaciones Masivas (Broadcast FCM) y Recordatorios Quincenales:** Integración con Firebase Cloud Messaging (`firebase_messaging: ^15.1.3`) al topic `anuncios_generales` para envíos desde Firebase Console; recordatorio quincenal rotativo con 4 frases del Asistente IA sincronizable online desde Firestore (`config/recordatorios`); inactividad ajustada a 30 días sin insistencia en bucle; fila compacta en pantalla Más con modal de control de 3 canales; y manual operativo en `docs/GUIA_BROADCAST_FIREBASE.md` (CI build 609).

---

## Fase 6: Pulido, Navegación y Experiencia Recurrente
*Herramientas complementarias para usuarios activos:*
- **Subida Múltiple de Facturas (Batch Upload):** Procesamiento secuencial en cola de múltiples fotografías simultáneas.
- **Búsqueda en Tiempo Real:** Filtrado instantáneo por nombre de comercio o texto de productos en el historial.
- **Presupuestos Bimonetarios y por Categoría:** Asignación de límites mensuales en USD o VES con aislamiento por mes calendario y alertas visuales.
- **Recordatorios Locales y Notificaciones Push:** Recordatorios locales sobrios a 7 días de inactividad, deep-links a facturas listas tras escaneo, feedback háptico controlado y conmutador en Ajustes.
- **Navegación Fluida de 4 Destinos:** Transiciones sutiles (Inicio, Gastos, Análisis, Más) y barra flotante de escaneo accesible.
- **Asistente IA con Gestión de Compras:** Chat con Function Calling para agregar/tachar productos de la lista de compras, desambiguación obligatoria y 5 botones de consultas frecuentes.

---

## Fase 6.1: Hitos de Feedback de Comunidad y Resiliencia
*Optimizaciones derivadas de pruebas comunitarias y retroalimentación técnica:*
- **Estado de Facturas Pendientes en UI:** Eliminado el placeholder falso de "$ 0.00" mientras la factura está en cola de procesamiento; reemplazado por badge "Por revisar".
- **Detección de IVA y Alícuotas Fiscales en OCR:** Incorporación en prompts de extracción de la detección de marcadores fiscales venezolanos (`(E)` Exento, `(G)` Gravado, alícuota 16%) para desglosar impuestos con precisión.
- **Meta Mensual de Ahorro / Inversión y Proyección de Gastos:** Configuración de meta mensual de ahorro en el presupuesto, cálculo de límite para gastar (`Presupuesto - Meta`), validación de categorías, motor determinista `SavingsHealthCalculator`, estado semafórico (Protegida, En riesgo, Comprometida) y alertas inteligentes en Inicio y Chat.
- **Consistencia Matemática y Totales en Bolívares:** Montos en bolívares inmutables por fecha de compra sin distorsión por fluctuaciones de tasa diaria posterior. Sincronización exacta de Total Gastado del mes y Distribución por Categoría (incluyendo compras sin desglose de ítems), corrección de tasa en chat y auto-reparación transparente de tasas históricas.
- **Sistema Multimoneda y Selector de Tasas (BCV, Euro, USDT):** Soporte integral multimoneda (VES, USD, EUR, USDT) con conversión automática en vivo, chips de tasa rápida en revisión de gastos, tarjeta de 3 tasas con timestamp en "Más" e integración de APIs (DolarAPI oficial USD/EUR y Binance/Yadio USDT).
- **Monitoreo de Consumo de Tokens:** Captura y registro de metadata de tokens consumidos devuelta por Gemini para auditoría de costos de inferencia.
- **Robustez de Cola de Escaneo y Ciclo de Vida (Bloques 1 y 1b):** Protección contra carreras con guarda síncrona, confirmación modal para descartar/cancelar con descarte individual por ID, protección de fotos compartidas en escaneos por lote para evitar borrado huérfano, retención de fotos ante respuestas vacías con transición a error, reintentos controlados y recuperación de ítems atascados en `processing`.
- **Base de Datos y Asincronía (Bloque 2):** Eliminación de consultas N+1 mediante hidratación en lotes, índices en SQLite v15 (`items_gasto.gasto_id`, `scan_queue.status`, `gastos.synced`), borrado lógico en O(1), adopción de presupuestos en memoria sin escrituras fantasmas y mutadores asíncronos seguros.
- **Adjuntar y Gestionar Comprobantes en Registro Manual:** Adjuntar (cámara/galería), visualizar a pantalla completa, reemplazar y eliminar comprobantes desde el formulario manual y edición (`DOC_RESILIENCIA_IA_Y_COMPROBANTES.md`).
- **Resiliencia de IA y Recuperación en Cola:** Mensajes empáticos ante fallas de red/cuota, prevención de descarte accidental con reintento en el banner y respuestas limpias en Chat (`DOC_RESILIENCIA_IA_Y_COMPROBANTES.md`).
- **Estudio de Viabilidad de Cuota Individual de Gemini:** Documentado en `DOC_INFORME_VIABILIDAD_GEMINI.md`. Descartada delegación transparente por restricciones de Google; aprobada solución BYOK opcional.
- **Exploración de Respaldo y Privacidad:** Documentado en `DOC_INFORME_BACKUP_PRIVACIDAD.md`. Descartado Google Drive directo por permisos invasivos; adoptado esquema de exportación portable `.zip`.
- **Opción de API Key Propia para IA (BYOK Gemini):** Ajuste en pantalla Más para que usuarios avanzados ingresen su API Key de Google AI Studio con enrutamiento vía cabecera al Worker, almacenamiento seguro en Keystore (`FlutterSecureStorage`) y sincronización con Firestore (`DOC_BYOK_GEMINI.md`).
- **Autenticación Agnóstica de Correo (Addy.io / Alias):** Registro e inicio de sesión con cualquier correo o alias y contraseña en Firebase Auth, con vinculación transparente desde cuentas anónimas.
- **Múltiples Compras Independientes por Voz y en Chat:** Soporte para dictar compras en comercios distintos en una sola frase ("compré en la farmacia X y en el supermercado Y"). La IA desglosa cada compra como un gasto independiente con su propia moneda, categoría e ítems, encolándolos en `ScanQueueProvider` y habilitando revisión secuencial continua.

---

## Fase 6.2: Consistencia Visual, Refinamiento UX y Herramientas

### Bloque A: Consistencia Visual y Semántica (UI)
- `UI-01` **Unificación Canónica de Íconos de Categorías:** Centralizada la definición canónica en `AppConstants.getCategoryIcon(cat)` para que todas las vistas móviles y el panel web compartan exactamente los mismos íconos (manos con jabón para Higiene).
- `UI-03` **Semántica de Color Unificada en Progreso de Presupuesto:** Unificada la escala semafórica en toda la app: Verde (`AppColors.success` / `#10B981` para $<85\%$), Amarillo/Ámbar (`AppColors.warning` / `#F59E0B` para $\ge 85\%$) y Rojo (`AppColors.error` / `#EF4444` para $\ge 100\%$ o sobregiro), con paridad exacta en Inicio, Análisis y Web.
- `UI-04` **Rediseño de Ícono, Enlaces y Enfoque Directo en Presupuesto por Categoría:**
  1. Fila superior limpia con `maxLines: 1`, `overflow: ellipsis` y `FittedBox` generoso para montos gastado/presupuesto.
  2. Acción de edición integrada (`Key('edit_budget_$cat')`) en la fila inferior junto a la barra de progreso.
  3. Chip sutil de asignación con ícono `+` y texto «Asignar presupuesto» (`Key('assign_budget_prompt_$cat')`).
  4. Navegación directa con auto-scroll (`Scrollable.ensureVisible`) y foco instantáneo en el campo numérico al pulsar cualquier categoría (`BudgetBottomSheet.show(context, initialCategory: cat)`).
- `UI-05` **Ícono Superior de Asistente IA en Inicio:** Reemplazada la burbuja de interrogación `[?]` en el AppBar por destellos (`✨` / `Icons.auto_awesome`), coherente con la identidad visual de la IA.
- `UI-06` **Unificación del Orden Canónico de Monedas (`USD -> VES -> USDT -> EUR`):** Alineado el orden en `AnalysisScreen` (vía `CurrencyLensDropdown`), selector de "Moneda Principal de Reportes" en `MoreScreen` (`USD BCV`, `VES Bolívares`, `USDT P2P`, `EUR BCV`) y selectores del panel web (`panel.astro`) (CI build 566 y deploy web 8).
- `UI-07` **Anclaje Canónico de Hojas Desplegables (Bottom Sheets) y Diálogo de Autenticación Flotante:** Patrón canónico shrink-wrapped (`Material` + `SafeArea(top: false)` sin `Center` ni `Align` vertical) aplicado en `VoiceExpenseSheet`, `BudgetBottomSheet`, `ReviewExpenseScreen` y `MainScreen`. Migración del modal de autenticación a `AuthEmailDialog` (`Dialog` nativo centrado sobre scrim, con `PopScope`, `dispose()` y textos flexibles) (CI build 555).
- `UI-08` **Reorganización de ReviewExpenseScreen (Moneda & Monto Superior) e Idempotencia Monetaria:**
  1. Reordenamiento visual: Comercio y Fecha $\rightarrow$ Moneda del importe y forma de pago $\rightarrow$ Monto total y equivalencias $\rightarrow$ Desglose opcional de artículos $\rightarrow$ Guardar.
  2. Preservación estricta del valor nominal al alternar entre monedas (`USD`, `VES`, `USDT`, `EUR`) sin conversiones imprevistas.
  3. Re-tap idempotente: pulsar la moneda activa no modifica montos, tasas ni forma de pago.
  4. Preservación del método de liquidación entre divisas y de bolívares reales cobrados en gastos indexados.
  5. Bloqueo determinista de guardado ante tasas en bolívares inválidas (`<= 1.0`). (CI build 580).
- `UX-13` **Guardado de Gastos como Borrador y Flujo Seguro al Editar:**
  1. Opción "Guardar borrador" al retroceder con datos en gastos nuevos, botón directo en AppBar (`Icons.bookmark_border_rounded`), persistencia en `scan_queue` SQLite con estado `ready` y denominación "Comercio no especificado".
  2. En edición de gasto existente: título «Editar gasto» en AppBar, confirmación «¿Guardar modificaciones?» al retroceder y mensaje «Gasto actualizado con éxito». (CI build 620).
- `UI-14` **Autocategorización Semántica Local de Conceptos:** Catálogo estático 100% offline de más de 250 términos venezolanos (`CategoryClassifierService`), preservando elecciones manuales del usuario y sincronizando líneas de impuestos.
- `UI-15` **Modelo "Tanque que se Vacía" en Medidores de Presupuesto (V2):**
  1. Inversión visual (`100% → 0%`) en Inicio, Análisis, Categorías y Web.
  2. Marcador vertical de meta de ahorro a la izquierda y carril visible (`#E5E7EB` / `#374151`).
  3. Doble tono con muesca separadora: reserva de ahorro protegida en `#065F46` y saldo para gastar en `#16A34A` (Verde), `#D97706` (Ámbar $\le$ 15%) o `#DC2626` (Rojo).
  4. Al invadir el ahorro, leyenda dinámica «Ahorro comprometido · quedan $ X» en rojo sin romper la semántica de `enRiesgo`. Swap de etiquetas de cabecera en `SummaryCard`. (DOC_BARRA_TANQUE_PRESUPUESTO.md, CI Build 641 y commits `8b81c66`/`24e73e4`).

### Bloque B: Finanzas Bimonetarias y Lentes Multimoneda (Finanzas / UX)
- `FIN-09` **Equivalencias Multimoneda Inmutables (`USD`, `VES`, `USDT`, `EUR`) y Migración SQLite v18:**
  1. Migración SQLite v18 con columnas `total_eur` y `tasa_eur` en céntimos inmutables con soporte en `GastoModel` y Firestore.
  2. En `ReviewExpenseScreen`, visualización simultánea de 3 columnas de equivalencia en `VES` (`USD BCV`, `EUR BCV`, `USDT P2P`), con edición de tasas independientes y botón circular para restaurar tasa oficial.
  3. USDT directo con paridad 1:1 con USD y almacenamiento de tasas en segundo plano para lentes `Bs.` y `EUR`.
  4. Paridad matemática en el panel web (`panel.astro`). (DOC_TASAS_EQUIVALENCIAS_MULTIMONEDA.md).
- `UX-06` **Corrección de Etiqueta de Agrupación en Gráfico de Inicio:** Consolidación de categorías secundarias después del Top 4 bajo la etiqueta `+X categorías` para no colisionar con la categoría *Otros*.
- `UX-07` **Desglose Directo de Productos en Pestaña "Gastos":** Visualización directa de artículos con mini-ícono de categoría y subtotal, con expansor `Ver X artículos más ▾` para compras extensas y formato compacto de una línea para compras sin desglose.
- `UX-08` **Rediseño Definitivo de Tarjeta de Resumen (Modelo Mental V3 - Saldo Protagonista):** Saldo disponible en 32sp negrita verde, selector Binance en cabecera (`USD BCV ▾`), contexto horizontal (`Gastado` vs `Límite`), y pie con meta de ahorro.
- `UX-10` **Jerarquía y Claridad de la Acción "Eliminar Cuenta":** Separación visual de la acción en una sección sutil de "Zona de Peligro" al final de `MoreScreen` (solo con sesión en la nube activa) y modernización del botón "Cerrar sesión".
- `UX-11` **Feedback Visual e Indicador de Estado en Vinculación / Sincronización de Cuenta:** Spinner negro de alto contraste con textos dinámicos de estado (*"Conectando con Google..."*, *"Vinculando y sincronizando..."*) y bloqueo de interacción con `PopScope`.
- `SYNC-01` **Respaldo y Sincronización de Presupuestos en la Nube:** Despliegue de `firestore:rules` para presupuestos en CI/CD, adopción histórica del último presupuesto previo en SQLite y panel web, casteo seguro y aislamiento de dominios de sincronización en `SyncService`.
- `UX-12` **Rediseño y Enriquecimiento de la Pantalla de Análisis (Centro de Diagnóstico Exhaustivo):** Adopción de `CurrencyLensDropdown` dentro de la Tarjeta 1, ritmo y proyección diaria, curva acumulativa `LineChart`, desglose de monedas de origen y radiografía de compras por umbrales.

### Bloque C: Percepción con IA, Optimización y Seguridad
- `AI-02` **Detección Automática y Transparente de Pagos Digitales (Pago Móvil / Zelle / Binance / PayPal):** Corrección del parser de precios de centavos, capturando pagos digitales con montos exactos sin divisiones erróneas.
- `AI-03` **Resumen Semántico y Ventana Deslizante en Chat IA:** Resumen precalculado en SQLite (`totales_categoria`, `top_productos_mes`, `ultimas_compras`) y ventana de 5 mensajes en Gemini, recortando el consumo de tokens en >80%.
- `AI-04` **Persistencia de Conversación en Sesión y Exclusión Fiscal de IVA en Asistente IA:** `ChatProvider` en memoria para retener la charla durante la sesión activa, botón de reinicio en el AppBar con advertencia, y directiva de IVA como tributo legal ineludible.
- `SEC-13` **Blindaje de Cuota Diaria y Límite Anti-Abuso en Gateway:** Rate limiting en Cloudflare Worker con tope de 50 peticiones/día por UID en cuota compartida, bypass para BYOK y respuesta HTTP 429 empática.
- `AI-07` **Corrección de Escala de Decimales en OCR y Validación Matemática Cruzada:** Inversión corregida de ramas en `GeminiExtractionResult`, normalización defensiva de ítems descalzados, soporte multi-separador en `amount_parser.dart` y validación en céntimos enteros (DOC_CORRECCION_DECIMALES_OCR.md).
- `AI-08` **Tratamiento Defensivo de Decimales y Comas en OCR y Asistente IA:** Consenso de Decimales y Residual Match en `GeminiExtractionResult`, prompt ancla de total en Cloudflare Worker y normalización de expresiones coloquiales de voz ("11 con 56", "3 harinas en 4 dólares") (DOC_CORRECCION_DECIMALES_Y_VOZ.md).
- `AI-09` **Triple Escudo de Fechas en Facturas (DD/MM/YYYY) y Contraste de DatePicker:**
  1. Regla en Worker para exigir formato día/mes/año, función sanitizadora determinista `normalizeReceiptIsoDate()` en el Gateway, y parser tolerante `GeminiExtractionResult.parseExtractionDate()` en Flutter.
  2. DatePicker con número de día actual en negro (`Colors.black`), fondo amarillo suave (`AppColors.primaryLight`) inactivo y amarillo sólido (`AppColors.primary`) seleccionado (CI Build 640).

### Bloque D: Herramientas Financieras y Tasas
- `FIN-09` **Calculadora Cambiaria Rápida (Conversor Bs. / $):** Herramienta bidireccional en la pestaña Más con selección rápida de texto, chips de tasas BCV/Euro/USDT/Personalizada, comparativa simultánea de brecha cambiaria, acción rápida para copiar monto en bolívares y botón para registrar directamente como gasto.
- `FIN-10` **Paridad Directa 1:1 USD/USDT en Pagos en Divisa e Inmutabilidad:** Paridad 1:1 directa entre USD y USDT en pagos en divisas sin aplicar spread artificial ni fluctuaciones futuras.
- `FIN-11` **Motor Multimoneda "Dos Lentes", Pulido Integral y Soporte de IA:** Migración SQLite v17 con `total_usdt`, 3 opciones de liquidación (`BS_BCV`, `BS_USDT`, `DIVISA`), switch de 4 lentes (`USD BCV`, `USDT P2P`, `EUR BCV`, `Bs.`) y soporte en prompts de IA (DOC_MOTOR_MULTIMONEDA.md).
- `FIN-12` **Resiliencia de Tasas de Cambio Multifuente (BCV / Paralelo):** Integración multifuente (Cloudflare Gateway `/tasas`, DolarAPI, Yadio, jsDelivr), purga de semillas obsoletas (`<= 50.0`) y actualización silenciosa en segundo plano (DOC_RESILIENCIA_TASAS_CAMBIO.md).
- `FIN-13` **Límites de Fechas y Blindaje de Tasas Históricas (BCV / Paralelo):** Límite del selector a partir del 3 de enero de 2023 (`AppConstants.fechaMinimaHistoricoTasas`), fallback editable sin red en tasas históricas, sugerencia de tasa BCV para USDT antes de feb 2026, y ajuste visual en `DailyEvolutionCard` suprimiendo `d30` en meses de 31 días (CI build 524, DOC_LIMITES_FECHAS_TASAS_HISTORICAS.md).

---

## Fase 7.1: Auditoría Integral y Blindaje para Google Play
*Blindaje técnico de 10 puntos para publicación segura:*
- **Confirmación Humana en Chat IA (H-05, GP-05):** Eliminada la inserción silenciosa directa en base de datos; tarjeta estructurada con botón de confirmación humana en `ReviewExpenseScreen`.
- **Sincronización y Vinculación Segura (SEC-02):** Vaciado de datos locales secuencial tras confirmar éxito en Firestore.
- **Tasa Dinámica en Galería de Comprobantes (TEC-02):** Formateo determinista mediante `CurrencyFormatter.formatPreferido`.
- **Depuración de Permisos en Android (GP-04, GP-06):** Eliminado permiso `READ_MEDIA_IMAGES` (reemplazado por Photo Picker nativo) y notificaciones `inexactAllowWhileIdle`.
- **Canal Oficial de Actualizaciones (TEC-03):** Enrutamiento exclusivo a Google Play Store (`market://`).
- **Gráfico de Funciones para Play Store:** Actualizado con propuesta de valor (*Local-First y Privado*, *Tasas BCV en Vivo*, *Escaneo con IA*).
- **Integridad Multimoneda y Datos (FIN-04, FIN-05, FIN-06, TEC-06):** Soporte EUR/USDT en colas de escaneo e historial; persistencia de tasa Euro BCV; consolidación perezosa de presupuesto en SQLite; UUIDs criptográficamente seguros.
- **Blindaje de Sesión y Eliminación Segura (SEC-03, SEC-04, SEC-06):** Reautenticación por contraseña ante `requires-recent-login`; purga de llaves de API en `FlutterSecureStorage` al cerrar sesión.
- **Rendimiento y Accesibilidad UI (UX-01, UX-04, TEC-03, TEC-04):** Contraste dinámico en donas según luminancia; borde de foco visible en `AppColors.primaryDark`; verificación asíncrona de archivos sin jank.
- **Cumplimiento de Google Play (GP-07, GP-08):** Capturas anonimizadas y `targetSdk = 36` fijado en Gradle.

---

## Fase 7: Arquitectura de Producción, Confiabilidad y DevOps
- **Motor de Sincronización Real (Sync Engine):** UUIDs locales deterministas, marcas de tiempo (`created_at`, `updated_at`, `deleted_at`) y resolución de conflictos.
- **Precisión Financiera Determinística:** Almacenamiento de dinero en enteros (centavos / minor units). Separación estricta de Monto Original y Monto Convertido auditando fuente y fecha de tasa.
- **Seguridad y Separación de Capas:** Aislamiento de capas en `GastoRepository`, `SyncService` y gestores de estado desacoplados.
- **Sistema Híbrido de Percepción:** Google Document Scanner (auto-recorte) con fallback a cámara; ML Kit Text Recognition v2 Bundled con ordenamiento espacial local e interpretación semántica en Cloudflare Worker. Indexación en SQLite `gastos_fts` (FTS5).
- **UX en Lote y Privacidad:** Revisión secuencial de facturas listas, eliminación total de cuenta y datos locales, y políticas sobre fotos locales vs nube.
- **Gateway Serverless en Cloudflare Workers y Distribución Automática de APK:** Desacoplamiento de proxy de IA a Cloudflare Workers con verificación nativa de Firebase JWT, Rate Limiting y secretos cifrados.
- **Testing y CI Estricto:** Versionamiento estricto de `android/` en git, suite de tests unitarios y de sincronización requerida antes de despliegue.
- `OPS-02` **Desacoplamiento de Pipelines CI/CD Web y Móvil:** Separación formal de flujos en `.github/workflows/deploy_web.yml` (~45–60 s) con caché npm y preservación de `version.json`, excluyendo rutas web de `build_apk.yml` vía `paths-ignore`.
- `OPS-03` **Entorno Paralelo de Pruebas (Rinde Más Dev) y Aislamiento de Producción:** Compilación del artefacto privado `rindemas-dev-apk` (`com.cesarluis.rindemas.dev`) firmado con `rindemas.jks` para pruebas en dispositivo físico en simultáneo con la versión de Google Play sin afectar la prueba cerrada de 14 días.

---

## Fase 8.1: Modernización y Paridad del Panel Web
- **Fase 1, 2 y 3 (Web): Presupuestos, Semáforo y Multimoneda:** Paridad con la app móvil en `landing/src/pages/panel.astro` integrando modal de presupuesto general con meta de ahorro, cálculo del medidor de tanque, semáforo de batería y switch de 4 lentes en vivo (`USD BCV`, `VES Bolívares`, `USDT P2P`, `EUR BCV`).
- **Fase 4 (Web): Autenticación con Correo y Contraseña:** Inicio de sesión, creación de cuenta y restablecimiento de contraseña vía Firebase Auth en navegador (`signInWithEmailAndPassword`, `createUserWithEmailAndPassword`, `sendPasswordResetEmail`), permitiendo acceso completo al panel web (Web Build 8).

---

## Auditoría Argon y Calidad de Sincronización
*Detallado en `DOC_AUDITORIA_FASE_3.md` y `docs/auditoria_integral_argon.md`:*
- `FIN-07`: Cálculo exacto de días y proyección en meses históricos basándose en la fecha seleccionada.
- `FIN-08`: Validación de montos estrictamente positivos (`> 0`) en formularios y desglose de ítems.
- `UX-03`: Búsqueda global a lo largo de todo el historial financiero (cross-month).
- `UX-05`: Navegación unificada del Asistente IA (`Navigator.push`) manteniendo barra inferior visible.
- `SEC-12`: Versionado formal del Cloudflare Worker en la carpeta `workers/` del repositorio.
- `OCR-01`: Deduplicación SHA-256 nativa en cola de escaneo para evitar duplicar comprobantes.
- `AI-01`: 5 chips analíticos diferenciados sin acciones destructivas, inyección de `tasa_usdt` en contexto y saludo guiado.
- `LOTE-03` **Integridad de Sincronización Cloud/Offline, Privacidad Local y Resiliencia SQLite:** Serialización pura con `GastoFirestoreMapper`, reemplazo atómico en una sola transacción SQLite, cerrojo de conflicto "Borrado Gana", bloqueo durable en `SharedPreferences` con reintento guiado, token monótono de tasas en revisión y diálogo de borrado seguro de fotos en `MoreScreen`.
- `LOTE-04` **Resiliencia UI en Bolívares (360dp), Rendimiento en Historial y Escáner:** Protección en filas de montos con `FittedBox(fit: BoxFit.scaleDown)` contra desbordes de pantalla en cifras millonarias en bolívares, virtualización de lista en `ExpenseHistoryScreen`, integración de `DocumentScannerService` con recorte inteligente y unificación de evaluación OCR.

---

## Fase 0 (RM-03): Integridad Financiera y Multimoneda
*Contrato normativo `docs/rm-03/contrato-v1.2.md`, decisiones vinculantes `A-01` a `A-16` y `D-01` a `D-09`:*
- `E0-05a` **Neutralización de auto-reparaciones automáticas 850 / 474:** Neutralizada la ejecución en segundo plano en `main_screen.dart` y `sync_service.dart`; `dryRun = true` por defecto (commit `de17323`).
- `E0-01` **Arnés de pruebas SQLite real en memoria:** Dependencia `sqflite_common_ffi` incorporada en `dev_dependencies` y validada en CI (commit `de17323`).
- `E0-02` **Dominio monetario, tuplas inmutables y saneamiento de caché de tasas (A-07):** Aceptada técnicamente en 8.ª reauditoría adversarial (`docs/rm-03/auditorias/octava-reauditoria-u1-u2-deepseek.md`). R-01, B-02, B-05, M-05, M-08, NEW-3b, N-09 y D-05 resueltos con 127 pruebas monetarias. CI Build 665 en verde (commit `b58965a`, run 42734265430) con visto bueno de César en *Rinde Más Dev*.
- `E0-03` **Integración en lectores móviles, pantallas y panel web (A-16):** Independencia estricta por moneda (D-04 / H-1), denominaciones visuales canónicas (D-07), bloqueo de `EUR + BS_USDT` en UI (A-04) y lectura sin invención de equivalencias (`resolvePersistedExpense` y `ResumenLenteMonetario`, A-16 / H-2). Centralización de `_convertBudgetToLens` resuelta dentro de este hito. Validado en dispositivo físico en *Rinde Más Dev* (Build 678, `docs/DOC_E0_03_LECTORES_MULTIMONEDA.md`).
- `E0-04` **Sincronización atómica `synced = 0`, tombstones remotos y CAS (A-09, A-15, S3.2):** CAS optimista con `marcarGastoSincronizadoCondicional`, defensa de tombstones `ConflictoTombstoneRemoto`, idempotencia post-crash `sonContenidoNegocioIdentico` con normalización canónica de categorías, allowlist estricta de metadatos en panel web y diálogo de confirmación de cambio de importe. Validado en dispositivo físico en *Rinde Más Dev* (Build 678, `docs/DOC_E0_04_SYNC_CAS_TOMBSTONES.md`).

---

## Hitos Recientes: IA por Voz, Seguridad, Reproducibilidad e Higiene
- `AI-05` **Dictado Continuo por Voz, Blindaje Determinístico de Fechas y Alineación de Período:** Buffer acumulativo de voz (`joinSpeechParts`, `shouldCommitPreviousSpeechSegment`) en `VoiceExpenseSheet` y `ChatScreen`, anclaje temporal determinista (`fecha_hoy` y `resolveSpokenExpenseDate`), y sincronización automática del filtro mensual en `GastoProvider.agregarGasto`. CI Build 692 en verde (commit `1fdd815`), Worker desplegado (`6709639`), validado en *Rinde Más Dev* (`docs/DOC_DICTADO_VOZ_CONTINUO.md`).
- **Seguridad de IA, Cuotas, Galería e Integridad (A1a, B2, C1, C2):** Validado en dispositivo físico en *Rinde Más Dev* (Build 672, commit `87c8da0`). Cuota compartida persistente en Cloudflare D1 (50/día por UID, 20.000 global, fail-closed, corte VET UTC-4, `/health` HTTP 200), copia persistente de comprobantes en álbum "Rinde Más" activada por defecto y saneamiento estricto de montos en `GeminiExtractionResult` con tolerancia 0.50 en visión.
- **Reproducibilidad y Congelación de CI/CD:** Flutter fijado en `3.47.9` en `.github/workflows/build_apk.yml`, `pubspec.lock` versionado con guarda anti-drift en CI, `cloud_functions` eliminado y logs desacoplados como artefacto `test_results.txt` (Builds 641 y 664, 638 pruebas, commit `5219134`).
- **Higiene de Repositorio y Documentación:** Purgados 2.115 archivos de `firebase_functions/node_modules/` del índice Git, `test_results.txt` desvinculado y añadido a `.gitignore`, `stash@{0}` (`wip-lote-4-ui`) descartado tras verificar integración en `59c1b64`, y reorganización documental (raíz con 6 `.md`, técnico en `docs/`, histórico en `docs/archive/2026-Q4/`, `docs/INDEX.md` y `docs/CODE_MAP.md` en Builds 701-702, commits `856aa67` y `e827d86`).
- **Selector de Mes Responsivo en AppBar:** Componente `AppBarMonthSelector` en Inicio, Gastos, Análisis y Más con 3 modos automáticos (`Completo`, `Compacto`, `Mínimo`) y protección `FittedBox` (CI Build 649, commit `0eb455a`, 22 pruebas).
- **Fase 5 (Web): Sincronización del Registro y Edición de Gastos con App Móvil:** Reorganización en 4 tarjetas idénticas a la app móvil, módulos `expense-money.js` y `category-classifier.js` con paridad al céntimo (C1–C6) y autoclasificación (Web Build 20, commit `14003f7`, `docs/DOC_SINCRONIZACION_PANEL_WEB.md`).
- **Comparador de Precios v2:** Esquema SQLite v19 (`descripcion_norm`), `findPriceHistory` (ventana 60 días), 3 prioridades de aviso y paridad web en `price-comparator.js` (CI Build 700, commit `02233c6`, `docs/DOC_COMPARADOR_PRECIOS.md`).
- **`UI-02` Rediseño Modular de la Pestaña "Más":** Arquitectura modular en `MoreScreen`, `MoreRatesCard`, `MoreToolsGrid` y `BcvLegalDisclaimerCard`, rejilla Bento 2x2 y diálogo "ELIMINAR" (CI Build 703, commit `cc89f5e`, `docs/DOC_MAS_REDISENO.md`).
- **Arquitectura de Arranque y Datos Local-First:** Cold start desacoplado en `main.dart`, `SyncCoordinator` (cerrojo, debounce 2s, throttle 5m) y `PendingLaunchAction` en `NotificationService` (13 pruebas dedicadas, `docs/DOC_ARRANQUE_LOCAL_FIRST.md`).
- `UX-14` **Estado Vacío Contextual Inteligente y Sincronización Temporal de Sesión:** Detección del último mes con compras (`obtenerUltimoMesConGastos()`), incentivo sin botón en mes actual vacío, flechas cronológicas según dirección temporal (`Icons.arrow_back` a la izquierda en meses futuros), `[Volver al mes actual]` en períodos históricos y restablecimiento tras >30 min de inactividad (Build 704, commit `873367e`).
- `E0-05b` **Protocolo de diagnóstico de datos existentes (Q01..Q20):** Consultas de solo lectura (`PRAGMA query_only = ON`, copia temporal con soporte WAL, sin PII) en `lib/domain/diagnostics/` y CLI `tool/diagnose_sqlite.dart`. Doc en `docs/DOC_E0_05B_DIAGNOSTICO_Q01_Q20.md`. CI en verde (build 707, `4dafbf9`) y validada por César (13/11/2026).
- `B1` **Endurecimiento de reglas de Firestore:** Reglas endurecidas con `diff()` en `firestore.rules`, suite `RT-01..RT-24` en verde (`43499032804`), auditoría read-only (`audit_firestore.yml`) y pruebas en producción aprobadas por César (13/11/2026).
- `UX-20` **Rediseño de Ítems en Revisión de Factura:** Iteración 2 validada en dispositivo (build 712, `18ae858`): fondo gris por ítem, etiqueta "Concepto" en negrita, categoría en caja alineada, total más grande y deshacer al eliminar. Doc en `docs/DOC_REDISENO_ITEMS_FACTURA.md`.
- **Herramientas Web Bloque 1 (Calculadora Cambiaria + Asistente IA en Panel Web):** Módulos puros (`expense-money.js`, `currency-calculator.js`, `ai-assistant.js`), componentes Astro (`CalculatorModal.astro`, `AiChatDrawer.astro`), 29 pruebas unitarias en CI (`deploy_web.yml`, build 32, run `44784979988`, `3df3104`) y cola de compras múltiples. Desplegado, verificado HTTP 200 en `https://rindemas.cesarluis.com/panel` y aprobado por César (20/11/2026). Doc en `docs/DOC_HERRAMIENTAS_PANEL_WEB.md`.
- `AI-06` **Imputación de IVA en Precios de Anaquel y Reparto por Mayor Resto (B-2):** Validada en dispositivo físico por César (APK build 732, run `44928418260`, SHA `d25af1d`; paridad Web build 33, run `44859265979`; Firestore build 5, run `44859266019`). Variante B-2 completa: cotejo al papel sin IVA + costo real `Con IVA` debajo, mini-selector `G · 16% ▾`/`R · 8% ▾`/`Exento ▾`, pausa del comparador ante `IVA no cuadra`, hoja `Ajustar IVA`, pie fiscal en 3 verificaciones, detector `sugerirCorreccionUnica` y guardado seguro. Doc en `docs/DOC_PRECIOS_ANAQUEL_IVA.md`.
- `AI-08` **Consejos Dinámicos en Tarjeta Asistente IA (Inicio):** Validada en dispositivo físico por César (21/11/2026, APK build 733, run `44928504292`, SHA `1ab66fa`; Worker `rindemas-gateway` `a3975df5`). Motor de señales ocultas de compra desde SQLite, tarjeta limpia de 2–4 líneas sin icono robot, botón copiar en Inicio y Chat, caché `v3` JSON estricta y profundización en vivo en `ChatScreen`. Doc en `docs/DOC_CONSEJOS_DINAMICOS_INICIO.md`.
- `AI-10` **Reporte funcional de respuestas de IA:** Botón "Reportar respuesta" con motivo y comentario opcional; escribe en la colección Firestore `ai_reports` con reglas propias y purga en el borrado de cuenta (APK build 731, run `44927415737`, SHA `ca86859`; reglas build 6; web build 34, HTTP 200). Cumple la política "Contenido generado por IA" de Google Play. Confirmado por César en Firebase (21/11/2026). Doc en `docs/DOC_REPORTE_RESPUESTAS_IA.md`.
- **Actualización de `README.md` a la arquitectura real (P2):** Eliminadas referencias obsoletas a Cloud Functions y archivos inexistentes; alineado con Flutter `3.47.9`, Cloudflare Workers (`rindemas-gateway`), Astro y `docs/CODE_MAP.md` (21/11/2026).

---

## Lanzamiento a Producción, UX, IA, Radar y Retención (Nov–Dic 2026)

### Fase 5: Lanzamiento Público a Google Play y Activación
- `REL-03` **Advertencia `android.hardware.screen.portrait` y salto a `v1.6.0` (Actualización #2 Prueba Cerrada):** *(CI verde: run `45626426264`, build `738`, SHA `e1303bb`)*. Inyección idempotente de `<uses-feature android:name="android.hardware.screen.portrait" android:required="false" />` en `AndroidManifest.xml` desde `.github/workflows/build_apk.yml` sobre `v1.6.0+5`.
- `REL-04` **Infraestructura de Aviso de Actualización sin Bugs de *Throttle*:** *(CI verde: run `45626426264`, build `738`, Web build `35`, SHA `e1303bb`)*. Caché persistente en `UpdateService`, aviso único no bloqueante en `MainScreen`, píldora y `Comprobar actualizaciones` en `Más`, y `Cache-Control: no-cache` para `/version.json` en `firebase.json`.
- `REL-05` **Salida Pública a Producción y Cierre Post-Aprobación (incl. Rotación de `upload key` P0):** *(Validada por César el 22/12/2026 — versión `749 / 1.6.0` **PUBLICADA en Producción el 16/12/2026 9:01 a. m.** en 20 países de América)*. Landing `rindemas.cesarluis.com` enlazada a Google Play (`4c33db6`, `78f21c0`), `version.json` activo en `1.6.0 / 749` (`HTTP 200`), `DAILY_RATES_TOPIC = "tasa_diaria"` desplegado en Worker (`cfa66d73`), y rotación de `upload key` validada (CI build `775`, run `50967576219`, SHA `a7ad11a`; nueva clave en Play Console, SHA-1 vieja eliminada en Firebase, `google-services.json` regenerado, 4 secretos de GitHub actualizados, Prueba interna y `Rinde Más Dev` verificados, y repo pasado a Privado). Ver `docs/DOC_ROTACION_UPLOAD_KEY.md`.
- **Código QR de Descarga en Landing (Desktop):** *(Commit `818bde5`, live en `rindemas.cesarluis.com`)*. Tarjeta con código QR apuntando a la ficha oficial de Google Play.
- **Correo de Bienvenida Automatizado:** *(Validada por César el 21/12/2026; CI verde: APK build `770` run `50804960933` SHA `8385906`, Web build `52` run `50804960955`, Reglas build `18`, Worker `476c46f7-6203-4108-88ea-c33f297fc4bf` en vivo con D1 `0002_welcome_emails.sql` y Resend en `avisos.rindemas.cesarluis.com`, 44/44 tests locales OK)*. Correo único de bienvenida con logo oficial, deduplicación HMAC-SHA256 en D1, purga `DELETE /welcome-email` al borrar cuenta y `privacidad.astro`/`eliminar-cuenta.astro` actualizados. Ver `docs/DOC_CORREO_BIENVENIDA.md`.

### Fase 6.2: Refinamiento UX, IA, Radar de Precios y Retención
- `UX-15` **Selector y Autocompletado de Comercios Frecuentes:** *(CI verde: APK build `746` run `47034372453` SHA `3ee856b`, Web build `38` run `47033756630` HTTP 200, Reglas build `11` SHA `c4de2a5`)*. Chips horizontales filtrables bajo `¿Dónde gastaste? (opcional)` en `ReviewExpenseScreen` (`FrequentCommerceChips`, agrupando variantes con `DatabaseHelper.getFrequentCommerces` y caché invalidable en `GastoProvider`) y `<datalist>` de comercios frecuentes en `panel.astro`.
- `UX-17` **Botón y Flujo de Referidos Simple ("Compartir Rinde Más por WhatsApp"):** *(CI verde el 19/12/2026: APK build `765` run `50523147294`, Web build `50` run `50523147157`, Reglas build `17` run `50523147086`, SHA `3d38810`)*. Fila **Recomienda Rinde Más** en `MoreScreen` (`wa.me` + fallback `SharePlus`, enlace directo a Google Play Store, 3 pruebas en `more_screen_test.dart`), botón en header + pie del Panel Web (`panel.astro`) y franja + footer en Landing (`index.astro`). Ver `docs/DOC_PLAN_UX17_COMPARTIR_WHATSAPP.md`.
- `UX-21` **Duplicar Gasto en Móvil y Panel Web (`ReviewExpenseScreen` + `panel.astro`):** *(Validada por César el 26/11/2026; CI verde: run `45626426264`, build `738`, Web build `35`, SHA `e1303bb`)*. Acción **Duplicar** en menú `⋮` de `ExpenseCard` (Inicio/Historial) y tarjeta web, abriendo `ReviewExpenseScreen` / `#modal-expense` con fecha y tasas de hoy, sin foto heredada, nuevo `uuid` y `SnackBar` con **Deshacer**. Ver `docs/DOC_UX21_DUPLICAR_GASTO.md`.
- `UX-22` **Modo Privacidad (Ocultar Montos desde AppBar y Panel Web):** *(App validada por César — APK build `785`, run `51125518074`, SHA `9843956`; Panel Web build `60`, run `51223084655`, SHA `d3ea364`)*. Botón rápido (`AppBarPrivacyButton` en Inicio/Gastos/Análisis + `#btn-toggle-privacy` en `panel.astro`) con estado persistente (`modo_privacidad` / `rindemas_privacy_mode_v1`) para ocultar/mostrar montos sin alterar los datos.
- `AI-07` **Refinamiento de UX en Chat del Asistente (Sugerencias Verticales y Botón Dinámico):** *(CI verde el 22/12/2026: APK build `786` run `51129206219`, Web build `58` run `51129206050`, Reglas build `28` run `51129205591`, SHA `a2b271a`)*. 3 sugerencias verticales en estado inicial dentro del flujo del chat (App Flutter y `AiChatDrawer`) que desaparecen al iniciar la conversación, más compositor estilo WhatsApp con botón circular dinámico y banner compacto de grabación en `ChatScreen`.
- `AI-11` **Evolución del Asistente IA Contextual — Etapa 0 (Inteligencia local):** *(Validada por César el 18/12/2026; CI verde: APK build `754` run `47408668984` SHA `b3b6002`, Panel Web SHA `caa273f`, Worker `796cec3a`)*. Unificadas señales `AI-08` entre Inicio y Chat normal con `ChatSignalSelector`, historial multi-mes bajo demanda (`resumen_mes_referenciado`, `resumen_rango_historico`), comparativa al inicio de mes, borrador persistente, coherencia fiscal `AI-06`, `contexto_temporal` en hora VE (`UTC-4`), guarda `proyeccion_confiable` y paridad en Panel Web. Ver `docs/DOC_PLAN_ASISTENTE_CONTEXTUAL_E0.md`.
- `AI-12` **Edición y Borrado Asistido de Gastos desde el Asistente IA (App + Worker + Panel Web):** *(Validada por César el 22/12/2026; CI verde: APK build `792`, run `51137709825`, SHA `5c58800`; Worker `adb5ee65`; Panel Web HTTP 200, 51/51 tests)*. Pre-resolución local determinista de candidatos (`gastos_candidatos`, máx. 10), tarjeta interactiva de confirmación en el chat (Antes → Después) con `Aplicar` / `Abrir gasto` / `Cancelar` (o `Eliminar` en rojo con soft-delete y sync), validación de vigencia (*stale check*), `SnackBar` con **Deshacer**, y derivación automática al formulario ante IVA desglosado, múltiples ítems, categorías mixtas o cambio de moneda/tasa. Ver `docs/DOC_PLAN_AI12_EDICION_BORRADO_CHAT.md`.
- `FIN-16` **Gastos Fijos / Recurrentes (`Mensual` y `Semanal`) + Pulido Integral de Panel Web:** *(Validada por César el 28/12/2026; CI verde: APK build `843` run `52356346231` SHA `cf71be1`, Web build `74` run `52363674085` SHA `4a02c87` HTTP 200, Reglas build `39` / deploy prod `52330294670`, Worker `16d43ff4`, 57/57 tests web y 51/51 tests Worker OK)*. Plantillas y ocurrencias en tablas separadas (`SQLite v21` + Firestore + `.zip`), motor compartido `CompromisosMes` listo para `FIN-15` (Cashea), Modelo B en App y Panel Web (`commitments-engine.js`, `CommitmentsModal.astro`, `CommitmentTemplateModal.astro`), barra superior web limpia con `Tasas de hoy`, selector de moneda sin salto, barras rectas, FAB blanco `Asistente IA` con borde degradado giratorio discreto, `Gastos` con búsqueda de artículos e insignia/filtro `Fijo`, notificaciones agrupadas y contexto `compromisos_por_venir_mes` en Chat IA (App, Web y Worker). Ver [`DOC_PLAN_GASTOS_FIJOS.md`](../../../docs/DOC_PLAN_GASTOS_FIJOS.md).
- `RADAR-01` **Radar de Precios e Historial de Variación:** *(Validada por César el 22/12/2026; CI verde: build `788`, run `51134973465`, SHA `3c81df6`, implementación `c41f348`)*. Pantalla dedicada (`PriceRadarScreen`) alimentada desde `items_gasto` (30–60 días en USD, sin migración SQLite) con accesos en `Más → Herramientas` y `_PriceComparisonLine`, tablero de `Cambios recientes` y frecuentes, agrupación por nombre base, tarjeta `Mejor precio registrado`, chips de orden/comercio y extracción determinista por regex (`kg`, `g`, `L`, `ml`, `cc`, multipacks y prefijos POS). Ver `docs/DOC_RADAR_PRECIOS.md`.
- `RADAR-02` **Ajuste Manual de Unidad/Envase en el Radar (`Medida ▾` + Fix Pesados `/kg`):** *(Validada por César el 26/12/2026; CI verde: build `802`, run `51494448214`, SHA `be4a0fd` sobre `99adf47`)*. Diccionario personal ligero persistido en `SharedPreferences` (`radar_measure_overrides_v1`, sin migración SQLite/Firestore y fuera de `.zip`/Panel Web en v1) accesible desde el detalle de un producto en `PriceRadarScreen` mediante hoja `Medida ▾` (`Pesado (/kg)`, `Envase con contenido` en `g/kg/ml/L` y `Automático`), corrección visual para productos 100% pesados (`/kg` y orden `Por kg`) y fix `_unitPriceUsd` para cantidades `< 0.5`. Ver `docs/DOC_RADAR_PRECIOS_02.md`.
- `RADAR-03` **Integraciones Cotidianas del Radar (`Gastos`, `Lista de Compras` y `Análisis`):** *(Validada por César el 26/12/2026; CI verde: build `800`, run `51232098117`, SHA `27d5859`)*. Atajo `Comparar "<término>" en Radar de Precios` en búsqueda de `ExpenseHistoryScreen`, referencia de mejor precio tocable (`Radar ›`) en ítems pendientes de `ShoppingListScreen` (`PriceRadarEngine.findBestMatchForShoppingItem`), y tarjeta `PriceRadarHighlightsCard` en `AnalysisScreen` con soporte para Modo Privacidad (`UX-22`). Ver `docs/DOC_RADAR_PRECIOS_03.md`.
- **Radar de Precios — Ventana `Todo` y Guardarraíl Histórico:** *(Validada por César el 28/12/2026; CI verde: APK build `835`, run `52306049756`, SHA `7161af6`)*. Toggle `[30 d | 60 d | Todo]` en `AppBar`, carga bajo demanda con caché, escalera de 3 pasos (`≤ 30 d` → `≤ 60 d` → `Última referencia`), supresión de variaciones `> 60 d`, `SliverList.builder`, `LEFT JOIN` SQLite y fix de botón Atrás de Android (detalle → tablero). Ver [`DOC_RADAR_PRECIOS_VENTANA_TODO.md`](../../../docs/DOC_RADAR_PRECIOS_VENTANA_TODO.md).
- `BACKUP-01` **Exportación e Importación Completa con Comprobantes (`.zip`):** *(Validada por César el 28/12/2026; CI verde: `build 788 · run #783`, run `51102267573`, SHA `711c15d`, `v1.7.0+5`, SQLite `v20` + fix `firestore_id` `33c29df`)*. Empaquetado JSON versionado con streaming en Isolate, validación SHA-256 contra ZIP hostil, fotos `recibo_*.jpg`, guardado nativo SAF (`ACTION_CREATE_DOCUMENT`), pausa de `SyncCoordinator` y fusión idempotente con hábitos. Ver [`DOC_RESPALDO_E_IMPORTACION.md`](../../../docs/DOC_RESPALDO_E_IMPORTACION.md).
- `RET-01` **Sistema de Hábitos Financieros — Entrega 1 (Rachas Protegidas App y Panel Web):** *(Validada por César el 22/12/2026; CI verde: APK build `772` run `50963975361`, Web build `53` run `50963975483`, Reglas build `20` run `50963975558`, SHA `569c753`)*. Tarjeta limpia en Inicio y Panel Web con ventana móvil de últimos 7 días, hoja/modal `"Mis hábitos"` con navegador `‹ Últimos 7 días ›`, `"Hoy no gasté nada"`, *Freeze* no retroactivo cada 7 días (máx. 2), puesta al día semanal y respaldo en cuenta Google (`v20` + `/users/{uid}/habitos/{docId}`). Ver `docs/DOC_HABITOS_RET01.md`.
- `RET-02` **Notificación Diaria Automática de Tasa de Cambio (L–V 8:30 AM VET):** *(Validada por César el 22/12/2026; CI verde: run `45450349971`, build `737`, SHA `47f661f`; Worker en vivo con `DAILY_RATES_TOPIC = "tasa_diaria"`)*. Cron en Cloudflare Worker (`30 12 * * 1-5`) consultando `USD BCV` y `USDT P2P`, deduplicación en D1, push vía FCM HTTP v1 con switch propio en `Más → Preferencias y datos → Notificaciones y avisos` y apertura directa en `CurrencyCalculatorScreen`. Ver `docs/DOC_NOTIFICACION_TASA_DIARIA.md`.

### Fase 7: Higiene Técnica y Arquitectura
- **Crear `ShoppingListProvider` / Repository (P2):** *(Validada por César el 26/12/2026; APK build `791`/`792`, SHA `6e64239`)*. `ShoppingListRepository` + `ShoppingListProvider` registrados en `main.dart`; `ShoppingListScreen`, `MoreScreen` y `ChatScreen` desacoplados de llamadas directas de lista a `DatabaseHelper`.
- **Eliminar binarios locales y `fix.py` (P3):** Cerrada el 22/12/2026; verificado que no existen `app-release.apk`, `scratch/*.apk` ni `fix.py` en disco.
