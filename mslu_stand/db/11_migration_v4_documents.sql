-- Миграция v4, часть 5: заявка на справку — только заказ (docs/review-answers.md, раздел 3).
-- «Студент, вид, куда, количество, отправлена в вуз; статус и PDF не храним». Только добавляет.
-- Колонка status таблицы коллеги остаётся, приложение её больше не показывает и не меняет.
BEGIN;

ALTER TABLE document_requests
  ADD COLUMN IF NOT EXISTS destination TEXT,
  ADD COLUMN IF NOT EXISTS copies SMALLINT NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS sent_to_mslu_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS last_error TEXT;
ALTER TABLE document_requests DROP CONSTRAINT IF EXISTS document_requests_copies_check;
ALTER TABLE document_requests ADD CONSTRAINT document_requests_copies_check CHECK (copies BETWEEN 1 AND 5);
CREATE INDEX IF NOT EXISTS idx_document_requests_unsent ON document_requests(created_at) WHERE sent_to_mslu_at IS NULL;

-- Демо-заявка из миграции 06 уже «в вузе».
UPDATE document_requests SET sent_to_mslu_at = created_at WHERE sent_to_mslu_at IS NULL AND status = 'ready';

-- Имитация очереди заявок вуза: сюда Sync worker пишет заявку (единственная запись в МГЛУ).
-- request_id — наш id: повторная отправка после сбоя не создаёт вторую заявку.
CREATE TABLE IF NOT EXISTS mslu_fake.document_requests (
    request_id UUID PRIMARY KEY,
    student_number TEXT,
    student_name TEXT,
    group_code TEXT,
    document_type TEXT NOT NULL,
    destination TEXT,
    copies SMALLINT NOT NULL,
    received_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMIT;
