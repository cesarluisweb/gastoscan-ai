---
trigger: model_decision
description: "Consultar al redactar o modificar textos de interfaz, modales, notificaciones push, reportes exportados o vocabulario de facturas, fotos y comprobantes."
---

# Consistencia de Marca Global y Terminología Oficial

## 1. Identidad de Marca Oficial
- **Nombre Oficial Único:** El nombre oficial y definitivo de la aplicación es **Rinde Más** (`AppConstants.appName`).
- **Prohibición de Nombres Anteriores:** Queda estrictamente prohibido utilizar nombres anteriores (como *GastoScan AI*, *GastosCan AI* o *GastoScan*) en pantallas, botones, reportes exportados (Markdown, CSV), modales, notificaciones o documentación pública.

## 2. Terminología Estricta: Prohibición de "Tickets"
- **Regla Fundamental:** Queda terminantemente prohibido utilizar el término **"tickets"** para referirse a los comprobantes de compra. En español venezolano y neutro debe utilizarse siempre **"facturas"** o **"comprobantes"**.

## 3. Ciclo de Vida Terminológico de Escaneo
Para garantizar coherencia y precisión en la experiencia de usuario, los términos se rigen estrictamente por la fase del flujo:

| Fase del Flujo | Término Obligatorio | Ejemplos de Microcopy | Prohibiciones Específicas |
|---|---|---|---|
| **Pre-Análisis** (Captura, Cola, En proceso, Sin conexión, Pausado) | **"Foto(s)"** o **"Imágenes"** | *"Analizando foto(s) con IA..."*<br>*"3 fotos guardadas sin conexión"*<br>*"Fotos en cola"* | Prohibido decir "factura(s)" o "ticket(s)" (la app aún no ha analizado la imagen ni sabe cuántas facturas contiene). |
| **Post-Análisis** (Revisión de gastos, Notificaciones push, Guardado) | **"Factura(s)"** | *"Factura lista para revisar"*<br>*"2 facturas listas"*<br>*"Guardar factura"* | Prohibido decir "ticket(s)" o "comprobante(s)". Prohibido mezclar términos en un mismo diálogo. |
| **Histórico / Guardado** (Detalle de gasto, Galería, Adjuntos) | **"Comprobante(s)"** | *"Adjuntar comprobante"*<br>*"Ver comprobante"*<br>*"Galería de comprobantes"* | Prohibido en botones o banners durante la captura o análisis activo. |

- **Prohibición de Mezcla:** Queda prohibido titular un modal como "Comprobante" si los botones de acción dicen "Guardar Factura". El vocabulario debe mantenerse uniforme en toda la vista.
- **Avisos Neutros en Cola de Procesamiento:** En SnackBars y banners de progreso de cola, referirse a "imágenes" o "comprobantes" (ej. *"Analizando imagen con IA..."*), evitando asumir que una fotografía física corresponde únicamente a una sola factura.

## 4. Terminología Oficial de Monedas y Tasas
- **Nomenclatura Canónica Completa:** En toda vista de selección, menús desplegables, barras de lentes, tarjetas de tasas y comparativas cambiarias, los nombres de moneda deben expresarse estrictamente como:
  - `USD BCV`
  - `VES Bs.`
  - `USDT P2P`
  - `EUR BCV`
- **Regla de Textos Explicativos Entre Paréntesis:**
  - En barras de lentes, cabeceras, tablas y botones segmentados, queda estrictamente prohibido añadir sufijos explicativos para evitar desbordamientos en pantallas angostas.
  - Exclusivamente en el selector de moneda predeterminada de la pantalla Más (`MoreScreen`), se utilizan las descripciones concisas aprobadas:
    - `USD BCV (Dólar oficial)`
    - `VES Bs. (Bolívares)`
    - `USDT P2P (Dólar digital)`
    - `EUR BCV (Euro oficial)`
- **Prohibición de "Binance" y Marcas Comerciales:** Queda terminantemente prohibido utilizar nombres comerciales como "Binance" en la interfaz gráfica de tasas (`USDT Binance`, `Dólar de Binance`). Su uso expone la app a rechazos en Google Play Store por infracción de propiedad intelectual y suplantación de marca.
- **Prohibición del Término "Dólar Paralelo":** Prohibido usar "dólar paralelo" en microcopy de tasas debido a la connotación informal de DolarToday y a que USDT es un activo digital indexado, no divisa fiat en efectivo. Utilizar siempre `USDT P2P` o `Dólar digital`.
- **Nomenclatura Corta para Espacios Compactos:** Cuando el espacio físico no permita los nombres completos (ej. filas estrechas de 4 botones, chips en formularios o modales de gastos), se deben utilizar exclusivamente los códigos canónicos de 3-4 letras: `USD`, `VES`, `USDT`, `EUR`.

## 5. Redacción de Notificaciones Push (Pantalla de Bloqueo 360 dp)
- **Dato accionable en la 1.ª línea:** El título en negrita de Android se trunca cerca de 34–38 caracteres. En avisos diarios de tasa de cambio, colocar la tasa principal directamente en el título (`Tasa de hoy · USD BCV Bs. X`) y la referencia secundaria al inicio del cuerpo (`USDT P2P Bs. Y · Toca para calcular`), omitiendo `EUR BCV` para lectura inmediata sin truncamiento.

## 6. Avisos de Discrepancia No Bloqueante (Anti-Parálisis)
- **Confirmar primero el dato seguro:** Ante descuadres parciales que no impiden guardar (ej. IVA por revisar en facturas), indicar explícitamente que el total del gasto se guardará exacto.
- **Tono neutro sin culpa:** Evitar títulos o estados alarmistas (*"El IVA no cuadra"*, *"Error"*). Preferir fórmulas accionables (*"IVA por revisar"*, *"Guardar con IVA aparte"*).
- **Acción principal hacia adelante:** En diálogos de confirmación no bloqueante, el botón primario debe completar el guardado (`Guardar factura`) y el secundario abrir directo la hoja de ajuste (`Revisar IVA` → `Ajustar IVA por artículo`), nunca cerrar a ciegas.

## 7. Correos Transaccionales HTML (Vista Previa, Marca y Gmail)
- **Vista previa autocontenida antes de publicar:** Antes de commitear o desplegar cambios en correos HTML, generar una vista previa `.html` en el directorio de artefactos con las imágenes locales inyectadas en base64 (`data:image/png;base64,...`) para evitar bloqueos `file:///` del navegador y validar diseño y texto con César.
- **Identidad y prioridad de la App:** Todo correo oficial debe incluir el logo (`https://rindemas.cesarluis.com/logo-80.png`) sobre cabecera amarilla con texto negro (`DESIGN.md`), priorizar el uso de la **app móvil** (mencionando el Panel Web solo como opción secundaria) y usar íconos sociales en **PNG alojados en `https://rindemas.cesarluis.com/icons/`** (`mail.png`, `instagram.png`, `tiktok.png`, `x.png`), nunca `<svg>` inline (Gmail los elimina).
