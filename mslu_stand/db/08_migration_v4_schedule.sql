-- Миграция v4, часть 2: расписание из шаблонов (docs/review-answers.md, разделы 3–4).
-- Только добавляет. Идемпотентна: можно запускать повторно.
-- В схеме public — наша копия данных вуза (пишет только Sync worker),
-- в схеме mslu_fake — имитация представлений вуза для стенда.
BEGIN;

-- ===== Наша копия =====

CREATE TABLE IF NOT EXISTS buildings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL UNIQUE,          -- совпадает с classrooms.building
    address TEXT,
    lat DOUBLE PRECISION,
    lon DOUBLE PRECISION,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE classrooms ADD COLUMN IF NOT EXISTS building_id UUID REFERENCES buildings(id);

-- Расписание звонков.
CREATE TABLE IF NOT EXISTS pair_times (
    pair SMALLINT PRIMARY KEY,
    starts TIME NOT NULL,
    ends TIME NOT NULL,
    CHECK (ends > starts)
);

-- Учебный период (семестр). Чётность недели: неделя, в которую попадает
-- parity_anchor, имеет чётность anchor_parity, дальше по очереди.
-- Обычно anchor = первый день семестра, anchor_parity = 'odd' (уточнить у МГЛУ).
CREATE TABLE IF NOT EXISTS academic_periods (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    starts_on DATE NOT NULL,             -- первый день занятий
    ends_on DATE NOT NULL,               -- последний день занятий
    session_starts_on DATE,
    session_ends_on DATE,
    parity_anchor DATE NOT NULL,
    anchor_parity TEXT NOT NULL DEFAULT 'odd' CHECK (anchor_parity IN ('odd','even')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (ends_on >= starts_on)
);

-- Особые дни: праздник, каникулы, перенос (учимся по расписанию другого дня недели).
CREATE TABLE IF NOT EXISTS calendar_days (
    day DATE PRIMARY KEY,
    kind TEXT NOT NULL CHECK (kind IN ('holiday','vacation','transfer')),
    as_weekday SMALLINT CHECK (as_weekday BETWEEN 1 AND 7),
    title TEXT,
    CHECK ((kind = 'transfer') = (as_weekday IS NOT NULL))
);

-- Практика группы: повторяющихся занятий в эти дни нет.
CREATE TABLE IF NOT EXISTS practice_periods (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    starts_on DATE NOT NULL,
    ends_on DATE NOT NULL,
    kind TEXT NOT NULL,
    CHECK (ends_on >= starts_on)
);
CREATE INDEX IF NOT EXISTS idx_practice_group ON practice_periods(group_id, starts_on);

-- Шаблон занятия: «вт, 2-я пара, по нечётным неделям». replaces_source_id —
-- предыдущий шаблон, если вуз изменил занятие «с даты» (старый закрыт valid_to).
-- source_hash — отпечаток строки источника: по нему видно, что шаблон изменился.
CREATE TABLE IF NOT EXISTS schedule_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    subgroup TEXT,
    subject_id UUID NOT NULL REFERENCES subjects(id),
    lesson_type TEXT NOT NULL,
    teacher_name TEXT,
    classroom_id UUID REFERENCES classrooms(id),
    online_url TEXT,
    weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 1 AND 7),
    pair SMALLINT NOT NULL,
    parity TEXT NOT NULL DEFAULT 'every' CHECK (parity IN ('every','odd','even')),
    valid_from DATE NOT NULL,
    valid_to DATE,
    replaces_source_id TEXT,
    source_hash TEXT NOT NULL,
    source_changed_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_templates_group ON schedule_templates(group_id);

-- Разовое изменение на дату: отмена (cancel), изменение занятия шаблона (change:
-- перенос, замена аудитории или преподавателя) или разовое занятие без шаблона (extra).
CREATE TABLE IF NOT EXISTS schedule_overrides (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT NOT NULL UNIQUE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    template_source_id TEXT,
    day DATE NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('cancel','change','extra')),
    new_day DATE,
    pair SMALLINT,
    subject_id UUID REFERENCES subjects(id),
    lesson_type TEXT,
    teacher_name TEXT,
    classroom_id UUID REFERENCES classrooms(id),
    online_url TEXT,
    subgroup TEXT,
    source_hash TEXT NOT NULL,
    source_changed_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK ((action = 'extra') = (template_source_id IS NULL))
);
CREATE INDEX IF NOT EXISTS idx_overrides_group_day ON schedule_overrides(group_id, day);

-- Занятие на дату помнит, из какого шаблона развёрнуто.
ALTER TABLE schedule_events
  ADD COLUMN IF NOT EXISTS template_source_id TEXT,
  ADD COLUMN IF NOT EXISTS lesson_date DATE;

-- Экзамен: консультация перед ним.
ALTER TABLE exams
  ADD COLUMN IF NOT EXISTS consultation_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS consultation_building TEXT,
  ADD COLUMN IF NOT EXISTS consultation_room TEXT;

-- ===== Имитация представлений вуза =====

CREATE TABLE IF NOT EXISTS mslu_fake.buildings (
    source_id TEXT PRIMARY KEY, title TEXT NOT NULL, address TEXT, lat DOUBLE PRECISION, lon DOUBLE PRECISION);
CREATE TABLE IF NOT EXISTS mslu_fake.pair_times (pair SMALLINT PRIMARY KEY, starts TIME NOT NULL, ends TIME NOT NULL);
CREATE TABLE IF NOT EXISTS mslu_fake.academic_periods (
    source_id TEXT PRIMARY KEY, title TEXT NOT NULL, starts_on DATE NOT NULL, ends_on DATE NOT NULL,
    session_starts_on DATE, session_ends_on DATE, parity_anchor DATE NOT NULL, anchor_parity TEXT NOT NULL DEFAULT 'odd');
CREATE TABLE IF NOT EXISTS mslu_fake.calendar_days (
    day DATE PRIMARY KEY, kind TEXT NOT NULL, as_weekday SMALLINT, title TEXT);
CREATE TABLE IF NOT EXISTS mslu_fake.practice_periods (
    source_id TEXT PRIMARY KEY, group_code TEXT NOT NULL, starts_on DATE NOT NULL, ends_on DATE NOT NULL, kind TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mslu_fake.schedule_templates (
    source_id TEXT PRIMARY KEY, group_code TEXT NOT NULL, subgroup TEXT,
    subject_code TEXT NOT NULL, subject_title TEXT NOT NULL, kind TEXT NOT NULL, teacher_name TEXT,
    building TEXT, room TEXT, floor SMALLINT, online_url TEXT,
    weekday SMALLINT NOT NULL, pair SMALLINT NOT NULL, parity TEXT NOT NULL DEFAULT 'every',
    valid_from DATE NOT NULL, valid_to DATE, replaces_source_id TEXT,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS idx_fake_templates_group ON mslu_fake.schedule_templates(group_code);
CREATE TABLE IF NOT EXISTS mslu_fake.schedule_overrides (
    source_id TEXT PRIMARY KEY, group_code TEXT NOT NULL, template_source_id TEXT, day DATE NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('cancel','change','extra')), new_day DATE, pair SMALLINT,
    subject_code TEXT, subject_title TEXT, kind TEXT, teacher_name TEXT,
    building TEXT, room TEXT, floor SMALLINT, online_url TEXT, subgroup TEXT,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS idx_fake_overrides_group ON mslu_fake.schedule_overrides(group_code, day);
CREATE TABLE IF NOT EXISTS mslu_fake.exams (
    source_id TEXT PRIMARY KEY, group_code TEXT NOT NULL, subject_code TEXT NOT NULL, subject_title TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'exam', starts_at TIMESTAMPTZ NOT NULL, teacher_name TEXT, building TEXT, room TEXT,
    consultation_at TIMESTAMPTZ, consultation_building TEXT, consultation_room TEXT,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now());

DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['schedule_templates', 'schedule_overrides', 'exams'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_fake_%s_touch ON mslu_fake.%I', t, t);
    EXECUTE format('CREATE TRIGGER trg_fake_%s_touch BEFORE UPDATE ON mslu_fake.%I '
                   'FOR EACH ROW EXECUTE FUNCTION mslu_fake.touch()', t, t);
  END LOOP;
END $$;

-- Стенд до v4 хранил занятия с id «mslu-<группа>-<дата>-<пара>». Теперь id «<шаблон>:<дата>»,
-- поэтому старые занятия убираем, а группу загружаем заново как первую загрузку (без push).
-- mslu_fake.lessons больше не читается (расписание — шаблоны), таблица оставлена: миграции только добавляют.
DELETE FROM group_sync_state WHERE group_id IN (SELECT group_id FROM schedule_events WHERE source_id LIKE 'mslu-%');
DELETE FROM schedule_events WHERE source_id LIKE 'mslu-%';

-- Экзамены «в вузе» — те же, что демо-экзамены миграции 06.
INSERT INTO mslu_fake.exams (source_id, group_code, subject_code, subject_title, kind, starts_at, teacher_name,
                             building, room)
SELECT e.source_id, g.code, s.code, s.title, e.kind, e.starts_at, e.teacher_name, e.building, e.room
FROM exams e JOIN study_groups g ON g.id = e.group_id JOIN subjects s ON s.id = e.subject_id
WHERE e.source_id LIKE 'exam-%'
ON CONFLICT (source_id) DO NOTHING;

COMMIT;
