"""Sync worker как отдельный сервис и устойчивость (этап 3, docs/review-answers.md, разделы 6–9)."""
import datetime as dt
import threading
import time

import pytest

from app import auth, clock, config, fixtures, sync, worker
from app.db import Db
from app.directory import FakeDirectory
from app.main import create_app
from app.source import FixtureSource, SourceUnavailable
from conftest import (ANNA, DEMO_PASSWORD, GROUP_CODE, GROUP_ID, TEST_DSN, ListSource, call, lesson,
                      semester_now, serve)


def state(db, gid=GROUP_ID):
    return db.row("SELECT *, extract(epoch FROM next_run_at - now()) AS wait FROM group_sync_state "
                  "WHERE group_id = %s::uuid", [gid])


def run(db, source, now):
    with db.tx():
        return sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now)


# ---------- Источник: таймаут, отсрочка, «недоступен» ----------

def test_source_slower_than_timeout_is_unavailable(db):
    """Запрос к «вузу» дольше таймаута прерывается базой, синк получает SourceUnavailable."""
    src_db = Db(TEST_DSN, connect_timeout=5, statement_timeout=0.5)
    db.run("UPDATE mslu_fake.control SET value = '3000' WHERE key = 'delay_ms'")
    started = time.monotonic()
    with pytest.raises(SourceUnavailable):
        FixtureSource(src_db).fetch_calendar()
    assert time.monotonic() - started < 2, "ждём не 3 с ответа, а 0,5 с таймаута"
    res = run(db, FixtureSource(src_db), clock.now(db))
    assert res["error"] and "DbTimeout" in res["error"]
    db.run("UPDATE mslu_fake.control SET value = '0' WHERE key = 'delay_ms'")
    assert FixtureSource(src_db).fetch_calendar()["pair_times"], "то же соединение работает дальше"
    src_db.close()


def test_backoff_grows_and_resets_after_success(db, source, now, monkeypatch):
    monkeypatch.setattr(config, "BACKOFF_BASE", 60)
    monkeypatch.setattr(config, "BACKOFF_MAX", 1800)
    run(db, source, now)
    source.down = True
    waits = []
    for _ in range(7):
        run(db, source, now)
        waits.append(round(state(db)["wait"] / 60))
    assert waits == [1, 2, 4, 8, 16, 30, 30], "1, 2, 4… минуты, но не реже раза в 30 минут"
    source.down = False
    run(db, source, now)
    s = state(db)
    assert s["error_count"] == 0 and s["wait"] <= config.POLL_SLOW + 1, "после успеха обычный интервал"
    source.down = True
    run(db, source, now)
    assert round(state(db)["wait"] / 60) == 1, "отсрочка снова с минуты"


class ProbeSource(ListSource):
    calls = 0

    def fetch_group_lessons(self, *a):
        self.calls += 1
        return super().fetch_group_lessons(*a)

    def probe(self):
        if self.down:
            raise SourceUnavailable("всё ещё нет")


def test_errors_in_all_groups_switch_source_to_probe_mode(db, source, now, monkeypatch):
    monkeypatch.setattr(config, "PROBE_INTERVAL", 60)
    sync.ensure_states(db)
    src = ProbeSource(source.lessons)
    src.down = True
    groups = db.row("SELECT count(*) AS n FROM group_sync_state")["n"]
    sync.run_due(db, src, lambda: now)
    h = db.row("SELECT * FROM source_health")
    assert h["status"] == "down" and src.calls == groups, "ошибки по всем группам — источник недоступен"
    db.run("UPDATE group_sync_state SET next_run_at = now()")
    assert sync.run_due(db, src, lambda: now) == [] and src.calls == groups, "группы больше не опрашиваем"
    db.run("UPDATE source_health SET next_probe_at = now()")
    assert sync.run_due(db, src, lambda: now) == [], "пробный запрос не прошёл"
    assert db.row("SELECT extract(epoch FROM next_probe_at - now()) AS w FROM source_health")["w"] > 50
    src.down = False
    db.run("UPDATE source_health SET next_probe_at = now()")
    res = sync.run_due(db, src, lambda: now)
    assert len(res) == groups and all(r["status"] == "ok" for r in res), "источник ожил — все группы сразу"
    assert db.row("SELECT status FROM source_health")["status"] == "up"


def test_one_failing_group_does_not_switch_source_down(db, source, now):
    sync.ensure_states(db)
    run(db, source, now)
    source.down = True
    run(db, source, now)
    sync.record_source(db, {"error": "x", "rejected": False})
    sync.record_source(db, {"error": None, "rejected": False})
    assert db.row("SELECT status, consecutive_failures FROM source_health") == {"status": "up", "consecutive_failures": 0}


# ---------- Очередь: два воркера, падение посреди группы ----------

class BlockingSource(ListSource):
    """Первый вызов ждёт, пока тест не отпустит: «воркер A занят группой»."""

    def __init__(self, lessons):
        super().__init__(lessons)
        self.entered, self.release, self.groups = threading.Event(), threading.Event(), []

    def fetch_group_lessons(self, group_code, *a):
        self.groups.append(group_code)
        if not self.entered.is_set():
            self.entered.set()
            self.release.wait(10)
        return super().fetch_group_lessons(group_code, *a)


def test_two_workers_do_not_take_the_same_group(db, source, now):
    sync.ensure_states(db)
    a_db, b_db = Db(TEST_DSN), Db(TEST_DSN)
    src = BlockingSource(source.lessons)
    out = {}
    t = threading.Thread(target=lambda: out.setdefault("a", sync.run_due(a_db, src, lambda: now)))
    t.start()
    assert src.entered.wait(5)
    taken_by_a = src.groups[0]
    b = sync.run_due(b_db, src, lambda: now)
    src.release.set()
    t.join(10)
    a_groups = [r["group"] for r in out["a"]]
    assert taken_by_a not in [r["group"] for r in b], "группу, которую держит A, B пропускает"
    assert sorted(a_groups + [r["group"] for r in b]) == sorted(set(src.groups)), "каждая группа — один раз"
    a_db.close()
    b_db.close()


def test_worker_dies_mid_group_data_intact_and_group_retried(db, source, now):
    """Соединение воркера обрывается посреди группы: транзакция откатывается, блокировка снимается."""
    sync.ensure_states(db)
    run(db, source, now)
    version = state(db)["schedule_version"]
    source.get("t-1").update(room="999")
    a_db = Db(TEST_DSN)
    src = BlockingSource(source.lessons)
    db.run("UPDATE group_sync_state SET next_run_at = now() + interval '1 hour'")
    db.run("UPDATE group_sync_state SET next_run_at = now() WHERE group_id = %s::uuid", [GROUP_ID])
    err = {}

    def worker_a():
        try:
            sync.run_due(a_db, src, lambda: now)
        except Exception as e:
            err["e"] = e
    t = threading.Thread(target=worker_a)
    t.start()
    assert src.entered.wait(5)
    pid = db.row("SELECT pid FROM pg_stat_activity WHERE datname = 'mslu_test' AND state = 'idle in transaction' "
                 "AND pid <> pg_backend_pid() ORDER BY xact_start LIMIT 1")["pid"]
    db.run("SELECT pg_terminate_backend(%s::int)", [pid])   # «kill -9» посреди группы
    src.release.set()
    t.join(10)
    assert "e" in err, "воркер A упал"
    assert db.row("SELECT room FROM classrooms c JOIN schedule_events e ON e.classroom_id = c.id "
                  "WHERE e.source_id = 't-1'")["room"] == "408", "данные не испорчены: изменение не применено"
    assert state(db)["schedule_version"] == version and db.row("SELECT count(*) AS n FROM schedule_changes")["n"] == 0
    res = sync.run_due(db, ListSource(source.lessons), lambda: now)
    assert [r["group"] for r in res] == [GROUP_CODE] and res[0]["changes"] == 1, "группу берёт следующий проход"
    a_db.close()


# ---------- Пульс, /healthz, проверка контейнера ----------

def test_healthz_without_heartbeat_is_degraded(db, base_url, source, now):
    _, body, _ = call(base_url, "/healthz")
    assert body["status"] == "degraded" and body["workers"]["alive"] == 0
    assert any("пульса" in p for p in body["problems"])
    w = worker.Worker(db, source, worker_id="test:1")
    w.beat(force=True)
    sync.ensure_states(db)
    for g in db.rows("SELECT group_id, code FROM group_sync_state gs JOIN study_groups g ON g.id = gs.group_id"):
        with db.tx():
            sync.sync_group(db, source, g["group_id"], g["code"], now)
    status, body, _ = call(base_url, "/healthz")
    assert status == 200 and body["status"] == "ok", body["problems"]
    db.run("UPDATE worker_heartbeats SET beat_at = now() - interval '2 minutes'")
    _, body, _ = call(base_url, "/healthz")
    assert body["status"] == "degraded", "пульса нет дольше минуты"


def test_healthz_flags_old_data_of_groups_with_lessons_today(db, base_url, now):
    # пара сегодня в фиксированное время: от часа запуска тестов не зависит
    src = ListSource([lesson("t-today", now.date(), "08:00", "09:20")])
    run(db, src, now)
    worker.Worker(db, src, worker_id="test:1").beat(force=True)
    db.run("UPDATE group_sync_state SET last_success_at = now() - interval '45 minutes'")
    _, body, _ = call(base_url, "/healthz")
    assert body["status"] == "degraded" and body["sync"]["today_oldest_success_age_seconds"] > 1800
    assert any("с парами сегодня" in p for p in body["problems"])


def test_rarely_polled_group_is_stale_only_when_overdue(db, base_url, now):
    """Группу без пар опрашивают редко: час без синка — не «нет связи», пока срок опроса не прошёл."""
    run(db, ListSource([]), now)
    db.run("UPDATE group_sync_state SET last_success_at = now() - interval '1 hour'")
    _, body, _ = call(base_url, "/api/v1/schedule")
    assert body["sync"]["status"] == "ok"
    db.run("UPDATE group_sync_state SET next_run_at = now() - interval '1 hour'")   # worker не пришёл в срок
    _, body, _ = call(base_url, "/api/v1/schedule")
    assert body["sync"]["status"] == "stale"


def test_container_check_reads_own_heartbeat(db, source, monkeypatch):
    monkeypatch.setattr(config, "DSN", TEST_DSN)
    assert worker.check() is False, "пульса нет — контейнер нездоров"
    worker.Worker(db, source).beat(force=True)
    assert worker.check() is True
    db.run("UPDATE worker_heartbeats SET beat_at = now() - interval '5 minutes'")
    assert worker.check() is False


def test_worker_tick_beats_and_syncs(db, source, now):
    sync.ensure_states(db)
    w = worker.Worker(db, source, worker_id="test:tick", stand_mode=False, now_fn=lambda: now)
    w.tasks = {}   # периодические задачи проверяются отдельно
    results = w.tick()
    assert {r["group"] for r in results} >= {GROUP_CODE}
    assert db.row("SELECT busy_with FROM worker_heartbeats WHERE worker_id = 'test:tick'") is not None


# ---------- Периодические задачи ----------

def test_periodic_task_is_taken_by_one_worker_only(db, source, now):
    runs = []
    w1 = worker.Worker(Db(TEST_DSN), source, worker_id="w1", now_fn=lambda: now)
    w2 = worker.Worker(Db(TEST_DSN), source, worker_id="w2", now_fn=lambda: now)
    for w in (w1, w2):
        w.tasks = {"probe_task": (lambda w=w: runs.append(w.id) or {"ok": True}, lambda n: 3600)}
    out = []
    ts = [threading.Thread(target=lambda w=w: out.append(w.run_tasks())) for w in (w1, w2)]
    [t.start() for t in ts]
    [t.join(10) for t in ts]
    assert len(runs) == 1, "задачу выполнил один воркер"
    row = db.row("SELECT last_worker, last_result, extract(epoch FROM next_run_at - now()) AS wait "
                 "FROM worker_tasks WHERE name = 'probe_task'")
    assert row["last_worker"] == runs[0] and row["last_result"] == {"ok": True} and row["wait"] > 3500
    assert w1.run_tasks() == [], "до следующего срока не повторяется"


def test_failed_task_records_error_and_waits_for_next_run(db, source, now):
    w = worker.Worker(db, source, worker_id="w", now_fn=lambda: now)

    def boom():
        raise SourceUnavailable("МГЛУ молчит")
    w.tasks = {"boom": (boom, lambda n: 60)}
    assert w.run_tasks() == ["boom"]
    assert "МГЛУ молчит" in db.row("SELECT last_error FROM worker_tasks WHERE name = 'boom'")["last_error"]


def test_hourly_ad_reconcile_closes_sessions(db, base_url):
    _, anna, _ = call(base_url, "/api/v1/auth/login", "POST", {"login": "anna.ivanova", "password": DEMO_PASSWORD})
    _, elena, _ = call(base_url, "/api/v1/auth/login", "POST", {"login": "elena.smirnova", "password": DEMO_PASSWORD})
    ad = FakeDirectory(db)
    first = auth.reconcile_directory(db, ad)
    assert first["sessions_closed"] == 0, "свежие сессии сверка не трогает"
    try:
        ad.set_password("anna.ivanova", "new-pass-2")
        ad.set_flags("elena.smirnova", locked=True)
        res = auth.reconcile_directory(db, ad)
        assert res["sessions_closed"] == 2
        reasons = {r["revoke_reason"] for r in db.rows("SELECT revoke_reason FROM sessions")}
        assert reasons == {"password_changed", "account_disabled"}
        assert call(base_url, "/api/v1/me", token=anna["access_token"])[0] == 401, "не позже часа, не ждём продления"
        assert auth.reconcile_directory(db, ad)["sessions_closed"] == 0, "повтор ничего не делает"
    finally:
        ad.set_password("anna.ivanova", DEMO_PASSWORD)


def test_nightly_opens_all_semester_groups_and_reconciles(db):
    now = semester_now(db)
    fixtures.ensure_fixtures(db, now.date())
    src = FixtureSource(db)
    sync.sync_calendar(db, src)
    db.run("DELETE FROM group_sync_state")
    w = worker.Worker(db, src, worker_id="night", now_fn=lambda: clock.now(db))
    res = w.task_nightly()
    codes = {r["code"] for r in db.rows("SELECT g.code FROM group_sync_state gs JOIN study_groups g ON g.id = gs.group_id")}
    assert "ЛГ-О-241" in codes and GROUP_CODE in codes, "группа без студентов тоже заведена"
    assert res["groups"] == len(codes) and res["window_days"] > config.SYNC_WINDOW_DAYS, "сверка на весь семестр"
    far = db.row("SELECT max(starts_at) AS m FROM schedule_events WHERE group_id = %s::uuid", [GROUP_ID])["m"]
    assert clock.parse(far).date() > now.date() + dt.timedelta(days=config.SYNC_WINDOW_DAYS), \
        "развёрнуто дальше обычного окна в 3 недели"
    assert db.row("SELECT count(*) AS n FROM notifications")["n"] == 0, "первая загрузка без уведомлений"


def test_login_puts_new_group_first_in_queue(db, base_url):
    db.run("DELETE FROM group_sync_state")
    status, _, _ = call(base_url, "/api/v1/auth/login", "POST", {"login": "anna.ivanova", "password": DEMO_PASSWORD})
    assert status == 200
    assert state(db)["priority"] == 1 and state(db)["status"] == "never"


def test_idle_group_is_polled_rarely_outside_stand(db, source, now, monkeypatch):
    monkeypatch.setattr(config, "STAND_MODE", False)
    run(db, source, now)
    assert abs(state(db)["wait"] - config.POLL_SLOW) < 2, "из группы никто не входил — опрос редкий"
    db.run("INSERT INTO sessions (user_id, refresh_token_hash, expires_at) VALUES (%s::uuid, 'h', now() + interval '1 day')",
           [ANNA])
    run(db, source, now)
    assert state(db)["wait"] <= config.POLL_FAST + 1, "студент входил, пары завтра — часто"


def test_cleanup_removes_old_rows(db, source, now):
    run(db, source, now)
    db.run("INSERT INTO notifications (user_id, notification_type, title, body, created_at) VALUES "
           "(%s::uuid, 'x', 'старое', 'старое', now() - interval '200 days'), (%s::uuid, 'x', 'новое', 'новое', now())",
           [ANNA, ANNA])
    db.run("INSERT INTO sessions (user_id, refresh_token_hash, expires_at, revoked_at) VALUES "
           "(%s::uuid, 'old', now(), now() - interval '40 days')", [ANNA])
    db.run("INSERT INTO worker_heartbeats (worker_id, host, pid, beat_at) VALUES ('gone', 'h', 1, now() - interval '2 days')")
    res = worker.cleanup(db)
    assert res["notifications"] == 1 and res["sessions"] == 1 and res["heartbeats"] == 1
    assert [n["title"] for n in db.rows("SELECT title FROM notifications")] == ["новое"]


# ---------- Наша база: пул и таймауты API ----------

@pytest.fixture()
def tight_api(_database):
    """API с одним соединением в пуле, ожиданием 0,3 с и таймаутом запроса 1 с."""
    app = create_app(TEST_DSN, run_worker=False, stand_mode=True, pool_max=1, pool_timeout=0.3, statement_timeout=1)
    url, stop = serve(app)
    yield url, app
    stop()   # пул закрывает lifespan


def test_api_returns_503_on_db_timeout_and_busy_pool(db, tight_api):
    url, app = tight_api
    db.run("INSERT INTO notifications (user_id, notification_type, title, body) VALUES (%s::uuid, 'x', 't', 't')",
           [ANNA])
    holder = Db(TEST_DSN)
    out = {}
    with holder.tx():
        holder.run("SELECT 1 FROM notifications WHERE user_id = %s::uuid FOR UPDATE", [ANNA])
        slow = threading.Thread(target=lambda: out.setdefault(
            "slow", call(url, "/api/v1/notifications/read", "POST", {})))
        slow.start()   # ждёт блокировку строки до таймаута запроса (1 с), занимая единственное соединение
        time.sleep(0.3)
        started = time.monotonic()
        busy = call(url, "/api/v1/me")
        busy_took = time.monotonic() - started
        slow.join(5)
    status, body, headers = busy
    assert status == 503 and body["error"]["code"] == "DB_BUSY" and headers["Retry-After"]
    assert busy_took < 1, "ждём соединение не дольше pool_timeout"
    status, body, headers = out["slow"]
    assert status == 503 and body["error"]["code"] == "DB_TIMEOUT" and headers["Retry-After"]
    assert call(url, "/api/v1/me")[0] == 200, "после отказа пул работает"
    holder.close()


def test_api_connections_close_stuck_transactions(tight_api):
    _, app = tight_api
    with app.state.db.session():
        s = app.state.db.row("SELECT current_setting('idle_in_transaction_session_timeout') AS idle, "
                             "current_setting('statement_timeout') AS stmt")
    assert s == {"idle": "1min", "stmt": "1s"}
