-- MSLU App: расширение схемы после выполнения init.sql
-- Запускать поверх предыдущей версии БД.
BEGIN;

-- Статус аккаунта для отзыва доступа.
ALTER TABLE app_users
  ADD COLUMN IF NOT EXISTS account_status TEXT NOT NULL DEFAULT 'active'
  CHECK (account_status IN ('active','deactivated','blocked'));

-- Версия расписания и флаг принудительной инвалидации для клиента.
ALTER TABLE students
  ADD COLUMN IF NOT EXISTS schedule_revision BIGINT NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS force_schedule_invalidation BOOLEAN NOT NULL DEFAULT FALSE;

-- История привязки студента к группам. Текущая запись имеет ends_at IS NULL.
CREATE TABLE IF NOT EXISTS group_memberships (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    group_id UUID NOT NULL REFERENCES study_groups(id),
    starts_at TIMESTAMPTZ NOT NULL,
    ends_at TIMESTAMPTZ,
    source_id TEXT UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (ends_at IS NULL OR ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS idx_group_memberships_student
  ON group_memberships(student_id, starts_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_group_membership_current
  ON group_memberships(student_id) WHERE ends_at IS NULL;

-- Подгруппы (например, разделение по иностранному языку).
CREATE TABLE IF NOT EXISTS student_subgroups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    subgroup_code TEXT NOT NULL,
    subject_id UUID REFERENCES subjects(id),
    starts_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    ends_at TIMESTAMPTZ,
    CHECK (ends_at IS NULL OR ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS idx_student_subgroups_active
  ON student_subgroups(student_id) WHERE ends_at IS NULL;

-- Поддержка сессий по устройствам и согласование имён полей с ТЗ.
ALTER TABLE sessions
  ADD COLUMN IF NOT EXISTS device_id TEXT,
  ADD COLUMN IF NOT EXISTS last_seen TIMESTAMPTZ;
UPDATE sessions SET last_seen = last_used_at
  WHERE last_seen IS NULL AND last_used_at IS NOT NULL;

-- Push-токены и настройки уведомлений.
CREATE TABLE IF NOT EXISTS push_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    device_id TEXT NOT NULL,
    platform TEXT NOT NULL CHECK (platform IN ('android','ios')),
    token TEXT NOT NULL UNIQUE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at TIMESTAMPTZ,
    UNIQUE(user_id, device_id)
);

CREATE TABLE IF NOT EXISTS notification_settings (
    user_id UUID PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
    schedule_changes BOOLEAN NOT NULL DEFAULT TRUE,
    new_grades BOOLEAN NOT NULL DEFAULT TRUE,
    new_orders BOOLEAN NOT NULL DEFAULT TRUE,
    homework_updates BOOLEAN NOT NULL DEFAULT TRUE,
    critical_security_alerts BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    event_id UUID REFERENCES change_events(id) ON DELETE SET NULL,
    notification_type TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    sent_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_notifications_user_created
  ON notifications(user_id, created_at DESC);

-- Состояние синхронизации по каждому внешнему набору данных/области.
CREATE TABLE IF NOT EXISTS sync_state (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_name TEXT NOT NULL,
    scope_key TEXT NOT NULL DEFAULT 'global',
    last_synced_at TIMESTAMPTZ,
    cursor_value TEXT,
    content_hash TEXT,
    last_success_at TIMESTAMPTZ,
    last_error TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(source_name, scope_key)
);

-- Офлайн-аренда устройства. Сам подписанный документ выдаётся сервером;
-- здесь можно хранить срок/версию и аудит, но не секрет подписи.
CREATE TABLE IF NOT EXISTS device_offline_leases (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    device_id TEXT NOT NULL,
    issued_at TIMESTAMPTZ NOT NULL,
    offline_until TIMESTAMPTZ NOT NULL,
    lease_version BIGINT NOT NULL DEFAULT 1,
    revoked_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(user_id, device_id),
    CHECK (offline_until > issued_at)
);

-- Архив заметок при изменении учебной программы.
ALTER TABLE notes
  ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ;

-- Исторические привязки для уже созданных тестовых студентов.
-- Дата условная и синтетическая.
INSERT INTO group_memberships(student_id, group_id, starts_at)
SELECT id, group_id, make_timestamptz(enrollment_year, 9, 1, 0, 0, 0, 'Europe/Moscow')
FROM students
WHERE NOT EXISTS (
  SELECT 1 FROM group_memberships gm WHERE gm.student_id = students.id
);

-- Настройки уведомлений по умолчанию для существующих пользователей.
INSERT INTO notification_settings(user_id)
SELECT id FROM app_users
ON CONFLICT (user_id) DO NOTHING;

COMMIT;
