-- Миграция v4, часть 3: Sync worker как отдельный сервис (docs/review-answers.md, разделы 6–9).
-- Только добавляет. Идемпотентна: можно запускать повторно.
BEGIN;

-- Пульс: каждые 10 секунд «жив, занят группой X». По нему /healthz и проверка контейнера.
CREATE TABLE IF NOT EXISTS worker_heartbeats (
    worker_id TEXT PRIMARY KEY,          -- хост:pid
    host TEXT NOT NULL,
    pid INTEGER NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    beat_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    busy_with TEXT
);
CREATE INDEX IF NOT EXISTS idx_worker_heartbeats_beat ON worker_heartbeats(beat_at DESC);

-- Периодические задачи. Задачу берёт один воркер: строка блокируется (SKIP LOCKED),
-- next_run_at сдвигается до запуска, так что вторая копия её не возьмёт.
CREATE TABLE IF NOT EXISTS worker_tasks (
    name TEXT PRIMARY KEY,
    next_run_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_started_at TIMESTAMPTZ,
    last_finished_at TIMESTAMPTZ,
    last_worker TEXT,
    last_error TEXT,
    last_result JSONB
);

-- Источник целиком: up или down. down — ошибки по всем группам подряд: группы не
-- опрашиваем, раз в PROBE_INTERVAL пробный запрос.
CREATE TABLE IF NOT EXISTS source_health (
    source TEXT PRIMARY KEY,
    status TEXT NOT NULL DEFAULT 'up' CHECK (status IN ('up','down')),
    consecutive_failures INTEGER NOT NULL DEFAULT 0,
    since TIMESTAMPTZ NOT NULL DEFAULT now(),
    next_probe_at TIMESTAMPTZ,
    last_error TEXT
);
INSERT INTO source_health (source) VALUES ('mslu') ON CONFLICT (source) DO NOTHING;

-- Группы семестра «в вузе»: из них ночная задача заводит group_sync_state для всех групп.
CREATE TABLE IF NOT EXISTS mslu_fake.groups (
    code TEXT PRIMARY KEY,
    program TEXT NOT NULL,
    course_year SMALLINT NOT NULL,
    faculty TEXT NOT NULL
);
INSERT INTO mslu_fake.groups (code, program, course_year, faculty)
SELECT code, program, course_year, faculty FROM study_groups ON CONFLICT (code) DO NOTHING;
INSERT INTO mslu_fake.groups (code, program, course_year, faculty) VALUES
('ЛГ-О-241', 'Лингвистика', 2, 'Переводческий факультет')   -- в приложении из неё ещё никто не входил
ON CONFLICT (code) DO NOTHING;

-- Задержка ответа имитации МГЛУ (мс): проверка таймаута запроса к источнику.
INSERT INTO mslu_fake.control (key, value) VALUES ('delay_ms', '0') ON CONFLICT (key) DO NOTHING;

COMMIT;
