# Correo de Bienvenida Automatizado (App + Worker + Panel Web)

> **Estado:** `Pendiente de validación 🧪` *(CI verde: APK build `767` run `50528174166` SHA `79186a9`, Web build `51` run `50527773550` SHA `153a06c` HTTP 200, Reglas build `18` run `50527773553`, Worker 44/44 tests locales OK)*.
> **Pendiente operativo:** Configurar DNS/secretos de Resend, aplicar migración D1, desplegar Worker y validar en dispositivo.
> **Clasificación (`AGENTS.md` §4):** Tarea crítica (flujo post-autenticación, privacidad y comunicación externa). Solo César la marca `Completada ✅`.

---

## 1. Arquitectura y Seguridad

- **Sin salir de Firebase Spark ni añadir dependencias:** El envío se despacha desde el Cloudflare Worker existente (`rindemas-gateway`) mediante `fetch` nativo hacia la API de **Resend**.
- **Destinatario desde JWT verificado (cero *open relay*):** `POST /welcome-email` ignora el cuerpo HTTP y extrae `sub`, `email`, `email_verified`, `name` y `firebase.sign_in_provider` exclusivamente del Firebase ID Token validado por JWKS (`verifyFirebaseToken`). Exige `email_verified === true` y `sign_in_provider === "google.com"`.
- **Independiente de cuota Gemini:** La ruta `/welcome-email` se evalúa después de `verifyFirebaseToken` y antes de `checkDailyQuota` de Gemini y del chequeo `if (!geminiKey)`.
  - *Cambio de comportamiento documentado en `workers/src/index.js`:* Al mover `if (!geminiKey)` exclusivamente a `/analyze-receipt` y `/chat-analyst`, el endpoint pasivo `GET /health` ahora devuelve `200` incluso si faltara `GEMINI_API_KEY` (antes devolvía `500`).
- **Privacidad y deduplicación en Cloudflare D1 (`workers/migrations/0002_welcome_emails.sql`):**
  - Nunca almacena correos en texto plano. Guarda `uid` (`PRIMARY KEY`) y `email_hash` (`UNIQUE`), calculado con **HMAC-SHA256** sobre `email.trim().toLowerCase()` usando el secreto `EMAIL_HASH_PEPPER`.
  - **Reserva atómica + recuperación de `'sending'` huérfano:** `INSERT OR IGNORE` reserva el envío con `status = 'sending'`. Si otro request llega mientras sigue en curso (≤ 10 min), recibe `202 { sent: false, inProgress: true }` (el cliente no marca bandera local). Si una fila `'sending'` supera 10 minutos, el siguiente intento ejecuta *takeover* atómico.
  - **Idempotencia en Resend:** Envía cabecera `Idempotency-Key: welcome-<uid>` para evitar duplicados ante timeouts de red.
  - **Tope diario global conservador:** `DAILY_WELCOME_EMAIL_LIMIT = 90` en la tabla `usage` (`scope = 'welcome_email:global'`). Cuenta intentos de envío; el rollback de `welcome_emails` ante error `5xx` no devuelve el cupo diario (protección conservadora del plan gratuito de 100/día en Resend).
  - **Derecho al olvido (`DELETE /welcome-email`):** Al eliminar cuenta desde la app (`SyncService.eliminarCuentaYDatos`), se invoca `WelcomeEmailService.deleteRemoteRecord(user)` antes de `user.delete()` para purgar la fila del `uid` en D1.

## 2. Archivos Modificados y Creados

| Capa | Archivo | Función |
|---|---|---|
| Privacidad web | `landing/src/pages/privacidad.astro` | Declara correo único de bienvenida, Resend y hash HMAC-SHA256 en D1 |
| Eliminación web | `landing/src/pages/eliminar-cuenta.astro` | Añade fila de purga del registro técnico en Cloudflare D1 |
| Migración D1 | `workers/migrations/0002_welcome_emails.sql` | Tabla `welcome_emails` (`uid`, `email_hash`, `status`, `message_id`) |
| Worker | `workers/src/welcome_email.js` | Validación JWT, HMAC-SHA256, reserva/*takeover*, Resend, plantilla HTML+texto |
| Worker | `workers/src/index.js` | Rutas `POST /welcome-email` y `DELETE /welcome-email`; `/health` independiente de Gemini |
| Worker config | `workers/wrangler.toml` | `WELCOME_EMAIL_FROM`, `WELCOME_EMAIL_REPLY_TO` y comentarios de secretos |
| Worker tests | `workers/test/welcome_email.test.js` | 10 pruebas unitarias con Fake D1 (`node --test`) |
| Flutter | `lib/services/welcome_email_service.dart` | Disparo no bloqueante (`getIdToken(true)`, `ConnectivityService.isConnected()`, `202`) y purga D1 |
| Flutter | `lib/services/sync_service.dart` | Disparo en `vincularCuentaGoogle` (solo vinculación nueva) y purga en `eliminarCuentaYDatos` |
| Flutter tests | `test/services/welcome_email_service_test.dart` | 6 pruebas unitarias con `MockClient` |
| Panel Web | `landing/src/pages/panel.astro` | Disparo no bloqueante si `getAdditionalUserInfo(result)?.isNewUser === true` |

> **Nota sobre CI (`workers npm test`):** GitHub Actions ejecuta pruebas de Flutter (`build_apk.yml`) y compilación/pruebas de la web (`deploy_web.yml`), pero **no ejecuta `workers/npm test`**. La suite del Worker (44/44 pruebas) se verificó localmente con `Set-Location workers; npm test`.

---

## 3. Prerrequisitos y Orden de Despliegue (César)

1. **DNS y Resend:** Verificar el subdominio dedicado `avisos.rindemas.cesarluis.com` en Resend (registros SPF y DKIM en Cloudflare DNS).
2. **Play Console (Seguridad de datos):** Verificar que la dirección de correo ya declarada incluya la finalidad *"Comunicaciones con el desarrollador / funcionalidad de la app"*.
3. **Despliegue del Worker (en este orden obligatorio):**
   ```powershell
   $env:CLOUDFLARE_ACCOUNT_ID = '6e78bd7e5a727af4d25d02a70554909f'
   .\workers\node_modules\.bin\wrangler.cmd d1 migrations apply rindemas-usage --remote --config workers/wrangler.toml
   .\workers\node_modules\.bin\wrangler.cmd secret put RESEND_API_KEY --config workers/wrangler.toml
   .\workers\node_modules\.bin\wrangler.cmd secret put EMAIL_HASH_PEPPER --config workers/wrangler.toml
   .\workers\node_modules\.bin\wrangler.cmd deploy --config workers/wrangler.toml
   ```
   *(Mientras falte `RESEND_API_KEY` o `EMAIL_HASH_PEPPER`, el Worker omite el envío de forma segura devolviendo `200 { sent: false, skipped: true, reason: "email_provider_not_configured" }` sin afectar la app).*

---

## 4. Guía de Pruebas en Dispositivo y Web

1. **Transparencia web:** Abrir `https://rindemas.cesarluis.com/privacidad` y `https://rindemas.cesarluis.com/eliminar-cuenta` y confirmar las secciones actualizadas (Resend + D1 HMAC-SHA256 + purga).
2. **Vinculación nueva en App (APK de CI):**
   - Ruta UI: pestaña **Más** → tarjeta de cuenta → botón **Google** (`btn_vincular_google` en `lib/ui/screens/more_screen.dart:1029`).
   - Vincular una cuenta de Google **nueva** (no registrada antes en Firebase).
   - **Resultado esperado:** la vinculación y sincronización terminan sin demoras; llega un correo con remitente `Rinde Más <hola@avisos.rindemas.cesarluis.com>`, asunto *"Bienvenido a Rinde Más — tu guía rápida para empezar"*, contraste amarillo/negro legible en modo claro y oscuro, botón `Abrir Panel Web` (`/panel`), WhatsApp `+58 414-8431543` y aviso con `info@cesarluis.com`.
3. **Idempotencia (sin duplicados):**
   - Cerrar sesión y volver a entrar con la misma cuenta desde `lib/ui/screens/more_screen.dart:1029` y desde `https://rindemas.cesarluis.com/panel`.
   - **Resultado esperado:** no llega ningún segundo correo.
4. **Purga al eliminar cuenta:**
   - Ruta UI: pestaña **Más** → tarjeta de cuenta → botón **Eliminar cuenta y datos** (`lib/ui/screens/more_screen.dart:1742`).
   - Confirmar que la cuenta se elimina sin errores y la fila del `uid` desaparece de `welcome_emails` en Cloudflare D1.
