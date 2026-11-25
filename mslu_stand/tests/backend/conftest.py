"""Общая подготовка тестов бэкенда.

Тесты работают с настоящим PostgreSQL 16, в отдельной базе mslu_test (создаётся
сама). Адрес сервера берётся из MSLU_DSN, как у приложения. Источник МГЛУ
в тестах подменён списком в памяти (ListSource): так проверяется, что Sync
worker зависит только от интерфейса MsluSource.
"""
import datetime as dt
import importlib.util
import json
import os
import socket
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

import pytest
import uvicorn

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
if importlib.util.find_spec("psycopg") is None:
    os.environ.setdefault("MSLU_DB_DRIVER", "libpq_shim")
os.environ["MSLU_RUN_WORKER"] = "0"
os.environ["MSLU_STAND_MODE"] = "1"   # base_url — стенд; сервер без режима стенда — фикстура prod_url

from app import clock, config  # noqa: E402
from app.db import Db  # noqa: E402
from app.main import create_app, migrate  # noqa: E402
from app.source import SourceUnavailable  # noqa: E402

GROUP_CODE = "ЛГ-О-231"
GROUP_ID = "10000000-0000-4000-8000-000000000001"
ANNA = "20000000-0000-4000-8000-000000000001"      # подгруппа нем-1
ELENA = "20000000-0000-4000-8000-000000000003"     # подгруппа нем-2


def _swap_db(dsn, name):
    """Тот же сервер, другая база."""
    main, sep, query = dsn.partition("?")
    head, _, _ = main.rpartition("/")
    return f"{head}/{name}{sep}{query}"


TEST_DSN = os.environ.get("MSLU_TEST_DSN") or _swap_db(config.DSN, "mslu_test")

CLEAN_SQL = """
DELETE FROM notification_outbox; DELETE FROM notifications; DELETE FROM push_tokens;
DELETE FROM change_events; DELETE FROM schedule_changes; DELETE FROM schedule_events;
DELETE FROM group_sync_state; DELETE FROM sync_runs; DELETE FROM mslu_fake.lessons;
UPDATE mslu_fake.control SET value = 'ok' WHERE key = 'mode';
UPDATE mslu_fake.control SET value = '0' WHERE key = 'clock_offset';
UPDATE notification_settings SET schedule_changes = TRUE;
UPDATE app_users SET account_status = 'active';
DELETE FROM document_requests WHERE id <> '84000000-0000-4000-8000-000000000001';
DELETE FROM mslu_fake.document_requests;
DELETE FROM notes WHERE id NOT IN ('82000000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000002',
                                   '82000000-0000-4000-8000-000000000003');
UPDATE notes SET is_done = FALSE;
DELETE FROM homework_submissions WHERE homework_id = '83000000-0000-4000-8000-000000000003';
DELETE FROM schedule_overrides; DELETE FROM schedule_templates; DELETE FROM practice_periods;
DELETE FROM mslu_fake.schedule_overrides; DELETE FROM mslu_fake.schedule_templates;
DELETE FROM mslu_fake.practice_periods;
DELETE FROM worker_heartbeats; DELETE FROM worker_tasks; DELETE FROM sync_state WHERE source_name = 'ad';
UPDATE source_health SET status = 'up', consecutive_failures = 0, next_probe_at = NULL, last_error = NULL;
UPDATE mslu_fake.control SET value = '0' WHERE key IN ('delay_ms', 'error_rate');
DELETE FROM sessions;
UPDATE mslu_fake.ad_accounts SET disabled = FALSE, locked = FALSE WHERE disabled OR locked;
UPDATE mslu_fake.control SET value = 'ok' WHERE key = 'ad_mode';
DELETE FROM user_avatars; DELETE FROM avatar_upload_limits;
"""
DEMO_PASSWORD = "mslu2026"


@pytest.fixture(scope="session")
def _database():
    admin = Db(_swap_db(TEST_DSN, "postgres"))
    if not admin.row("SELECT 1 AS x FROM pg_database WHERE datname = 'mslu_test'"):
        admin.script("CREATE DATABASE mslu_test")
    admin.close()
    db = Db(TEST_DSN)
    migrate(db)
    return db


@pytest.fixture()
def db(_database):
    _database.script(CLEAN_SQL)
    return _database


def serve(app):
    """Настоящий HTTP-сервер на свободном порту. Возвращает адрес и функцию остановки."""
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    server = uvicorn.Server(uvicorn.Config(app, port=port, log_level="warning"))
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    for _ in range(100):
        if server.started:
            break
        time.sleep(0.05)

    def stop():
        server.should_exit = True
        thread.join(timeout=5)
    return f"http://127.0.0.1:{port}", stop


@pytest.fixture(scope="module")
def stand_app(_database):
    return create_app(TEST_DSN, run_worker=False, stand_mode=True)


@pytest.fixture(scope="module")
def base_url(stand_app):
    """Сервер стенда (MSLU_STAND_MODE=1), без Sync worker."""
    url, stop = serve(stand_app)
    yield url
    stop()


@pytest.fixture(scope="module")
def prod_app(_database):
    """Приложение как в бою: без ?as=, без /stand и /db. AD — имитация, ключ — в памяти."""
    from app.auth import Auth, TokenSigner
    from app.directory import FakeDirectory
    db = Db(TEST_DSN)
    return create_app(TEST_DSN, run_worker=False, stand_mode=False,
                      auth=Auth(db, FakeDirectory(db), TokenSigner(), stand_mode=False))


@pytest.fixture(scope="module")
def prod_url(prod_app):
    url, stop = serve(prod_app)
    yield url
    stop()


def call(base_url, path, method="GET", body=None, token=None):
    headers = {"Authorization": "Bearer " + token} if token else {}
    req = urllib.request.Request(base_url + path, method=method, headers=headers,
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read()), r.headers
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read()), e.headers


class ListSource:
    """Источник МГЛУ в памяти: список занятий, который тест меняет как хочет."""

    def __init__(self, lessons):
        self.lessons = lessons
        self.down = False

    def fetch_group_lessons(self, group_code, date_from, date_to):
        if self.down:
            raise SourceUnavailable("источник МГЛУ не отвечает")
        return [dict(l) for l in self.lessons if l["group_code"] == group_code]

    def get(self, source_id):
        return next(l for l in self.lessons if l["source_id"] == source_id)


def lesson(sid, day, start, end, subject=("LING", "Общее языкознание"), room="408", subgroup=None,
           building="Остоженка 36", floor=4, teacher="Сергей Волков"):
    at = lambda t: dt.datetime.combine(day, dt.time.fromisoformat(t), clock.MSK).isoformat()
    return {"source_id": sid, "group_code": GROUP_CODE, "subgroup": subgroup, "starts_at": at(start),
            "ends_at": at(end), "subject_code": subject[0], "subject_title": subject[1], "kind": "lecture",
            "teacher_name": teacher, "building": building, "room": room, "floor": floor, "online_url": None,
            "is_cancelled": False, "changed_at": clock.real_now().isoformat()}


@pytest.fixture()
def now():
    return clock.real_now()


def semester_now(db):
    """«Сейчас» на часах стенда внутри семестра фикстур: вне семестра часы сдвигаются на 17 ноября 10:00.

    Нужна тестам, которые идут через fixtures.ensure_fixtures: шаблоны дают занятия
    только в учебные дни. Часы стенда сбрасывает CLEAN_SQL.
    """
    from app import fixtures
    today = clock.real_now().date()
    y = fixtures.academic_year(today)
    if not any(p[2] <= today <= p[3] for p in fixtures.periods(y)) or today.isoweekday() == 7:
        target = dt.datetime(y, 11, 17, 10, 0, tzinfo=clock.MSK)
        clock.set_offset(db, (target - clock.real_now()).total_seconds())
    return clock.now(db)


@pytest.fixture()
def source(now):
    """Шесть занятий: четыре завтра, одно послезавтра для подгруппы нем-2, одно через 10 дней."""
    d1, d2, far = (now.date() + dt.timedelta(days=n) for n in (1, 2, 10))
    return ListSource([
        lesson("t-1", d1, "09:40", "11:00"),
        lesson("t-2", d1, "11:10", "12:30", ("TRANSL", "Теория и практика перевода"), room="202",
               building="Остоженка 38с1", floor=2),
        lesson("t-3", d1, "12:50", "14:10", ("ENG-PRACT", "Практический курс английского языка"),
               teacher="Ирина Павлова"),
        lesson("t-4", d1, "16:00", "17:20", ("STYL", "Стилистика английского языка"), room="415",
               building="Остоженка 38с2", teacher="Андрей Крылов"),
        lesson("t-5", d2, "09:40", "11:00", ("GER-2", "Второй иностранный язык (немецкий)"), room="306",
               subgroup="нем-2", floor=3, teacher="Наталья Белова"),
        lesson("t-far", far, "09:40", "11:00"),
    ])
