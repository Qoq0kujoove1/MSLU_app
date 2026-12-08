-- MSLU App: синтетическая стартовая БД для PostgreSQL
-- Все ФИО, email, оценки, группы и события вымышлены.
-- Запуск: psql -U postgres -d mslu_app -f init.sql
-- Для локального тестирования. Не содержит реальных данных МГЛУ.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS app_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('student','teacher','admin')),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS study_groups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL UNIQUE,
    program TEXT NOT NULL,
    course_year SMALLINT NOT NULL CHECK (course_year BETWEEN 1 AND 6),
    faculty TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS students (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES app_users(id) ON DELETE CASCADE,
    group_id UUID NOT NULL REFERENCES study_groups(id),
    student_number TEXT UNIQUE,
    enrollment_year SMALLINT,
    FOREIGN KEY (group_id) REFERENCES study_groups(id)
);

CREATE TABLE IF NOT EXISTS teachers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES app_users(id) ON DELETE CASCADE,
    department TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS subjects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    description TEXT
);

CREATE TABLE IF NOT EXISTS classrooms (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building TEXT NOT NULL,
    room TEXT NOT NULL,
    UNIQUE (building, room)
);

CREATE TABLE IF NOT EXISTS schedule_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT UNIQUE, -- идентификатор записи во внешнем ЛК, если появится
    group_id UUID NOT NULL REFERENCES study_groups(id),
    subject_id UUID NOT NULL REFERENCES subjects(id),
    teacher_id UUID REFERENCES teachers(id),
    classroom_id UUID REFERENCES classrooms(id),
    starts_at TIMESTAMPTZ NOT NULL,
    ends_at TIMESTAMPTZ NOT NULL,
    lesson_type TEXT NOT NULL CHECK (lesson_type IN ('lecture','seminar','practice','lab','exam','other')),
    week_type TEXT NOT NULL DEFAULT 'all' CHECK (week_type IN ('all','odd','even')),
    status TEXT NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','cancelled','moved')),
    notes TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (ends_at > starts_at)
);

CREATE INDEX IF NOT EXISTS idx_schedule_group_start ON schedule_events(group_id, starts_at);

CREATE TABLE IF NOT EXISTS grades (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT UNIQUE,
    student_id UUID NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    subject_id UUID NOT NULL REFERENCES subjects(id),
    teacher_id UUID REFERENCES teachers(id),
    grade_value TEXT NOT NULL,
    grade_date DATE NOT NULL,
    assessment_type TEXT NOT NULL DEFAULT ' текущий контроль',
    comment TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS academic_orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id TEXT UNIQUE,
    student_id UUID REFERENCES students(id) ON DELETE CASCADE,
    group_id UUID REFERENCES study_groups(id),
    order_number TEXT NOT NULL,
    order_date DATE NOT NULL,
    title TEXT NOT NULL,
    order_type TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (student_id IS NOT NULL OR group_id IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS document_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    document_type TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'created'
      CHECK (status IN ('created','submitted','processing','ready','rejected')),
    external_request_id TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS notes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    body TEXT NOT NULL DEFAULT '',
    subject_id UUID REFERENCES subjects(id),
    is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS homework (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_teacher_id UUID NOT NULL REFERENCES teachers(id),
    group_id UUID NOT NULL REFERENCES study_groups(id),
    subject_id UUID NOT NULL REFERENCES subjects(id),
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    due_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS homework_submissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    homework_id UUID NOT NULL REFERENCES homework(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    answer_text TEXT,
    submitted_at TIMESTAMPTZ,
    status TEXT NOT NULL DEFAULT 'not_started'
      CHECK (status IN ('not_started','in_progress','submitted','checked')),
    teacher_comment TEXT,
    UNIQUE (homework_id, student_id)
);

CREATE TABLE IF NOT EXISTS sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    refresh_token_hash TEXT NOT NULL UNIQUE,
    device_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,
    last_used_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_sessions_user_active ON sessions(user_id) WHERE revoked_at IS NULL;

CREATE TABLE IF NOT EXISTS push_devices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    platform TEXT NOT NULL CHECK (platform IN ('android','ios')),
    push_token TEXT NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS sync_runs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_name TEXT NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at TIMESTAMPTZ,
    status TEXT NOT NULL DEFAULT 'running'
      CHECK (status IN ('running','success','failed')),
    records_read INTEGER NOT NULL DEFAULT 0,
    records_changed INTEGER NOT NULL DEFAULT 0,
    error_message TEXT
);

CREATE TABLE IF NOT EXISTS change_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entity_type TEXT NOT NULL,
    entity_id UUID NOT NULL,
    change_type TEXT NOT NULL CHECK (change_type IN ('created','updated','deleted')),
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    processed_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS notification_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
    event_id UUID REFERENCES change_events(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending'
      CHECK (status IN ('pending','sent','failed')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    sent_at TIMESTAMPTZ
);

-- Группы
INSERT INTO study_groups (id, code, program, course_year, faculty) VALUES
('10000000-0000-4000-8000-000000000001','ЛГ-О-231','Лингвистика',3,'Переводческий факультет'),
('10000000-0000-4000-8000-000000000002','ПП-О-241','Педагогическое образование',2,'Факультет гуманитарных наук'),
('10000000-0000-4000-8000-000000000003','ЛГ-О-251','Лингвистика',1,'Переводческий факультет')
ON CONFLICT (id) DO NOTHING;

-- Пользователи (только синтетические учётные записи; паролей нет)
INSERT INTO app_users (id,email,display_name,role) VALUES
('20000000-0000-4000-8000-000000000001','anna.ivanova@example.test','Анна Иванова','student'),
('20000000-0000-4000-8000-000000000002','maksim.petrov@example.test','Максим Петров','student'),
('20000000-0000-4000-8000-000000000003','elena.smirnova@example.test','Елена Смирнова','student'),
('20000000-0000-4000-8000-000000000004','kirill.sokolov@example.test','Кирилл Соколов','student'),
('20000000-0000-4000-8000-000000000005','sofia.volkova@example.test','София Волкова','student'),
('20000000-0000-4000-8000-000000000006','daniil.orlov@example.test','Даниил Орлов','student'),
('20000000-0000-4000-8000-000000000007','maria.lebedeva@example.test','Мария Лебедева','student'),
('20000000-0000-4000-8000-000000000008','artem.nikitin@example.test','Артём Никитин','student'),
('20000000-0000-4000-8000-000000000011','irina.pavlova@example.test','Ирина Павлова','teacher'),
('20000000-0000-4000-8000-000000000012','sergey.volkov@example.test','Сергей Волков','teacher'),
('20000000-0000-4000-8000-000000000013','olga.morozova@example.test','Ольга Морозова','teacher'),
('20000000-0000-4000-8000-000000000020','admin@example.test','Тестовый администратор','admin')
ON CONFLICT (id) DO NOTHING;

INSERT INTO students (id,user_id,group_id,student_number,enrollment_year) VALUES
('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','SYN-23001',2023),
('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','SYN-23002',2023),
('30000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','SYN-23003',2023),
('30000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001','SYN-23004',2023),
('30000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000002','SYN-24001',2024),
('30000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000006','10000000-0000-4000-8000-000000000002','SYN-24002',2024),
('30000000-0000-4000-8000-000000000007','20000000-0000-4000-8000-000000000007','10000000-0000-4000-8000-000000000003','SYN-25001',2025),
('30000000-0000-4000-8000-000000000008','20000000-0000-4000-8000-000000000008','10000000-0000-4000-8000-000000000003','SYN-25002',2025)
ON CONFLICT (id) DO NOTHING;

INSERT INTO teachers (id,user_id,department) VALUES
('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000011','Кафедра английского языка'),
('40000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000012','Кафедра теории и практики перевода'),
('40000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000013','Кафедра педагогики')
ON CONFLICT (id) DO NOTHING;

INSERT INTO subjects (id,code,title,description) VALUES
('50000000-0000-4000-8000-000000000001','ENG-PRACT','Практический курс английского языка','Практика устной и письменной речи'),
('50000000-0000-4000-8000-000000000002','TRANSL','Теория и практика перевода','Основы переводческой деятельности'),
('50000000-0000-4000-8000-000000000003','LING','Общее языкознание','Введение в языкознание'),
('50000000-0000-4000-8000-000000000004','PED','Педагогика','Основы педагогической деятельности'),
('50000000-0000-4000-8000-000000000005','IT-EDU','Цифровые технологии в образовании','Цифровые инструменты обучения')
ON CONFLICT (id) DO NOTHING;

INSERT INTO classrooms (id,building,room) VALUES
('60000000-0000-4000-8000-000000000001','Корпус А','214'),
('60000000-0000-4000-8000-000000000002','Корпус А','318'),
('60000000-0000-4000-8000-000000000003','Корпус Б','105'),
('60000000-0000-4000-8000-000000000004','Корпус Б','407')
ON CONFLICT (id) DO NOTHING;

-- Пример расписания на неделю 16–20 ноября 2026 года
INSERT INTO schedule_events
(id,source_id,group_id,subject_id,teacher_id,classroom_id,starts_at,ends_at,lesson_type,week_type,status,notes)
VALUES
('70000000-0000-4000-8000-000000000001','demo-sch-001','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001','2026-11-16 09:00:00+03','2026-11-16 10:30:00+03','seminar','all','scheduled',NULL),
('70000000-0000-4000-8000-000000000002','demo-sch-002','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000002','2026-11-16 10:45:00+03','2026-11-16 12:15:00+03','lecture','all','scheduled',NULL),
('70000000-0000-4000-8000-000000000003','demo-sch-003','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000003','2026-11-17 11:00:00+03','2026-11-17 12:30:00+03','lecture','all','scheduled',NULL),
('70000000-0000-4000-8000-000000000004','demo-sch-004','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000004','2026-11-18 09:00:00+03','2026-11-18 10:30:00+03','practice','all','scheduled','Взять учебник'),
('70000000-0000-4000-8000-000000000005','demo-sch-005','10000000-0000-4000-8000-000000000002','50000000-0000-4000-8000-000000000004','40000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000001','2026-11-16 13:00:00+03','2026-11-16 14:30:00+03','lecture','all','scheduled',NULL),
('70000000-0000-4000-8000-000000000006','demo-sch-006','10000000-0000-4000-8000-000000000003','50000000-0000-4000-8000-000000000005','40000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000002','2026-11-17 09:00:00+03','2026-11-17 10:30:00+03','seminar','all','scheduled',NULL)
ON CONFLICT (id) DO NOTHING;

INSERT INTO grades (id,source_id,student_id,subject_id,teacher_id,grade_value,grade_date,assessment_type,comment) VALUES
('80000000-0000-4000-8000-000000000001','demo-grade-001','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','5','2026-10-20','контрольная','Отличная работа'),
('80000000-0000-4000-8000-000000000002','demo-grade-002','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002','4','2026-10-22','практическая работа',NULL),
('80000000-0000-4000-8000-000000000003','demo-grade-003','30000000-0000-4000-8000-000000000002','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','4','2026-10-20','контрольная',NULL),
('80000000-0000-4000-8000-000000000004','demo-grade-004','30000000-0000-4000-8000-000000000003','50000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000002','5','2026-10-24','тест',NULL),
('80000000-0000-4000-8000-000000000005','demo-grade-005','30000000-0000-4000-8000-000000000005','50000000-0000-4000-8000-000000000004','40000000-0000-4000-8000-000000000003','4','2026-10-25','эссе',NULL)
ON CONFLICT (id) DO NOTHING;

INSERT INTO academic_orders (id,source_id,student_id,order_number,order_date,title,order_type) VALUES
('81000000-0000-4000-8000-000000000001','demo-order-001','30000000-0000-4000-8000-000000000001','ДЕМО-17','2026-09-01','О зачислении (тестовая запись)','enrollment')
ON CONFLICT (id) DO NOTHING;

INSERT INTO notes (id,author_user_id,title,body,subject_id,is_pinned) VALUES
('82000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Подготовка к переводу','Повторить способы трансформации предложений. Подготовить 5 примеров.','50000000-0000-4000-8000-000000000002',TRUE),
('82000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','Слова к семинару','Выучить лексику по теме Education.','50000000-0000-4000-8000-000000000001',FALSE)
ON CONFLICT (id) DO NOTHING;

INSERT INTO homework (id,author_teacher_id,group_id,subject_id,title,description,due_at) VALUES
('83000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','Essay: My future profession','Написать эссе 250–300 слов на английском языке.','2026-11-20 23:59:00+03'),
('83000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000002','Практика перевода','Перевести учебный текст, приложить комментарии к 5 решениям.','2026-11-23 18:00:00+03')
ON CONFLICT (id) DO NOTHING;

INSERT INTO homework_submissions (homework_id,student_id,status) VALUES
('83000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','in_progress'),
('83000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002','not_started'),
('83000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000003','submitted'),
('83000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001','not_started')
ON CONFLICT (homework_id,student_id) DO NOTHING;

COMMIT;

-- Полезные запросы для проверки:
-- SELECT g.code, s.starts_at, sub.title, t.display_name AS teacher
-- FROM schedule_events s
-- JOIN study_groups g ON g.id=s.group_id
-- JOIN subjects sub ON sub.id=s.subject_id
-- LEFT JOIN teachers te ON te.id=s.teacher_id
-- LEFT JOIN app_users t ON t.id=te.user_id
-- ORDER BY s.starts_at;
--
-- SELECT u.display_name, g.code, sub.title, gr.grade_value, gr.grade_date
-- FROM grades gr JOIN students st ON st.id=gr.student_id
-- JOIN app_users u ON u.id=st.user_id
-- JOIN study_groups g ON g.id=st.group_id
-- JOIN subjects sub ON sub.id=gr.subject_id;
