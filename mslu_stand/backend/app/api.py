"""API для мобильного клиента. Читает только из нашей БД, к МГЛУ не обращается."""
import datetime as dt
import hashlib
import json
import re
import threading
from collections import OrderedDict

from starlette.responses import JSONResponse, Response

from . import clock, config
from .http import ApiError


class ScheduleCache:
    """Занятия, уже отданные для (группа, версия расписания, окно, подгруппы).

    Расписание группы меняется только вместе с её версией: пока версия та же,
    ответ берётся из памяти без запроса к schedule_events. Версия выросла —
    ключ другой, а записи старых версий группы удаляются. Размер ограничен (LRU).
    У каждого процесса API свой кэш.
    """

    def __init__(self, size=None):
        self.size = size or config.SCHEDULE_CACHE_SIZE
        self.items, self.lock = OrderedDict(), threading.Lock()
        self.hits = self.misses = 0

    def get(self, key):
        with self.lock:
            v = self.items.get(key)
            if v is None:
                self.misses += 1
                return None
            self.items.move_to_end(key)
            self.hits += 1
            return v

    def put(self, key, value):
        group, version = key[0], key[1]
        with self.lock:
            for k in [k for k in self.items if k[0] == group and k[1] < version]:
                del self.items[k]
            self.items[key] = value
            while len(self.items) > self.size:
                self.items.popitem(last=False)


def pg_array(items):
    return "{" + ",".join('"' + str(i).replace('"', '') + '"' for i in items) + "}"


def current_student(db, request):
    """Студент по access-токену (auth.Auth.identify). Только в режиме стенда — по ?as=email."""
    who = request.app.state.auth.identify(request)
    by_id = "user_id" in who
    me = db.row(
        "SELECT u.id AS user_id, u.display_name, u.email, u.account_status, u.phone, u.contact_email, "
        "st.id AS student_id, st.student_number, "
        "g.id AS group_id, g.code AS group_code, g.program, g.course_year, g.faculty, "
        "g.level, g.study_form, g.semesters_total, st.study_status, st.leave_until, "
        "coalesce((SELECT json_agg(sg.subgroup_code) FROM student_subgroups sg "
        "  WHERE sg.student_id = st.id AND sg.ends_at IS NULL), '[]'::json) AS subgroups "
        "FROM app_users u JOIN students st ON st.user_id = u.id JOIN study_groups g ON g.id = st.group_id "
        + ("WHERE u.id = %s::uuid" if by_id else "WHERE u.email = %s::text"),
        [who["user_id"] if by_id else who["email"]])
    if me is None:
        raise ApiError(404, "USER_NOT_FOUND", "Студент не найден")
    if me["account_status"] != "active":
        raise ApiError(403, "ACCOUNT_DISABLED", "Учётная запись отключена")
    me["session_id"] = who.get("session_id")   # нет у запроса стенда по ?as=
    return me


def semester(course_year, day):
    """Осенний семестр — нечётный (сентябрь–январь), весенний — чётный."""
    autumn = day.month >= 9 or day.month == 1
    return course_year * 2 - (1 if autumn else 0)


def group_sync(db, group_id):
    """Состояние синка группы с учётом возраста данных.

    «Устарело» — не «давно не синкали» (группу без пар законно опрашивают раз в
    сутки), а «синк просрочен»: срок next_run_at прошёл больше чем на STALE_AFTER
    (worker стоит, источник отключён) или последняя попытка не удалась (status).
    """
    s = db.row(
        "SELECT status, schedule_version, last_success_at, last_change_at, last_error, "
        "extract(epoch FROM now() - last_success_at) AS age, extract(epoch FROM now() - next_run_at) AS overdue "
        "FROM group_sync_state WHERE group_id = %s::uuid", [group_id])
    if s is None:
        return {"status": "never", "schedule_version": 0, "last_success_at": None, "last_error": None}
    status = s["status"]
    if status == "ok" and s["overdue"] is not None and s["overdue"] > config.STALE_AFTER:
        status = "stale"
    return {"status": status, "schedule_version": s["schedule_version"],
            "last_success_at": s["last_success_at"], "age_seconds": s["age"],
            "last_error": s["last_error"] if status != "ok" else None}


HEALTH_SQL = """
SELECT
  (SELECT count(*) FROM worker_heartbeats WHERE beat_at > now() - make_interval(secs => %s::double precision))
    AS workers_alive,
  (SELECT extract(epoch FROM now() - max(beat_at)) FROM worker_heartbeats) AS beat_age,
  (SELECT count(*) FROM group_sync_state) AS groups,
  (SELECT count(*) FROM group_sync_state WHERE status IN ('stale', 'failed')
     OR (status = 'ok' AND next_run_at < now() - make_interval(secs => %s::double precision))) AS groups_bad,
  (SELECT max(extract(epoch FROM now() - coalesce(gs.last_success_at, '1970-01-01'::timestamptz)))
     FROM group_sync_state gs WHERE EXISTS (
       SELECT 1 FROM schedule_events e WHERE e.group_id = gs.group_id AND e.status <> 'cancelled'
       AND e.starts_at >= date_trunc('day', now()) AND e.starts_at < date_trunc('day', now()) + interval '1 day'))
    AS today_age,
  (SELECT status FROM source_health WHERE source = 'mslu') AS source
"""


def make_routes(db, cache=None):
    cache = cache or ScheduleCache()
    def me(request, body):
        m = current_student(db, request)
        now = clock.now(db)
        return {"display_name": m["display_name"], "email": m["email"], "student_number": m["student_number"],
                "group": {"code": m["group_code"], "program": m["program"], "course_year": m["course_year"],
                          "faculty": m["faculty"]},
                "semester": semester(m["course_year"], now.date()),
                # сколько всего семестров (бакалавриат очно — 8, очно-заочно — 9–10, специалитет — 10+, магистратура — 4–5)
                "study": {"level": m["level"], "form": m["study_form"], "semesters_total": m["semesters_total"],
                          "status": m["study_status"], "leave_until": m["leave_until"]},
                "contacts": {"phone": m["phone"], "email": m["contact_email"] or m["email"]},
                "subgroups": m["subgroups"], "server_time": now.isoformat()}

    def schedule(request, body):
        m = current_student(db, request)
        now = clock.now(db)
        q = request.query_params
        try:
            d_from = dt.date.fromisoformat(q["from"]) if "from" in q else now.date()
            d_to = dt.date.fromisoformat(q["to"]) if "to" in q else d_from + dt.timedelta(days=7)
            since = int(q["since_version"]) if "since_version" in q else None
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "Параметры from и to — даты ГГГГ-ММ-ДД, since_version — число")
        sync = group_sync(db, m["group_id"])
        base = {"group": {"code": m["group_code"]}, "sync": sync, "server_time": now.isoformat()}
        if sync["status"] in ("never", "stale"):
            # Шаг 11: ставим группу в очередь на приоритетный синк, кэш отдаём сразу.
            db.run("INSERT INTO group_sync_state (group_id, priority) VALUES (%s::uuid, 1) "
                   "ON CONFLICT (group_id) DO UPDATE SET priority = 1", [m["group_id"]])
        if sync["status"] == "never":
            # «Ещё не загрузили» не должно выглядеть как «пар нет»: списка занятий нет вовсе.
            return JSONResponse(dict(base, pending=True, retry_after=2), headers={"Retry-After": "2"})
        if since is not None and since == sync["schedule_version"]:
            return dict(base, not_modified=True)
        subgroups = tuple(sorted(m["subgroups"]))
        # ETag: версия расписания группы, статус синка, окно и подгруппы. Совпал — 304 без тела.
        etag = 'W/"' + hashlib.sha1(f"{m['group_id']}|{sync['schedule_version']}|{sync['status']}|"
                                    f"{d_from}|{d_to}|{subgroups}".encode()).hexdigest()[:24] + '"'
        if request.headers.get("if-none-match") == etag:
            return Response(status_code=304, headers={"ETag": etag, "Cache-Control": "no-cache"})
        key = (m["group_id"], sync["schedule_version"], d_from, d_to, subgroups)
        lessons = cache.get(key)
        hit = lessons is not None
        if not hit:
            lessons = db.rows(
                "SELECT e.id, e.starts_at, e.ends_at, s.title AS subject, e.lesson_type AS kind, "
                "e.teacher_name AS teacher, c.building, c.room, c.floor, e.online_url, e.subgroup, e.status, "
                "(SELECT json_build_object('type', sc.change_type, 'old', sc.old, 'new', sc.new, "
                "   'detected_at', sc.detected_at) FROM schedule_changes sc WHERE sc.lesson_id = e.id "
                "   ORDER BY sc.detected_at DESC LIMIT 1) AS change "
                "FROM schedule_events e JOIN subjects s ON s.id = e.subject_id "
                "LEFT JOIN classrooms c ON c.id = e.classroom_id "
                "WHERE e.group_id = %s::uuid AND e.starts_at >= %s::timestamptz AND e.starts_at < %s::timestamptz "
                "AND (e.subgroup IS NULL OR e.subgroup = ANY(%s::text[])) ORDER BY e.starts_at",
                [m["group_id"], dt.datetime.combine(d_from, dt.time(0), clock.MSK),
                 dt.datetime.combine(d_to, dt.time(0), clock.MSK), pg_array(m["subgroups"])])
            cache.put(key, lessons)
        return JSONResponse(dict(base, **{"from": d_from.isoformat(), "to": d_to.isoformat(), "lessons": lessons}),
                            headers={"ETag": etag, "Cache-Control": "no-cache", "X-Cache": "hit" if hit else "miss"})

    def notifications(request, body):
        """Уведомления студента. Доставку (push) отмечает отправитель в Sync worker, не этот запрос."""
        m = current_student(db, request)
        after = request.query_params.get("after") or "1970-01-01T00:00:00+00:00"
        items = db.rows(
            "SELECT id, notification_type AS type, title, body, is_read, created_at FROM notifications "
            "WHERE user_id = %s::uuid AND created_at > %s::timestamptz ORDER BY created_at DESC LIMIT 30",
            [m["user_id"], after])
        unread = db.row("SELECT count(*) AS n FROM notifications WHERE user_id = %s::uuid AND NOT is_read",
                        [m["user_id"]])["n"]
        return {"items": items, "unread": unread}

    def devices(request, body):
        """Регистрация push-токена устройства: {platform, token, device_id?}.

        android — токен FCM, ios — токен APNs (hex), web — подписка браузера
        {endpoint, keys: {p256dh, auth}}. Токен, уже записанный за другим
        устройством или студентом, переходит к этому: телефон сменил владельца.
        """
        m = current_student(db, request)
        platform, token = body.get("platform"), body.get("token")
        device_id = str(body.get("device_id") or "")[:200]
        if not device_id and m["session_id"]:   # устройство, с которого вошли
            device_id = (db.row("SELECT device_id FROM sessions WHERE id = %s::uuid", [m["session_id"]])
                         or {}).get("device_id") or ""
        stand_token = request.app.state.auth.stand_mode and isinstance(token, str) and token.startswith("stand:")
        if not device_id:
            raise ApiError(400, "BAD_PARAMS", "Нужен device_id")
        if platform == "web" and isinstance(token, dict):
            keys = token.get("keys") or {}
            if not (str(token.get("endpoint", "")).startswith("https://") and keys.get("p256dh") and keys.get("auth")):
                raise ApiError(400, "BAD_TOKEN", "Подписка Web Push: endpoint (https) и keys.p256dh, keys.auth")
            token = json.dumps({"endpoint": token["endpoint"], "keys": {"p256dh": keys["p256dh"], "auth": keys["auth"]}},
                               separators=(",", ":"))
        elif platform == "ios" and isinstance(token, str) and re.fullmatch(r"[0-9a-fA-F]{64,200}", token):
            token = token.lower()
        elif platform == "android" and isinstance(token, str) and re.fullmatch(r"[\w:.\-]{20,4096}", token):
            pass
        elif platform in ("android", "ios", "web") and stand_token:
            pass   # стенд: телефон в браузере без настоящей подписки, доставляет FakeSender
        else:
            raise ApiError(400, "BAD_TOKEN", "platform: android, ios или web, token — токен этой платформы")
        with db.tx():
            db.run("DELETE FROM push_tokens WHERE token = %s::text AND NOT (user_id = %s::uuid AND device_id = %s::text)",
                   [token, m["user_id"], device_id])
            db.run("INSERT INTO push_tokens (user_id, device_id, platform, token, last_seen_at) "
                   "VALUES (%s::uuid, %s::text, %s::text, %s::text, now()) ON CONFLICT (user_id, device_id) DO UPDATE "
                   "SET platform = EXCLUDED.platform, token = EXCLUDED.token, is_active = TRUE, updated_at = now(), "
                   "last_seen_at = now()", [m["user_id"], device_id, platform, token])
        return {"ok": True, "platform": platform, "device_id": device_id}

    def vapid(request, body):
        """Открытый ключ VAPID для подписки веб-версии на Web Push (applicationServerKey)."""
        if not config.VAPID_PRIVATE_KEY_FILE:
            raise ApiError(404, "NOT_CONFIGURED", "Web Push не настроен")
        from .push import vapid_public_key
        with open(config.VAPID_PRIVATE_KEY_FILE, encoding="utf-8") as f:
            return {"public_key": vapid_public_key(f.read())}

    def notifications_read(request, body):
        m = current_student(db, request)
        db.run("UPDATE notifications SET is_read = TRUE WHERE user_id = %s::uuid AND NOT is_read", [m["user_id"]])
        return {"unread": 0}

    def healthz(request, body):
        """ok / degraded (200) / fail (503, база недоступна). Раздел 9 docs/review-answers.md:
        пульс воркера, возраст данных групп с парами сегодня, источник, доля групп со сбоем."""
        try:
            with db.session():
                s = db.row(HEALTH_SQL, [config.HEARTBEAT_STALE, config.STALE_AFTER])
        except Exception as e:   # база недоступна или перегружена
            return JSONResponse({"status": "fail", "db": False, "error": str(e)[:200]}, 503)
        problems = []
        if not s["workers_alive"]:
            problems.append("нет пульса Sync worker" + (f" {s['beat_age']:.0f} с" if s["beat_age"] is not None
                                                         else ": ни одного запуска"))
        if s["today_age"] is not None and s["today_age"] > config.DATA_STALE:
            problems.append(f"данные групп с парами сегодня не обновлялись {s['today_age'] / 60:.0f} мин")
        if s["source"] == "down":
            problems.append("источник МГЛУ недоступен")
        if s["groups"] and s["groups_bad"] / s["groups"] > config.FAILED_GROUPS_SHARE:
            problems.append(f"групп со сбоем или устаревших: {s['groups_bad']} из {s['groups']}")
        return JSONResponse({"status": "degraded" if problems else "ok", "db": True, "problems": problems,
                             "workers": {"alive": s["workers_alive"], "last_beat_age_seconds": s["beat_age"]},
                             "source": s["source"],
                             "sync": {"groups": s["groups"], "groups_bad": s["groups_bad"],
                                      "today_oldest_success_age_seconds": s["today_age"]}})
    healthz.own_session = True

    return [("/healthz", healthz, ["GET"]), ("/api/v1/me", me, ["GET"]),
            ("/api/v1/schedule", schedule, ["GET"]), ("/api/v1/notifications", notifications, ["GET"]),
            ("/api/v1/notifications/read", notifications_read, ["POST"]),
            ("/api/v1/devices", devices, ["POST"]), ("/api/v1/devices/vapid", vapid, ["GET"])]
