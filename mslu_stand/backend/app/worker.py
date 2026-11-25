"""Sync worker — отдельный сервис (docs/review-answers.md, разделы 6, 8, 9).

Запуск:            python -m app.worker
Проверка Docker:   python -m app.worker --check   (код 0 — пульс этого контейнера свежий)

Один проход цикла:
1. пульс в worker_heartbeats (не чаще раза в 10 с): «жив, занят группой X»;
2. периодические задачи, которым пора (worker_tasks, каждую берёт один воркер):
   сверка с AD, справочники и группы, экзамены, ночная сверка, чистка;
3. заявки на справку — в МГЛУ (student.send_document_requests);
4. синк групп из очереди (sync.run_due), включая режим «источник недоступен».
Работа есть — следующий проход сразу, нет — пауза MSLU_TICK.
Отдельным потоком — отправка push из notification_outbox (app.push.push_loop).

Сторож: если цикл не продвигается дольше MSLU_WATCHDOG (завис на сети, на
блокировке), процесс выходит с кодом 1, а Docker (restart: unless-stopped)
поднимает его снова. Сам Docker Compose контейнер со статусом unhealthy не
перезапускает, поэтому сторож нужен.
"""
import datetime as dt
import logging
import os
import signal
import socket
import sys
import threading
import time

from . import auth, clock, config, fixtures, push, student, sync
from .db import Db, DbBusy, DbUnavailable
from .source import FixtureSource, SourceUnavailable

log = logging.getLogger("mslu.worker")


def seconds_until(hhmm, now):
    """Сколько секунд до ближайшего hh:mm по Москве (ночная задача)."""
    t = dt.time.fromisoformat(hhmm)
    at = dt.datetime.combine(now.astimezone(clock.MSK).date(), t, clock.MSK)
    if at <= now:
        at += dt.timedelta(days=1)
    return (at - now).total_seconds()


def cleanup(db):
    """Раз в сутки: старые уведомления, журналы, закрытые сессии, пульс ушедших воркеров."""
    keep = config.KEEP_DAYS
    q = {
        "notifications": ("DELETE FROM notifications WHERE created_at < now() - make_interval(days => %s::int) "
                          "RETURNING id", keep["notifications"]),
        "outbox": ("DELETE FROM notification_outbox WHERE status <> 'pending' "
                   "AND created_at < now() - make_interval(days => %s::int) RETURNING id", keep["outbox"]),
        "schedule_changes": ("DELETE FROM schedule_changes WHERE detected_at < now() - make_interval(days => %s::int) "
                             "RETURNING id", keep["schedule_changes"]),
        "change_events": ("DELETE FROM change_events WHERE created_at < now() - make_interval(days => %s::int) "
                          "RETURNING id", keep["schedule_changes"]),
        "sync_runs": ("DELETE FROM sync_runs WHERE started_at < now() - make_interval(days => %s::int) RETURNING id",
                      keep["sync_runs"]),
        "sessions": ("DELETE FROM sessions WHERE coalesce(revoked_at, expires_at) < now() - make_interval(days => %s::int) "
                     "RETURNING id", keep["sessions"]),
        "refresh_history": ("DELETE FROM session_refresh_history WHERE rotated_at < now() - make_interval(secs => %s::int) "
                            "RETURNING token_hash", config.REFRESH_TTL),
        "heartbeats": ("DELETE FROM worker_heartbeats WHERE beat_at < now() - interval '1 day' RETURNING worker_id", None),
    }
    out = {}
    for name, (sql, arg) in q.items():
        out[name] = len(db.rows(sql, [arg] if arg is not None else []))
    return out


class Worker:
    def __init__(self, db, source, directory=None, now_fn=None, worker_id=None, stand_mode=None, sender=None):
        self.db, self.source, self.directory, self.sender = db, source, directory, sender
        self.now_fn = now_fn or (lambda: clock.now(db))
        self.host = socket.gethostname()
        self.id = worker_id or f"{self.host}:{os.getpid()}"
        self.stand = config.STAND_MODE if stand_mode is None else stand_mode
        self.last_beat = 0.0
        self.last_progress = time.monotonic()
        self.last_chores = 0.0
        self.tasks = {
            "ad_reconcile": (self.task_ad, lambda now: config.AD_RECONCILE_EVERY),
            "reference": (self.task_reference, lambda now: config.REFERENCE_EVERY),
            "exams": (self.task_exams, lambda now: config.EXAMS_EVERY_SESSION if sync.in_session(self.db, now.date())
                      else config.EXAMS_EVERY),
            "nightly": (self.task_nightly, lambda now: seconds_until(config.NIGHTLY_AT, now)),
            "cleanup": (lambda: cleanup(self.db), lambda now: config.CLEANUP_EVERY),
        }
        self._tasks_known = False

    # ---------- пульс ----------
    def beat(self, busy=None, force=False):
        if not force and time.monotonic() - self.last_beat < config.HEARTBEAT_EVERY:
            return
        self.db.run("INSERT INTO worker_heartbeats (worker_id, host, pid, busy_with) "
                    "VALUES (%s::text, %s::text, %s::int, %s::text) ON CONFLICT (worker_id) DO UPDATE SET "
                    "beat_at = now(), busy_with = EXCLUDED.busy_with",
                    [self.id, self.host, os.getpid(), busy])
        self.last_beat = time.monotonic()

    # ---------- периодические задачи ----------
    def task_ad(self):
        if self.directory is None:
            return {"skipped": "каталог учёток не настроен"}
        return auth.reconcile_directory(self.db, self.directory)

    def task_reference(self):
        return {"calendar": sync.sync_calendar(self.db, self.source), "groups_opened": sync.open_groups(self.db, self.source)}

    def task_exams(self):
        return {"exams": sync.sync_exams(self.db, self.source), "curriculum": sync.sync_curriculum(self.db, self.source)}

    def task_nightly(self):
        opened = sync.open_groups(self.db, self.source)
        return dict(sync.full_reconcile(self.db, self.source, self.now_fn), groups_opened=opened)

    def run_tasks(self):
        """Выполняет задачи, которым пора. Каждую берёт один воркер: строка блокируется,
        next_run_at сдвигается до запуска. Упал во время задачи — она пойдёт в следующий срок."""
        if not self._tasks_known:
            self.db.run("INSERT INTO worker_tasks (name) SELECT unnest(%s::text[]) ON CONFLICT (name) DO NOTHING",
                        ["{" + ",".join(self.tasks) + "}"])
            self._tasks_known = True
        ran = []
        while True:
            now = self.now_fn()
            with self.db.tx():
                t = self.db.row("SELECT name FROM worker_tasks WHERE next_run_at <= now() AND name = ANY(%s::text[]) "
                                "ORDER BY next_run_at LIMIT 1 FOR UPDATE SKIP LOCKED",
                                ["{" + ",".join(self.tasks) + "}"])
                if t is None:
                    return ran
                fn, every = self.tasks[t["name"]]
                self.db.run("UPDATE worker_tasks SET next_run_at = now() + make_interval(secs => %s::double precision), "
                            "last_started_at = now(), last_worker = %s::text WHERE name = %s::text",
                            [every(now), self.id, t["name"]])
            self.beat(busy=f"задача {t['name']}", force=True)
            try:
                result, error = fn(), None
            except (DbUnavailable, DbBusy):
                raise
            except Exception as e:   # SourceUnavailable, DirectoryUnavailable и прочее: попробуем в следующий срок
                result, error = None, f"{type(e).__name__}: {e}"
                log.warning("задача %s: %s", t["name"], error)
            self.db.run("UPDATE worker_tasks SET last_finished_at = now(), last_error = %s::text, "
                        "last_result = %s::jsonb WHERE name = %s::text", [error, result, t["name"]])
            ran.append(t["name"])

    # ---------- цикл ----------
    def stand_chores(self):
        """Только стенд: фикстуры на сегодня."""
        if time.monotonic() - self.last_chores > 60:
            fixtures.ensure_fixtures(self.db, self.now_fn().date())
            sync.ensure_states(self.db)
            self.last_chores = time.monotonic()

    def tick(self):
        """Один проход. Возвращает итоги синка групп (пусто — работы не было)."""
        self.beat()
        if self.stand:
            self.stand_chores()
        self.run_tasks()
        student.send_document_requests(self.db, self.source)   # единственная запись в МГЛУ
        results = sync.run_due(self.db, self.source, self.now_fn, on_group=lambda code: self.beat(f"группа {code}"))
        for res in results:
            if res["changes"] or res["error"]:
                log.info("синк %s: %s", res.get("group"), res)
        self.last_progress = time.monotonic()
        return results

    def loop(self, stop, watchdog=False):
        if watchdog:
            threading.Thread(target=self._watchdog, args=(stop,), daemon=True, name="watchdog").start()
        if self.sender is not None:   # отправка push — отдельным потоком со своим соединением (раздел 8)
            threading.Thread(target=push.push_loop, args=(self.db, self.sender, stop), daemon=True,
                             name="push").start()
        pause = 1.0
        while not stop.is_set():
            try:
                results = self.tick()
                pause = 1.0
            except (DbUnavailable, DbBusy) as e:
                # Наша база лежит: переподключаемся с паузами 1, 2, 4… до 30 с.
                log.warning("база недоступна: %s; повтор через %.0f с", e, pause)
                self.db.close()
                stop.wait(pause)
                pause = min(pause * 2, 30)
                self.last_progress = time.monotonic()
                continue
            except Exception:
                log.exception("ошибка в Sync worker")
                self.db.close()
                results = []
            stop.wait(0 if results else config.TICK)
        try:
            self.db.run("DELETE FROM worker_heartbeats WHERE worker_id = %s::text", [self.id])
        except Exception:
            pass
        self.db.close()

    def _watchdog(self, stop):
        while not stop.wait(5):
            stuck = time.monotonic() - self.last_progress
            if stuck > config.WATCHDOG:
                log.error("цикл стоит %.0f с — выходим, Docker перезапустит", stuck)
                os._exit(1)


def build(dsn=None):
    """Worker из настроек: своя база, отдельное соединение к источнику со своими таймаутами."""
    db = Db(dsn or config.DSN, statement_timeout=config.WORKER_STATEMENT_TIMEOUT, idle_tx_timeout=config.IDLE_TX_TIMEOUT)
    source_db = Db(config.SOURCE_DSN if dsn is None else dsn, connect_timeout=config.SOURCE_CONNECT_TIMEOUT,
                   statement_timeout=config.SOURCE_QUERY_TIMEOUT, idle_tx_timeout=config.IDLE_TX_TIMEOUT)
    directory = None
    try:
        directory = auth.build_directory(db, config.STAND_MODE)
    except (RuntimeError, ValueError) as e:
        log.warning("сверка с AD выключена: %s", e)
    return Worker(db, FixtureSource(source_db), directory, sender=push.build_router())


def check(dsn=None):
    """Пульс этого хоста свежее HEARTBEAT_STALE? (healthcheck контейнера)."""
    db = Db(dsn or config.DSN, connect_timeout=5, statement_timeout=5)
    try:
        r = db.row("SELECT extract(epoch FROM now() - max(beat_at)) AS age FROM worker_heartbeats "
                   "WHERE host = %s::text", [socket.gethostname()])
    except Exception as e:
        print(f"нет связи с базой: {e}")
        return False
    age = r["age"] if r else None
    print(f"пульс {age:.0f} с назад" if age is not None else "пульса нет")
    return age is not None and age < config.HEARTBEAT_STALE


if __name__ == "__main__":
    if "--check" in sys.argv:
        sys.exit(0 if check() else 1)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    from .migrate import migrate
    migrate(Db(config.DSN))
    w = build()
    log.info("Sync worker %s запущен", w.id)
    stop = threading.Event()
    # PID 1 в контейнере без обработчика игнорирует SIGTERM: docker stop ждал бы 10 с до SIGKILL.
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    w.loop(stop, watchdog=True)
