"""Sync worker: читает расписание из источника, сравнивает с нашей БД,
записывает изменения и создаёт уведомления (шаги 5, 7, 8 на схеме архитектуры).

Правила взяты из docs/architecture.md, раздел 2, и docs/review-answers.md, разделы 4 и 8:
- одна транзакция на группу и одно повышение schedule_version;
- первая загрузка группы не создаёт уведомлений;
- урезанный или пустой ответ источника не применяется;
- отменённое занятие помечается статусом, а не удаляется;
- изменения одной группы за один проход уходят студенту одним уведомлением;
- если источник отдаёт шаблоны, они разворачиваются в занятия (app.expand);
  изменение шаблона даёт одну строку «Расписание по предмету изменено с …»
  вместо уведомления о каждой дате, разовые изменения — уведомления по датам
  на 7 дней вперёд.
"""
import datetime as dt
import hashlib
import json
import uuid

from . import config, expand
from .clock import parse
from .source import MARGIN, SourceUnavailable

WEEKDAYS = ["пн", "вт", "ср", "чт", "пт", "сб", "вс"]
MONTHS = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа",
          "сентября", "октября", "ноября", "декабря"]

OURS_SQL = (
    "SELECT e.id, e.source_id, e.starts_at, e.ends_at, s.code AS subject_code, s.title AS subject_title, "
    "e.lesson_type AS kind, e.teacher_name, c.building, c.room, c.floor, e.online_url, e.subgroup, e.status, "
    "e.template_source_id "
    "FROM schedule_events e JOIN subjects s ON s.id = e.subject_id "
    "LEFT JOIN classrooms c ON c.id = e.classroom_id "
    "WHERE e.group_id = %s::uuid AND e.source_id IS NOT NULL "
    "AND e.starts_at >= %s::timestamptz AND e.starts_at < %s::timestamptz")

TEMPLATE_FIELDS = ("group_code", "subgroup", "subject_code", "subject_title", "kind", "teacher_name", "building",
                   "room", "floor", "online_url", "weekday", "pair", "parity", "valid_from", "valid_to",
                   "replaces_source_id")
OVERRIDE_FIELDS = ("group_code", "template_source_id", "day", "action", "new_day", "pair", "subject_code",
                   "subject_title", "kind", "teacher_name", "building", "room", "floor", "online_url", "subgroup")


def ensure_states(db):
    """Заводит состояние синка для групп, в которых есть студенты."""
    db.run("INSERT INTO group_sync_state (group_id) "
           "SELECT g.id FROM study_groups g WHERE EXISTS (SELECT 1 FROM students st WHERE st.group_id = g.id) "
           "ON CONFLICT (group_id) DO NOTHING")


def fingerprint(row, fields):
    """Отпечаток строки источника: изменился любой из fields — изменился отпечаток."""
    data = json.dumps({k: row.get(k) for k in fields}, sort_keys=True, default=str, ensure_ascii=False)
    return hashlib.sha256(data.encode()).hexdigest()


def snapshot(lesson, cancelled):
    """Поля занятия, по которым ищем изменения. Формат общий для источника и нашей БД."""
    return {
        "starts_at": lesson["starts_at"], "ends_at": lesson["ends_at"],
        "subject": lesson["subject_title"], "kind": lesson["kind"],
        "teacher": lesson.get("teacher_name"), "building": lesson.get("building"),
        "room": lesson.get("room"), "floor": lesson.get("floor"),
        "online_url": lesson.get("online_url"), "subgroup": lesson.get("subgroup"),
        "cancelled": cancelled,
    }


def classify(old, new):
    """Тип изменения или None, если занятие не изменилось."""
    if new["cancelled"] and not old["cancelled"]:
        return "cancelled"
    if old["cancelled"] and not new["cancelled"]:
        return "restored"
    if parse(old["starts_at"]) != parse(new["starts_at"]) or parse(old["ends_at"]) != parse(new["ends_at"]):
        return "moved"
    # Этажа здесь нет: он свойство аудитории (classrooms), а не занятия. Если источник
    # пишет у одной аудитории разные этажи, сравнение по этажу давало бы вечные «замены».
    keys = ("subject", "kind", "teacher", "building", "room", "online_url", "subgroup")
    if any(old[k] != new[k] for k in keys):
        return "replaced"
    return None


# --------------------------------------------------------------------------
# Тексты уведомлений
# --------------------------------------------------------------------------
def day_label(ts, now):
    d = parse(ts).astimezone(now.tzinfo)
    delta = (d.date() - now.date()).days
    if delta == 0:
        return "сегодня"
    if delta == 1:
        return "завтра"
    return f"{WEEKDAYS[d.weekday()]}, {d.day} {MONTHS[d.month - 1]}"


def hhmm(ts, now):
    return parse(ts).astimezone(now.tzinfo).strftime("%H:%M")


def place(snap):
    if snap.get("building") and snap.get("room"):
        return f"{snap['building']}, ауд. {snap['room']}"
    if snap.get("online_url"):
        return "дистанционно"
    return "аудитория не указана"


def describe(change, now):
    """Заголовок и текст уведомления об одном изменении."""
    kind, old, new = change["type"], change["old"], change["new"]
    cur = new or old
    when = f"{day_label(cur['starts_at'], now)} {hhmm(cur['starts_at'], now)}"
    subj = cur["subject"]
    if kind == "cancelled":
        return "Пара отменена", f"{subj}, {when}"
    if kind == "restored":
        return "Пара состоится", f"{subj}, {when}, {place(new)}"
    if kind == "added":
        return "Новая пара", f"{subj}, {when}, {place(new)}"
    if kind == "moved":
        was = f"{day_label(old['starts_at'], now)} {hhmm(old['starts_at'], now)}"
        text = f"{subj}: {when} (было: {was})"
        if place(old) != place(new):
            text += f", {place(new)}"
        return "Перенос пары", text
    if place(old) != place(new):
        return "Замена аудитории", f"{subj}, {when}: {place(new)} (было: {place(old)})"
    if old["teacher"] != new["teacher"]:
        return "Замена преподавателя", f"{subj}, {when}: {new['teacher']} (было: {old['teacher']})"
    return "Изменение в расписании", f"{subj}, {when}"


def describe_template(changes, now):
    """Одно уведомление на изменённый шаблон: «Расписание по предмету изменено с 25 ноября»."""
    first = min(changes, key=lambda c: parse((c["new"] or c["old"])["starts_at"]))
    cur = first["new"] or first["old"]
    d = parse(cur["starts_at"]).astimezone(now.tzinfo)
    since = f"{d.day} {MONTHS[d.month - 1]}"
    if all(c["type"] == "cancelled" for c in changes):
        return "Расписание по предмету изменено", f"{cur['subject']}: с {since} занятий больше нет"
    live = next(c["new"] for c in sorted(changes, key=lambda c: c["new"]["starts_at"] if c["new"] else "")
                if c["new"] and not c["new"]["cancelled"])
    return ("Расписание по предмету изменено",
            f"{cur['subject']}: с {since} — {WEEKDAYS[parse(live['starts_at']).astimezone(now.tzinfo).weekday()]} "
            f"{hhmm(live['starts_at'], now)}, {place(live)}")


# --------------------------------------------------------------------------
# Запись занятия
# --------------------------------------------------------------------------
class _Refs:
    """Справочники: предмет, аудитория, преподаватель. Кэш на один проход."""

    def __init__(self, db):
        self.db, self.subj, self.room, self.teacher = db, {}, {}, {}

    def subject(self, code, title):
        if not code:
            return None
        if code not in self.subj:
            self.subj[code] = self.db.row(
                "INSERT INTO subjects (code, title) VALUES (%s::text, %s::text) "
                "ON CONFLICT (code) DO UPDATE SET title = EXCLUDED.title RETURNING id", [code, title or code])["id"]
        return self.subj[code]

    def classroom(self, building, room, floor):
        if not building or not room:
            return None
        key = (building, room)
        if key not in self.room:
            self.room[key] = self.db.row(
                "INSERT INTO classrooms (building, room, floor, building_id) "
                "VALUES (%s::text, %s::text, %s::smallint, (SELECT id FROM buildings WHERE title = %s::text)) "
                # Известный этаж аудитории данными занятия не перезаписываем (только пустой дополняем):
                # иначе две группы с разным этажом у одной аудитории переписывали бы его по очереди.
                "ON CONFLICT (building, room) DO UPDATE SET floor = COALESCE(classrooms.floor, EXCLUDED.floor) "
                "RETURNING id", [building, room, floor, building])["id"]
        return self.room[key]

    def teacher_id(self, name):
        if not name:
            return None
        if name not in self.teacher:
            r = self.db.row("SELECT t.id FROM teachers t JOIN app_users u ON u.id = t.user_id "
                            "WHERE u.display_name = %s::text LIMIT 1", [name])
            self.teacher[name] = r["id"] if r else None
        return self.teacher[name]


def _write_lesson(db, refs, group_id, src, status, lesson_id=None):
    args = [refs.subject(src["subject_code"], src["subject_title"]), refs.teacher_id(src.get("teacher_name")),
            refs.classroom(src.get("building"), src.get("room"), src.get("floor")),
            src["starts_at"], src["ends_at"], src["kind"], status, src.get("subgroup"),
            src.get("online_url"), src.get("teacher_name"), src.get("template_id"), src.get("lesson_date")]
    if lesson_id:
        db.run("UPDATE schedule_events SET subject_id = %s::uuid, teacher_id = %s::uuid, classroom_id = %s::uuid, "
               "starts_at = %s::timestamptz, ends_at = %s::timestamptz, lesson_type = %s::text, status = %s::text, "
               "subgroup = %s::text, online_url = %s::text, teacher_name = %s::text, template_source_id = %s::text, "
               "lesson_date = %s::date, updated_at = now() WHERE id = %s::uuid", args + [lesson_id])
        return lesson_id
    return db.row(
        "INSERT INTO schedule_events (subject_id, teacher_id, classroom_id, starts_at, ends_at, lesson_type, "
        "status, subgroup, online_url, teacher_name, template_source_id, lesson_date, group_id, source_id) "
        "VALUES (%s::uuid, %s::uuid, %s::uuid, %s::timestamptz, %s::timestamptz, %s::text, %s::text, %s::text, "
        "%s::text, %s::text, %s::text, %s::date, %s::uuid, %s::text) RETURNING id",
        args + [group_id, src["source_id"]])["id"]


STATUS_AFTER = {"cancelled": "cancelled", "restored": "scheduled", "moved": "moved",
                "replaced": "replaced", "added": "scheduled"}


# --------------------------------------------------------------------------
# Копия шаблонов, разовых изменений и практик
# --------------------------------------------------------------------------
def _mirror_schedule(db, refs, group_id, data, date_from, date_to):
    """Наша копия шаблонов, разовых изменений и практик группы (раздел 3: «копия данных вуза»)."""
    for t in data["templates"]:
        db.run(
            "INSERT INTO schedule_templates (source_id, group_id, subgroup, subject_id, lesson_type, teacher_name, "
            "classroom_id, online_url, weekday, pair, parity, valid_from, valid_to, replaces_source_id, "
            "source_hash, source_changed_at) VALUES (%s::text, %s::uuid, %s::text, %s::uuid, %s::text, %s::text, "
            "%s::uuid, %s::text, %s::smallint, %s::smallint, %s::text, %s::date, %s::date, %s::text, %s::text, "
            "%s::timestamptz) ON CONFLICT (source_id) DO UPDATE SET subgroup = EXCLUDED.subgroup, "
            "subject_id = EXCLUDED.subject_id, lesson_type = EXCLUDED.lesson_type, "
            "teacher_name = EXCLUDED.teacher_name, classroom_id = EXCLUDED.classroom_id, "
            "online_url = EXCLUDED.online_url, weekday = EXCLUDED.weekday, pair = EXCLUDED.pair, "
            "parity = EXCLUDED.parity, valid_from = EXCLUDED.valid_from, valid_to = EXCLUDED.valid_to, "
            "replaces_source_id = EXCLUDED.replaces_source_id, source_hash = EXCLUDED.source_hash, "
            "source_changed_at = EXCLUDED.source_changed_at, updated_at = now() "
            "WHERE schedule_templates.source_hash <> EXCLUDED.source_hash",
            [t["source_id"], group_id, t.get("subgroup"), refs.subject(t["subject_code"], t["subject_title"]),
             t["kind"], t.get("teacher_name"), refs.classroom(t.get("building"), t.get("room"), t.get("floor")),
             t.get("online_url"), t["weekday"], t["pair"], t.get("parity") or "every", t["valid_from"],
             t.get("valid_to"), t.get("replaces_source_id"), fingerprint(t, TEMPLATE_FIELDS), t.get("changed_at")])
    db.run("DELETE FROM schedule_templates WHERE group_id = %s::uuid AND NOT (source_id = ANY(%s::text[]))",
           [group_id, _array(t["source_id"] for t in data["templates"])])

    lo, hi = date_from - MARGIN, date_to + MARGIN
    for o in data["overrides"]:
        db.run(
            "INSERT INTO schedule_overrides (source_id, group_id, template_source_id, day, action, new_day, pair, "
            "subject_id, lesson_type, teacher_name, classroom_id, online_url, subgroup, source_hash, "
            "source_changed_at) VALUES (%s::text, %s::uuid, %s::text, %s::date, %s::text, %s::date, %s::smallint, "
            "%s::uuid, %s::text, %s::text, %s::uuid, %s::text, %s::text, %s::text, %s::timestamptz) "
            "ON CONFLICT (source_id) DO UPDATE SET template_source_id = EXCLUDED.template_source_id, "
            "day = EXCLUDED.day, action = EXCLUDED.action, new_day = EXCLUDED.new_day, pair = EXCLUDED.pair, "
            "subject_id = EXCLUDED.subject_id, lesson_type = EXCLUDED.lesson_type, "
            "teacher_name = EXCLUDED.teacher_name, classroom_id = EXCLUDED.classroom_id, "
            "online_url = EXCLUDED.online_url, subgroup = EXCLUDED.subgroup, source_hash = EXCLUDED.source_hash, "
            "source_changed_at = EXCLUDED.source_changed_at, updated_at = now() "
            "WHERE schedule_overrides.source_hash <> EXCLUDED.source_hash",
            [o["source_id"], group_id, o.get("template_source_id"), o["day"], o["action"], o.get("new_day"),
             o.get("pair"), refs.subject(o.get("subject_code"), o.get("subject_title")), o.get("kind"),
             o.get("teacher_name"), refs.classroom(o.get("building"), o.get("room"), o.get("floor")),
             o.get("online_url"), o.get("subgroup"), fingerprint(o, OVERRIDE_FIELDS), o.get("changed_at")])
    db.run("DELETE FROM schedule_overrides WHERE group_id = %s::uuid AND day >= %s::date AND day < %s::date "
           "AND NOT (source_id = ANY(%s::text[]))", [group_id, lo, hi, _array(o["source_id"] for o in data["overrides"])])

    for p in data["practices"]:
        db.run("INSERT INTO practice_periods (source_id, group_id, starts_on, ends_on, kind) "
               "VALUES (%s::text, %s::uuid, %s::date, %s::date, %s::text) ON CONFLICT (source_id) DO UPDATE SET "
               "starts_on = EXCLUDED.starts_on, ends_on = EXCLUDED.ends_on, kind = EXCLUDED.kind",
               [p["source_id"], group_id, p["starts_on"], p["ends_on"], p["kind"]])
    db.run("DELETE FROM practice_periods WHERE group_id = %s::uuid AND starts_on < %s::date AND ends_on >= %s::date "
           "AND NOT (source_id = ANY(%s::text[]))", [group_id, hi, lo, _array(p["source_id"] for p in data["practices"])])


def _array(items):
    return "{" + ",".join('"' + str(i).replace('\\', '\\\\').replace('"', '\\"') + '"' for i in items) + "}"


def _fetch(source, group_code, date_from, date_to):
    """Занятия группы и (если источник отдаёт шаблоны) исходные данные шаблонов."""
    if not hasattr(source, "fetch_group_schedule"):
        return source.fetch_group_lessons(group_code, date_from.isoformat(), date_to.isoformat()), None
    cal = source.fetch_calendar()
    data = source.fetch_group_schedule(group_code, date_from.date(), date_to.date())
    data["calendar_ok"] = bool(cal["pair_times"] and cal["periods"])
    if not data["calendar_ok"]:
        return [], data
    calendar = expand.prepare_calendar(cal["pair_times"], cal["periods"], cal["days"])
    return expand.expand(calendar, data, date_from.date(), date_to.date()), data


# --------------------------------------------------------------------------
# Уведомления
# --------------------------------------------------------------------------
def _notify(db, group_id, batch_id, changes, now):
    """Одно уведомление на студента за проход. Возвращает число уведомлений.

    Изменения по датам — только на NOTIFY_HORIZON_DAYS вперёд. Изменение шаблона —
    одна строка на шаблон, даже если затронуто 15 будущих дат.
    """
    horizon = now + dt.timedelta(days=config.NOTIFY_HORIZON_DAYS)

    def near(c):
        for s in (c["old"], c["new"]):
            if s and parse(s["ends_at"]) >= now and parse(s["starts_at"]) <= horizon:
                return True
        return False

    def future(c):
        return any(s and parse(s["ends_at"]) >= now for s in (c["old"], c["new"]))

    items, by_template = [], {}
    for c in changes:
        if c.get("template"):
            if future(c):
                by_template.setdefault(c["template"], []).append(c)
        elif near(c):
            items.append({"changes": [c], "text": describe(c, now)})
    for group in by_template.values():
        items.append({"changes": group, "text": describe_template(group, now)})
    if not items:
        return 0
    notable = [c for it in items for c in it["changes"]]
    events = db.rows(
        "INSERT INTO change_events (entity_type, entity_id, change_type, payload, processed_at) "
        "SELECT 'schedule_event', x.lesson_id, x.kind, x.payload, now() "
        "FROM jsonb_to_recordset(%s::jsonb) AS x(lesson_id uuid, kind text, payload jsonb) "
        "RETURNING id, payload->>'schedule_change_id' AS change_id",
        [[{"lesson_id": c["lesson_id"], "kind": "created" if c["type"] == "added" else "updated",
           "payload": {"batch_id": batch_id, "schedule_change_id": c["id"], "change_type": c["type"]}}
          for c in notable]])
    event_of = {e["change_id"]: e["id"] for e in events}
    for c in notable:
        c["event_id"] = event_of[c["id"]]

    students = db.rows(
        "SELECT st.user_id, coalesce((SELECT json_agg(sg.subgroup_code) FROM student_subgroups sg "
        "  WHERE sg.student_id = st.id AND sg.ends_at IS NULL), '[]'::json) AS subgroups "
        "FROM students st JOIN app_users u ON u.id = st.user_id "
        "LEFT JOIN notification_settings ns ON ns.user_id = u.id "
        "WHERE st.group_id = %s::uuid AND u.is_active AND u.account_status = 'active' "
        "AND coalesce(ns.schedule_changes, TRUE)", [group_id])
    out = []
    for st in students:
        mine = []
        for it in items:
            subgroups = {s["subgroup"] for c in it["changes"] for s in (c["old"], c["new"]) if s and s["subgroup"]}
            if not subgroups or subgroups & set(st["subgroups"]):
                mine.append(it)
        if not mine:
            continue
        if len(mine) == 1:
            title, body = mine[0]["text"]
        else:
            title = f"Изменения в расписании: {len(mine)}"
            parts = ["{}: {}".format(*it["text"]) for it in mine[:3]]
            body = "; ".join(parts) + ("; и ещё" if len(mine) > 3 else "")
        out.append({"user_id": st["user_id"], "event_id": mine[0]["changes"][0]["event_id"],
                    "title": title, "body": body})
    if out:
        # Все уведомления и строки очереди отправки — одним запросом, сколько бы ни было студентов.
        db.run("WITH x AS (SELECT * FROM jsonb_to_recordset(%s::jsonb) "
               "  AS x(user_id uuid, event_id uuid, title text, body text)), "
               "n AS (INSERT INTO notifications (user_id, event_id, notification_type, title, body) "
               "  SELECT user_id, event_id, 'schedule_change', title, body FROM x RETURNING id, user_id, event_id, title, body) "
               "INSERT INTO notification_outbox (user_id, event_id, title, body, notification_id) "
               "SELECT user_id, event_id, title, body, id FROM n", [out])
    db.run("UPDATE schedule_changes SET notified_at = now() WHERE batch_id = %s::uuid AND id = ANY(%s::uuid[])",
           [batch_id, "{" + ",".join(c["id"] for c in notable) + "}"])
    return len(out)


# --------------------------------------------------------------------------
# Один проход по группе
# --------------------------------------------------------------------------
def _next_interval(db, group_id, now):
    # Группы, где за семестр никто не входил, держать свежими незачем (раздел 6).
    # На стенде студент выбирается ?as= без входа, поэтому там правило выключено.
    if not config.STAND_MODE and not db.row(
            "SELECT EXISTS (SELECT 1 FROM sessions se JOIN students st ON st.user_id = se.user_id "
            "WHERE st.group_id = %s::uuid AND coalesce(se.last_seen, se.created_at) > now() - interval '180 days') "
            "AS active", [group_id])["active"]:
        return config.POLL_SLOW
    r = db.row("SELECT min(starts_at) AS nearest FROM schedule_events "
               "WHERE group_id = %s::uuid AND status <> 'cancelled' AND ends_at >= %s::timestamptz",
               [group_id, now])
    if not r or not r["nearest"]:
        return config.POLL_SLOW
    days = (parse(r["nearest"]).astimezone(now.tzinfo).date() - now.date()).days
    if days <= 1:
        return config.POLL_FAST
    if days <= 7:
        return config.POLL_WEEK
    return config.POLL_SLOW


def backoff(error_count):
    """Пауза после ошибки номер error_count + 1: 1, 2, 4… минуты, но не больше 30 (раздел 7)."""
    return min(config.BACKOFF_BASE * 2 ** min(error_count, 30), config.BACKOFF_MAX)


def sync_group(db, source, group_id, group_code, now, stale_after=None, window_days=None):
    """Синхронизирует расписание одной группы. Вызывать внутри транзакции.

    now — «текущее время» для окна синка и текстов уведомлений (на стенде его
    можно сдвигать). window_days — окно от понедельника текущей недели (3 недели
    для частого синка, весь семестр для ночной сверки). Возвращает итог прохода.
    """
    stale_after = config.STALE_AFTER if stale_after is None else stale_after
    state = db.row("SELECT * FROM group_sync_state WHERE group_id = %s::uuid", [group_id])
    if state is None:
        state = db.row("INSERT INTO group_sync_state (group_id) VALUES (%s::uuid) RETURNING *", [group_id])
    initial = state["status"] == "never"
    week_start = now.date() - dt.timedelta(days=now.weekday())
    date_from = dt.datetime.combine(week_start, dt.time(0), now.tzinfo)
    date_to = date_from + dt.timedelta(days=window_days or config.SYNC_WINDOW_DAYS)

    def finish(status, error=None, changed=0, read=0, sent=0, rejected=False):
        ok = error is None
        pause = _next_interval(db, group_id, now) if ok else backoff(state["error_count"])
        db.run("UPDATE group_sync_state SET status = %s::text, last_attempt_at = now(), "
               "last_success_at = CASE WHEN %s::boolean THEN now() ELSE last_success_at END, "
               "error_count = CASE WHEN %s::boolean THEN 0 ELSE error_count + 1 END, "
               "last_error = %s::text, priority = 0, "
               "next_run_at = now() + make_interval(secs => %s::double precision) WHERE group_id = %s::uuid",
               [status, ok, ok, error, pause, group_id])
        if changed or not ok:
            db.run("INSERT INTO sync_runs (source_name, finished_at, status, records_read, records_changed, "
                   "error_message) VALUES (%s::text, now(), %s::text, %s::int, %s::int, %s::text)",
                   ["schedule:" + group_code, "success" if ok else "failed", read, changed, error])
        return {"status": status, "initial": initial and ok, "changes": changed, "notifications": sent,
                "rejected": rejected, "error": error}

    # Шаг 5: читаем источник (и, если там шаблоны, разворачиваем).
    try:
        src, data = _fetch(source, group_code, date_from, date_to)
    except SourceUnavailable as e:
        status = state["status"]
        if status != "never":
            age = None
            if state["last_success_at"]:
                age = db.row("SELECT extract(epoch FROM now() - %s::timestamptz) AS age",
                             [state["last_success_at"]])["age"]
            if age is None or age >= stale_after:
                status = "stale"
        return finish(status, error=str(e))

    ours = db.rows(OURS_SQL, [group_id, date_from, date_to])

    # Защита от пустого или урезанного ответа: данные не применяем, push не шлём.
    if data is None:
        if len(ours) >= config.GUARD_MIN_ROWS and len(src) < len(ours) * config.GUARD_RATIO:
            return finish("failed", read=len(src), rejected=True,
                          error=f"источник вернул {len(src)} занятий вместо {len(ours)}, изменения не применены")
        known = {}
    else:
        # Занятий может законно стать меньше (практика, каникулы), поэтому считаем шаблоны.
        known = {r["source_id"]: r["source_hash"] for r in db.rows(
            "SELECT source_id, source_hash FROM schedule_templates WHERE group_id = %s::uuid", [group_id])}
        n = len(data["templates"])
        if not data["calendar_ok"] or (len(known) >= config.GUARD_MIN_ROWS and n < len(known) * config.GUARD_RATIO):
            why = "календарь пуст" if not data["calendar_ok"] else f"{n} шаблонов вместо {len(known)}"
            return finish("failed", read=n, rejected=True, error=f"источник: {why}, изменения не применены")

    # Какие шаблоны изменились с прошлого прохода (новые, изменённые, исчезнувшие).
    changed_templates = set()
    if data is not None and known:
        fetched = {t["source_id"]: fingerprint(t, TEMPLATE_FIELDS) for t in data["templates"]}
        changed_templates = {sid for sid, h in fetched.items() if known.get(sid) != h} | (set(known) - set(fetched))

    def template_of(change, lesson_src, our_row):
        """Корень цепочки шаблонов, если изменение вызвано правкой шаблона, а не разовым изменением."""
        if not changed_templates or (lesson_src and lesson_src.get("override_id")):
            return None
        tid = (lesson_src or {}).get("template_id") or (our_row or {}).get("template_source_id")
        if tid in changed_templates or (our_row or {}).get("template_source_id") in changed_templates:
            return change["source_id"].rsplit(":", 1)[0]
        return None

    # Сравнение.
    ours_by_id = {o["source_id"]: o for o in ours}
    seen, changes = set(), []
    refs = _Refs(db)
    for s in src:
        seen.add(s["source_id"])
        new = snapshot(s, s["is_cancelled"])
        o = ours_by_id.get(s["source_id"])
        if o is None:
            lesson_id = _write_lesson(db, refs, group_id, s, "cancelled" if s["is_cancelled"] else "scheduled")
            if not s["is_cancelled"]:
                c = {"type": "added", "lesson_id": lesson_id, "source_id": s["source_id"], "old": None, "new": new,
                     "source_changed_at": s.get("changed_at")}
                c["template"] = template_of(c, s, None)
                changes.append(c)
            continue
        old = snapshot(o, o["status"] == "cancelled")
        kind = classify(old, new)
        if kind:
            _write_lesson(db, refs, group_id, s, STATUS_AFTER[kind], o["id"])
            c = {"type": kind, "lesson_id": o["id"], "source_id": s["source_id"], "old": old, "new": new,
                 "source_changed_at": s.get("changed_at")}
            c["template"] = template_of(c, s, o)
            changes.append(c)
        elif s.get("template_id") != o.get("template_source_id"):
            _write_lesson(db, refs, group_id, s, o["status"], o["id"])   # тот же урок, преемник шаблона
    # Занятие исчезло из источника: помечаем отменённым, строку не удаляем.
    for o in ours:
        if o["source_id"] not in seen and o["status"] != "cancelled":
            db.run("UPDATE schedule_events SET status = 'cancelled', updated_at = now() WHERE id = %s::uuid",
                   [o["id"]])
            old = snapshot(o, False)
            c = {"type": "cancelled", "lesson_id": o["id"], "source_id": o["source_id"], "old": old,
                 "new": dict(old, cancelled=True), "source_changed_at": None}
            c["template"] = template_of(c, None, o)
            changes.append(c)

    if data is not None:
        _mirror_schedule(db, refs, group_id, data, date_from.date(), date_to.date())

    sent = 0
    if initial:
        # Первая загрузка: расписание появилось, но это не «изменения».
        db.run("UPDATE group_sync_state SET schedule_version = 1 WHERE group_id = %s::uuid", [group_id])
    elif changes:
        batch_id = str(uuid.uuid4())
        logged = db.rows(
            "INSERT INTO schedule_changes (batch_id, lesson_id, group_id, change_type, old, new, source_changed_at) "
            "SELECT %s::uuid, x.lesson_id, %s::uuid, x.kind, x.old, x.new, x.changed_at "
            "FROM jsonb_to_recordset(%s::jsonb) AS x(lesson_id uuid, kind text, old jsonb, new jsonb, "
            "changed_at timestamptz) RETURNING id, lesson_id",
            [batch_id, group_id, [{"lesson_id": c["lesson_id"], "kind": c["type"], "old": c["old"], "new": c["new"],
                                   "changed_at": c["source_changed_at"]} for c in changes]])
        id_of = {r["lesson_id"]: r["id"] for r in logged}   # за проход у занятия одно изменение
        for c in changes:
            c["id"] = id_of[c["lesson_id"]]
        db.run("UPDATE group_sync_state SET schedule_version = schedule_version + 1, last_change_at = now() "
               "WHERE group_id = %s::uuid", [group_id])
        sent = _notify(db, group_id, batch_id, changes, now)
    return finish("ok", changed=0 if initial else len(changes), read=len(src), sent=sent)


def run_due(db, source, now_fn, max_groups=20, on_group=None):
    """Берёт из очереди группы, которым пора синхронизироваться, и обходит их.

    Очередь лежит в PostgreSQL: FOR UPDATE SKIP LOCKED не даёт двум воркерам
    взять одну группу. Упал посреди группы — транзакция откатывается, PostgreSQL
    снимает блокировку, группу берёт следующий проход. Если источник в режиме
    «недоступен», группы не опрашиваются (см. source_ready). on_group(code) —
    перед каждой группой (пульс «занят группой X»). Возвращает список итогов.
    """
    results = []
    if not source_ready(db, source):
        return results
    for _ in range(max_groups):
        with db.tx():
            g = db.row(
                "SELECT gs.group_id, g.code FROM group_sync_state gs JOIN study_groups g ON g.id = gs.group_id "
                "WHERE gs.next_run_at <= now() OR gs.priority > 0 "
                "ORDER BY gs.priority DESC, gs.next_run_at LIMIT 1 FOR UPDATE OF gs SKIP LOCKED")
            if g is None:
                break
            if on_group:
                on_group(g["code"])
            res = sync_group(db, source, g["group_id"], g["code"], now_fn())
            res["group"] = g["code"]
            results.append(res)
        if record_source(db, res):
            break   # источник только что признан недоступным
    return results


# --------------------------------------------------------------------------
# Источник целиком: «недоступен» и пробный запрос (раздел 7)
# --------------------------------------------------------------------------
def record_source(db, res):
    """Учитывает итог группы. True — ошибки по всем группам подряд, источник признан недоступным."""
    unavailable = bool(res["error"]) and not res["rejected"]
    if not unavailable:
        db.run("UPDATE source_health SET consecutive_failures = 0, last_error = NULL WHERE source = 'mslu' "
               "AND consecutive_failures > 0")
        return False
    h = db.row(
        "UPDATE source_health SET consecutive_failures = consecutive_failures + 1, last_error = %s::text "
        "WHERE source = 'mslu' RETURNING consecutive_failures, status, "
        "(SELECT greatest(2, count(*)) FROM group_sync_state) AS groups", [res["error"]])
    if h and h["status"] == "up" and h["consecutive_failures"] >= h["groups"]:
        db.run("UPDATE source_health SET status = 'down', since = now(), "
               "next_probe_at = now() + make_interval(secs => %s::double precision) WHERE source = 'mslu'",
               [config.PROBE_INTERVAL])
        return True
    return False


def source_ready(db, source):
    """Можно ли опрашивать группы. В режиме «недоступен» — только пробный запрос раз в PROBE_INTERVAL."""
    h = db.row("SELECT status, next_probe_at <= now() AS probe_due FROM source_health WHERE source = 'mslu'")
    if h is None or h["status"] == "up":
        return True
    if not h["probe_due"]:
        return False
    try:
        if hasattr(source, "probe"):
            source.probe()
    except SourceUnavailable as e:
        db.run("UPDATE source_health SET last_error = %s::text, "
               "next_probe_at = now() + make_interval(secs => %s::double precision) WHERE source = 'mslu'",
               [str(e), config.PROBE_INTERVAL])
        return False
    # Источник ожил: все группы в очередь сразу, накопленные изменения придут обычным синком.
    db.run("UPDATE source_health SET status = 'up', since = now(), consecutive_failures = 0, last_error = NULL, "
           "next_probe_at = NULL WHERE source = 'mslu'")
    db.run("UPDATE group_sync_state SET next_run_at = now(), error_count = 0")
    return True


# --------------------------------------------------------------------------
# Группы семестра и ночная сверка (раздел 6)
# --------------------------------------------------------------------------
def open_groups(db, source):
    """Заводит группы семестра из источника и строку очереди для каждой (в т. ч. без студентов)."""
    groups = source.fetch_groups() if hasattr(source, "fetch_groups") else []
    if not groups:
        return 0   # пустой ответ не применяем
    with db.tx():
        for g in groups:
            # уровень, форма и нормативный срок: от них зависит число семестров и последняя сессия
            db.run("INSERT INTO study_groups (code, program, course_year, faculty, level, study_form, semesters_total) "
                   "VALUES (%s::text, %s::text, %s::smallint, %s::text, %s::text, %s::text, %s::smallint) "
                   "ON CONFLICT (code) DO UPDATE SET program = EXCLUDED.program, course_year = EXCLUDED.course_year, "
                   "faculty = EXCLUDED.faculty, level = EXCLUDED.level, study_form = EXCLUDED.study_form, "
                   "semesters_total = EXCLUDED.semesters_total",
                   [g["code"], g["program"], g["course_year"], g["faculty"], g.get("level") or "bachelor",
                    g.get("study_form") or "full_time", g.get("semesters_total") or 8])
        opened = db.rows("INSERT INTO group_sync_state (group_id) SELECT id FROM study_groups "
                         "WHERE code = ANY(%s::text[]) ON CONFLICT (group_id) DO NOTHING RETURNING group_id",
                         [_array(g["code"] for g in groups)])
    return len(opened)


def semester_window_days(db, now):
    """Окно ночной сверки: от понедельника текущей недели до конца семестра (не меньше обычного окна)."""
    r = db.row("SELECT max(ends_on) AS ends FROM academic_periods WHERE ends_on >= %s::date "
               "AND starts_on <= %s::date + 30", [now.date(), now.date()])
    if not r or not r["ends"]:
        return config.SYNC_WINDOW_DAYS
    monday = now.date() - dt.timedelta(days=now.weekday())
    return max(config.SYNC_WINDOW_DAYS, (dt.date.fromisoformat(r["ends"]) - monday).days + 1)


def full_reconcile(db, source, now_fn):
    """Ночная полная сверка всех групп на весь семестр. Занятые другим воркером группы пропускаются."""
    days = semester_window_days(db, now_fn())
    done = 0
    for g in db.rows("SELECT gs.group_id, g.code FROM group_sync_state gs JOIN study_groups g ON g.id = gs.group_id "
                     "ORDER BY g.code"):
        with db.tx():
            if db.row("SELECT 1 AS x FROM group_sync_state WHERE group_id = %s::uuid FOR UPDATE SKIP LOCKED",
                      [g["group_id"]]) is None:
                continue
            res = sync_group(db, source, g["group_id"], g["code"], now_fn(), window_days=days)
        record_source(db, res)
        done += 1
    return {"groups": done, "window_days": days}


# --------------------------------------------------------------------------
# Справочники и экзамены (раздел 8: раз в час / раз в сутки)
# --------------------------------------------------------------------------
def sync_reference(db, source):
    """Справочники и экзамены разом (стенд и тесты). Возвращает число прочитанных записей."""
    return sync_calendar(db, source) + sync_exams(db, source) + sync_curriculum(db, source)


def in_session(db, day):
    """Идёт ли сессия: тогда экзамены синкаются раз в час, а не раз в сутки."""
    return db.row("SELECT EXISTS (SELECT 1 FROM academic_periods WHERE %s::date BETWEEN session_starts_on "
                  "AND session_ends_on) AS s", [day])["s"]


def sync_calendar(db, source):
    """Звонки, учебные периоды, особые дни, корпуса → наша копия.

    Пустой ответ не применяется: справочники не стираются из-за сбоя у вуза.
    Возвращает число прочитанных записей.
    """
    if not hasattr(source, "fetch_calendar"):
        return 0
    cal = source.fetch_calendar()
    if not cal["pair_times"] or not cal["periods"]:
        return 0
    with db.tx():
        for p in cal["pair_times"]:
            db.run("INSERT INTO pair_times (pair, starts, ends) VALUES (%s::smallint, %s::time, %s::time) "
                   "ON CONFLICT (pair) DO UPDATE SET starts = EXCLUDED.starts, ends = EXCLUDED.ends",
                   [p["pair"], p["starts"], p["ends"]])
        db.run("DELETE FROM pair_times WHERE NOT (pair = ANY(%s::smallint[]))",
               ["{" + ",".join(str(p["pair"]) for p in cal["pair_times"]) + "}"])
        for p in cal["periods"]:
            db.run("INSERT INTO academic_periods (source_id, title, starts_on, ends_on, session_starts_on, "
                   "session_ends_on, parity_anchor, anchor_parity) VALUES (%s::text, %s::text, %s::date, %s::date, "
                   "%s::date, %s::date, %s::date, %s::text) ON CONFLICT (source_id) DO UPDATE SET "
                   "title = EXCLUDED.title, starts_on = EXCLUDED.starts_on, ends_on = EXCLUDED.ends_on, "
                   "session_starts_on = EXCLUDED.session_starts_on, session_ends_on = EXCLUDED.session_ends_on, "
                   "parity_anchor = EXCLUDED.parity_anchor, anchor_parity = EXCLUDED.anchor_parity, updated_at = now()",
                   [p["source_id"], p["title"], p["starts_on"], p["ends_on"], p.get("session_starts_on"),
                    p.get("session_ends_on"), p["parity_anchor"], p.get("anchor_parity") or "odd"])
        db.run("DELETE FROM academic_periods WHERE NOT (source_id = ANY(%s::text[]))",
               [_array(p["source_id"] for p in cal["periods"])])
        for d in cal["days"]:
            db.run("INSERT INTO calendar_days (day, kind, as_weekday, title) VALUES (%s::date, %s::text, "
                   "%s::smallint, %s::text) ON CONFLICT (day) DO UPDATE SET kind = EXCLUDED.kind, "
                   "as_weekday = EXCLUDED.as_weekday, title = EXCLUDED.title",
                   [d["day"], d["kind"], d.get("as_weekday"), d.get("title")])
        db.run("DELETE FROM calendar_days WHERE NOT (day = ANY(%s::date[]))",
               ["{" + ",".join(str(d["day"]) for d in cal["days"]) + "}"])
        for b in cal["buildings"]:
            db.run("INSERT INTO buildings (source_id, title, address, lat, lon) VALUES (%s::text, %s::text, "
                   "%s::text, %s::double precision, %s::double precision) ON CONFLICT (source_id) DO UPDATE SET "
                   "title = EXCLUDED.title, address = EXCLUDED.address, lat = EXCLUDED.lat, lon = EXCLUDED.lon, "
                   "updated_at = now()", [b["source_id"], b["title"], b.get("address"), b.get("lat"), b.get("lon")])
        db.run("UPDATE classrooms c SET building_id = b.id FROM buildings b "
               "WHERE b.title = c.building AND c.building_id IS DISTINCT FROM b.id")
    return len(cal["pair_times"]) + len(cal["periods"]) + len(cal["days"])


def sync_curriculum(db, source):
    """Учебный план → наша копия. Пустой ответ не применяется (сбой у вуза не стирает план);
    строки, которых в плане больше нет, удаляются."""
    if not hasattr(source, "fetch_curriculum"):
        return 0
    plan = source.fetch_curriculum()
    if not plan:
        return 0
    with db.tx():
        refs = _Refs(db)
        for c in plan:
            db.run("INSERT INTO curriculum (source_id, group_id, semester, subject_id, control) "
                   "SELECT %s::text, g.id, %s::smallint, %s::uuid, %s::text FROM study_groups g "
                   "WHERE g.code = %s::text ON CONFLICT (source_id) DO UPDATE SET group_id = EXCLUDED.group_id, "
                   "semester = EXCLUDED.semester, subject_id = EXCLUDED.subject_id, control = EXCLUDED.control, "
                   "updated_at = now()",
                   [c["source_id"], c["semester"], refs.subject(c["subject_code"], c["subject_title"]),
                    c["control"], c["group_code"]])
        db.run("DELETE FROM curriculum WHERE NOT (source_id = ANY(%s::text[]))", [_array(c["source_id"] for c in plan)])
    return len(plan)


def sync_exams(db, source):
    """Экзамены и зачёты сессии → наша копия. Пустой ответ не применяется."""
    if not hasattr(source, "fetch_exams"):
        return 0
    exams = source.fetch_exams()
    with db.tx():
        refs = _Refs(db)
        for e in exams:
            db.run("INSERT INTO exams (source_id, group_id, subject_id, teacher_name, starts_at, building, room, kind, "
                   "consultation_at, consultation_building, consultation_room) "
                   "SELECT %s::text, g.id, %s::uuid, %s::text, %s::timestamptz, %s::text, %s::text, %s::text, "
                   "%s::timestamptz, %s::text, %s::text FROM study_groups g WHERE g.code = %s::text "
                   "ON CONFLICT (source_id) DO UPDATE SET subject_id = EXCLUDED.subject_id, "
                   "teacher_name = EXCLUDED.teacher_name, starts_at = EXCLUDED.starts_at, "
                   "building = EXCLUDED.building, room = EXCLUDED.room, kind = EXCLUDED.kind, "
                   "consultation_at = EXCLUDED.consultation_at, consultation_building = EXCLUDED.consultation_building, "
                   "consultation_room = EXCLUDED.consultation_room, updated_at = now()",
                   [e["source_id"], refs.subject(e["subject_code"], e["subject_title"]), e.get("teacher_name"),
                    e["starts_at"], e.get("building"), e.get("room"), e.get("kind") or "exam",
                    e.get("consultation_at"), e.get("consultation_building"), e.get("consultation_room"),
                    e["group_code"]])
    return len(exams)
