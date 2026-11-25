"""Выдуманное расписание для имитации БД МГЛУ.

Вуз хранит не занятия на даты, а шаблоны («вт, 2-я пара, по нечётным неделям»),
календарь (учебные периоды с правилом чётности, праздники, переносы), практики
и разовые изменения (docs/review-answers.md, раздел 4). Здесь всё это пишется в
схему mslu_fake на текущий учебный год. Уже существующие строки не
перезаписываются, поэтому правки диспетчера сохраняются.

Время пар взято из прототипа (design/index.html), первая пара 09:40 —
предположение. Правило чётности «первая неделя семестра нечётная» и даты
семестров тоже предположения: уточнить по графику МГЛУ.
"""
import datetime as dt

PAIRS = {1: ("09:40", "11:00"), 2: ("11:10", "12:30"), 3: ("12:50", "14:10"),
         4: ("14:30", "15:50"), 5: ("16:00", "17:20"), 6: ("17:30", "18:50"), 7: ("19:00", "20:20")}

SUBJECTS = {
    "ENG-PRACT": "Практический курс английского языка",
    "TRANSL": "Теория и практика перевода",
    "LING": "Общее языкознание",
    "PED": "Педагогика",
    "IT-EDU": "Цифровые технологии в образовании",
    "GER-2": "Второй иностранный язык (немецкий)",
    "STYL": "Стилистика английского языка",
    "PHON": "Практическая фонетика",
    "SYNC": "Синхронный перевод",
    "GIA-EXAM": "Государственный экзамен (английский язык)",
    "VKR": "Выпускная квалификационная работа",
    "PHIL": "Философия",
}
O36, O381, O382, ROS, KP = "Остоженка 36", "Остоженка 38с1", "Остоженка 38с2", "Ростокино", "Комсомольский пр."
# Адреса со слов пользователя (CLAUDE.md, «Корпуса»). Координат нет — не выдумываем.
BUILDINGS = [("bld-o36", O36, "ул. Остоженка, д. 36"), ("bld-o381", O381, "ул. Остоженка, д. 38, стр. 1"),
             ("bld-o382", O382, "ул. Остоженка, д. 38, стр. 2"), ("bld-ros", ROS, "Ростокинский пр-д, д. 13а, стр. 1"),
             ("bld-kp", KP, "Комсомольский пр-т, д. 6")]
PAVLOVA, VOLKOV, MOROZOVA = "Ирина Павлова", "Сергей Волков", "Ольга Морозова"
BELOVA, KRYLOV, DANILOV = "Наталья Белова", "Андрей Крылов", "Виктор Данилов"

# (день недели 1–6, пара, предмет, тип, преподаватель, корпус, аудитория, этаж, подгруппа, ссылка, чётность)
TEMPLATE = {
    "ЛГ-О-231": [
        (1, 2, "ENG-PRACT", "seminar", PAVLOVA, O36, "408", 4, None, None, "every"),
        (1, 3, "LING", "lecture", VOLKOV, O381, "101", 1, None, None, "odd"),
        (1, 3, "STYL", "lecture", KRYLOV, O381, "101", 1, None, None, "even"),
        (1, 4, "GER-2", "practice", BELOVA, O36, "306", 3, "нем-2", None, "every"),
        (1, 5, "GER-2", "practice", BELOVA, O36, "305", 3, "нем-1", None, "every"),
        # лабораторные (лингафонный кабинет) и длинная пятница — посмотреть, как приложение выглядит при 4–7 парах
        (2, 1, "PHON", "lab", PAVLOVA, O36, "204", 2, None, None, "every"),
        (2, 2, "TRANSL", "lecture", VOLKOV, O381, "202", 2, None, None, "every"),
        (2, 3, "ENG-PRACT", "practice", PAVLOVA, O36, "408", 4, None, None, "every"),
        (2, 5, "STYL", "seminar", KRYLOV, O382, "415", 4, None, None, "every"),
        (3, 1, "GER-2", "practice", BELOVA, O36, "305", 3, "нем-1", None, "every"),
        (3, 2, "LING", "seminar", VOLKOV, O36, "212", 2, None, None, "every"),
        (3, 3, "GER-2", "practice", BELOVA, O36, "306", 3, "нем-2", None, "every"),
        (3, 4, "PHIL", "lecture", DANILOV, None, None, None, None, "https://meet.mslu.example/phil-231", "even"),
        (4, 2, "ENG-PRACT", "seminar", PAVLOVA, O36, "408", 4, None, None, "every"),
        (4, 4, "TRANSL", "practice", VOLKOV, O381, "202", 2, None, None, "every"),
        (4, 5, "STYL", "lecture", KRYLOV, O381, "101", 1, None, None, "odd"),
        (4, 6, "PHON", "lab", PAVLOVA, O36, "204", 2, None, None, "every"),
        (5, 1, "PHIL", "seminar", DANILOV, O36, "110", 1, None, None, "every"),
        (5, 2, "GER-2", "practice", BELOVA, O36, "305", 3, "нем-1", None, "every"),
        (5, 3, "ENG-PRACT", "practice", PAVLOVA, O36, "408", 4, None, None, "every"),
        (5, 4, "GER-2", "practice", BELOVA, O36, "306", 3, "нем-2", None, "every"),
        (5, 5, "PHON", "lab", PAVLOVA, O36, "204", 2, None, None, "every"),
        (5, 6, "LING", "lecture", VOLKOV, O381, "101", 1, None, None, "every"),
        (5, 7, "STYL", "seminar", KRYLOV, O382, "415", 4, None, None, "every"),
        (6, 2, "TRANSL", "practice", VOLKOV, ROS, "21", 2, None, None, "every"),
    ],
    "ПП-О-241": [
        (1, 3, "PED", "lecture", MOROZOVA, O381, "301", 3, None, None, "every"),
        (2, 2, "IT-EDU", "seminar", MOROZOVA, O36, "214", 2, None, None, "every"),
        (3, 3, "PED", "seminar", MOROZOVA, O381, "301", 3, None, None, "every"),
        (4, 2, "IT-EDU", "practice", MOROZOVA, O36, "214", 2, None, None, "every"),
        (5, 3, "PED", "lecture", MOROZOVA, O381, "301", 3, None, None, "odd"),
    ],
    "ЛГ-О-251": [
        (1, 1, "ENG-PRACT", "practice", PAVLOVA, O36, "318", 3, None, None, "every"),
        (2, 1, "IT-EDU", "seminar", MOROZOVA, O36, "214", 2, None, None, "every"),
        (3, 2, "ENG-PRACT", "practice", PAVLOVA, O36, "318", 3, None, None, "every"),
        (4, 1, "LING", "lecture", VOLKOV, O381, "101", 1, None, None, "every"),
        (5, 2, "ENG-PRACT", "practice", PAVLOVA, O36, "318", 3, None, None, "every"),
    ],
}
# Учебный план (группа, семестр, предмет, форма контроля): по нему видны будущие сессии,
# даты подставляются из расписания сессии (exams), когда вуз его опубликует.
CURRICULUM = {
    "ЛГ-О-231": [
        (5, "PHIL", "exam"), (5, "ENG-PRACT", "exam"), (5, "TRANSL", "exam"), (5, "LING", "graded_credit"),
        (5, "GER-2", "credit"), (5, "PHON", "credit"), (5, "STYL", "coursework"),
        (6, "ENG-PRACT", "exam"), (6, "STYL", "exam"), (6, "GER-2", "exam"), (6, "TRANSL", "graded_credit"),
        (6, "PHON", "credit"), (6, "TRANSL", "coursework"),
        (7, "SYNC", "exam"), (7, "ENG-PRACT", "exam"), (7, "TRANSL", "exam"), (7, "GER-2", "graded_credit"),
        (7, "IT-EDU", "credit"), (7, "SYNC", "coursework"),
        # 8 семестр — последний у бакалавриата очно: итоговая аттестация
        (8, "GIA-EXAM", "state_exam"), (8, "VKR", "thesis"), (8, "ENG-PRACT", "credit"),
    ],
}

PRACTICE_GROUP = "ПП-О-241"   # у этой группы две недели педагогической практики

# Аудитории, которые диспетчер предлагает для замены.
ROOMS = [(O36, "408", 4), (O36, "305", 3), (O36, "212", 2), (O36, "110", 1),
         (O381, "101", 1), (O381, "202", 2), (O381, "301", 3), (O382, "415", 4)]


def week_start(day):
    return day - dt.timedelta(days=day.weekday())


def academic_year(day):
    """Учебный год, в который попадает день: 2026 для 2026/27."""
    return day.year if day.month >= 8 else day.year - 1


def periods(y):
    """Семестры учебного года y. Чётность: первая неделя семестра нечётная."""
    autumn, spring = dt.date(y, 9, 1), dt.date(y + 1, 2, 9)
    return [
        (f"sem-{y}-1", f"Осенний семестр {y}/{y + 1}", autumn, dt.date(y, 12, 30),
         dt.date(y + 1, 1, 9), dt.date(y + 1, 1, 31), autumn),
        (f"sem-{y}-2", f"Весенний семестр {y}/{y + 1}", spring, dt.date(y + 1, 5, 31),
         dt.date(y + 1, 6, 1), dt.date(y + 1, 6, 30), spring),
    ]


def calendar(y):
    """Праздники, каникулы и перенос: 4 ноября выходной, ближайшая суббота — по расписанию этого дня."""
    nov4 = dt.date(y, 11, 4)
    days = [(nov4, "holiday", None, "День народного единства")]
    if nov4.isoweekday() <= 5:
        sat = nov4 + dt.timedelta(days=(5 - nov4.weekday()) % 7 or 7)
        days.append((sat, "transfer", nov4.isoweekday(), "Рабочий день: занятия по расписанию 4 ноября"))
    days += [(dt.date(y + 1, 1, d), "vacation", None, "Новогодние каникулы") for d in range(1, 9)]
    days += [(dt.date(y + 1, 2, 23), "holiday", None, "День защитника Отечества"),
             (dt.date(y + 1, 3, 8), "holiday", None, "Международный женский день"),
             (dt.date(y + 1, 5, 1), "holiday", None, "Праздник Весны и Труда"),
             (dt.date(y + 1, 5, 9), "holiday", None, "День Победы"),
             (dt.date(y + 1, 6, 12), "holiday", None, "День России")]
    return days


def template_id(group_code, wd, pair, subgroup, parity):
    return f"tpl-{group_code}-{wd}-{pair}-{subgroup or 'all'}-{parity}"


def ensure_fixtures(db, today):
    """Дописывает в mslu_fake недостающие справочники и шаблоны. Возвращает число новых шаблонов."""
    y = academic_year(today)
    for pair, (t0, t1) in PAIRS.items():
        db.run("INSERT INTO mslu_fake.pair_times (pair, starts, ends) VALUES (%s::smallint, %s::time, %s::time) "
               "ON CONFLICT (pair) DO NOTHING", [pair, t0, t1])
    for sid, title, address in BUILDINGS:
        db.run("INSERT INTO mslu_fake.buildings (source_id, title, address) VALUES (%s::text, %s::text, %s::text) "
               "ON CONFLICT (source_id) DO NOTHING", [sid, title, address])
    for sid, title, a, b, s0, s1, anchor in periods(y):
        db.run("INSERT INTO mslu_fake.academic_periods (source_id, title, starts_on, ends_on, session_starts_on, "
               "session_ends_on, parity_anchor, anchor_parity) VALUES (%s::text, %s::text, %s::date, %s::date, "
               "%s::date, %s::date, %s::date, 'odd') ON CONFLICT (source_id) DO NOTHING",
               [sid, title, a, b, s0, s1, anchor])
    for day, kind, as_weekday, title in calendar(y):
        db.run("INSERT INTO mslu_fake.calendar_days (day, kind, as_weekday, title) VALUES (%s::date, %s::text, "
               "%s::smallint, %s::text) ON CONFLICT (day) DO NOTHING", [day, kind, as_weekday, title])
    practice_from = week_start(today) + dt.timedelta(days=14)
    db.run("INSERT INTO mslu_fake.practice_periods (source_id, group_code, starts_on, ends_on, kind) "
           "VALUES (%s::text, %s::text, %s::date, %s::date, 'Педагогическая практика') "
           "ON CONFLICT (source_id) DO NOTHING",
           [f"practice-{PRACTICE_GROUP}-{y}", PRACTICE_GROUP, practice_from, practice_from + dt.timedelta(days=13)])
    for group_code, plan in CURRICULUM.items():
        for sem, subj, control in plan:
            db.run("INSERT INTO mslu_fake.curriculum (source_id, group_code, semester, subject_code, subject_title, "
                   "control) VALUES (%s::text, %s::text, %s::smallint, %s::text, %s::text, %s::text) "
                   "ON CONFLICT (source_id) DO NOTHING",
                   [f"plan-{group_code}-{sem}-{subj}-{control}", group_code, sem, subj, SUBJECTS[subj], control])
    added = 0
    start = periods(y)[0][2]
    for group_code, template in TEMPLATE.items():
        for wd, pair, subj, kind, teacher, building, room, floor, subgroup, url, parity in template:
            r = db.rows(
                "INSERT INTO mslu_fake.schedule_templates (source_id, group_code, subgroup, subject_code, "
                "subject_title, kind, teacher_name, building, room, floor, online_url, weekday, pair, parity, "
                "valid_from) VALUES (%s::text, %s::text, %s::text, %s::text, %s::text, %s::text, %s::text, "
                "%s::text, %s::text, %s::smallint, %s::text, %s::smallint, %s::smallint, %s::text, %s::date) "
                "ON CONFLICT (source_id) DO NOTHING RETURNING source_id",
                [template_id(group_code, wd, pair, subgroup, parity), group_code, subgroup, subj, SUBJECTS[subj],
                 kind, teacher, building, room, floor, url, wd, pair, parity, start])
            added += len(r)
    return added
