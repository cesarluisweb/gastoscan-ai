import test from "node:test";
import assert from "node:assert/strict";
import {
  buildWelcomeEmailContent,
  computeEmailHash,
  extractFirstName,
  handleWelcomeEmail,
  handleDeleteWelcomeEmail,
  DAILY_WELCOME_EMAIL_LIMIT,
  STALE_SENDING_MS,
} from "../src/welcome_email.js";

/**
 * Fake D1 en memoria para probar welcome_emails + usage sin dependencias externas.
 */
function createFakeD1() {
  const welcomeRows = new Map(); // uid -> row
  const usageRows = new Map();   // `${day}::${scope}` -> count

  return {
    welcomeRows,
    usageRows,
    prepare(sql) {
      return {
        bind(...args) {
          return {
            async run() {
              if (sql.startsWith("INSERT OR IGNORE INTO welcome_emails")) {
                const [uid, email_hash, created_at] = args;
                const dup =
                  welcomeRows.has(uid) ||
                  Array.from(welcomeRows.values()).some((r) => r.email_hash === email_hash);
                if (dup) return { meta: { changes: 0 } };
                welcomeRows.set(uid, {
                  uid,
                  email_hash,
                  status: "sending",
                  provider: "resend",
                  message_id: null,
                  created_at,
                  sent_at: null,
                });
                return { meta: { changes: 1 } };
              }
              if (sql.startsWith("UPDATE welcome_emails SET uid = ?, email_hash = ?, created_at = ?")) {
                const [newUid, newEmailHash, newCreatedAt, oldUid, oldCreatedAt] = args;
                const existing = welcomeRows.get(oldUid);
                if (!existing || existing.status !== "sending" || existing.created_at !== oldCreatedAt) {
                  return { meta: { changes: 0 } };
                }
                welcomeRows.delete(oldUid);
                welcomeRows.set(newUid, {
                  ...existing,
                  uid: newUid,
                  email_hash: newEmailHash,
                  created_at: newCreatedAt,
                });
                return { meta: { changes: 1 } };
              }
              if (sql.startsWith("UPDATE welcome_emails SET status = 'sent'")) {
                const [message_id, sent_at, uid] = args;
                const existing = welcomeRows.get(uid);
                if (!existing) return { meta: { changes: 0 } };
                welcomeRows.set(uid, { ...existing, status: "sent", message_id, sent_at });
                return { meta: { changes: 1 } };
              }
              if (sql.startsWith("DELETE FROM welcome_emails WHERE uid = ? AND status = 'sending'")) {
                const [uid] = args;
                const existing = welcomeRows.get(uid);
                if (existing && existing.status === "sending") {
                  welcomeRows.delete(uid);
                  return { meta: { changes: 1 } };
                }
                return { meta: { changes: 0 } };
              }
              if (sql.startsWith("DELETE FROM welcome_emails WHERE uid = ?")) {
                const [uid] = args;
                const deleted = welcomeRows.delete(uid) ? 1 : 0;
                return { meta: { changes: deleted } };
              }
              throw new Error(`SQL no soportado en FakeD1.run(): ${sql}`);
            },
            async first() {
              if (sql.startsWith("SELECT uid, email_hash, status, created_at, sent_at FROM welcome_emails")) {
                const [uid, emailHash] = args;
                if (welcomeRows.has(uid)) return welcomeRows.get(uid);
                for (const row of welcomeRows.values()) {
                  if (row.email_hash === emailHash) return row;
                }
                return null;
              }
              if (sql.startsWith("INSERT INTO usage")) {
                const [day, scope] = args;
                const key = `${day}::${scope}`;
                const next = (usageRows.get(key) || 0) + 1;
                usageRows.set(key, next);
                return { count: next };
              }
              throw new Error(`SQL no soportado en FakeD1.first(): ${sql}`);
            },
          };
        },
      };
    },
  };
}

function makeGoogleUserPayload(overrides = {}) {
  return {
    sub: "uid_google_1",
    email: "Maria.Perez@Gmail.com",
    email_verified: true,
    name: "María Pérez",
    firebase: {
      sign_in_provider: "google.com",
    },
    ...overrides,
  };
}

function makeEnv(db, overrides = {}) {
  return {
    DB: db,
    RESEND_API_KEY: "re_test_1234567890",
    EMAIL_HASH_PEPPER: "super_secret_pepper_32_bytes_minimum_value",
    WELCOME_EMAIL_FROM: "Rinde Más <hola@avisos.rindemas.cesarluis.com>",
    WELCOME_EMAIL_REPLY_TO: "info@cesarluis.com",
    ...overrides,
  };
}

test("buildWelcomeEmailContent cumple marca, logo oficial, foco en app, escape HTML y enlaces oficiales", () => {
  const { subject, html, text } = buildWelcomeEmailContent({
    firstName: '<script>alert("x")</script>',
  });

  assert.ok(subject.includes("Rinde Más"));
  assert.ok(!html.includes("<script>"), "Debe escapar etiquetas HTML en el nombre");
  assert.ok(html.includes("&lt;script&gt;"));
  assert.ok(html.includes("https://rindemas.cesarluis.com/logo-80.png"), "Debe incluir logo oficial");
  assert.ok(html.includes("Para empezar en la app"), "Debe priorizar el uso de la app");
  assert.ok(!html.includes("Abrir Panel Web"), "No debe usar botón principal empujando a la web");
  assert.ok(html.includes("https://rindemas.cesarluis.com/panel"));
  assert.ok(html.includes("info@cesarluis.com"));
  assert.ok(html.includes("Si no reconoces esta vinculación"));
  assert.ok(html.includes("USD BCV") && html.includes("VES Bs.") && html.includes("USDT P2P"));
  assert.ok(html.includes("https://rindemas.cesarluis.com/icons/instagram.png"), "Debe incluir íconos PNG de redes");
  assert.ok(html.includes("https://rindemas.cesarluis.com/icons/tiktok.png"));
  assert.ok(html.includes("https://rindemas.cesarluis.com/icons/x.png"));
  assert.ok(html.includes("https://rindemas.cesarluis.com/icons/mail.png"));
  assert.ok(text.includes("https://rindemas.cesarluis.com/panel"));
  assert.ok(text.includes("Solo usamos tu cuenta de Google para respaldar tus gastos en tu propio espacio privado. Nunca te pedimos claves bancarias ni acceso a tus cuentas."));

  const combined = `${subject}\n${html}\n${text}`.toLowerCase();
  for (const forbidden of ["tickets", "gastoscan", "binance", "dólar paralelo", "100% local"]) {
    assert.ok(!combined.includes(forbidden), `Contiene término prohibido: ${forbidden}`);
  }
});

test("extractFirstName extrae primer nombre limpio o null", () => {
  assert.equal(extractFirstName("  César   Luis  "), "César");
  assert.equal(extractFirstName("   "), null);
  assert.equal(extractFirstName(null), null);
});

test("computeEmailHash usa HMAC-SHA256 normalizado y depende del pepper", async () => {
  const h1 = await computeEmailHash("Maria@Gmail.com ", "pepper_a");
  const h2 = await computeEmailHash("maria@gmail.com", "pepper_a");
  const h3 = await computeEmailHash("maria@gmail.com", "pepper_b");

  assert.equal(h1, h2);
  assert.notEqual(h1, h3);
  assert.equal(h1.length, 64);
});

test("rechaza cuentas anónimas, no Google o sin email verificado", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);

  const anon = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload({ firebase: { sign_in_provider: "anonymous" } }),
    env,
  });
  assert.equal(anon.status, 400);

  const unverified = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload({ email_verified: false }),
    env,
  });
  assert.equal(unverified.status, 400);

  const passwordProvider = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload({ firebase: { sign_in_provider: "password" } }),
    env,
  });
  assert.equal(passwordProvider.status, 400);
});

test("omite envío de forma segura si faltan secretos de Resend o pepper", async () => {
  const db = createFakeD1();
  const res = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env: makeEnv(db, { RESEND_API_KEY: "" }),
  });
  assert.equal(res.status, 200);
  assert.equal(res.body.skipped, true);
  assert.equal(res.body.reason, "email_provider_not_configured");
});

test("envía una vez con Idempotency-Key y deduplica por uid y por email_hash", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);
  const calls = [];

  const fakeFetch = async (url, init) => {
    calls.push({ url, init });
    return new Response(JSON.stringify({ id: "re_msg_001" }), { status: 200 });
  };

  // Primer envío
  const first = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    fetchImpl: fakeFetch,
  });
  assert.equal(first.status, 200);
  assert.equal(first.body.sent, true);
  assert.equal(first.body.messageId, "re_msg_001");
  assert.equal(calls.length, 1);
  assert.equal(calls[0].init.headers["Idempotency-Key"], "welcome-uid_google_1");

  // Segundo envío mismo UID -> alreadySent
  const second = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    fetchImpl: fakeFetch,
  });
  assert.equal(second.status, 200);
  assert.equal(second.body.alreadySent, true);
  assert.equal(calls.length, 1);

  // Tercer envío distinto UID pero mismo correo en minúsculas -> deduplicado por email_hash
  const third = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload({ sub: "uid_google_2", email: "maria.perez@gmail.com" }),
    env,
    fetchImpl: fakeFetch,
  });
  assert.equal(third.status, 200);
  assert.equal(third.body.alreadySent, true);
  assert.equal(calls.length, 1);
});

test("devuelve 202 inProgress para envío concurrente reciente y permite takeover tras 10 min", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);
  const t0 = new Date("2026-12-19T12:00:00.000Z");
  const emailHash = await computeEmailHash("maria.perez@gmail.com", env.EMAIL_HASH_PEPPER);

  // Simula fila 'sending' creada en t0
  db.welcomeRows.set("uid_google_1", {
    uid: "uid_google_1",
    email_hash: emailHash,
    status: "sending",
    provider: "resend",
    message_id: null,
    created_at: t0.toISOString(),
    sent_at: null,
  });

  // 2 minutos después -> 202 inProgress
  const concurrent = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    now: new Date(t0.getTime() + 2 * 60 * 1000),
    fetchImpl: async () => {
      throw new Error("No debe llamar a Resend mientras está inProgress");
    },
  });
  assert.equal(concurrent.status, 202);
  assert.equal(concurrent.body.inProgress, true);

  // 11 minutos después (> STALE_SENDING_MS) -> takeover exitoso y envío
  let fetched = false;
  const takeover = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    now: new Date(t0.getTime() + STALE_SENDING_MS + 60 * 1000),
    fetchImpl: async () => {
      fetched = true;
      return new Response(JSON.stringify({ id: "re_msg_takeover" }), { status: 200 });
    },
  });
  assert.equal(fetched, true);
  assert.equal(takeover.status, 200);
  assert.equal(takeover.body.sent, true);
  assert.equal(takeover.body.messageId, "re_msg_takeover");
});

test("hace rollback de la reserva en D1 cuando Resend falla con 500 y permite reintento", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);

  const failed = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    fetchImpl: async () => new Response("internal error", { status: 500 }),
  });
  assert.equal(failed.status, 502);
  assert.equal(failed.body.retryable, true);
  assert.equal(db.welcomeRows.size, 0, "Debe hacer rollback de la reserva 'sending'");

  const retried = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    fetchImpl: async () => new Response(JSON.stringify({ id: "re_msg_retry" }), { status: 200 }),
  });
  assert.equal(retried.status, 200);
  assert.equal(retried.body.sent, true);
});

test("respeta el tope diario global de correos (DAILY_WELCOME_EMAIL_LIMIT)", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);
  const now = new Date("2026-12-19T16:00:00.000Z"); // 2026-12-19 VET
  db.usageRows.set("2026-12-19::welcome_email:global", DAILY_WELCOME_EMAIL_LIMIT);

  const res = await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    now,
    fetchImpl: async () => {
      throw new Error("No debe llamar a Resend si se alcanzó el tope diario");
    },
  });
  assert.equal(res.status, 429);
  assert.equal(res.body.retryable, true);
  assert.equal(db.welcomeRows.size, 0, "Debe revertir reserva si falla por cuota");
});

test("handleDeleteWelcomeEmail purga el registro técnico de D1", async () => {
  const db = createFakeD1();
  const env = makeEnv(db);

  await handleWelcomeEmail({
    userPayload: makeGoogleUserPayload(),
    env,
    fetchImpl: async () => new Response(JSON.stringify({ id: "re_msg_del" }), { status: 200 }),
  });
  assert.equal(db.welcomeRows.has("uid_google_1"), true);

  const del = await handleDeleteWelcomeEmail({ uid: "uid_google_1", env });
  assert.equal(del.status, 200);
  assert.equal(del.body.deleted, true);
  assert.equal(db.welcomeRows.has("uid_google_1"), false);
});
