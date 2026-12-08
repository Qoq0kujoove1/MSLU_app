"""Маршруты нагрузочного теста (только стенд, load/README.md).

k6 видит только HTTP, а лаг синка («правка в вузе → наша база») и задержка
push видны только в базе. Поэтому:
- POST /stand/load/change — изменение расписания «в вузе» у нагрузочных групп
  (разовое изменение на ближайшую неделю или правка шаблона);
- POST /stand/load/cold-start — нагрузочные группы снова «никогда не синкались» (Т8);
- GET  /stand/load/stats?window=секунды — лаг синка, задержка push, состояние групп.
"""
import datetime as dt
import random

from . import clock, expand
from .http import ApiError
from .loadgen import PREFIX
from .source import FixtureSource

LIKE = PREFIX + "-%"

STATS_SQL = """
WITH ch AS (
  SELECT extract(epoch FROM detected_at - source_changed_at) AS lag FROM schedule_changes sc
  JOIN study_groups g ON g.id = sc.group_id
  WHERE g.code LIKE %s::text AND sc.detected_at > now() - make_interval(secs => %s::int)
    AND sc.source_changed_at IS NOT NULL),
ob AS (
  SELECT o.status, extract(epoch FROM o.sent_at - o.created_at) AS push,
         extract(epoch FROM o.sent_at - sc.source_changed_at) AS e2e
  FROM notification_outbox o JOIN app_users u ON u.id = o.user_id AND u.email LIKE '%%@load.test'
  LEFT JOIN change_events e ON e.id = o.event_id
  LEFT JOIN schedule_changes sc ON sc.id = (e.payload->>'schedule_change_id')::uuid
  WHERE o.created_at > now() - make_interval(secs => %s::int)),
gs AS (
  SELECT gs.status, gs.last_success_at FROM group_sync_state gs JOIN study_groups g ON g.id = gs.group_id
  WHERE g.code LIKE %s::text)
SELECT
  (SELECT count(*) FROM ch) AS changes,
  (SELECT percentile_cont(ARRAY[0.5, 0.95, 0.99]) WITHIN GROUP (ORDER BY lag) FROM ch) AS lag_p,
  (SELECT max(lag) FROM ch) AS lag_max,
  (SELECT coalesce(json_agg(round(lag::numeric, 3)), '[]'::json) FROM (SELECT lag FROM ch LIMIT 5000) x) AS lags,
  (SELECT coalesce(json_object_agg(status, n), '{}'::json) FROM (SELECT status, count(*) AS n FROM ob GROUP BY status) x)
    AS outbox,
  (SELECT percentile_cont(ARRAY[0.5, 0.95, 0.99]) WITHIN GROUP (ORDER BY push) FROM ob WHERE push IS NOT NULL) AS push_p,
  (SELECT max(push) FROM ob) AS push_max,
  (SELECT percentile_cont(ARRAY[0.5, 0.95, 0.99]) WITHIN GROUP (ORDER BY e2e) FROM ob WHERE e2e IS NOT NULL) AS e2e_p,
  (SELECT coalesce(json_object_agg(status, n), '{}'::json) FROM (SELECT status, count(*) AS n FROM gs GROUP BY status) x)
    AS groups,
  (SELECT extract(epoch FROM max(last_success_at) - min(last_success_at)) FROM gs) AS groups_success_spread,
  (SELECT count(*) FROM notifications n JOIN app_users u ON u.id = n.user_id WHERE u.email LIKE '%%@load.test')
    AS notifications_total
"""


def make_routes(db):
    def change(request, body):
        """{groups, mode: override|template}. override — разовая замена аудитории у случайного занятия
        ближайшей недели; template — смена аудитории в случайном шаблоне группы (на все недели)."""
        n = max(1, min(int(body.get("groups") or 1), 1000))
        mode = body.get("mode") or "override"
        groups = [g["code"] for g in db.rows("SELECT code FROM mslu_fake.groups WHERE code LIKE %s::text "
                                             "ORDER BY random() LIMIT %s::int", [LIKE, n])]
        if not groups:
            raise ApiError(400, "NO_LOAD_DATA", "Нет нагрузочных групп: python -m app.loadgen data")
        room = f"N{random.randint(1000, 9999)}"
        if mode == "template":
            changed = db.rows(
                "UPDATE mslu_fake.schedule_templates t SET room = %s::text FROM ("
                "  SELECT DISTINCT ON (group_code) source_id FROM mslu_fake.schedule_templates "
                "  WHERE group_code = ANY(%s::text[]) AND valid_to IS NULL ORDER BY group_code, random()) x "
                "WHERE t.source_id = x.source_id RETURNING t.group_code, t.source_id",
                [room, "{" + ",".join(groups) + "}"])
            return {"mode": mode, "room": room, "changed": len(changed)}
        today = clock.now(db).date()
        src = FixtureSource(db, honor_mode=False)
        cal = src.fetch_calendar()
        calendar = expand.prepare_calendar(cal["pair_times"], cal["periods"], cal["days"])
        out = []
        for code in groups:
            lessons = [l for l in expand.expand(calendar, src.fetch_group_schedule(code, today, today + dt.timedelta(8)),
                                                today + dt.timedelta(1), today + dt.timedelta(8)) if l["template_id"]]
            if not lessons:
                continue
            l = random.choice(lessons)
            db.run("INSERT INTO mslu_fake.schedule_overrides (source_id, group_code, template_source_id, day, action, "
                   "building, room, floor) VALUES (%s::text, %s::text, %s::text, %s::date, 'change', 'Остоженка 36', "
                   "%s::text, 1) ON CONFLICT (source_id) DO UPDATE SET room = EXCLUDED.room, changed_at = now()",
                   [f"ovr-{l['template_id']}-{l['lesson_date']}", code, l["template_id"], l["lesson_date"], room])
            out.append({"group": code, "lesson": l["source_id"], "starts_at": l["starts_at"]})
        return {"mode": mode, "room": room, "changed": len(out), "lessons": out}

    def cold_start(request, body):
        """Т8: нагрузочные группы без данных, все в очереди со статусом never."""
        with db.tx():
            ids = "(SELECT id FROM study_groups WHERE code LIKE %s::text)"
            for table in ("schedule_changes", "schedule_events", "schedule_overrides", "schedule_templates"):
                db.run(f"DELETE FROM {table} WHERE group_id IN {ids}", [LIKE])
            db.run(f"DELETE FROM group_sync_state WHERE group_id IN {ids}", [LIKE])
            n = db.rows(f"INSERT INTO group_sync_state (group_id) SELECT id FROM study_groups WHERE code LIKE %s::text "
                        "RETURNING group_id", [LIKE])
        return {"groups": len(n)}

    def stats(request, body):
        try:
            window = int(request.query_params.get("window", "600"))
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "window — секунды")
        return db.row(STATS_SQL, [LIKE, window, window, LIKE])

    return [("/stand/load/change", change, ["POST"]), ("/stand/load/cold-start", cold_start, ["POST"]),
            ("/stand/load/stats", stats, ["GET"])]
