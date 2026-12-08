"""Тонкий слой доступа к PostgreSQL.

Все запросы возвращают JSON, собранный самой базой (row_to_json). Поэтому даты
приходят строками ISO-8601 с поясом Europe/Moscow, и код не зависит от того,
как драйвер приводит типы. В SQL параметры пишутся как %s с явным приведением
(%s::uuid, %s::timestamptz): сервер не угадывает тип.

Драйвер подключается по имени модуля из MSLU_DB_DRIVER. По умолчанию это
psycopg 3 (app.pg_psycopg).

Два режима:
- без пула (Sync worker, тесты): у каждого потока своё постоянное соединение;
- с пулом (API): соединение берётся из пула на время запроса, db.session().
  Нет свободного соединения за pool_timeout — DbBusy.
settings — таймауты при подключении: connect_timeout, statement_timeout,
idle_tx_timeout (секунды). Запрос дольше statement_timeout — DbTimeout.
"""
import datetime as dt
import importlib
import json
import os
import threading
from contextlib import contextmanager

_local = threading.local()


class DbTimeout(Exception):
    """Запрос прерван по statement_timeout."""


class DbBusy(Exception):
    """Нет свободного соединения в пуле."""


class DbUnavailable(Exception):
    """База не отвечает или соединение оборвалось."""


class DbBadInput(Exception):
    """База не приняла значение параметра (не uuid, не дата, не число): ошибка клиента, а не сервера."""


def _prep(params):
    if not params:
        return None
    out = []
    for p in params:
        if p is None or isinstance(p, str):
            out.append(p)
        elif isinstance(p, bool):
            out.append("true" if p else "false")
        elif isinstance(p, (dict, list)):
            out.append(json.dumps(p, ensure_ascii=False))
        elif isinstance(p, (dt.datetime, dt.date)):
            out.append(p.isoformat())
        else:
            out.append(str(p))
    return out


def _driver():
    return importlib.import_module(os.environ.get("MSLU_DB_DRIVER", "app.pg_psycopg"))


class Db:
    def __init__(self, dsn, pool_max=None, pool_timeout=2.0, **settings):
        self.dsn, self.settings = dsn, settings
        self.key = (dsn, tuple(sorted(settings.items())))
        self.pool = None
        if pool_max and hasattr(_driver(), "make_pool"):
            self.pool = _driver().make_pool(dsn, pool_max, pool_timeout, **settings)

    def _conn(self):
        bound = getattr(_local, "bound", {}).get(id(self))
        if bound is not None:
            return bound
        if self.pool is not None:
            raise RuntimeError("Db с пулом: запросы только внутри db.session()")
        conns = getattr(_local, "conns", None)
        if conns is None:
            conns = _local.conns = {}
        if self.key not in conns:
            driver = _driver()
            try:
                conns[self.key] = driver.connect(self.dsn, **self.settings)
            except TypeError:   # запасной драйвер без настроек таймаутов
                conns[self.key] = driver.connect(self.dsn)
        return conns[self.key]

    @contextmanager
    def session(self):
        """Одно соединение из пула на весь блок (запрос API). Без пула — ничего не делает."""
        if self.pool is None or id(self) in getattr(_local, "bound", {}):
            yield
            return
        conn = self.pool.getconn()
        if not hasattr(_local, "bound"):
            _local.bound = {}
        _local.bound[id(self)] = conn
        try:
            yield
        finally:
            del _local.bound[id(self)]
            self.pool.putconn(conn)

    def close(self):
        conns = getattr(_local, "conns", {})
        c = conns.pop(self.key, None)
        if c is not None:
            try:
                c.close()
            except Exception:
                pass

    def close_pool(self):
        if self.pool is not None:
            self.pool.close()

    def script(self, sql):
        """Несколько команд подряд, без параметров (миграции)."""
        self._conn().script(sql)

    def rows(self, sql, params=()):
        """SELECT или команда с RETURNING. Возвращает список словарей."""
        wrapped = ("WITH q AS (" + sql + ") "
                   "SELECT coalesce(json_agg(row_to_json(q)), '[]'::json)::text FROM q")
        raw = self._conn().execute(wrapped, _prep(params))
        return json.loads(raw)

    def row(self, sql, params=()):
        r = self.rows(sql, params)
        return r[0] if r else None

    def run(self, sql, params=()):
        """Команда без результата."""
        self._conn().execute(sql, _prep(params))

    @contextmanager
    def tx(self):
        c = self._conn()
        c.execute("BEGIN", None)
        try:
            yield
        except BaseException:
            try:
                c.execute("ROLLBACK", None)
            except Exception:   # соединение уже оборвалось: PostgreSQL откатил сам
                self.close()
            raise
        else:
            c.execute("COMMIT", None)
