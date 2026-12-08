-- Миграция v4, часть 4: отправка push (docs/review-answers.md, разделы 3, 8, 10).
-- Только добавляет и расширяет ограничения. Идемпотентна.
BEGIN;

-- Веб-версия на iPhone (Web Push): токен — JSON-подписка браузера {endpoint, keys}.
ALTER TABLE push_tokens DROP CONSTRAINT IF EXISTS push_tokens_platform_check;
ALTER TABLE push_tokens ADD CONSTRAINT push_tokens_platform_check CHECK (platform IN ('android','ios','web'));

-- Очередь отправки: связь с уведомлением, раскладка по устройствам, skipped — устройств нет.
ALTER TABLE notification_outbox
  ADD COLUMN IF NOT EXISTS notification_id UUID REFERENCES notifications(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS expanded_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS last_error TEXT;
ALTER TABLE notification_outbox DROP CONSTRAINT IF EXISTS notification_outbox_status_check;
ALTER TABLE notification_outbox ADD CONSTRAINT notification_outbox_status_check
  CHECK (status IN ('pending','sent','failed','skipped'));
CREATE INDEX IF NOT EXISTS idx_outbox_pending ON notification_outbox(created_at) WHERE status = 'pending';

-- Доставка одного уведомления на одно устройство: попытки, ошибка, когда повторить.
-- Недействительный токен удаляется из push_tokens, а строка доставки остаётся (token_id = NULL).
CREATE TABLE IF NOT EXISTS push_deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    outbox_id UUID NOT NULL REFERENCES notification_outbox(id) ON DELETE CASCADE,
    token_id UUID REFERENCES push_tokens(id) ON DELETE SET NULL,
    platform TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sent','invalid','failed')),
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_error TEXT,
    sent_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (outbox_id, token_id)
);
CREATE INDEX IF NOT EXISTS idx_push_deliveries_due ON push_deliveries(next_attempt_at) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_push_deliveries_outbox ON push_deliveries(outbox_id);

COMMIT;
