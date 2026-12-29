---
trigger: glob
globs: "landing/**, firebase.json"
description: "Estándares de desarrollo web, enrutamiento en Astro, cabeceras de seguridad en Firebase Hosting y paleta de diseño."
---

# Estándares de la Landing Page y Panel Web (Astro + Firebase Hosting)

## 1. Configuración de Hosting y Enrutamiento Multi-Página
- **Enrutamiento Estático en Astro:** Prohibido utilizar reescrituras comodín de SPA (`"rewrites": [{"source": "**", "destination": "/index.html"}]`) en `firebase.json`. Para que subrutas como `/panel`, `/privacidad` o `/eliminar-cuenta` resuelvan limpiamente sus HTML estáticos (`dist/panel/index.html`), `firebase.json` DEBE incluir:
  ```json
  "cleanUrls": true,
  "trailingSlash": false
  ```
- **Prohibición de Binarios APK en Firebase Spark:** En el plan gratuito Spark, Firebase Hosting bloquea ejecutables con error HTTP 400. Queda terminantemente prohibido alojar o compilar archivos `.apk` en `landing/public/` o `landing/dist/`.
- **Redirección de Descargas de APK Directo a la Landing Oficial:** La distribución directa de archivos APK antiguos fuera de Google Play ha sido cerrada. En `firebase.json`, las rutas `/rindemas.apk` y `/app-release.apk` se mantienen configuradas como redirección HTTP 302 hacia la landing page oficial (`https://rindemas.cesarluis.com`) sin fragmentos `#anchor` ni enlaces a binarios externos, asegurando que las instalaciones legadas, enlaces antiguos y códigos QR impresos redirijan limpiamente a la web oficial en lugar de a descargas de APK descontinuadas.
- **Cabeceras de Seguridad Obligatorias:** Toda configuración de hosting en `firebase.json` DEBE incluir cabeceras estrictas de protección contra clickjacking y ataques MIME:
  - `X-Frame-Options: DENY`
  - `X-Content-Type-Options: nosniff`
  - `X-XSS-Protection: 1; mode=block`
  - `Strict-Transport-Security: max-age=31536000; includeSubDomains; preload`
  - `Referrer-Policy: strict-origin-when-cross-origin`
  - `Permissions-Policy: camera=(), microphone=(), geolocation=()`

## 2. Flujo de Despliegue y Publicación
- **Canal Único Autorizado:** GitHub Actions (`deploy_web.yml` para cambios web/reglas en ~50 s, y `build_apk.yml` al publicar una nueva versión móvil) es el único canal autorizado de despliegue a producción en Firebase Hosting.
- **Fuente Única de `version.json`:** El archivo `landing/public/version.json` controlado en el repositorio Git es la única fuente de verdad para el JSON publicado por Astro. El workflow `deploy_web.yml` no descarga ni preserva archivos remotos de producción, garantizando un control determinista de versiones sin dependencias de APKs antiguos.
- **Prohibición de Despliegue Local:** Prohibido ejecutar `firebase deploy --only hosting` en local salvo emergencia técnica expresa autorizada por César.
- **Compilación Local de Verificación:** En tareas de la web, compilar localmente con telemetría desactivada (`$env:ASTRO_TELEMETRY_DISABLED="1"; npm run build` en `landing/`) exclusivamente para confirmar que no hay errores de build antes de hacer `git push`.

## 3. Identidad Visual, Seguridad y Paridad con la App Móvil
- **Paridad Estructural en Formularios de Gasto:** Cualquier formulario del panel web que replique pantallas de la app móvil (como `ReviewExpenseScreen`) DEBE respetar estrictamente su orden de tarjetas: General (Fecha/Moneda) -> Artículos -> Monto Total -> Método de Liquidación/Pago. El catálogo de monedas debe respetar el orden canónico `USD -> VES -> USDT -> EUR`. Las opciones `BS_USDT` deben permanecer ocultas cuando la moneda sea `EUR`.
- **Apilamiento de Diálogos y Modales Superpuestos (Z-Index):** En modales anidados o cuadros de diálogo de confirmación/discrepancia que deban aparecer sobre otro modal (`#modal-expense` con `z-50`), está terminantemente prohibido usar clases inexistentes en la paleta por defecto de Tailwind (ej. `z-60`). Debe utilizarse siempre la notación de valor arbitrario de Tailwind junto con la propiedad en línea como salvaguarda: `class="... z-[100] ..." style="z-index: 100;"`.
- **Sanitización Obligatoria contra Inyecciones (XSS):** Todo dato textual proveniente de Firestore o entradas de usuario renderizado dinámicamente en el DOM (categorías, notas, tablas, modales) DEBE sanitizarse usando `escapeHtml(str)` para los caracteres peligrosos (`&`, `<`, `>`, `"`, `'`).
- **Paleta de Colores Web:** Usar estrictamente la paleta oficial de Rinde Más: amarillo (`#FACC15` / `#EAB308`) para acentos y botones principales, fondos limpios (`#F8FAFC` / `#FFFFFF`) y textos oscuros legibles (`#0F172A` / `#334155`). Prohibido el uso de tonos naranjas (con excepción del ámbar semafórico de precaución financiera `amber-600` / `#D97706` y `amber-100` en medidores y badges de presupuesto).
- **Representación Gráfica (Mockups):** Las vistas previas de la app móvil DEBEN presentarse dentro de un chasis de smartphone vertical (~20:9 con bordes redondeados y notch/cámara). Las capturas del panel web se representan con marco de navegador de escritorio.
- **Paridad de Negocio:** El panel web (`landing/src/pages/panel.astro`) debe mantener paridad matemática exacta con la app móvil: catálogo único de las 10 categorías canónicas de `AppConstants.categorias` y soporte para las 4 divisas (VES, USD, EUR, USDT) con tasas dinámicas.
- **Paridad de Metáforas, Colores e Iconos (App ↔ Web):** Todas las barras de presupuesto (general y categorías) siguen la metáfora de **batería** (saldo restante decreciente + reserva de ahorro), nunca doble barra de porcentaje gastado vs. mes transcurrido. Cada categoría conserva su color asignado en la app (no sustituir por semáforo unilateral en la web sin sincronizar con Flutter) y las acciones compartidas usan el mismo icono que la app móvil (ej. pulgar arriba `thumb_up` en `Hoy no gasté nada`).
- **Reactividad Multimoneda en el Panel Web (`panel.astro`):** Toda tarjeta, fila o tabla que represente transacciones o facturas (`renderBills`) DEBE renderizar su monto principal en el lente activo (`formatMoney(targetTotalLens, displayCurrency)`), nunca en la moneda original de registro (`totalOrig`, `moneda`). El subtexto secundario (`secondarySubtext`) debe adaptarse reactivamente:
  - Bajo lentes en divisa (`USD`, `USDT`, `EUR`): mostrar el monto original de caja si fue pagado en bolívares (`Orig: Bs. X.XX (Tasa: Bs. Y.YY)`) o la equivalencia en bolívares.
  - Bajo el lente `VES`: mostrar equivalencias en divisa (`≈ $X.XX BCV • X.XX USDT`) o el monto original si fue pagado en divisa dura (`Orig: $X.XX (Tasa: Bs. Y.YY)`).
  - La suma de los productos del desglose interno debe coincidir al céntimo en la misma divisa con el encabezado.

## 4. Jerarquía Visual de Llamados a la Acción (Hero)
- **Botón Principal Exclusivo (CTA Único):** En el Hero, mostrar únicamente la acción primaria (`Descargar en Google Play` en amarillo oficial `#FACC15`). Evitar botones secundarios distractores (como `Ver funciones`) que compitan con la conversión principal. Queda descontinuada la descarga directa de archivos APK en la web.
- **Botones Secundarios en Otras Secciones:** Cuando una sección inferior requiera botón secundario (canales, calculadora), usar contorno blanco (`bg-white hover:bg-slate-50 border border-slate-300 text-slate-800`), limitando colores de terceros (ej. verde WhatsApp `#25D366`) al icono vectorizado.
- **Microtexto Inferior:** Minimalista y orientado a prueba social y valor clave (ej. `★ 5,0 en Google Play · 100 % gratis y sin anuncios · ≈20 MB`), sin repetir texto del botón principal.

## 5. Invariantes de Arquitectura y Resiliencia del Panel Web
- **Jerarquía Fija de Capas (`z-index`):** Todos los drawers, modales y toasts del panel deben declarar clase arbitraria de Tailwind junto con `style="z-index: N;"` siguiendo esta escala estricta:
  - Drawers laterales (ej. `#drawer-ai-chat`): `z-[85]`
  - Modales de herramientas (ej. `#modal-calculator`): `z-[90]`
  - Formulario de gasto (`#modal-expense`): `z-[95]` (siempre por encima de drawers y herramientas)
  - Diálogos de decisión o confirmación (`#modal-discrepancy-decision`, `#modal-chat-*`): `z-[100]`
  - Toasts flotantes (`#panel-toast`, fondo `#FACC15` y texto `#111827`): `z-[110]`
- **Componentes Astro de Marcado Puro:** Los modales y drawers extraídos en `landing/src/components/*.astro` no deben incluir etiquetas `<script>` propias; todo el estado compartido y los listeners residen en el `<script>` coordinador de `panel.astro`, importando la lógica pura desde `landing/src/lib/`.
- **Calendario en Hora de Venezuela (VET / UTC-4):** Prohibido usar `new Date().toISOString().substring(0, 10)` o `new Date().getDate()` del navegador para fechas de gastos, atributos `.max` o cálculo de días del mes en `panel.astro`. Usar siempre `getVenezuelaTodayIso()` y `getDefaultExpenseDateForMonth()` de `landing/src/lib/ai-assistant.js`.
- **Coma Decimal vs. `type="number"` y Prefills Seguros:**
  - Prohibido aplicar `parseAmount` con coma venezolana sobre `<input type="number">` (Chrome rechaza la coma y devuelve `""`). Los inputs que acepten formato venezolano (`1.234,56`) deben usar `type="text" inputmode="decimal"`; los prefills hacia `#modal-expense` (`type="number"`) deben inyectar strings numéricos con punto decimal (`.toFixed(2)`).
  - Todo listener de apertura con parámetro opcional (`openExpenseModal(prefill = null)`) debe envolverse en arrow (`() => openExpenseModal()`) y validar un marcador explícito (`prefill.__isExpensePrefill === true`) para evitar leer un `PointerEvent` como datos.
- **Fuente Única Fiscal y Contratos Seguros:**
  - Usar un único predicado de impuestos en toda la web: `isTaxItem` (`price-comparator.js`), en el cual delega `isTaxDescription` (`category-classifier.js`).
  - Las peticiones a `/chat-analyst` deben enviar `messages` con el contrato exacto `{ role: 'user' | 'assistant', text: string }` (nunca `content` ni `model`).
  - Renderizar campos provenientes de IA o Firestore (como `comercio` e `items[].descripcion` en tarjetas) mediante nodos DOM seguros (`textContent`) o `escapeHtml` estricto.
- **Refresco de Datos sin `onSnapshot` Permanente (Cuota Spark):** En `panel.astro`, reflejar cambios remotos mediante auto-refresco en `visibilitychange` (throttle `30 s`) + botón manual `Actualizar`. Para evitar carreras al cambiar rápido de mes durante una carga en vuelo, prohibido descartar llamadas con un simple `if (isLoading) return;`: registrar `pendingDashboardReload = true` y relanzar en `finally`.
- **Claridad Visual y Densidad en `panel.astro`:**
  - Evitar métricas duplicadas entre KPIs y bloques inferiores: cada tarjeta responde a un único concepto (`Gastado` solo gasto + `%` + Bs.; `Disponible` saldo libre y límite; `Margen por día` ritmo diario; `Meta de ahorro` reserva y presupuesto total).
  - Todo gráfico o indicador (`Batería`, `Evolución diaria`, `Racha`) debe incluir etiquetas directas, leyenda compacta o tooltips claros (ej. días `Lu/Ma/Mi/Ju/Vi/Sá/Do`, `protectores` con tooltip y leyenda de íconos).
  - En `Facturas del mes`, renderizar filas compactas de 1 línea principal, agrupar acciones secundarias (`Editar`, `Duplicar`, `Eliminar`) en menú `⋮` y mostrar el artículo en línea (sin desplegable) cuando la factura tenga un solo ítem.
- **Higiene Móvil (`360 px`) en `panel.astro` (Login y Dashboard):** En pantallas `< 640 px`, mantener el header en una sola línea (`whitespace-nowrap`, ocultar el pill `Panel Web` en móvil), usar separadores simétricos `flex-1` a ambos lados en formularios (`o con correo`) y apilar KPIs en 1 columna (`grid-cols-1 sm:grid-cols-2 lg:grid-cols-4`) para no truncar montos en bolívares.
- **Modo Privacidad en Panel Web (`UX-22`):** Usar `formatMoneyView(amount, currency)` en toda vista de lectura (KPIs, batería de presupuesto, evolución diaria, categorías y facturas/ítems) y reservar `formatMoney` para modales de edición y cálculos internos. El estado se persiste en `localStorage` (`rindemas_privacy_mode_v1`) desde `#btn-toggle-privacy`.
- **Sin botones duplicados en una misma tarjeta:** Si dos enlaces o botones de una tarjeta abren el mismo modal (ej. `Mis hábitos →` e `Historial →` en la tarjeta de racha), dejar solo uno visible.
- **Barras de Progreso con Borde Derecho Recto (Paridad App ↔ Web):** En `panel.astro` (`#progress-bar-fill`, `#progress-commitments-band` y barras por categoría), el riel exterior conserva `rounded-full overflow-hidden`, pero los rellenos interiores **NO deben llevar `rounded-full` ni `rounded-r-full`** para mantener el corte derecho recto igual que en Flutter.
- **Selectores Segmentados Sin Salto de Ancho (`#panel-lens-selector`):** En selectores tipo pill, prohibido alternar `font-medium` ↔ `font-bold` o usar `transition-all` al cambiar de opción (genera encogimiento visual de 1 ms). Mantener peso uniforme (`font-semibold`), borde reservado (`border-[#FACC15]` activo vs `border-transparent` inactivo) y `transition-colors`.
- **Cabecera Despejada, Datos Neutros y Jerarquía del FAB en `panel.astro`:**
  - Ocultar el botón `Hoy` cuando ya se visualiza el mes actual y compactar utilidades (`Actualizar`, `Ocultar`, `Personalizar`) en botones de ícono `32×32` con tooltip.
  - Presentar indicadores informativos no clicables (ej. `Tasas de hoy`) en cinta neutra unificada (`bg-slate-50 border divide-x`) sin hover ni aspecto de botón.
  - Reservar el relleno amarillo primario (`#FBF18F` con borde `#FACC15`) para la acción principal (`+ Registrar gasto`); el botón flotante `Asistente IA` usa fondo blanco limpio sin círculo amarillo en el ícono y borde degradado giratorio discreto (`ai-fab-shell`).

## 6. Detalles de UI e Iconografía en la Landing
- **Acordeones `<details>` clicables de borde a borde:** En tarjetas de FAQ (`<details>`/`<summary>`), colocar el padding en `<summary>` (con `w-full select-none list-none [&::-webkit-details-marker]:hidden`) y en el `<p>` interno, nunca en `<details>`. Añadir `overflow-hidden` al `<details>` para que toda la card cerrada responda al clic y el texto abierto siga seleccionable.
- **Flechas de enlace externo en SVG:** Prohibido usar el carácter Unicode `↗` en botones o enlaces de la landing (Windows/Chrome lo renderiza como emoji `[↗]`). Usar siempre un SVG lineal (`w-3.5 h-3.5` o `w-4 h-4`, `stroke="currentColor"`).
- **Logos de terceros fieles:** No dibujar a mano iconos de marcas externas (ej. PayPal, Binance). Descargar el SVG oficial y guardarlo en `landing/public/icons/`.
- **Banderas en SVG oficial:** No simular banderas con franjas CSS ni usar emojis de bandera (Chrome en Windows los renderiza mal). Descargar el SVG oficial (ej. `flag-icons`) en `landing/public/icons/` y mostrarlo con `<img>`.
- **Sobriedad en tarjetas de apoyo (`#donar`):** Mantener bordes neutros uniformes en todas las tarjetas y evitar pastillas de "Recomendado". El botón amarillo (`#FACC15`) es suficiente para destacar la opción principal.

## 7. SEO, Analítica y Descubribilidad Pública
- **Herramientas conectadas (propiedad `https://rindemas.cesarluis.com/`):**
  - **Google Search Console (GSC):** verificado mediante etiqueta `<meta name="google-site-verification" ...>` en `index.astro` y sitemap `sitemap-index.xml`.
  - **Bing Webmaster Tools:** sincronizado desde GSC con `sitemap-index.xml`.
  - **Google Analytics 4 (GA4):** ID de medición `G-CEJTFH6DNY` (eventos `click_google_play`, `click_panel_web`, `click_calculadora_bcv`, `share_whatsapp`).
  - **Cloudflare Web Analytics:** beacon sin cookies en páginas públicas.
- **Aislamiento de privacidad (`/panel` sin rastreo):** GA4 y Cloudflare Web Analytics solo se cargan en páginas públicas (`index.astro`, `calculadora-dolar-bcv.astro`), **nunca** en `/panel` ni en vistas privadas de finanzas. Cualquier uso de cookies de analítica en páginas públicas debe quedar declarado en `landing/src/pages/privacidad.astro`.
- **Sitemap automático y URLs canónicas (`@astrojs/sitemap`):** Dado que `firebase.json` usa `"cleanUrls": true` y `"trailingSlash": false`, `astro.config.mjs` debe excluir `/panel` y `/eliminar-cuenta` y normalizar en `serialize(item)` eliminando la barra final `/` en rutas distintas a la raíz para coincidir exactamente con `<link rel="canonical">`. `landing/public/robots.txt` debe apuntar a `https://rindemas.cesarluis.com/sitemap-index.xml`.
- **Archivo `llms.txt`:** Mantener actualizado `landing/public/llms.txt` cuando cambien funciones principales, precios o rutas públicas de la landing.
- **Simetría en reseñas (`reviews.js`):** Al agregar o retirar reseñas reales, mantener el contenedor en `#resenas` con `flex flex-wrap justify-center` para preservar simetría tanto en número par como impar de tarjetas.
