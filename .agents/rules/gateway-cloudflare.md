---
trigger: glob
globs: "{cloudflare_worker/**,workers/**}"
description: "Estándares de seguridad, validación de JWT, observabilidad y cuotas en Cloudflare Workers (rindemas-gateway)."
---

# Gateway Serverless de IA (Cloudflare Workers)

## 1. Arquitectura de Seguridad y Autenticación
- **Validación Criptográfica de Tokens (JWT):** Todo endpoint privado (`/analyze-receipt`, `/chat-analyst`) debe validar la firma del Firebase ID Token usando Web Crypto nativo (`crypto.subtle`) contra las claves públicas JWKS de Google (`https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com`).
- **Control de Tasa y Cuota Diaria (Rate Limiting):** Limitar las peticiones privadas a un máximo de 30 solicitudes por minuto y un tope de seguridad diario invisible de 50 solicitudes/día por `uid` para la clave compartida (con bypass para claves personalizadas BYOK), retornando HTTP 429 con `dailyLimitReached: true`. En rutas públicas frecuentes (`/tasas`), aplicar límite de tasa estricto por IP de origen (máximo 60 peticiones/minuto).
- **Protección contra Cargas Excesivas (Payload Size Caps):** Todo endpoint debe validar de forma defensiva la cabecera `content-length` y limitar el cuerpo leído (`readJsonBodyWithLimit`) antes de parsear JSON (máximo 8 MB en análisis de imágenes/recibos y 512 KB en endpoints de texto/chat). Si se supera el límite, rechazar inmediatamente con HTTP 413.
- **Gestión de Secretos:** La clave `GEMINI_API_KEY` reside exclusivamente en los secretos de Cloudflare Workers (`npx wrangler secret put GEMINI_API_KEY`). Prohibido escribir claves literales en código, repositorios o variables no cifradas.

## 2. Integración con Google Gemini API
- **Exclusividad Flash-Lite:** La cadena de fallback `FALLBACK_MODELS` debe limitarse estrictamente a versiones ligeras explícitas: `gemini-3.1-flash-lite` y `gemini-3.5-flash-lite`. Prohibido incluir modelos pesados (3.8 Flash, Pro) o alias `latest` en la cadena para evitar bloqueos por cuotas mínimas y proteger los costes operativos.
- **Autenticación con Encabezado `x-goog-api-key`:** Las peticiones a `generativelanguage.googleapis.com` (tanto en Cloudflare Workers como en validaciones directas de cliente) deben autenticarse exclusivamente mediante la cabecera HTTP `x-goog-api-key: <KEY>`. Queda prohibido enviar la clave en la URL (`?key=`) o en cabeceras `Authorization: Bearer` (para evitar registro de claves en URLs y el error `401 UNAUTHENTICATED`).
- **Sanitización Estricta de Credenciales:** Toda clave leída de `env` o de cabeceras entrantes (`x-custom-gemini-key`) DEBE sanitizarse con `.trim().replace(/[\r\n\t ]+/g, "")` antes de enviarse a Google para evitar rechazos por saltos de línea invisibles o espacios.

## 3. Observabilidad, Diagnóstico y Despliegue
- **Observabilidad Declarativa en `wrangler.toml`:** `wrangler.toml` DEBE incluir siempre:
  ```toml
  [observability]
  enabled = true
  head_sampling_rate = 1
  ```
  Esto garantiza la captura de métricas, errores y latencias automáticamente en cada despliegue.
- **Blindaje del Endpoint `/health`:** El endpoint `/health` debe ser estrictamente pasivo (retornando solo estado estático y modelos). Prohibido exponer prefijos de claves (`key_prefix`) o permitir parámetros de consulta no autenticados (`?test=...`) que ejecuten llamadas reales a Google consumiendo cuota.
- **Telemetría y Cabeceras de Respuesta:** El Worker debe registrar en telemetría el modo de escaneo (`texto` vs `vision`), tokens y latencia, y exponer las cabeceras HTTP `x-receipt-mode` y `x-receipt-image-kb`.
- **Contexto de Ejecución de Wrangler:** Al desplegar el worker (`npx wrangler deploy`), el comando DEBE ejecutarse con directorio de trabajo en `workers/` (o `cloudflare_worker/`) o especificar explícitamente el flag `--config workers/wrangler.toml`.

## 4. Notificaciones Push FCM HTTP v1 y Wrangler Multi-Cuenta
- **Prohibido `click_action: "FLUTTER_NOTIFICATION_CLICK"` sin `<intent-filter>`:** No incluir `click_action` en `android.notification` salvo que `MainActivity` declare esa acción en `AndroidManifest.xml`; omitirlo usa el launcher intent nativo y entrega el mapa `data` a `onMessageOpenedApp` y `getInitialMessage`.
- **Compatibilidad de `channel_id` con versiones legadas:** Incluir `android.notification.channel_id` solo al enviar a topics exclusivos de versiones que pre-crean ese canal (ej. `tasa_diaria` en `v1.6.0+`). Al enviar a topics generales con instalaciones previas (`anuncios_generales`), omitir `channel_id` para evitar descartes silenciosos en Android 8+.
- **Binario local y cuenta oficial de Wrangler en Windows:** Invocar `.\workers\node_modules\.bin\wrangler.cmd` con `--config workers/wrangler.toml` y `$env:CLOUDFLARE_ACCOUNT_ID = '6e78bd7e5a727af4d25d02a70554909f'` (`Cesarluispuntocom@gmail.com`), evitando `npx wrangler` desde la raíz. Cargar `FIREBASE_SERVICE_ACCOUNT_JSON` únicamente vía `wrangler secret put` sin escribir ni imprimir el JSON en el repositorio.

## 5. Correos Transaccionales y Deduplicación en D1 (Resend)
- **Destinatario desde JWT verificado y refresco forzado:** Todo endpoint de correo (`/welcome-email` y futuros avisos) debe leer `email`, `email_verified` y `sign_in_provider` exclusivamente del Firebase ID Token validado por JWKS (nunca del cuerpo HTTP). En Flutter y Panel Web, invocar `user.getIdToken(true)` inmediatamente después de `linkWithCredential` o `signInWithPopup` para asegurar claims actualizados.
- **Sin PII ni SHA-256 simple en D1:** Prohibido guardar correos en texto plano o con SHA-256 simple (reversible por diccionario) en Cloudflare D1. Usar siempre **HMAC-SHA256** con secreto dedicado (`EMAIL_HASH_PEPPER`).
- **Reservas resilientes e idempotencia:** Toda fila en estado `'sending'` en D1 debe admitir *takeover* atómico tras 10 minutos, devolver `202 { inProgress: true }` ante concurrencia reciente (para que el cliente no marque bandera local prematuramente) y enviar `Idempotency-Key` a Resend.
- **Pruebas locales obligatorias y secretos:** GitHub Actions no ejecuta `workers/npm test`; correrlo localmente antes de cada push o `wrangler deploy`. En `wrangler secret put <NOMBRE>`, pasar siempre el nombre literal del secreto (ej. `RESEND_API_KEY`) y pegar el valor solo en el prompt interactivo.
