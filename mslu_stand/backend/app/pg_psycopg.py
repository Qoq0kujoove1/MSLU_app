"""Драйвер по умолчанию: psycopg 3 (и psycopg_pool для API).

Таймауты задаются при подключении (docs/review-answers.md, раздел 7):
connect_timeout, statement_timeout и idle_in_transaction_session_timeout.
Ошибки psycopg переводятся в DbTimeout / DbUnavailable / DbBusy из app.db,
чтобы остальной код не зависел от драйвера.
"""
import psycopg
from psycopg_pool import ConnectionPool, PoolTimeout

from .db import DbBadInput, DbBusy, DbTimeout, DbUnavailable


def _kwargs(connect_timeout=None, statement_timeout=None, idle_tx_timeout=None):
    opts = []
    if statement_timeout:
        opts.append(f"-c statement_timeout={int(statement_timeout * 1000)}")
    if idle_tx_timeout:
        opts.append(f"-c idle_in_transaction_session_timeout={int(idle_tx_timeout * 1000)}")
    kw = {"autocommit": True}
    if connect_timeout:
        kw["connect_timeout"] = max(1, int(connect_timeout))
    if opts:
        kw["options"] = " ".join(opts)
    return kw


def _setup(c):
    c.execute("SET TIME ZONE 'Europe/Moscow'")


class Conn:
    def __init__(self, conn):
        self.c = conn

    def execute(self, sql, params=None):
        try:
            cur = self.c.execute(sql, params)
        except psycopg.errors.QueryCanceled as e:
            raise DbTimeout(str(e).strip()) from None
        except psycopg.DataError as e:   # «invalid input syntax for type uuid» и т. п.
            raise DbBadInput(e.diag.message_primary or "bad input") from None
        except psycopg.OperationalError as e:
            raise DbUnavailable(str(e).strip()) from None
        if cur.description:
            r = cur.fetchone()
            return r[0] if r else None
        return None

    def script(self, sql):
        self.execute(sql)

    def close(self):
        self.c.close()


def connect(dsn, **settings):
    try:
        c = psycopg.connect(dsn, **_kwargs(**settings))
    except psycopg.OperationalError as e:
        raise DbUnavailable(str(e).strip()) from None
    _setup(c)
    return Conn(c)


class Pool:
    """Пул для API: getconn ждёт свободное соединение не дольше timeout, иначе DbBusy."""

    def __init__(self, dsn, max_size, timeout, **settings):
        self.timeout = timeout
        self.pool = ConnectionPool(dsn, min_size=1, max_size=max_size, kwargs=_kwargs(**settings),
                                   configure=_setup, timeout=timeout, open=True)

    def getconn(self):
        try:
            return Conn(self.pool.getconn(timeout=self.timeout))
        except PoolTimeout:
            raise DbBusy(f"нет свободного соединения за {self.timeout} с") from None

    def putconn(self, conn):
        self.pool.putconn(conn.c)

    def close(self):
        self.pool.close()


def make_pool(dsn, max_size, timeout, **settings):
    return Pool(dsn, max_size, timeout, **settings)
