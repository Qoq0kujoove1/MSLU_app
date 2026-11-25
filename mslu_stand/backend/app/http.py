"""Мелкие помощники HTTP-слоя."""
import json
import logging

from starlette.concurrency import run_in_threadpool
from starlette.responses import JSONResponse, Response

from .db import DbBadInput, DbBusy, DbTimeout, DbUnavailable

log = logging.getLogger("mslu.http")
RETRY_AFTER = "2"
MAX_JSON_BODY = 64 * 1024   # самый большой JSON приложения — пара килобайт; больше — 413
DB_ERRORS = {DbBusy: ("DB_BUSY", "Сервер занят, повторите через пару секунд."),
             DbTimeout: ("DB_TIMEOUT", "Сервер не успел ответить, повторите через пару секунд."),
             DbUnavailable: ("DB_UNAVAILABLE", "База данных недоступна, повторите позже.")}


class ApiError(Exception):
    def __init__(self, status, code, message, headers=None):
        self.status, self.code, self.message, self.headers = status, code, message, headers


async def read_capped(request, limit):
    """Тело запроса, но не больше limit байт: иначе 413, лишнее не читается.

    Заявленный Content-Length больше лимита — отказ сразу, без чтения. Заявлению не
    верим: тело читается кусками и обрывается, как только прочитано больше лимита
    (так же и без Content-Length, при Transfer-Encoding: chunked).
    """
    declared = request.headers.get("content-length")
    if declared is not None:
        if not declared.isdigit():
            raise ApiError(400, "BAD_LENGTH", "Неверный Content-Length")
        if int(declared) > limit:
            raise ApiError(413, "TOO_LARGE", f"Слишком большой запрос: не больше {limit // 1024} КБ")
    buf = bytearray()
    async for chunk in request.stream():
        buf += chunk
        if len(buf) > limit:
            raise ApiError(413, "TOO_LARGE", f"Слишком большой запрос: не больше {limit // 1024} КБ")
    return bytes(buf)


def endpoint(fn, db=None):
    """Оборачивает обычную функцию fn(request, body) в обработчик Starlette.

    Работа с базой синхронная, поэтому функция выполняется в пуле потоков, а
    соединение из пула базы держится на всё время запроса (db.session()).
    Ошибки отдаются в одном формате: {"error": {"code", "message"}}. Перегрузка
    или таймаут базы — 503 с Retry-After: телефон покажет данные из памяти и
    повторит запрос (docs/review-answers.md, раздел 7).
    Тело — JSON не больше MAX_JSON_BODY; у fn.raw_body = N тело — байты не больше N.
    """
    raw_limit = getattr(fn, "raw_body", None)
    def call(request, body):
        if db is None:
            return fn(request, body)
        with db.session():
            return fn(request, body)

    async def handler(request):
        body = {}
        if request.method in ("POST", "PUT", "PATCH"):
            try:
                raw = await read_capped(request, raw_limit or MAX_JSON_BODY)
            except ApiError as e:
                return JSONResponse({"error": {"code": e.code, "message": e.message}}, e.status,
                                    headers={"Connection": "close"})
            if raw_limit:
                body = raw
            elif raw:
                try:
                    body = json.loads(raw)
                except ValueError:
                    return JSONResponse({"error": {"code": "BAD_JSON", "message": "Тело запроса не JSON"}}, 400)
        try:
            result = await run_in_threadpool(call, request, body)
        except ApiError as e:
            return JSONResponse({"error": {"code": e.code, "message": e.message}}, e.status, headers=e.headers)
        except DbBadInput:
            # значение из запроса не подошло по типу: 400 без стека в журнале и без текста запроса в ответе
            log.info("%s: неверное значение параметра", request.url.path)
            return JSONResponse({"error": {"code": "BAD_PARAMS", "message": "Неверное значение параметра"}}, 400)
        except (DbBusy, DbTimeout, DbUnavailable) as e:
            code, message = DB_ERRORS[type(e)]
            log.warning("%s %s: %s", request.url.path, code, e)
            return JSONResponse({"error": {"code": code, "message": message}}, 503,
                                headers={"Retry-After": RETRY_AFTER})
        if isinstance(result, Response):
            return result
        return JSONResponse(result, headers={"Cache-Control": "no-store"})
    return handler
