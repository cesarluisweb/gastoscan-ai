/**
 * Correo transaccional único de bienvenida con guía de primeros pasos para Rinde Más.
 *
 * Seguridad y privacidad:
 * - El destinatario se obtiene exclusivamente del Firebase ID Token verificado (JWKS).
 * - Exige `email_verified === true` y `firebase.sign_in_provider === "google.com"`.
 * - En Cloudflare D1 solo se guarda `uid` + `email_hash` (HMAC-SHA256 con `EMAIL_HASH_PEPPER`),
 *   nunca correos electrónicos en texto plano.
 * - Soporta purga del registro técnico vía `DELETE /welcome-email` al eliminar la cuenta.
 */

export const DAILY_WELCOME_EMAIL_LIMIT = 90;
export const STALE_SENDING_MS = 10 * 60 * 1000; // 10 minutos
export const WELCOME_EMAIL_USAGE_SCOPE = "welcome_email:global";
export const RESEND_API_URL = "https://api.resend.com/emails";
export const DEFAULT_WELCOME_FROM = "Rinde Más <hola@avisos.rindemas.cesarluis.com>";
export const DEFAULT_WELCOME_REPLY_TO = "info@cesarluis.com";

const VET_OFFSET_MS = 4 * 60 * 60 * 1000;

export function sanitizeSecret(value) {
  if (typeof value !== "string") return "";
  return value.trim().replace(/[\r\n\t ]+/g, "");
}

export function vetDayIso(date = new Date()) {
  return new Date(date.getTime() - VET_OFFSET_MS).toISOString().slice(0, 10);
}

export function escapeHtml(value) {
  if (typeof value !== "string") return "";
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

export function extractFirstName(displayName) {
  if (typeof displayName !== "string") return null;
  const cleaned = displayName.replace(/[\r\n\t\x00-\x1f\x7f]+/g, " ").trim();
  if (!cleaned) return null;
  const firstWord = cleaned.split(/\s+/)[0] || "";
  if (!firstWord) return null;
  return firstWord.slice(0, 40);
}

/**
 * Calcula HMAC-SHA256 en hexadecimal sobre el correo normalizado usando `EMAIL_HASH_PEPPER`.
 * Garantiza deduplicación sin almacenar correos en texto plano ni exponer hashes reversibles por diccionario.
 */
export async function computeEmailHash(email, pepper) {
  const cleanPepper = sanitizeSecret(pepper);
  if (!cleanPepper) {
    throw new Error("EMAIL_HASH_PEPPER no configurado.");
  }
  const normalizedEmail = String(email || "").trim().toLowerCase();
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(cleanPepper),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const sigBuffer = await crypto.subtle.sign("HMAC", key, encoder.encode(normalizedEmail));
  const bytes = new Uint8Array(sigBuffer);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * Construye el asunto y los cuerpos HTML + texto plano del correo de bienvenida.
 * Cumple DESIGN.md (fondo amarillo con texto negro; fondo claro con texto negro/gris)
 * y .agents/rules/marca-terminologia.md (facturas/comprobantes, USD BCV / VES Bs. / USDT P2P).
 */
export function buildWelcomeEmailContent({ firstName } = {}) {
  const safeName = firstName ? escapeHtml(firstName) : null;
  const greetingHtml = safeName ? `¡Hola, ${safeName}!` : "¡Hola!";
  const greetingText = firstName ? `¡Hola, ${firstName}!` : "¡Hola!";

  const subject = "Bienvenido a Rinde Más — tu guía rápida para empezar";
  const panelUrl = "https://rindemas.cesarluis.com/panel";
  const whatsappUrl = "https://wa.me/584148431543?text=Hola,%20tengo%20una%20consulta%20sobre%20Rinde%20M%C3%A1s";

  const html = `<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${escapeHtml(subject)}</title>
</head>
<body style="margin:0;padding:0;background-color:#F9FAFB;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#111827;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background-color:#F9FAFB;padding:24px 12px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;background-color:#FFFFFF;border:1px solid #E5E7EB;border-radius:16px;overflow:hidden;">
          <!-- Encabezado de marca (fondo amarillo, texto siempre negro) -->
          <tr>
            <td style="background-color:#FACC15;padding:20px 24px;">
              <p style="margin:0;font-size:18px;font-weight:800;color:#111827;letter-spacing:-0.2px;">Rinde Más</p>
              <p style="margin:4px 0 0 0;font-size:13px;font-weight:600;color:#111827;">Tu respaldo privado ya está activo</p>
            </td>
          </tr>

          <!-- Cuerpo principal -->
          <tr>
            <td style="padding:24px;">
              <h1 style="margin:0 0 12px 0;font-size:22px;line-height:1.3;color:#111827;">${greetingHtml}</h1>
              <p style="margin:0 0 16px 0;font-size:15px;line-height:1.6;color:#374151;">
                Gracias por vincular tu cuenta de Google en <strong>Rinde Más</strong>. Tus gastos y presupuestos ahora se sincronizan de forma privada en tu cuenta para que nunca los pierdas si cambias de teléfono.
              </p>

              <p style="margin:0 0 12px 0;font-size:15px;font-weight:700;color:#111827;">3 pasos rápidos para sacarle provecho hoy:</p>

              <!-- Paso 1 -->
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-bottom:12px;background-color:#F9FAFB;border:1px solid #E5E7EB;border-radius:12px;">
                <tr>
                  <td style="padding:14px 16px;">
                    <p style="margin:0 0 4px 0;font-size:14px;font-weight:700;color:#111827;">1. Registra tu primer gasto en segundos</p>
                    <p style="margin:0;font-size:13px;line-height:1.5;color:#4B5563;">Toca el botón central <strong>+</strong> para fotografiar una factura del supermercado o farmacia, o díctalo por voz (ej. <em>"Gasté 450 bolívares en pan y queso"</em>).</p>
                  </td>
                </tr>
              </table>

              <!-- Paso 2 -->
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-bottom:12px;background-color:#F9FAFB;border:1px solid #E5E7EB;border-radius:12px;">
                <tr>
                  <td style="padding:14px 16px;">
                    <p style="margin:0 0 4px 0;font-size:14px;font-weight:700;color:#111827;">2. Define tu presupuesto mensual</p>
                    <p style="margin:0;font-size:13px;line-height:1.5;color:#4B5563;">Configura tu límite en <strong>USD BCV</strong>, <strong>VES Bs.</strong> o <strong>USDT P2P</strong> y consulta cuánto te queda disponible en tiempo real con la tasa oficial del día.</p>
                  </td>
                </tr>
              </table>

              <!-- Paso 3 -->
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-bottom:20px;background-color:#F9FAFB;border:1px solid #E5E7EB;border-radius:12px;">
                <tr>
                  <td style="padding:14px 16px;">
                    <p style="margin:0 0 4px 0;font-size:14px;font-weight:700;color:#111827;">3. Consulta tus números desde la computadora</p>
                    <p style="margin:0;font-size:13px;line-height:1.5;color:#4B5563;">Entra al Panel Web con esta misma cuenta de Google para revisar reportes, buscar comprobantes o conversar con tu asistente.</p>
                  </td>
                </tr>
              </table>

              <!-- CTA principal (fondo amarillo, texto negro) -->
              <table role="presentation" cellspacing="0" cellpadding="0" style="margin:0 auto 20px auto;">
                <tr>
                  <td align="center" style="background-color:#FACC15;border-radius:10px;">
                    <a href="${panelUrl}" style="display:inline-block;padding:12px 24px;font-size:14px;font-weight:700;color:#111827;text-decoration:none;">Abrir Panel Web</a>
                  </td>
                </tr>
              </table>

              <!-- Privacidad -->
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-bottom:16px;background-color:#FEF08A;border-radius:10px;">
                <tr>
                  <td style="padding:12px 14px;">
                    <p style="margin:0;font-size:12px;line-height:1.5;color:#111827;">
                      <strong>Tu privacidad primero:</strong> Solo usamos tu cuenta de Google para respaldar tus facturas en tu propio espacio privado. Sin bancos ni contraseñas.
                    </p>
                  </td>
                </tr>
              </table>

              <p style="margin:0 0 8px 0;font-size:13px;line-height:1.5;color:#4B5563;">
                ¿Tienes alguna duda o sugerencia? Escríbenos directo por <a href="${whatsappUrl}" style="color:#111827;font-weight:700;text-decoration:underline;">WhatsApp (+58 414-8431543)</a> o responde a este correo.
              </p>
              <p style="margin:0;font-size:12px;line-height:1.5;color:#6B7280;">
                Si no reconoces esta vinculación, escríbenos a <a href="mailto:info@cesarluis.com" style="color:#111827;text-decoration:underline;">info@cesarluis.com</a>.
              </p>
            </td>
          </tr>

          <!-- Pie -->
          <tr>
            <td style="padding:16px 24px;background-color:#F3F4F6;border-top:1px solid #E5E7EB;">
              <p style="margin:0;font-size:11px;line-height:1.5;color:#6B7280;">
                Este es un correo único de bienvenida al vincular tu cuenta en Rinde Más. No enviamos newsletters ni correo promocional.
                <br />
                <a href="https://rindemas.cesarluis.com" style="color:#374151;text-decoration:underline;">rindemas.cesarluis.com</a> · <a href="https://rindemas.cesarluis.com/privacidad" style="color:#374151;text-decoration:underline;">Política de Privacidad</a>
              </p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;

  const text = [
    greetingText,
    "",
    "Gracias por vincular tu cuenta de Google en Rinde Más. Tus gastos y presupuestos ahora se sincronizan de forma privada en tu cuenta para que nunca los pierdas si cambias de teléfono.",
    "",
    "3 pasos rápidos para sacarle provecho hoy:",
    "1. Registra tu primer gasto en segundos: toca el botón central + para fotografiar una factura del supermercado o farmacia, o díctalo por voz (ej. 'Gasté 450 bolívares en pan y queso').",
    "2. Define tu presupuesto mensual: configura tu límite en USD BCV, VES Bs. o USDT P2P y consulta cuánto te queda disponible con la tasa oficial del día.",
    `3. Consulta tus números desde la computadora: entra al Panel Web en ${panelUrl} con esta misma cuenta de Google.`,
    "",
    "Tu privacidad primero: Solo usamos tu cuenta de Google para respaldar tus facturas en tu propio espacio privado. Sin bancos ni contraseñas.",
    "",
    `¿Dudas o sugerencias? Escríbenos por WhatsApp (+58 414-8431543): ${whatsappUrl} o responde a este correo.`,
    "Si no reconoces esta vinculación, escríbenos a info@cesarluis.com.",
    "",
    "Este es un correo único de bienvenida. No enviamos newsletters ni correo promocional.",
    "https://rindemas.cesarluis.com | https://rindemas.cesarluis.com/privacidad",
  ].join("\n");

  return { subject, html, text };
}

async function incrementDailyWelcomeQuota(db, day) {
  const row = await db
    .prepare(
      "INSERT INTO usage (day, scope, count) VALUES (?, ?, 1) ON CONFLICT(day, scope) DO UPDATE SET count = count + 1 RETURNING count"
    )
    .bind(day, WELCOME_EMAIL_USAGE_SCOPE)
    .first();
  return row ? Number(row.count ?? row.COUNT ?? 1) : 1;
}

async function rollbackSendingReservation(db, uid) {
  try {
    await db
      .prepare("DELETE FROM welcome_emails WHERE uid = ? AND status = 'sending'")
      .bind(uid)
      .run();
  } catch (err) {
    console.warn(JSON.stringify({
      event: "welcome_email_rollback_error",
      uid,
      error: String(err && err.message ? err.message : err),
    }));
  }
}

/**
 * Procesa el envío idempotente del correo de bienvenida para el usuario autenticado en el JWT.
 */
export async function handleWelcomeEmail({
  userPayload,
  env,
  fetchImpl = fetch,
  now = new Date(),
  timeoutMs = 8000,
}) {
  const uid = typeof userPayload?.sub === "string" ? userPayload.sub.trim() : "";
  const signInProvider = userPayload?.firebase?.sign_in_provider;
  const email = typeof userPayload?.email === "string" ? userPayload.email.trim() : "";
  const emailVerified = userPayload?.email_verified === true;

  if (!uid || signInProvider !== "google.com" || !emailVerified || !email || !email.includes("@")) {
    return {
      status: 400,
      body: {
        sent: false,
        error: "Se requiere una cuenta de Google verificada para enviar el correo de bienvenida.",
      },
    };
  }

  const apiKey = sanitizeSecret(env?.RESEND_API_KEY);
  const pepper = sanitizeSecret(env?.EMAIL_HASH_PEPPER);
  if (!apiKey || !pepper) {
    console.warn(JSON.stringify({
      event: "welcome_email_skipped",
      reason: "email_provider_not_configured",
      uid,
    }));
    return {
      status: 200,
      body: {
        sent: false,
        skipped: true,
        reason: "email_provider_not_configured",
      },
    };
  }

  const db = env?.DB;
  if (!db || typeof db.prepare !== "function") {
    return {
      status: 503,
      body: {
        sent: false,
        error: "Base de datos de deduplicación no disponible.",
      },
    };
  }

  const emailHash = await computeEmailHash(email, pepper);
  const nowIso = now.toISOString();
  const day = vetDayIso(now);

  // 1. Reserva atómica en D1 (con takeover si una fila 'sending' quedó huérfana > 10 min)
  const insertRes = await db
    .prepare(
      "INSERT OR IGNORE INTO welcome_emails (uid, email_hash, status, provider, created_at) VALUES (?, ?, 'sending', 'resend', ?)"
    )
    .bind(uid, emailHash, nowIso)
    .run();

  const inserted = Number(insertRes?.meta?.changes ?? 0) > 0;
  if (!inserted) {
    const existing = await db
      .prepare(
        "SELECT uid, email_hash, status, created_at, sent_at FROM welcome_emails WHERE uid = ? OR email_hash = ? LIMIT 1"
      )
      .bind(uid, emailHash)
      .first();

    if (!existing || existing.status === "sent") {
      return {
        status: 200,
        body: { sent: false, alreadySent: true },
      };
    }

    const existingCreatedMs = Date.parse(existing.created_at || "");
    const isRecentSending =
      Number.isFinite(existingCreatedMs) &&
      now.getTime() - existingCreatedMs <= STALE_SENDING_MS;

    if (isRecentSending) {
      return {
        status: 202,
        body: { sent: false, inProgress: true },
      };
    }

    // Fila 'sending' huérfana (> 10 min): takeover atómico
    const takeoverRes = await db
      .prepare(
        "UPDATE welcome_emails SET uid = ?, email_hash = ?, created_at = ? WHERE uid = ? AND status = 'sending' AND created_at = ?"
      )
      .bind(uid, emailHash, nowIso, existing.uid, existing.created_at)
      .run();

    if (Number(takeoverRes?.meta?.changes ?? 0) === 0) {
      return {
        status: 202,
        body: { sent: false, inProgress: true },
      };
    }
  }

  // 2. Tope diario global conservador (cuenta intentos; el rollback no devuelve el cupo)
  try {
    const dailyCount = await incrementDailyWelcomeQuota(db, day);
    if (dailyCount > DAILY_WELCOME_EMAIL_LIMIT) {
      await rollbackSendingReservation(db, uid);
      console.warn(JSON.stringify({
        event: "welcome_email_daily_limit_reached",
        day,
        dailyCount,
        uid,
      }));
      return {
        status: 429,
        body: {
          sent: false,
          retryable: true,
          error: "Límite diario de correos de bienvenida alcanzado.",
        },
      };
    }
  } catch (quotaErr) {
    await rollbackSendingReservation(db, uid);
    console.error(JSON.stringify({
      event: "welcome_email_quota_error",
      uid,
      error: String(quotaErr && quotaErr.message ? quotaErr.message : quotaErr),
    }));
    return {
      status: 503,
      body: {
        sent: false,
        retryable: true,
        error: "Servicio de cuotas temporalmente no disponible.",
      },
    };
  }

  // 3. Envío transaccional vía Resend con Idempotency-Key
  const fromAddress =
    typeof env?.WELCOME_EMAIL_FROM === "string" && env.WELCOME_EMAIL_FROM.trim().length > 0
      ? env.WELCOME_EMAIL_FROM.trim()
      : DEFAULT_WELCOME_FROM;
  const replyToAddress =
    typeof env?.WELCOME_EMAIL_REPLY_TO === "string" && env.WELCOME_EMAIL_REPLY_TO.trim().length > 0
      ? env.WELCOME_EMAIL_REPLY_TO.trim()
      : DEFAULT_WELCOME_REPLY_TO;

  const firstName = extractFirstName(userPayload?.name);
  const { subject, html, text } = buildWelcomeEmailContent({ firstName });

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetchImpl(RESEND_API_URL, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": `welcome-${uid}`,
      },
      body: JSON.stringify({
        from: fromAddress,
        to: [email],
        reply_to: replyToAddress,
        subject,
        html,
        text,
      }),
      signal: controller.signal,
    });

    const responseText = await response.text();
    if (!response.ok) {
      await rollbackSendingReservation(db, uid);
      console.error(JSON.stringify({
        event: "welcome_email_provider_error",
        uid,
        status: response.status,
        snippet: responseText.slice(0, 200),
      }));
      return {
        status: 502,
        body: {
          sent: false,
          retryable: true,
          error: "Error temporal al despachar el correo de bienvenida.",
        },
      };
    }

    let messageId = null;
    try {
      const parsed = JSON.parse(responseText);
      messageId = parsed && typeof parsed.id === "string" ? parsed.id : null;
    } catch (_) {
      messageId = null;
    }

    await db
      .prepare(
        "UPDATE welcome_emails SET status = 'sent', message_id = ?, sent_at = ? WHERE uid = ?"
      )
      .bind(messageId, new Date().toISOString(), uid)
      .run();

    console.log(JSON.stringify({
      event: "welcome_email_sent",
      uid,
      messageId,
      day,
    }));

    return {
      status: 200,
      body: {
        sent: true,
        messageId,
      },
    };
  } catch (err) {
    await rollbackSendingReservation(db, uid);
    console.error(JSON.stringify({
      event: "welcome_email_network_error",
      uid,
      error: String(err && err.message ? err.message : err),
    }));
    return {
      status: 502,
      body: {
        sent: false,
        retryable: true,
        error: "Error de red al despachar el correo de bienvenida.",
      },
    };
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Elimina el registro técnico de deduplicación en D1 al borrar la cuenta del usuario.
 */
export async function handleDeleteWelcomeEmail({ uid, env }) {
  const cleanUid = typeof uid === "string" ? uid.trim() : "";
  if (!cleanUid) {
    return { status: 400, body: { deleted: false, error: "UID inválido." } };
  }

  const db = env?.DB;
  if (!db || typeof db.prepare !== "function") {
    return { status: 503, body: { deleted: false, error: "Base de datos no disponible." } };
  }

  await db.prepare("DELETE FROM welcome_emails WHERE uid = ?").bind(cleanUid).run();

  console.log(JSON.stringify({
    event: "welcome_email_record_deleted",
    uid: cleanUid,
  }));

  return {
    status: 200,
    body: { deleted: true },
  };
}
