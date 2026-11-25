-- Имитация БД МГЛУ для стенда. Это НЕ наша схема: так может выглядеть
-- представление (view), которое вуз откроет на чтение. Sync worker читает
-- её через интерфейс MsluSource и ничего сюда не пишет.
-- Пишет сюда только «панель диспетчера» стенда. Скрипт идемпотентен.
BEGIN;

CREATE SCHEMA IF NOT EXISTS mslu_fake;

CREATE TABLE IF NOT EXISTS mslu_fake.lessons (
    source_id TEXT PRIMARY KEY,          -- стабильный id занятия в источнике
    group_code TEXT NOT NULL,
    subgroup TEXT,
    starts_at TIMESTAMPTZ NOT NULL,
    ends_at TIMESTAMPTZ NOT NULL,
    subject_code TEXT NOT NULL,
    subject_title TEXT NOT NULL,
    kind TEXT NOT NULL,
    teacher_name TEXT,
    building TEXT,
    room TEXT,
    floor SMALLINT,
    online_url TEXT,
    is_cancelled BOOLEAN NOT NULL DEFAULT FALSE,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now()   -- «дата изменения»
);
CREATE INDEX IF NOT EXISTS idx_fake_lessons_group ON mslu_fake.lessons(group_code, starts_at);

CREATE OR REPLACE FUNCTION mslu_fake.touch() RETURNS trigger AS $$
BEGIN NEW.changed_at := clock_timestamp(); RETURN NEW; END $$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_fake_lessons_touch ON mslu_fake.lessons;
CREATE TRIGGER trg_fake_lessons_touch BEFORE UPDATE ON mslu_fake.lessons
  FOR EACH ROW EXECUTE FUNCTION mslu_fake.touch();

-- Управление стендом: режим источника (ok / empty / down) и сдвиг часов.
CREATE TABLE IF NOT EXISTS mslu_fake.control (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
INSERT INTO mslu_fake.control(key, value) VALUES ('mode','ok'), ('clock_offset','0')
ON CONFLICT (key) DO NOTHING;

COMMIT;
