"""API разделов приложения: Оценки, ДЗ, Профиль, Справки (вход — в auth.py).

Как и /api/v1/schedule, читает только нашу БД. В МГЛУ уходит одно:
заявка на справку. API кладёт её в document_requests, Sync worker передаёт в
вуз (send_document_requests). Статуса и PDF у нас нет: справку готовит и
выдаёт МГЛУ (docs/review-answers.md, раздел 3).
"""
import datetime as dt
import logging
import re

from . import clock
from .api import current_student, semester
from .http import ApiError
from .source import SourceUnavailable

log = logging.getLogger("mslu.documents")
EXAM_TYPES = ("экзамен", "зачёт", "дифференцированный зачёт")
SETTINGS = ("schedule_changes", "new_grades", "homework_updates", "announcements")
DOC_TYPES = ("По месту требования", "В военкомат", "Для стипендии")
DOC_MAX_COPIES = 5
UUID_RE = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")


def session_of(day):
    """Дата экзамена → (год, «Зимняя»/«Летняя»). Зимняя сессия — декабрь–февраль."""
    if day.month == 12:
        return day.year + 1, "Зимняя"
    return day.year, "Зимняя" if day.month <= 2 else "Летняя"


def send_document_requests(db, source, limit=50):
    """Sync worker: неотправленные заявки → в МГЛУ. Возвращает число отправленных.

    Заявка уходит со своим id: если worker упал после отправки, но до отметки,
    повтор не создаст вторую заявку у вуза. Источник недоступен — заявки ждут
    следующего прохода, ошибка записана в last_error.
    """
    if not hasattr(source, "submit_document_request"):
        return 0
    sent = 0
    with db.tx():
        todo = db.rows(
            "SELECT d.id, d.document_type, d.destination, d.copies, st.student_number, u.display_name, g.code "
            "FROM document_requests d JOIN students st ON st.id = d.student_id JOIN app_users u ON u.id = st.user_id "
            "JOIN study_groups g ON g.id = st.group_id WHERE d.sent_to_mslu_at IS NULL "
            "ORDER BY d.created_at LIMIT %s::int FOR UPDATE OF d SKIP LOCKED", [limit])
        for d in todo:
            try:
                source.submit_document_request(d)
            except SourceUnavailable as e:
                db.run("UPDATE document_requests SET last_error = %s::text, updated_at = now() WHERE id = %s::uuid",
                       [str(e), d["id"]])
                log.info("заявка %s не отправлена: %s", d["id"], e)
                break
            db.run("UPDATE document_requests SET sent_to_mslu_at = now(), last_error = NULL, updated_at = now() "
                   "WHERE id = %s::uuid", [d["id"]])
            sent += 1
    return sent


def make_routes(db):
    def contacts(request, body):
        m = current_student(db, request)
        phone = str(body.get("phone") or "").strip()
        email = str(body.get("email") or "").strip()
        if not re.fullmatch(r"[+\d][\d\s()-]{5,20}", phone):
            raise ApiError(400, "BAD_PHONE", "Телефон: цифры, пробелы и +, от 6 символов.")
        if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
            raise ApiError(400, "BAD_EMAIL", "Почта должна быть вида name@example.ru.")
        db.run("UPDATE app_users SET phone = %s::text, contact_email = %s::text WHERE id = %s::uuid",
               [phone, email, m["user_id"]])
        return {"phone": phone, "email": email}

    def settings(request, body):
        m = current_student(db, request)
        db.run("INSERT INTO notification_settings (user_id) VALUES (%s::uuid) ON CONFLICT DO NOTHING", [m["user_id"]])
        if request.method == "POST":
            for k, v in body.items():
                if k not in SETTINGS or not isinstance(v, bool):
                    raise ApiError(400, "BAD_PARAMS", "Настройки: " + ", ".join(SETTINGS) + " — true или false")
                db.run(f"UPDATE notification_settings SET {k} = %s::boolean, updated_at = now() "
                       "WHERE user_id = %s::uuid", [v, m["user_id"]])
        return db.row(f"SELECT {', '.join(SETTINGS)} FROM notification_settings WHERE user_id = %s::uuid",
                      [m["user_id"]])

    def exams(request, body):
        m = current_student(db, request)
        items = db.rows(
            "SELECT e.id, s.title AS subject, e.teacher_name AS teacher, e.starts_at, e.building, e.room, e.kind "
            "FROM exams e JOIN subjects s ON s.id = e.subject_id "
            "WHERE e.group_id = %s::uuid AND e.starts_at >= %s::timestamptz ORDER BY e.starts_at",
            [m["group_id"], clock.now(db)])
        return {"items": items}

    def grade_sessions(request, body):
        """Прошлые сессии: только экзамены и зачёты, без текущих оценок и среднего балла."""
        m = current_student(db, request)
        rows = db.rows(
            "SELECT s.title AS subject, g.assessment_type AS kind, g.grade_value AS mark, g.grade_date "
            "FROM grades g JOIN subjects s ON s.id = g.subject_id "
            "WHERE g.student_id = %s::uuid AND lower(trim(g.assessment_type)) = ANY(%s::text[]) "
            "ORDER BY g.grade_date DESC, s.title",
            [m["student_id"], "{" + ",".join(EXAM_TYPES) + "}"])
        sessions = {}
        for r in rows:
            sessions.setdefault(session_of(dt.date.fromisoformat(r["grade_date"])), []).append(r)
        current = semester(m["course_year"], clock.now(db).date())
        out = []
        for i, ((year, season), results) in enumerate(sorted(sessions.items(), reverse=True)):
            out.append({"semester": current - 1 - i, "title": f"{season} сессия {year}",
                        "results": [{"subject": r["subject"], "kind": r["kind"].strip().capitalize(),
                                     "mark": r["mark"], "date": r["grade_date"]} for r in results]})
        return {"current_semester": current, "sessions": out}

    def grade_plan(request, body):
        """Будущие сессии по учебному плану: от текущего семестра до последнего по сроку обучения.

        Для каждого предмета — форма контроля и, если вуз уже опубликовал расписание сессии, дата,
        аудитория и консультация (из exams того же предмета в пределах семестра и его сессии).
        Даты сессии — из учебного календаря; нет их — null («даты появятся позже»).
        """
        m = current_student(db, request)
        today = clock.now(db).date()
        current = semester(m["course_year"], today)
        # учебный календарь обычно есть только на ближайшие семестры — у дальних даты сессии null («позже»)
        periods = db.rows("SELECT starts_on, ends_on, session_starts_on, session_ends_on FROM academic_periods "
                          "WHERE coalesce(session_ends_on, ends_on) >= %s::date "
                          "ORDER BY starts_on LIMIT 8", [today])
        out = []
        total = m["semesters_total"]
        # все семестры до конца срока: у бакалавриата очно — до 8-го, у очно-заочной — до 9–10-го
        for i, sem in enumerate(range(current, total + 1)):
            p = periods[i] if i < len(periods) else None
            lo = p["starts_on"] if p else None
            hi = (p["session_ends_on"] or p["ends_on"]) if p else None
            items = db.rows(
                "SELECT s.title AS subject, c.control, e.starts_at, e.building, e.room, e.teacher_name AS teacher, "
                "e.consultation_at FROM curriculum c JOIN subjects s ON s.id = c.subject_id "
                "LEFT JOIN LATERAL (SELECT * FROM exams x WHERE x.group_id = c.group_id AND x.subject_id = c.subject_id "
                "  AND %s::date IS NOT NULL AND x.starts_at::date BETWEEN %s::date AND %s::date + 14 "
                "  ORDER BY x.starts_at LIMIT 1) e ON c.control <> 'coursework' "
                "WHERE c.group_id = %s::uuid AND c.semester = %s::smallint "
                "ORDER BY e.starts_at NULLS LAST, CASE c.control WHEN 'state_exam' THEN 0 WHEN 'thesis' THEN 1 "
                "WHEN 'exam' THEN 2 WHEN 'graded_credit' THEN 3 WHEN 'credit' THEN 4 ELSE 5 END, s.title",
                [lo, lo, hi, m["group_id"], sem])
            if not items:
                continue
            out.append({"semester": sem, "title": f"{'Зимняя' if sem % 2 else 'Летняя'} сессия",
                        "final": sem == total,
                        "session_starts_on": p["session_starts_on"] if p else None,
                        "session_ends_on": p["session_ends_on"] if p else None, "items": items})
        return {"current_semester": current, "semesters_total": total, "sessions": out}

    def homework(request, body):
        m = current_student(db, request)
        if request.method == "POST":
            return add_task(m, body)
        teacher = db.rows(
            "SELECT 'hw:' || h.id AS id, s.title AS subject, h.title AS text, h.description, h.due_at, "
            "u.display_name AS author, coalesce(hs.status, 'not_started') IN ('submitted', 'checked') AS done "
            "FROM homework h JOIN subjects s ON s.id = h.subject_id JOIN teachers t ON t.id = h.author_teacher_id "
            "JOIN app_users u ON u.id = t.user_id "
            "LEFT JOIN homework_submissions hs ON hs.homework_id = h.id AND hs.student_id = %s::uuid "
            "WHERE h.group_id = %s::uuid", [m["student_id"], m["group_id"]])
        own = db.rows(
            "SELECT 'note:' || n.id AS id, coalesce(s.title, 'Своё') AS subject, n.title AS text, "
            "NULLIF(n.body, '') AS description, n.due_at, 'Для себя' AS author, n.is_done AS done "
            "FROM notes n LEFT JOIN subjects s ON s.id = n.subject_id "
            "WHERE n.author_user_id = %s::uuid AND n.due_at IS NOT NULL AND NOT n.is_archived", [m["user_id"]])
        return {"items": sorted(teacher + own, key=lambda h: (h["done"], h["due_at"] or ""))}

    def add_task(m, body):
        text = str(body.get("text") or "").strip()
        if not text:
            raise ApiError(400, "BAD_PARAMS", "Напишите, что нужно сделать.")
        try:
            days = int(body.get("days", 1))
        except (TypeError, ValueError):
            raise ApiError(400, "BAD_PARAMS", "days — число дней до срока")
        due = dt.datetime.combine(clock.now(db).date() + dt.timedelta(days=days), dt.time(23, 59), clock.MSK)
        row = db.row(
            "INSERT INTO notes (author_user_id, title, subject_id, due_at) "
            "VALUES (%s::uuid, %s::text, (SELECT id FROM subjects WHERE title = %s::text), %s::timestamptz) "
            "RETURNING 'note:' || id AS id", [m["user_id"], text[:300], body.get("subject"), due])
        return {"id": row["id"]}

    def homework_done(request, body):
        m = current_student(db, request)
        kind, _, hid = str(body.get("id") or "").partition(":")
        done = bool(body.get("done"))
        if not UUID_RE.fullmatch(hid):
            raise ApiError(404, "NOT_FOUND", "Задание не найдено")
        if kind == "hw":
            ok = db.rows(
                "INSERT INTO homework_submissions (homework_id, student_id, status, submitted_at) "
                "SELECT h.id, %s::uuid, %s::text, CASE WHEN %s::boolean THEN now() END FROM homework h "
                "WHERE h.id = %s::uuid AND h.group_id = %s::uuid "
                "ON CONFLICT (homework_id, student_id) DO UPDATE SET status = EXCLUDED.status, "
                "submitted_at = EXCLUDED.submitted_at RETURNING homework_id",
                [m["student_id"], "submitted" if done else "in_progress", done, hid, m["group_id"]])
        elif kind == "note":
            ok = db.rows("UPDATE notes SET is_done = %s::boolean, updated_at = now() "
                         "WHERE id = %s::uuid AND author_user_id = %s::uuid RETURNING id", [done, hid, m["user_id"]])
        else:
            ok = []
        if not ok:
            raise ApiError(404, "NOT_FOUND", "Задание не найдено")
        return {"id": body["id"], "done": done}

    def documents(request, body):
        """Заявки на справку: GET — отправленные, POST {type, destination?, copies?} — новая.
        Статуса и PDF нет: справку готовит и выдаёт МГЛУ."""
        m = current_student(db, request)
        if request.method == "POST":
            kind = body.get("type")
            if kind not in DOC_TYPES:
                raise ApiError(400, "BAD_PARAMS", "Тип справки: " + ", ".join(DOC_TYPES))
            destination = str(body.get("destination") or "").strip()[:200] or None
            copies = body.get("copies", 1)
            if not isinstance(copies, int) or isinstance(copies, bool) or not 1 <= copies <= DOC_MAX_COPIES:
                raise ApiError(400, "BAD_PARAMS", f"copies — от 1 до {DOC_MAX_COPIES}")
            db.run("INSERT INTO document_requests (student_id, document_type, destination, copies) "
                   "VALUES (%s::uuid, %s::text, %s::text, %s::smallint)", [m["student_id"], kind, destination, copies])
        items = db.rows("SELECT id, document_type AS type, destination, copies, created_at, "
                        "sent_to_mslu_at AS sent_at FROM document_requests "
                        "WHERE student_id = %s::uuid ORDER BY created_at DESC", [m["student_id"]])
        return {"items": items}

    return [("/api/v1/me/contacts", contacts, ["POST"]),
            ("/api/v1/settings/notifications", settings, ["GET", "POST"]),
            ("/api/v1/exams", exams, ["GET"]), ("/api/v1/grades/sessions", grade_sessions, ["GET"]),
            ("/api/v1/grades/plan", grade_plan, ["GET"]),
            ("/api/v1/homework", homework, ["GET", "POST"]), ("/api/v1/homework/done", homework_done, ["POST"]),
            ("/api/v1/documents", documents, ["GET", "POST"])]
