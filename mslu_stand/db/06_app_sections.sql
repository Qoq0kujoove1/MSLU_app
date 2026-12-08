-- Данные для разделов приложения: Оценки, ДЗ, Профиль, Справки.
-- Только добавляет поля и таблицы, ничего не удаляет. Скрипт идемпотентен.
-- Все люди и оценки вымышлены.
BEGIN;

-- Контакты студента (экран «Профиль», можно изменить в приложении).
ALTER TABLE app_users
  ADD COLUMN IF NOT EXISTS phone TEXT,
  ADD COLUMN IF NOT EXISTS contact_email TEXT;
UPDATE app_users SET phone = '+7 916 000-00-' || right(id::text, 2), contact_email = email
WHERE role = 'student' AND phone IS NULL;

-- ДЗ «для себя» — это заметка со сроком. Заметки и ДЗ создаются у нас и в МГЛУ не уходят.
ALTER TABLE notes
  ADD COLUMN IF NOT EXISTS due_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS is_done BOOLEAN NOT NULL DEFAULT FALSE;

-- Переключатель «Объявления» в профиле.
ALTER TABLE notification_settings
  ADD COLUMN IF NOT EXISTS announcements BOOLEAN NOT NULL DEFAULT FALSE;

-- Экзамены и зачёты ближайшей сессии: копия данных МГЛУ, как расписание.
CREATE TABLE IF NOT EXISTS exams (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT UNIQUE,
    group_id UUID NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
    subject_id UUID NOT NULL REFERENCES subjects(id),
    teacher_name TEXT,
    starts_at TIMESTAMPTZ NOT NULL,
    building TEXT,
    room TEXT,
    kind TEXT NOT NULL DEFAULT 'exam' CHECK (kind IN ('exam','credit')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_exams_group ON exams(group_id, starts_at);

INSERT INTO subjects (code, title) VALUES
('INTRO-LING','Введение в языкознание'), ('LATIN','Латинский язык'), ('HIST','История России'),
('RUS','Русский язык и культура речи'), ('PE','Физическая культура'), ('INF','Информатика'),
('LEX','Лексикология английского языка'), ('GRAM','Теоретическая грамматика'), ('LAW','Правоведение')
ON CONFLICT (code) DO NOTHING;

-- Зимняя сессия 2026/27.
INSERT INTO exams (source_id, group_id, subject_id, teacher_name, starts_at, building, room, kind)
SELECT x.sid, g.id, s.id, x.teacher, x.at::timestamptz, x.building, x.room, x.kind
FROM (VALUES
  ('exam-231-1','ЛГ-О-231','PHIL','Виктор Данилов','2026-12-26 10:00+03','Остоженка 36','110','credit'),
  ('exam-231-2','ЛГ-О-231','ENG-PRACT','Ирина Павлова','2027-01-12 09:40+03','Остоженка 36','408','exam'),
  ('exam-231-3','ЛГ-О-231','TRANSL','Сергей Волков','2027-01-16 09:40+03','Остоженка 38с1','202','exam'),
  ('exam-231-4','ЛГ-О-231','LING','Сергей Волков','2027-01-20 11:10+03','Остоженка 38с1','101','exam'),
  ('exam-231-5','ЛГ-О-231','GER-2','Наталья Белова','2027-01-24 09:40+03','Остоженка 36','305','exam'),
  ('exam-241-1','ПП-О-241','PED','Ольга Морозова','2027-01-14 09:40+03','Остоженка 38с1','301','exam'),
  ('exam-241-2','ПП-О-241','IT-EDU','Ольга Морозова','2027-01-19 11:10+03','Остоженка 36','214','exam'),
  ('exam-251-1','ЛГ-О-251','ENG-PRACT','Ирина Павлова','2027-01-13 09:40+03','Остоженка 36','318','exam'),
  ('exam-251-2','ЛГ-О-251','LING','Сергей Волков','2027-01-21 09:40+03','Остоженка 38с1','101','exam')
) AS x(sid, grp, code, teacher, at, building, room, kind)
JOIN study_groups g ON g.code = x.grp JOIN subjects s ON s.code = x.code
ON CONFLICT (source_id) DO NOTHING;

-- Прошлые сессии: экзамены и зачёты (текущие оценки по решению 2026-10-15 не показываем).
INSERT INTO grades (source_id, student_id, subject_id, grade_value, grade_date, assessment_type)
SELECT 'sess-' || st.id || '-' || x.code || '-' || x.d,
       st.id, s.id,
       CASE WHEN x.kind = 'Зачёт' THEN 'зачёт'
            ELSE (ARRAY['5','4','5','4','3','5'])[1 + abs(hashtext(st.id::text || x.code)) % 6] END,
       x.d::date, x.kind
FROM (VALUES
  ('INTRO-LING','2025-01-20','Экзамен'), ('ENG-PRACT','2025-01-24','Экзамен'), ('HIST','2025-01-28','Экзамен'), ('PE','2024-12-27','Зачёт'),
  ('LATIN','2025-06-18','Экзамен'), ('ENG-PRACT','2025-06-23','Экзамен'), ('RUS','2025-06-27','Экзамен'), ('INF','2025-06-10','Зачёт'),
  ('LEX','2026-01-19','Экзамен'), ('ENG-PRACT','2026-01-23','Экзамен'), ('GER-2','2026-01-27','Экзамен'), ('PHIL','2025-12-26','Зачёт'),
  ('GRAM','2026-06-17','Экзамен'), ('ENG-PRACT','2026-06-22','Экзамен'), ('GER-2','2026-06-26','Экзамен'), ('LAW','2026-06-09','Зачёт')
) AS x(code, d, kind)
JOIN subjects s ON s.code = x.code
CROSS JOIN students st JOIN study_groups g ON g.id = st.group_id AND g.code = 'ЛГ-О-231'
ON CONFLICT (source_id) DO NOTHING;

-- ДЗ от преподавателей группы ЛГ-О-231. Сроки считаются от первого запуска стенда.
INSERT INTO homework (id, author_teacher_id, group_id, subject_id, title, description, due_at) VALUES
('83000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000001',
 '50000000-0000-4000-8000-000000000007','Стилистический анализ текста, упр. 4–7','Разобрать выразительные средства в тексте из раздаточного материала.',
 date_trunc('day', now()) + interval '1 day 23 hours 59 minutes'),
('83000000-0000-4000-8000-000000000004','40000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001',
 '50000000-0000-4000-8000-000000000006','Lektion 7: Übungen 3, 5, 8','Письменно, сдать на занятии.',
 date_trunc('day', now()) + interval '2 days 23 hours 59 minutes'),
('83000000-0000-4000-8000-000000000005','40000000-0000-4000-8000-000000000006','10000000-0000-4000-8000-000000000001',
 '50000000-0000-4000-8000-000000000008','Конспект: Кант, «Что такое Просвещение?»','Тезисы на одну страницу.',
 date_trunc('day', now()) + interval '9 days 23 hours 59 minutes')
ON CONFLICT (id) DO NOTHING;

INSERT INTO homework_submissions (homework_id, student_id, status, submitted_at)
SELECT '83000000-0000-4000-8000-000000000005', st.id, 'submitted', now()
FROM students st WHERE st.group_id = '10000000-0000-4000-8000-000000000001'
ON CONFLICT (homework_id, student_id) DO NOTHING;

-- Своё задание Анны (заметка со сроком).
INSERT INTO notes (id, author_user_id, title, subject_id, due_at) VALUES
('82000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000001','Выучить лексику по теме Education',
 '50000000-0000-4000-8000-000000000001', date_trunc('day', now()) + interval '4 days 23 hours 59 minutes')
ON CONFLICT (id) DO NOTHING;

-- Готовая справка Анны.
INSERT INTO document_requests (id, student_id, document_type, status, created_at, updated_at) VALUES
('84000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','По месту требования','ready',
 '2026-09-15 12:00+03','2026-09-17 12:00+03')
ON CONFLICT (id) DO NOTHING;

COMMIT;
