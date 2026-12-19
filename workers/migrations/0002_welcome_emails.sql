CREATE TABLE IF NOT EXISTS welcome_emails (
  uid TEXT PRIMARY KEY,
  email_hash TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL DEFAULT 'sending', -- 'sending' | 'sent'
  provider TEXT NOT NULL DEFAULT 'resend',
  message_id TEXT,
  created_at TEXT NOT NULL,
  sent_at TEXT
);
