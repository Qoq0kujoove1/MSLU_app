"""Точка входа API: маршруты, раздача страниц стенда.

Запуск:  uvicorn app.main:app --host 0.0.0.0 --port 8000
Sync worker — отдельный сервис (python -m app.worker, см. docker-compose.yml).
MSLU_RUN_WORKER=1 запускает его ещё и внутри процесса API (стенд без compose).

База: пул соединений (MSLU_DB_POOL_MAX), свободное соединение ждём не дольше
2 с, запрос — не дольше 3 с, иначе 503 с Retry-After (docs/review-answers.md,
раздел 7). Зависшая транзакция закрывается самой базой через 60 с.
"""
import logging
import threading
from contextlib import asynccontextmanager

from starlette.applications import Starlette
from starlette.responses import FileResponse
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

from . import api, avatar, config, dbadmin, loadtools, stand, student
from . import auth as auth_mod
from .db import Db
from .http import endpoint
from .migrate import migrate

log = logging.getLogger("mslu")


def create_app(dsn=None, run_worker=None, stand_mode=None, auth=None, pool_max=None, pool_timeout=None,
               statement_timeout=None):
    """auth можно передать готовым (тесты); иначе собирается из настроек окружения."""
    dsn = dsn or config.DSN
    db = Db(dsn, pool_max=pool_max or config.DB_POOL_MAX,
            pool_timeout=config.DB_POOL_TIMEOUT if pool_timeout is None else pool_timeout,
            statement_timeout=statement_timeout or config.API_STATEMENT_TIMEOUT,
            idle_tx_timeout=config.IDLE_TX_TIMEOUT)
    run_worker = config.RUN_WORKER if run_worker is None else run_worker
    stand_mode = config.STAND_MODE if stand_mode is None else stand_mode
    auth = auth or auth_mod.build(db, stand_mode)
    stop = threading.Event()

    @asynccontextmanager
    async def lifespan(app):
        boot = Db(dsn)   # миграции — без таймаута запроса API
        migrate(boot)
        boot.close()
        thread = None
        if run_worker:
            from .worker import build
            thread = threading.Thread(target=build(dsn).loop, args=(stop,), daemon=True, name="sync-worker")
            thread.start()
        yield
        stop.set()
        if thread:
            thread.join(timeout=5)
        db.close_pool()

    def static(name):
        return lambda request: FileResponse(config.WEB_DIR / name, headers={"Cache-Control": "no-store"})

    handlers = auth.routes() + api.make_routes(db) + student.make_routes(db) + avatar.make_routes(db)
    if stand_mode:   # диспетчер и правка базы без входа — только на стенде
        handlers += stand.make_routes(db) + dbadmin.make_routes(db) + loadtools.make_routes(db)
    # /healthz сам берёт соединение: при недоступной базе отвечает «fail», а не общей ошибкой.
    routes = [Route(path, endpoint(fn, None if getattr(fn, "own_session", False) else db), methods=methods)
              for path, fn, methods in handlers]
    # /phone — приложение студента: прототип design/index.html на живых данных (сборка: tools/build_app.py).
    routes.append(Route("/phone", static("app.html")))
    # /app/ — то же приложение на Flutter (веб-сборка mobile/, кладёт tools/build_flutter.ps1). Тот же адрес, что
    # у API, поэтому CORS не нужен. Нет сборки — 404.
    routes.append(Mount("/app", StaticFiles(directory=config.WEB_DIR / "flutter", html=True, check_dir=False)))
    if stand_mode:
        routes += [Route("/", static("index.html")), Route("/db", static("db.html"))]
    app = Starlette(routes=routes, lifespan=lifespan)
    app.state.auth = auth
    app.state.db = db
    return app


logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
app = create_app()
