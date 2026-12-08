-- Миграция v4, часть 1: вход через AD и сессии (docs/review-answers.md, разделы 1–2).
-- Только добавляет. Идемпотентна: можно запускать повторно.
BEGIN;

-- Логин в AD (sAMAccountName). По нему вход находит пользователя приложения.
ALTER TABLE app_users ADD COLUMN IF NOT EXISTS ad_login TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_app_users_ad_login ON app_users (lower(ad_login));
UPDATE app_users SET ad_login = split_part(lower(email), '@', 1) WHERE ad_login IS NULL;

-- pwd_last_set: дата смены пароля в AD на момент входа. Если при продлении
-- в AD она новее, пароль сменили, и сессия закрывается.
ALTER TABLE sessions
  ADD COLUMN IF NOT EXISTS pwd_last_set TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS refreshed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS revoke_reason TEXT;
CREATE INDEX IF NOT EXISTS idx_sessions_user_device ON sessions (user_id, device_id);

-- Хеши уже использованных refresh-токенов. Пришёл токен отсюда — его украли
-- или скопировали: закрываем всю сессию.
CREATE TABLE IF NOT EXISTS session_refresh_history (
    token_hash TEXT PRIMARY KEY,
    session_id UUID NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
    rotated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_refresh_history_session ON session_refresh_history (session_id);

-- Имитация AD вуза (только стенд). Пароль хранится как хеш PBKDF2, как его
-- хранил бы сам AD; наша схема public паролей не видит. Поля как в AD:
-- pwdLastSet, отключена (userAccountControl), заблокирована (lockoutTime), whenChanged.
CREATE TABLE IF NOT EXISTS mslu_fake.ad_accounts (
    sam_account_name TEXT PRIMARY KEY,
    password_hash TEXT NOT NULL,
    pwd_last_set TIMESTAMPTZ NOT NULL DEFAULT now(),
    disabled BOOLEAN NOT NULL DEFAULT FALSE,
    locked BOOLEAN NOT NULL DEFAULT FALSE,
    when_changed TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fake_ad_changed ON mslu_fake.ad_accounts (when_changed);

CREATE OR REPLACE FUNCTION mslu_fake.touch_ad() RETURNS trigger AS $$
BEGIN NEW.when_changed := clock_timestamp(); RETURN NEW; END $$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_fake_ad_touch ON mslu_fake.ad_accounts;
CREATE TRIGGER trg_fake_ad_touch BEFORE UPDATE ON mslu_fake.ad_accounts
  FOR EACH ROW EXECUTE FUNCTION mslu_fake.touch_ad();

-- Демо-учётки для всех пользователей стенда. Пароль «mslu2026», только для стенда.
INSERT INTO mslu_fake.ad_accounts (sam_account_name, password_hash)
SELECT ad_login, 'pbkdf2_sha256$200000$bXNsdS1zdGFuZC1kZW1v$1PSJ9mTUl7aaV8VfMldeLgNsFpux4w6T9ck/oNRJlc8='
FROM app_users WHERE ad_login IS NOT NULL
ON CONFLICT (sam_account_name) DO NOTHING;

-- Режим имитации AD: ok / down.
INSERT INTO mslu_fake.control (key, value) VALUES ('ad_mode', 'ok') ON CONFLICT (key) DO NOTHING;

COMMIT;
