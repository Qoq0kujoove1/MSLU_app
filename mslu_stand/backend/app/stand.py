"""Панель диспетчера: управление имитацией БД МГЛУ и часами стенда.

В настоящем приложении этих маршрутов нет. Они пишут только в схему mslu_fake,
то есть меняют «данные вуза» так, как их меняет диспетчер вуза: разовым
изменением на дату или правкой шаблона с даты. В нашу БД изменения попадают
обычным путём, через Sync worker.
"""
import datetime as dt

from . import clock, config, expand, fixtures, sync
from .api import group_sync
from .http import ApiError
from .source import FixtureSource

RESET_SQL = """
BEGIN;
DELETE FROM notification_outbox;
DELETE FROM notifications;
DELETE FROM change_events WHERE entity_type = 'schedule_event';
DELETE FROM schedule_changes;
DELETE FROM schedule_events WHERE source_id IS NOT NULL;
DELETE FROM schedule_overrides;
DELETE FROM schedule_templates;
DELETE FROM practice_periods;
DELETE FROM group_sync_state;
DELETE FROM sync_runs;
DELETE FROM mslu_fake.lessons;
DELETE FROM mslu_fake.schedule_overrides;
DELETE FROM mslu_fake.schedule_templates;
DELETE FROM mslu_fake.practice_periods;
UPDATE mslu_fake.control SET value = 'ok' WHERE key = 'mode';
UPDATE mslu_fake.control SET value = '0' WHERE key IN ('delay_ms', 'error_rate');
UPDATE source_health SET status = 'up', consecutive_failures = 0, next_probe_at = NULL, last_error = NULL;
COMMIT;
"""
CHANGE_FIELDS = ("new_day", "pair", "building", "room", "floor", "teacher_name", "online_url")


def reset(db):
    db.script(RESET_SQL)
    fixtures.ensure_fixtures(db, clock.now(db).date())
    sync.ensure_states(db)


def source_day(db, group, day):
    """Занятия группы на день так, как их видит вуз (развёртывание данных mslu_fake), и сведения о дне."""
    src = FixtureSource(db, honor_mode=False)
    cal = src.fetch_calendar()
    calendar = expand.prepare_calendar(cal["pair_times"], cal["periods"], cal["days"])
    data = src.fetch_group_schedule(group, day, day + dt.timedelta(days=1))
    lessons = expand.expand(calendar, data, day, day + dt.timedelta(days=1)) if calendar["pairs"] else []
    weekday, period = expand.teaching_weekday(calendar, day)
    special = calendar["days"].get(day)
    info = {"parity": expand.week_parity(period, day) if period else None,
            "period": period["title"] if period else None,
            "special": special["title"] if special else None,
            "as_weekday": weekday if special and special["kind"] == "transfer" else None,
            "practice": next((p["kind"] for p in data["practices"]
                              if expand.to_date(p["starts_on"]) <= day <= expand.to_date(p["ends_on"])), None)}
    return lessons, info


def make_routes(db):
    def overview(request, body):
        now = clock.now(db)
        group = request.query_params.get("group") or "ЛГ-О-231"
        try:
            day = dt.date.fromisoformat(request.query_params["date"]) if "date" in request.query_params \
                else now.date()
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "date — дата ГГГГ-ММ-ДД")
        groups = []
        for g in db.rows("SELECT g.id, g.code, (SELECT count(*) FROM students st WHERE st.group_id = g.id) "
                         "AS students FROM study_groups g ORDER BY g.code"):
            groups.append(dict(group_sync(db, g["id"]), code=g["code"], students=g["students"]))
        pipeline = db.rows(
            "SELECT sc.id, sc.batch_id, g.code AS group_code, sc.change_type, sc.old, sc.new, "
            "sc.source_changed_at, sc.detected_at, sc.notified_at, "
            "(SELECT min(o.sent_at) FROM notification_outbox o JOIN change_events e ON e.id = o.event_id "
            "  WHERE e.payload->>'batch_id' = sc.batch_id::text) AS delivered_at, "
            "(SELECT count(*) FROM notification_outbox o JOIN change_events e ON e.id = o.event_id "
            "  WHERE e.payload->>'batch_id' = sc.batch_id::text) AS recipients "
            "FROM schedule_changes sc JOIN study_groups g ON g.id = sc.group_id "
            "ORDER BY sc.detected_at DESC LIMIT 12")
        lessons, info = source_day(db, group, day)
        mode = db.row("SELECT value FROM mslu_fake.control WHERE key = 'mode'")["value"]
        return {"clock": {"now": now.isoformat(), "offset_seconds": clock.offset_seconds(db)},
                "mode": mode, "group": group, "date": day.isoformat(), "day": info, "groups": groups,
                "source_lessons": lessons, "pipeline": pipeline,
                "rooms": [{"building": b, "room": r, "floor": f} for b, r, f in fixtures.ROOMS],
                "poll": {"fast": config.POLL_FAST, "stale_after": config.STALE_AFTER}}

    def template_row(template_id):
        t = db.row("SELECT * FROM mslu_fake.schedule_templates WHERE source_id = %s::text", [template_id])
        if t is None:
            raise ApiError(404, "TEMPLATE_NOT_FOUND", "Шаблон не найден в источнике")
        return t

    def override(request, body):
        """Разовое изменение на дату: action = cancel, restore, room или later («на пару позже»)."""
        t = template_row(body.get("template_id"))
        try:
            day = dt.date.fromisoformat(body.get("day") or "")
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "day — дата занятия ГГГГ-ММ-ДД")
        sid = f"ovr-{t['source_id']}-{day.isoformat()}"
        cur = db.row("SELECT * FROM mslu_fake.schedule_overrides WHERE source_id = %s::text", [sid]) or {}
        action = body.get("action")
        fields = {k: cur.get(k) for k in CHANGE_FIELDS}
        if action == "cancel":
            kind = "cancel"
        elif action == "restore":
            if not any(v is not None for v in fields.values()):
                db.run("DELETE FROM mslu_fake.schedule_overrides WHERE source_id = %s::text", [sid])
                return {"deleted": sid}
            kind = "change"
        elif action == "room":
            kind = "change"
            fields.update(building=body.get("building"), room=body.get("room"), floor=body.get("floor"),
                          online_url=None)
        elif action == "later":
            kind = "change"
            pair = (fields["pair"] or t["pair"]) + 1
            if pair not in fixtures.PAIRS:
                raise ApiError(400, "NO_LATER_PAIR", "Позже последней пары переносить некуда")
            fields["pair"] = pair
        else:
            raise ApiError(400, "BAD_PARAMS", "action: cancel, restore, room или later")
        return db.row(
            "INSERT INTO mslu_fake.schedule_overrides (source_id, group_code, template_source_id, day, action, "
            "new_day, pair, building, room, floor, teacher_name, online_url) VALUES (%s::text, %s::text, %s::text, "
            "%s::date, %s::text, %s::date, %s::smallint, %s::text, %s::text, %s::smallint, %s::text, %s::text) "
            "ON CONFLICT (source_id) DO UPDATE SET action = EXCLUDED.action, new_day = EXCLUDED.new_day, "
            "pair = EXCLUDED.pair, building = EXCLUDED.building, room = EXCLUDED.room, floor = EXCLUDED.floor, "
            "teacher_name = EXCLUDED.teacher_name, online_url = EXCLUDED.online_url RETURNING *",
            [sid, t["group_code"], t["source_id"], day, kind] + [fields[k] for k in CHANGE_FIELDS])

    def template(request, body):
        """«Изменить шаблон с даты»: аудитория меняется на все занятия шаблона начиная с from.

        Так, по нашему допущению, делает вуз: старый шаблон закрывается датой,
        новый ссылается на него (replaces_source_id). Разовые изменения после
        этой даты переходят к новому шаблону.
        """
        t = template_row(body.get("template_id"))
        try:
            since = dt.date.fromisoformat(body.get("from") or "")
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "from — дата ГГГГ-ММ-ДД")
        place = [body.get("building"), body.get("room"), body.get("floor")]
        if not place[0] or not place[1]:
            raise ApiError(400, "BAD_PARAMS", "Нужны building и room")
        if since <= expand.to_date(t["valid_from"]):
            return db.row("UPDATE mslu_fake.schedule_templates SET building = %s::text, room = %s::text, "
                          "floor = %s::smallint, online_url = NULL WHERE source_id = %s::text RETURNING *",
                          place + [t["source_id"]])
        if t["valid_to"] and since > expand.to_date(t["valid_to"]):
            raise ApiError(400, "BAD_PARAMS", "Шаблон к этой дате уже не действует")
        new_id = f"{t['source_id']}~{since.isoformat()}"
        with db.tx():
            db.run("UPDATE mslu_fake.schedule_templates SET valid_to = %s::date WHERE source_id = %s::text",
                   [since - dt.timedelta(days=1), t["source_id"]])
            row = db.row(
                "INSERT INTO mslu_fake.schedule_templates (source_id, group_code, subgroup, subject_code, "
                "subject_title, kind, teacher_name, building, room, floor, online_url, weekday, pair, parity, "
                "valid_from, valid_to, replaces_source_id) "
                "SELECT %s::text, group_code, subgroup, subject_code, subject_title, kind, teacher_name, %s::text, "
                "%s::text, %s::smallint, NULL, weekday, pair, parity, %s::date, %s::date, source_id "
                "FROM mslu_fake.schedule_templates WHERE source_id = %s::text RETURNING *",
                [new_id] + place + [since, t["valid_to"], t["source_id"]])
            db.run("UPDATE mslu_fake.schedule_overrides SET template_source_id = %s::text, "
                   "source_id = replace(source_id, %s::text, %s::text) "
                   "WHERE template_source_id = %s::text AND day >= %s::date",
                   [new_id, t["source_id"], new_id, t["source_id"], since])
        return row

    def mode(request, body):
        """Состояние «вуза»: mode (ok / empty / down), delay_ms — задержка ответа, error_rate — доля сбоев 0…1."""
        out = {}
        if "mode" in body:
            if body["mode"] not in ("ok", "empty", "down"):
                raise ApiError(400, "BAD_MODE", "mode: ok, empty или down")
            out["mode"] = body["mode"]
        try:
            if "delay_ms" in body:
                out["delay_ms"] = str(max(0, int(body["delay_ms"])))
            if "error_rate" in body:
                out["error_rate"] = str(min(1.0, max(0.0, float(body["error_rate"]))))
        except (TypeError, ValueError):
            raise ApiError(400, "BAD_PARAMS", "delay_ms — число мс, error_rate — доля от 0 до 1")
        if not out:
            raise ApiError(400, "BAD_MODE", "mode: ok, empty или down")
        for key, value in out.items():
            db.run("INSERT INTO mslu_fake.control (key, value) VALUES (%s::text, %s::text) "
                   "ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value", [key, value])
        return out

    def set_clock(request, body):
        real = clock.real_now()
        if body.get("real"):
            clock.set_offset(db, 0)
        else:
            try:
                t = dt.time.fromisoformat(body["time"])
                day = dt.date.fromisoformat(body["date"]) if body.get("date") else real.date()
            except (KeyError, ValueError):
                raise ApiError(400, "BAD_PARAMS", "Нужно time ЧЧ:ММ и, если надо, date ГГГГ-ММ-ДД")
            target = dt.datetime.combine(day, t, clock.MSK)
            clock.set_offset(db, (target - real).total_seconds())
        fixtures.ensure_fixtures(db, clock.now(db).date())
        return {"now": clock.now(db).isoformat(), "offset_seconds": clock.offset_seconds(db)}

    def do_reset(request, body):
        reset(db)
        return {"ok": True}

    def app_update(request, body):
        """Новая версия приложения — сообщение в центре уведомлений (и push через общую очередь).

        {version, platform: ios | android | all, text?}. ios/android — тем, у кого есть устройство этой
        платформы (на iPhone обновление ставят из App Store вручную, поэтому сообщаем); all — всем активным.
        """
        version = str(body.get("version") or "").strip()[:20]
        platform = body.get("platform") or "ios"
        if not version or platform not in ("ios", "android", "all"):
            raise ApiError(400, "BAD_PARAMS", "version — номер версии, platform: ios, android или all")
        store = {"ios": "App Store", "android": "RuStore"}.get(platform, "магазине приложений")
        text = str(body.get("text") or "").strip()[:300] or f"Обновите приложение в {store}: исправления и улучшения."
        if platform == "all":
            ids = [str(r["id"]) for r in db.rows("SELECT id FROM app_users WHERE account_status = 'active'")]
        else:
            ids = [str(r["id"]) for r in db.rows(
                "SELECT DISTINCT u.id FROM app_users u JOIN push_tokens t ON t.user_id = u.id "
                "WHERE u.account_status = 'active' AND t.platform = %s::text", [platform])]
        if ids:
            db.run("WITH n AS (INSERT INTO notifications (user_id, notification_type, title, body) "
                   "  SELECT u, 'app_update', %s::text, %s::text FROM unnest(%s::uuid[]) AS u "
                   "  RETURNING id, user_id, title, body) "
                   "INSERT INTO notification_outbox (user_id, title, body, notification_id) "
                   "SELECT user_id, title, body, id FROM n", [f"Вышла версия {version}", text, "{" + ",".join(ids) + "}"])
        return {"recipients": len(ids), "platform": platform}

    return [("/stand/app-update", app_update, ["POST"]),
            ("/stand/overview", overview, ["GET"]), ("/stand/override", override, ["POST"]),
            ("/stand/template", template, ["POST"]), ("/stand/mode", mode, ["POST"]),
            ("/stand/clock", set_clock, ["POST"]), ("/stand/reset", do_reset, ["POST"])]
