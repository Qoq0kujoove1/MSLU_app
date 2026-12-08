-- Миграция v4, часть 7: учебный план — какие предметы каждого семестра заканчиваются экзаменом,
-- зачётом, дифференцированным зачётом или курсовой. По нему приложение показывает будущие сессии
-- заранее, а даты подставляет, когда вуз опубликует расписание сессии (таблица exams).
-- Только добавляет таблицы, идемпотентна.
BEGIN;

-- «вуз»: рабочий учебный план группы
CREATE TABLE IF NOT EXISTS mslu_fake.curriculum (
    source_id TEXT PRIMARY KEY,
    group_code TEXT NOT NULL,
    semester SMALLINT NOT NULL CHECK (semester BETWEEN 1 AND 12),
    subject_code TEXT NOT NULL,
    subject_title TEXT NOT NULL,
    control TEXT NOT NULL CHECK (control IN ('exam', 'credit', 'graded_credit', 'coursework')),
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- наша копия (обновляет Sync worker вместе с экзаменами)
CREATE TABLE IF NOT EXISTS curriculum (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    semester SMALLINT NOT NULL CHECK (semester BETWEEN 1 AND 12),
    subject_id UUID NOT NULL REFERENCES subjects(id),
    control TEXT NOT NULL CHECK (control IN ('exam', 'credit', 'graded_credit', 'coursework')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_curriculum_group_semester ON curriculum(group_id, semester);

COMMIT;
