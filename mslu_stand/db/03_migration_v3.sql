-- MSLU App: миграция v3. Выравнивает схему с docs/architecture.md (раздел 2)
-- и docs/data-and-integration.md. Запускать поверх init.sql и migration_v2.sql.
-- Только добавляет: ни одна таблица и ни одно поле из v1/v2 не удаляются.
-- Скрипт идемпотентен, его можно запускать повторно.
BEGIN;

-- Этаж нужен экрану «куда идти» (крупно аудитория и этаж).
ALTER TABLE classrooms ADD COLUMN IF NOT EXISTS floor SMALLINT;

-- Занятие: подгруппа (иностранные языки), ссылка на онлайн, ФИО преподавателя
-- как в источнике (в МГЛУ может быть преподаватель, которого нет в app_users).
ALTER TABLE schedule_events
  ADD COLUMN IF NOT EXISTS subgroup TEXT,
  ADD COLUMN IF NOT EXISTS online_url TEXT,
  ADD COLUMN IF NOT EXISTS teacher_name TEXT,
  ADD COLUMN IF NOT EXISTS first_seen_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- Статус «replaced» из документации (замена аудитории или преподавателя).
ALTER TABLE schedule_events DROP CONSTRAINT IF EXISTS schedule_events_status_check;
ALTER TABLE schedule_events ADD CONSTRAINT schedule_events_status_check
  CHECK (status IN ('scheduled','cancelled','moved','replaced'));

-- Состояние расписания каждой группы. Из него API узнаёт, «пар нет» или
-- «ещё не загрузили», а очередь синка берёт next_run_at и priority.
CREATE TABLE IF NOT EXISTS group_sync_state (
    group_id UUID PRIMARY KEY REFERENCES study_groups(id) ON DELETE CASCADE,
    schedule_version BIGINT NOT NULL DEFAULT 0,
    source_cursor TEXT,
    status TEXT NOT NULL DEFAULT 'never'
      CHECK (status IN ('never','ok','stale','failed')),
    last_attempt_at TIMESTAMPTZ,
    last_success_at TIMESTAMPTZ,
    last_change_at TIMESTAMPTZ,
    error_count INTEGER NOT NULL DEFAULT 0,
    last_error TEXT,
    next_run_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    priority SMALLINT NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_group_sync_due ON group_sync_state(priority DESC, next_run_at);

-- Журнал изменений расписания: push, экран «что изменилось», метрика лага
-- (detected_at минус source_changed_at).
CREATE TABLE IF NOT EXISTS schedule_changes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL,             -- один проход синка по группе
    lesson_id UUID NOT NULL REFERENCES schedule_events(id) ON DELETE CASCADE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    change_type TEXT NOT NULL
      CHECK (change_type IN ('added','moved','replaced','cancelled','restored')),
    old JSONB,
    new JSONB,
    source_changed_at TIMESTAMPTZ,
    detected_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    notified_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_schedule_changes_group ON schedule_changes(group_id, detected_at DESC);
CREATE INDEX IF NOT EXISTS idx_schedule_changes_lesson ON schedule_changes(lesson_id, detected_at DESC);

COMMIT;
