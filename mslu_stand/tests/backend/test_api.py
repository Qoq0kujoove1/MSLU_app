"""API: статусы группы, дельта по версии, уведомления, healthz. Запросы идут по HTTP."""
from app import sync
from conftest import GROUP_CODE, GROUP_ID, call


def load(db, source, now):
    with db.tx():
        sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now)


def test_healthz(db, base_url):
    status, body, _ = call(base_url, "/healthz")
    assert status == 200 and body["db"] is True


def test_cold_start_is_pending_not_empty_list(db, base_url):
    status, body, headers = call(base_url, "/api/v1/schedule")
    assert status == 200
    assert body["sync"]["status"] == "never" and body["pending"] is True
    assert "lessons" not in body, "«ещё не загрузили» не должно выглядеть как «пар нет»"
    assert headers["Retry-After"] == "2"
    row = db.row("SELECT priority FROM group_sync_state WHERE group_id = %s::uuid", [GROUP_ID])
    assert row["priority"] == 1, "группа поставлена в очередь на приоритетный синк"


def test_schedule_respects_subgroup(db, base_url, source, now):
    load(db, source, now)
    to = (now.date().toordinal() + 14)
    import datetime as dt
    status, body, _ = call(base_url, f"/api/v1/schedule?to={dt.date.fromordinal(to).isoformat()}")
    assert status == 200 and body["sync"]["status"] == "ok"
    subjects = [l["subject"] for l in body["lessons"]]
    assert len(subjects) == 5 and "Второй иностранный язык (немецкий)" not in subjects, \
        "Анна в подгруппе нем-1 и не видит занятие нем-2"


def test_since_version_returns_not_modified_then_changes(db, base_url, source, now):
    load(db, source, now)
    _, body, _ = call(base_url, "/api/v1/schedule?since_version=1")
    assert body.get("not_modified") is True and "lessons" not in body
    source.get("t-1").update(room="212", floor=2)
    load(db, source, now)
    import datetime as dt
    to = (now.date() + dt.timedelta(days=3)).isoformat()
    _, body, _ = call(base_url, f"/api/v1/schedule?since_version=1&to={to}")
    assert body["sync"]["schedule_version"] == 2
    changed = [l for l in body["lessons"] if l["change"]]
    assert len(changed) == 1 and changed[0]["room"] == "212" and changed[0]["change"]["old"]["room"] == "408"


def test_stale_status_is_reported_with_last_known_schedule(db, base_url, source, now):
    load(db, source, now)
    # worker давно не приходил: синк просрочен на час
    db.run("UPDATE group_sync_state SET last_success_at = now() - interval '1 hour', "
           "next_run_at = now() - interval '1 hour'")
    import datetime as dt
    to = (now.date() + dt.timedelta(days=3)).isoformat()
    _, body, _ = call(base_url, f"/api/v1/schedule?to={to}")
    assert body["sync"]["status"] == "stale" and len(body["lessons"]) == 4


def test_notifications_are_delivered_and_marked_read(db, base_url, source, now):
    """Доставку отмечает отправитель push (Sync worker), а не опрос телефона."""
    from app import push
    call(base_url, "/api/v1/devices", "POST", {"platform": "web", "token": "stand:anna-phone", "device_id": "anna-phone"})
    load(db, source, now)
    source.get("t-2")["is_cancelled"] = True
    load(db, source, now)
    _, body, _ = call(base_url, "/api/v1/notifications")
    assert body["unread"] == 1 and body["items"][0]["title"] == "Пара отменена"
    assert db.row("SELECT count(*) AS n FROM notification_outbox WHERE status = 'sent'")["n"] == 0, \
        "запрос телефона доставку не отмечает"
    push.deliver_once(db, push.FakeSender())
    statuses = db.rows("SELECT status, count(*) AS n FROM notification_outbox GROUP BY status ORDER BY status")
    assert statuses == [{"status": "sent", "n": 1}, {"status": "skipped", "n": 3}], \
        "доставлено на устройство Анны, у остальных устройств нет"
    _, body, _ = call(base_url, "/api/v1/notifications/read", "POST", {})
    assert body["unread"] == 0


def test_disabled_account_gets_403(db, base_url):
    db.run("UPDATE app_users SET account_status = 'deactivated' WHERE email = 'anna.ivanova@example.test'")
    status, body, _ = call(base_url, "/api/v1/me")
    assert status == 403 and body["error"]["code"] == "ACCOUNT_DISABLED"


def test_dispatcher_change_reaches_student_through_worker(db, base_url):
    """Сквозной путь стенда: разовое изменение «в МГЛУ» → Sync worker → уведомление → API."""
    import datetime as dt
    from app import clock, fixtures, stand
    from app.clock import parse
    from app.source import FixtureSource
    from conftest import semester_now
    now = semester_now(db)
    fixtures.ensure_fixtures(db, now.date())
    sync.ensure_states(db)
    src = FixtureSource(db)
    sync.run_due(db, src, lambda: clock.now(db))
    lesson = next(l for d in range(7) for l in stand.source_day(db, GROUP_CODE, now.date() + dt.timedelta(days=d))[0]
                  if not l["subgroup"] and l["room"] and parse(l["starts_at"]) > now)
    # аудитория обязательно другая: какая пара ближайшая, зависит от времени запуска тестов
    building, room = ("Остоженка 38с2", "415") if lesson["room"] != "415" else ("Остоженка 36", "110")
    status, _, _ = call(base_url, "/stand/override", "POST",
                        {"template_id": lesson["template_id"], "day": lesson["lesson_date"], "action": "room",
                         "building": building, "room": room, "floor": 4})
    assert status == 200
    call(base_url, "/api/v1/devices", "POST", {"platform": "web", "token": "stand:anna-phone", "device_id": "anna-phone"})
    db.run("UPDATE group_sync_state SET next_run_at = now()")
    sync.run_due(db, src, lambda: clock.now(db))
    _, body, _ = call(base_url, "/api/v1/notifications")
    assert body["unread"] == 1 and f"{building}, ауд. {room}" in body["items"][0]["body"]
    from app import push
    push.deliver_once(db, push.FakeSender())   # отправитель push в Sync worker
    _, over, _ = call(base_url, "/stand/overview")
    assert over["pipeline"][0]["delivered_at"] is not None
