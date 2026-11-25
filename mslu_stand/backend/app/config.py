"""Настройки стенда. Все значения можно переопределить переменными окружения."""
import os
from pathlib import Path

DSN = os.environ.get("MSLU_DSN", "postgresql://mslu:stand@localhost:5433/mslu_app")
DB_DIR = Path(os.environ.get("MSLU_DB_DIR", Path(__file__).resolve().parents[2] / "db"))
WEB_DIR = Path(__file__).resolve().parents[1] / "web"

# Интервалы опроса источника. На стенде они в секундах, чтобы замену было видно
# сразу. Целевые значения из architecture.md (раздел 2.3): 5–10 минут, час, сутки.
POLL_FAST = float(os.environ.get("MSLU_POLL_FAST", "2"))      # пары сегодня или завтра
POLL_WEEK = float(os.environ.get("MSLU_POLL_WEEK", "30"))     # пары в ближайшую неделю
POLL_SLOW = float(os.environ.get("MSLU_POLL_SLOW", "300"))    # остальное
# Через сколько секунд без успешного синка данные считаются устаревшими (stale).
STALE_AFTER = float(os.environ.get("MSLU_STALE_AFTER", "8"))

SYNC_WINDOW_DAYS = 21        # сколько дней вперёд читаем из источника
NOTIFY_HORIZON_DAYS = 7      # уведомляем только об изменениях в ближайшие дни
GUARD_MIN_ROWS = 4           # с какого числа занятий работает защита от урезанного ответа
GUARD_RATIO = 0.5            # источник вернул меньше половины — не применяем

DEFAULT_USER = os.environ.get("MSLU_DEMO_USER", "anna.ivanova@example.test")
# Sync worker — отдельный сервис (python -m app.worker). 1 — запустить его ещё и внутри
# процесса API (стенд без docker compose).
RUN_WORKER = os.environ.get("MSLU_RUN_WORKER", "0") == "1"


def _f(name, default):
    return float(os.environ.get(name, default))


# Процессов API (uvicorn --workers, Dockerfile): по одному на ядро.
API_WORKERS = int(os.environ.get("MSLU_API_WORKERS", "1"))

# Наша база (docs/review-answers.md, раздел 7). Секунды.
DB_POOL_MAX = int(os.environ.get("MSLU_DB_POOL_MAX", "10"))   # соединений у одного процесса API
DB_POOL_TIMEOUT = _f("MSLU_DB_POOL_TIMEOUT", "2")             # ждать свободное соединение
API_STATEMENT_TIMEOUT = _f("MSLU_API_STATEMENT_TIMEOUT", "3")
WORKER_STATEMENT_TIMEOUT = _f("MSLU_WORKER_STATEMENT_TIMEOUT", "60")
IDLE_TX_TIMEOUT = _f("MSLU_IDLE_TX_TIMEOUT", "60")             # зависшая транзакция закрывается

# Источник МГЛУ: отдельное соединение со своими таймаутами.
SOURCE_DSN = os.environ.get("MSLU_SOURCE_DSN") or DSN
SOURCE_CONNECT_TIMEOUT = _f("MSLU_SOURCE_CONNECT_TIMEOUT", "5")
SOURCE_QUERY_TIMEOUT = _f("MSLU_SOURCE_QUERY_TIMEOUT", "15")
BACKOFF_BASE = _f("MSLU_BACKOFF_BASE", "60")       # после ошибки: 1, 2, 4… минуты
BACKOFF_MAX = _f("MSLU_BACKOFF_MAX", "1800")       # но не реже раза в 30 минут
PROBE_INTERVAL = _f("MSLU_PROBE_INTERVAL", "60")   # источник недоступен: пробный запрос раз в минуту

# Worker: пульс и сторож (раздел 9).
TICK = _f("MSLU_TICK", "0.5")                      # пауза, когда работы нет (в бою 5 с)
HEARTBEAT_EVERY = _f("MSLU_HEARTBEAT_EVERY", "10")
HEARTBEAT_STALE = _f("MSLU_HEARTBEAT_STALE", "60")  # пульса нет дольше — worker считается мёртвым
WATCHDOG = _f("MSLU_WATCHDOG", "120")              # цикл стоит дольше — процесс выходит, Docker поднимает снова
DATA_STALE = _f("MSLU_DATA_STALE", "1800")         # данные группы с парами сегодня старше — degraded
FAILED_GROUPS_SHARE = _f("MSLU_FAILED_GROUPS_SHARE", "0.1")

# Периодические задачи (раздел 8). Секунды; ночная — время по Москве.
AD_RECONCILE_EVERY = _f("MSLU_AD_RECONCILE_EVERY", "3600")
REFERENCE_EVERY = _f("MSLU_REFERENCE_EVERY", "3600")
EXAMS_EVERY = _f("MSLU_EXAMS_EVERY", "86400")
EXAMS_EVERY_SESSION = _f("MSLU_EXAMS_EVERY_SESSION", "3600")
CLEANUP_EVERY = _f("MSLU_CLEANUP_EVERY", "86400")
NIGHTLY_AT = os.environ.get("MSLU_NIGHTLY_AT", "03:00")
# Кэш ответа расписания в API: записей (группа × версия × окно × подгруппы).
SCHEDULE_CACHE_SIZE = int(os.environ.get("MSLU_SCHEDULE_CACHE_SIZE", "2048"))

# Push (раздел 8): fake — стенд, «доставляет» сразу; real — FCM, APNs, Web Push по настройкам ниже.
PUSH = os.environ.get("MSLU_PUSH") or ("fake" if os.environ.get("MSLU_STAND_MODE") == "1" else "real")
PUSH_BATCH = int(os.environ.get("MSLU_PUSH_BATCH", "500"))        # доставок за один заход
PUSH_WORKERS = int(os.environ.get("MSLU_PUSH_WORKERS", "20"))     # параллельных запросов к провайдеру
PUSH_MAX_ATTEMPTS = int(os.environ.get("MSLU_PUSH_MAX_ATTEMPTS", "5"))
PUSH_RETRY_BASE = _f("MSLU_PUSH_RETRY_BASE", "30")                # повтор: 30 с, 1, 2, 4… минуты
PUSH_RETRY_MAX = _f("MSLU_PUSH_RETRY_MAX", "3600")
PUSH_LEASE = _f("MSLU_PUSH_LEASE", "60")                          # упал во время отправки — повтор через минуту
PUSH_TICK = _f("MSLU_PUSH_TICK", "0.5")
FCM_CREDENTIALS_FILE = os.environ.get("MSLU_FCM_CREDENTIALS_FILE")  # JSON служебного аккаунта Firebase
APNS_KEY_FILE = os.environ.get("MSLU_APNS_KEY_FILE")              # ключ .p8 из Apple Developer
APNS_KEY_ID = os.environ.get("MSLU_APNS_KEY_ID", "")
APNS_TEAM_ID = os.environ.get("MSLU_APNS_TEAM_ID", "")
APNS_TOPIC = os.environ.get("MSLU_APNS_TOPIC", "")                # bundle id приложения
APNS_SANDBOX = os.environ.get("MSLU_APNS_SANDBOX", "0") == "1"
VAPID_PRIVATE_KEY_FILE = os.environ.get("MSLU_VAPID_PRIVATE_KEY_FILE")  # EC P-256 в PEM
VAPID_SUBJECT = os.environ.get("MSLU_VAPID_SUBJECT", "mailto:support@mslu.example")

KEEP_DAYS = {"notifications": 90, "schedule_changes": 180, "sync_runs": 30, "outbox": 30, "sessions": 30}

# Режим стенда: студент выбирается параметром ?as= без входа, работают /stand/* и /db,
# AD имитируется, ключ подписи токенов создаётся при запуске. В бою — 0.
STAND_MODE = os.environ.get("MSLU_STAND_MODE", "0") == "1"


def duration(value):
    """«28800», «480m», «8h», «30d» → секунды."""
    value = str(value).strip().lower()
    units = {"s": 1, "m": 60, "h": 3600, "d": 86400}
    if value and value[-1] in units:
        return int(float(value[:-1]) * units[value[-1]])
    return int(value)


# Токены (docs/review-answers.md, раздел 2): доступ 8 часов, продление до 30 дней.
ACCESS_TTL = duration(os.environ.get("MSLU_ACCESS_TTL", "8h"))
REFRESH_TTL = duration(os.environ.get("MSLU_REFRESH_TTL", "30d"))
JWT_ISSUER = "mslu-app"
# Закрытый ключ Ed25519 в PEM: строкой или путём к файлу (секрет, не в репозитории).
# Стенд: ключ подписи создаётся один раз и лежит в томе Docker (docker-compose.yml, mslu_keys). Раньше он
# создавался в памяти при каждом запуске, и любой перезапуск стенда выкидывал всех из приложения на вход.
_jwt_file = os.environ.get("MSLU_JWT_PRIVATE_KEY_FILE")
if _jwt_file and not Path(_jwt_file).exists() and os.environ.get("MSLU_JWT_CREATE_KEY") == "1":
    from cryptography.hazmat.primitives import serialization as _ser
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey as _Ed
    Path(_jwt_file).parent.mkdir(parents=True, exist_ok=True)
    Path(_jwt_file).write_bytes(_Ed.generate().private_bytes(_ser.Encoding.PEM, _ser.PrivateFormat.PKCS8, _ser.NoEncryption()))
JWT_PRIVATE_KEY = os.environ.get("MSLU_JWT_PRIVATE_KEY") or (
    Path(os.environ["MSLU_JWT_PRIVATE_KEY_FILE"]).read_text() if os.environ.get("MSLU_JWT_PRIVATE_KEY_FILE") else None)

# Каталог учёток: fake (имитация, только стенд) или ldap (AD вуза по LDAPS).
DIRECTORY = os.environ.get("MSLU_DIRECTORY", "fake" if STAND_MODE else "ldap")
LDAP_URL = os.environ.get("MSLU_LDAP_URL", "")                    # ldaps://dc1.mslu.local:636
LDAP_BASE_DN = os.environ.get("MSLU_LDAP_BASE_DN", "")            # OU=Students,DC=mslu,DC=local
LDAP_USER_BIND = os.environ.get("MSLU_LDAP_USER_BIND", "{login}@mslu.local")
LDAP_SERVICE_USER = os.environ.get("MSLU_LDAP_SERVICE_USER", "")  # служебная учётка только на чтение
LDAP_SERVICE_PASSWORD = os.environ.get("MSLU_LDAP_SERVICE_PASSWORD", "")
LDAP_CA_FILE = os.environ.get("MSLU_LDAP_CA_FILE") or None
FAKE_AD_DELAY = float(os.environ.get("MSLU_FAKE_AD_DELAY", "0"))
