"""Запасной драйвер для машин, где нет psycopg: вызывает libpq через ctypes.

Нужен только тестам и локальному запуску без Docker. Интерфейс тот же, что у
app.pg_psycopg: connect(dsn) → объект с execute(sql, params), script(sql), close().
Включается переменной MSLU_DB_DRIVER=libpq_shim.
"""
import ctypes
import ctypes.util
import re

_lib = ctypes.CDLL(ctypes.util.find_library("pq") or "libpq.so.5")
_lib.PQconnectdb.restype = ctypes.c_void_p
_lib.PQconnectdb.argtypes = [ctypes.c_char_p]
_lib.PQstatus.argtypes = [ctypes.c_void_p]
_lib.PQerrorMessage.restype = ctypes.c_char_p
_lib.PQerrorMessage.argtypes = [ctypes.c_void_p]
_lib.PQexec.restype = ctypes.c_void_p
_lib.PQexec.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
_lib.PQexecParams.restype = ctypes.c_void_p
_lib.PQexecParams.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p,
                              ctypes.POINTER(ctypes.c_char_p), ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int]
_lib.PQresultStatus.argtypes = [ctypes.c_void_p]
_lib.PQresultErrorMessage.restype = ctypes.c_char_p
_lib.PQresultErrorMessage.argtypes = [ctypes.c_void_p]
_lib.PQntuples.argtypes = [ctypes.c_void_p]
_lib.PQnfields.argtypes = [ctypes.c_void_p]
_lib.PQgetvalue.restype = ctypes.c_char_p
_lib.PQgetvalue.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
_lib.PQgetisnull.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
_lib.PQclear.argtypes = [ctypes.c_void_p]
_lib.PQfinish.argtypes = [ctypes.c_void_p]

PGRES_COMMAND_OK, PGRES_TUPLES_OK = 1, 2


class DbError(Exception):
    pass


class Conn:
    def __init__(self, dsn):
        self.c = _lib.PQconnectdb(dsn.encode())
        if _lib.PQstatus(self.c) != 0:
            raise DbError(_lib.PQerrorMessage(self.c).decode(errors="replace"))
        self.script("SET TIME ZONE 'Europe/Moscow'; SET client_min_messages = warning")

    def _result(self, res):
        try:
            status = _lib.PQresultStatus(res)
            if status not in (PGRES_COMMAND_OK, PGRES_TUPLES_OK):
                raise DbError(_lib.PQresultErrorMessage(res).decode(errors="replace"))
            if status == PGRES_TUPLES_OK and _lib.PQntuples(res) and _lib.PQnfields(res):
                if _lib.PQgetisnull(res, 0, 0):
                    return None
                return _lib.PQgetvalue(res, 0, 0).decode()
            return None
        finally:
            _lib.PQclear(res)

    def execute(self, sql, params=None):
        if not params:
            return self._result(_lib.PQexec(self.c, sql.encode()))
        n = [0]

        def repl(_):
            n[0] += 1
            return f"${n[0]}"
        sql = re.sub(r"%s", repl, sql)
        if n[0] != len(params):
            raise DbError(f"в запросе {n[0]} параметров, передано {len(params)}")
        arr = (ctypes.c_char_p * len(params))(*[None if p is None else p.encode() for p in params])
        return self._result(_lib.PQexecParams(self.c, sql.encode(), len(params), None, arr, None, None, 0))

    def script(self, sql):
        self._result(_lib.PQexec(self.c, sql.encode()))

    def close(self):
        if self.c:
            _lib.PQfinish(self.c)
            self.c = None


def connect(dsn):
    return Conn(dsn)
