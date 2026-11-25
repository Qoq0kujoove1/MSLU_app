-- Миграция v4, часть 8: уровень и форма обучения, нормативный срок в семестрах, учебный статус студента.
-- От них зависит, сколько всего семестров и сессий у студента (бакалавриат очно — 8, очно-заочно — 9–10,
-- специалитет — 10 и больше, магистратура — 4–5), какая сессия последняя (с итоговой аттестацией)
-- и что показывать в академическом отпуске. Только добавляет столбцы, идемпотентна.
BEGIN;

ALTER TABLE study_groups
  ADD COLUMN IF NOT EXISTS level TEXT NOT NULL DEFAULT 'bachelor'
    CHECK (level IN ('bachelor', 'specialist', 'master', 'postgraduate')),
  ADD COLUMN IF NOT EXISTS study_form TEXT NOT NULL DEFAULT 'full_time'
    CHECK (study_form IN ('full_time', 'part_time', 'extramural')),
  ADD COLUMN IF NOT EXISTS semesters_total SMALLINT NOT NULL DEFAULT 8 CHECK (semesters_total BETWEEN 2 AND 14);

ALTER TABLE mslu_fake.groups
  ADD COLUMN IF NOT EXISTS level TEXT NOT NULL DEFAULT 'bachelor',
  ADD COLUMN IF NOT EXISTS study_form TEXT NOT NULL DEFAULT 'full_time',
  ADD COLUMN IF NOT EXISTS semesters_total SMALLINT NOT NULL DEFAULT 8;

-- учебный статус: учится или в академическом отпуске (отчисление — через account_status, доступ закрывается)
ALTER TABLE students
  ADD COLUMN IF NOT EXISTS study_status TEXT NOT NULL DEFAULT 'studying'
    CHECK (study_status IN ('studying', 'academic_leave')),
  ADD COLUMN IF NOT EXISTS leave_until DATE;

-- итоговая аттестация в последнем семестре: государственный экзамен и защита ВКР
ALTER TABLE curriculum DROP CONSTRAINT IF EXISTS curriculum_control_check;
ALTER TABLE curriculum ADD CONSTRAINT curriculum_control_check
  CHECK (control IN ('exam', 'credit', 'graded_credit', 'coursework', 'state_exam', 'thesis'));
ALTER TABLE mslu_fake.curriculum DROP CONSTRAINT IF EXISTS curriculum_control_check;
ALTER TABLE mslu_fake.curriculum ADD CONSTRAINT curriculum_control_check
  CHECK (control IN ('exam', 'credit', 'graded_credit', 'coursework', 'state_exam', 'thesis'));

COMMIT;
