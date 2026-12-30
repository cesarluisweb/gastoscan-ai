# Ficha Oficial de Google Play Store: Rinde Más (v1.7.0 — ASO Optimizado)

Documento preparado para copiar y pegar directamente en Google Play Console. Actualizado el 28/12/2026 con las funciones de `v1.7.0 (848)` y palabras clave de alta intención para Venezuela.

---

## 1. Datos Principales de la Ficha

### Nombre de la aplicación (Máximo 30 caracteres)
```
Rinde Más: Control de Gastos
```
*(28 caracteres. Alternativa de prueba A/B futura: `Rinde Más: Gastos en Bs y $` — 27 caracteres).*

### Nombre de paquete / Application ID
```
com.cesarluis.rindemas
```

### Descripción breve (Máximo 80 caracteres)
```
Control de gastos y presupuestos para Venezuela en bolívares, dólares y euros.
```
*(78 caracteres exactos).*

---

## 2. Descripción Completa (Máximo 4000 caracteres)

```
Rinde Más te permite llevar el control real de tus gastos en Venezuela en Bolívares (Bs) y Dólares ($) a tasa oficial BCV y USDT, sin compartir datos bancarios ni contraseñas. Es 100 % gratis y sin anuncios: registra por voz, escanea facturas con IA y organiza tu presupuesto mensual sin calculadoras.

🎙️ REGISTRA SIN COMPLICACIONES: VOZ, FOTO O MANUAL
• Dictado por voz continuo: Anota gastos en la calle, pasajes o Pago Móvil hablando como si mandaras una nota de voz. La app separa montos, monedas y categorías sola.
• Escaneo de facturas con IA: Toma una foto al recibo del supermercado o farmacia y extrae cada producto con cantidad, precio e IVA automático.
• Duplicar en un toque: Repite compras frecuentes en segundos sin volver a escribir.

💵 MULTIMONEDA REAL: BOLÍVARES, DÓLARES, EUROS Y USDT
• Registra compras en Bolívares (VES), Dólares (USD), Euros (EUR) o USDT.
• Conversión automática con la tasa oficial del Banco Central de Venezuela (BCV) y referencia USDT (P2P) actualizadas todos los días.
• Calculadora cambiaria integrada y notificación diaria con la tasa del día.

📅 GASTOS FIJOS, PRESUPUESTO Y META DE AHORRO
• Controla tus gastos fijos y compromisos del mes (alquiler, internet, condominio, servicios) para saber cuánto dinero ya está comprometido.
• Define un presupuesto mensual con meta de ahorro y semáforo visual que te indica cuánto puedes gastar hoy sin quedarte corto antes de la quincena.
• Mantén el hábito sin estrés con tu racha semanal de registro.

🔍 RADAR Y COMPARADOR DE PRECIOS
• Los tickets de papel térmico se borran y los precios cambian cada semana. Busca cualquier producto o consulta el Radar de Precios para saber dónde te salió más barato y cuánto pagaste hace meses.

🤖 ASISTENTE FINANCIERO CON IA
• Pregúntale por chat en qué se te fue la quincena, cuánto gastaste en un comercio o cómo ajustar tu mes.
• Recibe consejos claros basados en tus gastos reales, sin hojas de cálculo.

🛒 LISTA DE COMPRAS INTELIGENTE
• Arma tu lista con autocompletado de tus productos frecuentes y precio de referencia antes de ir al mercado.
• Al registrar tu factura, la app detecta los artículos comprados y los tacha automáticamente.

🛡️ PRIVACIDAD TOTAL: CERO BANCOS, OFFLINE Y RESPALDO ZIP
• Nunca te pedimos claves bancarias, tarjetas ni acceso a tus cuentas.
• Funciona 100 % offline en tu teléfono (almacenamiento local) y liviana (≈20 MB).
• Modo Privacidad para ocultar montos con un toque si abres la app en público.
• Respaldo en la nube opcional vinculado a tu cuenta de Google y exportación/importación local en archivo ZIP.

💻 PANEL WEB SINCRONIZADO
• Consulta tus gráficos, exporta tus gastos y administra tu presupuesto desde la computadora o iPhone en rindemas.cesarluis.com/panel.

Descarga Rinde Más gratis hoy mismo y haz que tu dinero rinda más cada quincena.

---
Fuente de información y aviso importante:
Las tasas de cambio denominadas "Dólar BCV" y "Euro BCV" corresponden a información pública publicada por el Banco Central de Venezuela (BCV). Puedes consultar la fuente original en: https://www.bcv.org.ve/

Rinde Más es una aplicación independiente de finanzas personales. No representa, no está afiliada, respaldada ni patrocinada por el Banco Central de Venezuela (BCV) ni por ninguna otra entidad gubernamental o política. Las tasas mostradas son de carácter informativo y referencial para tus registros de gastos personales.
```

---

## 3. Formulario de Seguridad de los Datos (Data Safety en Google Play)

### URLs Obligatorias
* **URL de la Política de Privacidad:** `https://rindemas.cesarluis.com/privacidad`
* **URL de Solicitud de Eliminación de Cuenta y Datos:** `https://rindemas.cesarluis.com/eliminar-cuenta`

### Respuestas directas para completar el cuestionario obligatorio en Play Console (Seguridad de los Datos):

| Pregunta en Consola | Respuesta | Explicación y Justificación Técnica |
| :--- | :--- | :--- |
| **¿La app recopila o comparte datos de usuario?** | **Sí (Solo recopilación)** | Se recopilan datos exclusivamente para las funciones solicitadas por el usuario (respaldo en la nube opcional y procesamiento de comprobantes/chat con IA). |
| **¿Los datos se comparten con terceros?** | **No** | Cumple con las excepciones de Google Play: 1) Proveedores de servicios (Cloudflare y Google Gemini en modo gestionado de pago procesan datos en tránsito exclusivamente por cuenta del desarrollador sin fines comerciales ni publicitarios). 2) Excepción de transferencia dirigida por el usuario (en modo BYOK el usuario inicia y autoriza expresamente la conexión con su propia cuenta de Google AI Studio con advertencia previa). Ningún dato se vende ni comparte con redes de publicidad ni intermediarios. |
| **¿Los datos se transmiten mediante conexión segura (HTTPS/TLS)?** | **Sí** | Todo el tráfico entre la aplicación, Firebase, Cloudflare Gateway y las APIs viaja cifrado bajo HTTPS/TLS. |
| **¿Proporcionas una forma para que los usuarios soliciten que se eliminen sus datos?** | **Sí** | La app incluye botón directo (*Más > Eliminar cuenta y datos*) y existe URL pública externa para solicitarlo sin instalar la app (`https://rindemas.cesarluis.com/eliminar-cuenta`). |
| **¿Qué tipos de datos se recopilan?** | **1. Información personal (Nombre y correo)**<br>**2. Fotos y vídeos (Fotos de recibos)**<br>**3. Datos financieros/compras (Registros de gastos)** | • **Nombre y correo:** Opcional (solo si vincula Google Sign-In o email para respaldar).<br>• **Fotos:** Opcional (solo si usa la cámara/galería para escanear facturas con IA; procesadas efímeramente sin retención persistente en el servidor).<br>• **Historial de gastos:** Opcional (se guardan localmente en SQLite y se sincronizan cifrados en Firestore solo si el usuario activa respaldo). |
| **¿Los datos son necesarios o el usuario puede elegir si se recopilan?** | **Opcional en todos los casos** | La app es 100% funcional de forma local y offline sin crear cuenta, sin escanear con IA y sin sincronizar en la nube. |

---

## 4. Palabras Clave ASO (Búsquedas en Venezuela)

* `control de gastos venezuela`
* `gastos bolivares y dolares`
* `tasa bcv hoy` / `tasa bcv gastos`
* `calculadora bcv usdt`
* `escanear facturas ia`
* `dictar gastos por voz`
* `presupuesto familiar venezuela`
* `gastos fijos mensuales`
* `comparador de precios venezuela`
* `finanzas personales sin bancos`

---

## 5. Especificaciones de Assets Gráficos

* **Ícono de la aplicación:** 512 x 512 px (formato PNG de 32 bits, hasta 1 MB).
* **Gráfico de funciones / Imagen destacada (Portada):** 1024 x 500 px (PNG o JPEG, sin texto pequeño, ilustrativo).
* **Capturas de pantalla del teléfono:** Mínimo 2, idealmente de 6 a 8 en resolución 1080 x 1920 px (o 1080 x 2400 px).

---

## 6. Textos para Capturas de Pantalla (`v1.7.0`)

1. **Captura 1 (Inicio + Presupuesto + Multimoneda):**
   * *Titular:* **Controla tus gastos en Bs y $ a tasa BCV**
   * *Subtítulo:* Presupuesto mensual, meta de ahorro y saldo disponible en un vistazo.
2. **Captura 2 (Dictado por voz continuo):**
   * *Titular:* **Dicta tus gastos en la calle sin escribir**
   * *Subtítulo:* Habla como en WhatsApp y la app clasifica montos y monedas sola.
3. **Captura 3 (Escaneo de facturas con IA + IVA):**
   * *Titular:* **Toma foto a tu factura. La IA hace el resto**
   * *Subtítulo:* Extrae cada producto, cantidad, precio e IVA en segundos.
4. **Captura 4 (Gastos fijos y compromisos):**
   * *Titular:* **Ten claros tus gastos fijos del mes**
   * *Subtítulo:* Alquiler, internet y servicios organizados antes de la quincena.
5. **Captura 5 (Radar y comparador de precios):**
   * *Titular:* **Compara precios y recuerda cuánto pagaste**
   * *Subtítulo:* El papel se borra; tu historial te dice dónde te sale más barato.
6. **Captura 6 (Asistente IA + Lista de compras):**
   * *Titular:* **Tu asistente financiero y lista inteligente**
   * *Subtítulo:* Pregúntale en qué puedes ahorrar y tacha tus compras al instante.
7. **Captura 7 (Privacidad y Cero Bancos):**
   * *Titular:* **100 % sin bancos, offline y gratis**
   * *Subtítulo:* Modo Privacidad, respaldo ZIP y sincronización opcional en tu PC.

---

## 7. Notas para los Revisores de Google Play (App Access / Demo Notes)

```
Instrucciones para el revisor:
- La aplicación opera por defecto en modo local (SQLite) sin requerir registro ni inicio de sesión obligatorio.
- Todas las funciones principales (escaneo de comprobantes, presupuestos, lista de compras y asistente) son accesibles de forma inmediata.
- Para verificar la sincronización opcional con Google, puede utilizar cualquier cuenta de Google estándar en 'Más > Respaldo y Sincronización'.
- La app no solicita credenciales bancarias, accesos SMS ni números de tarjeta.
```

