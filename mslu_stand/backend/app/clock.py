"""Часы стенда. Время можно сдвинуть, чтобы показать «идёт пара» в любой час."""
import datetime as dt
from zoneinfo import ZoneInfo

MSK = ZoneInfo("Europe/Moscow")


def real_now():
    return dt.datetime.now(MSK)


def offset_seconds(db):
    r = db.row("SELECT value FROM mslu_fake.control WHERE key = 'clock_offset'")
    return float(r["value"]) if r else 0.0


def now(db):
    return real_now() + dt.timedelta(seconds=offset_seconds(db))


def set_offset(db, seconds):
    db.run("INSERT INTO mslu_fake.control(key, value) VALUES ('clock_offset', %s::text) "
           "ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value", [repr(float(seconds))])


def parse(ts):
    """ISO-строка из базы → datetime с поясом."""
    return dt.datetime.fromisoformat(ts)
