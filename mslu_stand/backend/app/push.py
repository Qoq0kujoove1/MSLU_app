"""Отправка push из notification_outbox (docs/review-answers.md, разделы 8 и 10).

Цикл доставки (deliver_once), отдельным потоком в Sync worker:
1. expand_outbox — новая строка очереди раскладывается на доставки, по одной на
   каждое активное устройство студента (push_deliveries). Устройств нет — skipped.
2. send_due — до PUSH_BATCH доставок, которым пора, забираются (SKIP LOCKED,
   аренда PUSH_LEASE: упал посреди отправки — повтор потом) и уходят провайдерам.
3. Итог по каждой доставке: sent; invalid — токен удаляется из push_tokens;
   retry — повтор через 30 с, 1, 2… минуты, не больше PUSH_MAX_ATTEMPTS попыток;
   failed — ошибка записана, не повторяем.
4. finalize — строка очереди закрывается: sent (дошло хоть на одно устройство) или failed.

Провайдер скрыт за интерфейсом PushSender: FakeSender (стенд), FcmSender
(Android), ApnsSender (iOS), WebPushSender (веб-версия, iPhone через Safari).
Router выбирает отправителя по платформе устройства.
"""
import base64
import concurrent.futures
import json
import logging
import re
import threading
import time
from dataclasses import dataclass, field
from typing import Protocol

from . import config

log = logging.getLogger("mslu.push")
SENT, INVALID, RETRY, FAILED = "sent", "invalid", "retry", "failed"
TEMPORARY_HTTP = {429, 500, 502, 503, 504}


@dataclass
class Message:
    delivery_id: str
    platform: str
    token: str
    title: str
    body: str
    data: dict = field(default_factory=dict)


@dataclass
class Result:
    delivery_id: str
    status: str                  # sent / invalid / retry / failed
    error: str | None = None
    retry_after: float | None = None


class PushSender(Protocol):
    def send(self, messages: list[Message]) -> list[Result]:
        """Пачка до PUSH_BATCH сообщений одной платформы. Результат на каждое сообщение."""
        ...


def _parallel(fn, messages, workers):
    if len(messages) <= 1:
        return [fn(m) for m in messages]
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(workers, len(messages))) as ex:
        return list(ex.map(fn, messages))


def _retry_after(headers):
    try:
        return float(headers.get("retry-after"))
    except (TypeError, ValueError):
        return None


class FakeSender:
    """Стенд и тесты: «доставляет» сразу. Токен invalid… — недействителен,
    flaky… — первая попытка каждой доставки получает временную ошибку."""

    def __init__(self):
        self.sent, self._seen, self._lock = [], set(), threading.Lock()

    def send(self, messages):
        out = []
        for m in messages:
            with self._lock:
                first = m.delivery_id not in self._seen
                self._seen.add(m.delivery_id)
            if m.token.startswith("invalid"):
                out.append(Result(m.delivery_id, INVALID, "Unregistered"))
            elif m.token.startswith("flaky") and first:
                out.append(Result(m.delivery_id, RETRY, "503 Service Unavailable", retry_after=0))
            else:
                self.sent.append(m)
                out.append(Result(m.delivery_id, SENT))
        return out


# ---------- FCM HTTP v1 (Android) ----------

class FcmSender:
    """Firebase Cloud Messaging, HTTP v1. Доступ — OAuth2-токен служебного аккаунта (JWT RS256).

    Пакетного метода в HTTP v1 нет: пачка уходит параллельными запросами по одному HTTP/2-соединению.
    """
    SCOPE = "https://www.googleapis.com/auth/firebase.messaging"

    def __init__(self, credentials, client=None, workers=None):
        import httpx
        import jwt
        self.httpx, self.jwt = httpx, jwt
        self.cred = credentials
        self.url = f"https://fcm.googleapis.com/v1/projects/{credentials['project_id']}/messages:send"
        self.client = client or httpx.Client(http2=True, timeout=10)
        self.workers = workers or config.PUSH_WORKERS
        self._token, self._exp, self._lock = None, 0.0, threading.Lock()

    def _access_token(self, force=False):
        with self._lock:
            if force or not self._token or time.time() > self._exp - 60:
                now = int(time.time())
                assertion = self.jwt.encode({"iss": self.cred["client_email"], "scope": self.SCOPE,
                                             "aud": self.cred["token_uri"], "iat": now, "exp": now + 3600},
                                            self.cred["private_key"], algorithm="RS256")
                r = self.client.post(self.cred["token_uri"], data={
                    "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": assertion})
                r.raise_for_status()
                self._token = r.json()["access_token"]
                self._exp = now + float(r.json().get("expires_in", 3600))
            return self._token

    def _one(self, m):
        body = {"message": {"token": m.token, "notification": {"title": m.title, "body": m.body},
                            "data": {k: str(v) for k, v in m.data.items()}, "android": {"priority": "high"}}}
        for attempt in range(2):
            try:
                r = self.client.post(self.url, json=body,
                                     headers={"Authorization": f"Bearer {self._access_token(force=attempt > 0)}"})
            except Exception as e:   # сеть, таймаут, не выдали OAuth-токен
                return Result(m.delivery_id, RETRY, f"FCM: {type(e).__name__}")
            if r.status_code == 401 and attempt == 0:
                continue   # OAuth-токен отозван или истёк раньше срока
            return self.classify(m.delivery_id, r)
        return Result(m.delivery_id, RETRY, "FCM: 401")

    @staticmethod
    def classify(delivery_id, r):
        if r.status_code == 200:
            return Result(delivery_id, SENT)
        try:
            err = r.json().get("error", {})
        except ValueError:
            err = {}
        status, message = err.get("status", ""), err.get("message", "")
        codes = {d.get("errorCode") for d in err.get("details", []) if isinstance(d, dict)}
        text = f"FCM {r.status_code} {status} {message}".strip()
        if "UNREGISTERED" in codes or r.status_code == 404 or (
                status == "INVALID_ARGUMENT" and "registration token" in message):
            return Result(delivery_id, INVALID, text)
        if r.status_code in TEMPORARY_HTTP or status in ("UNAVAILABLE", "INTERNAL", "QUOTA_EXCEEDED"):
            return Result(delivery_id, RETRY, text, _retry_after(r.headers))
        return Result(delivery_id, FAILED, text)

    def send(self, messages):
        return _parallel(self._one, messages, self.workers)


# ---------- APNs (iOS) ----------

class ApnsSender:
    """Apple Push Notification service: HTTP/2, авторизация JWT ES256 по ключу .p8 (живёт час, обновляем раз в 50 минут)."""

    def __init__(self, key_pem, key_id, team_id, topic, sandbox=False, client=None, workers=None):
        import httpx
        import jwt
        self.jwt = jwt
        self.key, self.key_id, self.team_id, self.topic = key_pem, key_id, team_id, topic
        self.host = "https://api.sandbox.push.apple.com" if sandbox else "https://api.push.apple.com"
        self.client = client or httpx.Client(http2=True, timeout=10)
        self.workers = workers or config.PUSH_WORKERS
        self._token, self._at, self._lock = None, 0.0, threading.Lock()

    def _bearer(self, force=False):
        with self._lock:
            if force or not self._token or time.time() - self._at > 50 * 60:
                self._at = time.time()
                self._token = self.jwt.encode({"iss": self.team_id, "iat": int(self._at)}, self.key,
                                              algorithm="ES256", headers={"kid": self.key_id})
            return self._token

    def _one(self, m):
        if not re.fullmatch(r"[0-9a-fA-F]{32,200}", m.token):
            return Result(m.delivery_id, INVALID, "APNs: токен не похож на токен устройства")
        payload = dict({"aps": {"alert": {"title": m.title, "body": m.body}, "sound": "default"}}, **m.data)
        for attempt in range(2):
            headers = {"authorization": f"bearer {self._bearer(force=attempt > 0)}", "apns-topic": self.topic,
                       "apns-push-type": "alert", "apns-priority": "10",
                       "apns-expiration": str(int(time.time()) + 86400)}
            try:
                r = self.client.post(f"{self.host}/3/device/{m.token}", json=payload, headers=headers)
            except Exception as e:
                return Result(m.delivery_id, RETRY, f"APNs: {type(e).__name__}")
            if r.status_code == 403 and self._reason(r) == "ExpiredProviderToken" and attempt == 0:
                continue
            return self.classify(m.delivery_id, r)
        return Result(m.delivery_id, RETRY, "APNs: ExpiredProviderToken")

    @staticmethod
    def _reason(r):
        try:
            return r.json().get("reason", "")
        except ValueError:
            return ""

    @classmethod
    def classify(cls, delivery_id, r):
        if r.status_code == 200:
            return Result(delivery_id, SENT)
        reason = cls._reason(r)
        text = f"APNs {r.status_code} {reason}".strip()
        if r.status_code == 410 or reason in ("Unregistered", "BadDeviceToken", "DeviceTokenNotForTopic"):
            return Result(delivery_id, INVALID, text)
        if r.status_code in TEMPORARY_HTTP:
            return Result(delivery_id, RETRY, text, _retry_after(r.headers))
        return Result(delivery_id, FAILED, text)

    def send(self, messages):
        return _parallel(self._one, messages, self.workers)


# ---------- Web Push (веб-версия) ----------

def vapid_public_key(private_pem):
    """Открытый ключ VAPID для браузера (applicationServerKey): точка P-256 без сжатия, base64url."""
    from cryptography.hazmat.primitives import serialization
    key = serialization.load_pem_private_key(private_pem.encode() if isinstance(private_pem, str) else private_pem,
                                             password=None)
    raw = key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


class WebPushSender:
    """Web Push (RFC 8030/8291) с подписью VAPID. Токен — JSON-подписка браузера {endpoint, keys}."""

    def __init__(self, private_pem, subject, session=None, workers=None, ttl=86400):
        from py_vapid import Vapid
        import pywebpush
        self.pywebpush = pywebpush
        self.vapid = Vapid.from_pem(private_pem.encode() if isinstance(private_pem, str) else private_pem)
        self.subject, self.session, self.ttl = subject, session, ttl
        self.workers = workers or config.PUSH_WORKERS

    def _one(self, m):
        try:
            sub = json.loads(m.token)
            ok = sub["endpoint"].startswith("https://") and sub["keys"]["p256dh"] and sub["keys"]["auth"]
        except (ValueError, KeyError, TypeError, AttributeError):
            ok = False
        if not ok:
            return Result(m.delivery_id, INVALID, "Web Push: подписка повреждена")
        data = json.dumps({"title": m.title, "body": m.body, "data": m.data}, ensure_ascii=False)
        try:
            self.pywebpush.webpush(sub, data=data, vapid_private_key=self.vapid,
                                   vapid_claims={"sub": self.subject},   # новый словарь: pywebpush дописывает aud
                                   ttl=self.ttl, timeout=10, requests_session=self.session)
        except self.pywebpush.WebPushException as e:
            code = getattr(e.response, "status_code", None)
            text = f"Web Push {code}" if code else f"Web Push: {e.message}"[:200]
            if code in (404, 410):
                return Result(m.delivery_id, INVALID, text)
            if code is None or code in TEMPORARY_HTTP:
                return Result(m.delivery_id, RETRY, text,
                              _retry_after(getattr(e.response, "headers", {}) or {}))
            return Result(m.delivery_id, FAILED, text)
        except Exception as e:   # сеть, таймаут
            return Result(m.delivery_id, RETRY, f"Web Push: {type(e).__name__}")
        return Result(m.delivery_id, SENT)

    def send(self, messages):
        return _parallel(self._one, messages, self.workers)


class Router:
    """Отправитель по платформе устройства. Нет отправителя — failed с понятной ошибкой."""

    def __init__(self, senders):
        self.senders = senders

    def send(self, messages):
        out = []
        for platform in sorted({m.platform for m in messages}):
            batch = [m for m in messages if m.platform == platform]
            sender = self.senders.get(platform)
            if sender is None:
                out += [Result(m.delivery_id, FAILED, f"отправитель для {platform} не настроен") for m in batch]
            else:
                out += sender.send(batch)
        return out


def build_router():
    """Отправители из настроек: на стенде (MSLU_PUSH=fake) — имитация для всех платформ."""
    if config.PUSH == "fake":
        fake = FakeSender()
        return Router({"android": fake, "ios": fake, "web": fake})
    senders = {}
    if config.FCM_CREDENTIALS_FILE:
        with open(config.FCM_CREDENTIALS_FILE, encoding="utf-8") as f:
            senders["android"] = FcmSender(json.load(f))
    if config.APNS_KEY_FILE:
        with open(config.APNS_KEY_FILE, encoding="utf-8") as f:
            senders["ios"] = ApnsSender(f.read(), config.APNS_KEY_ID, config.APNS_TEAM_ID, config.APNS_TOPIC,
                                        config.APNS_SANDBOX)
    if config.VAPID_PRIVATE_KEY_FILE:
        with open(config.VAPID_PRIVATE_KEY_FILE, encoding="utf-8") as f:
            senders["web"] = WebPushSender(f.read(), config.VAPID_SUBJECT)
    missing = {"android", "ios", "web"} - set(senders)
    if missing:
        log.warning("push не настроен для: %s", ", ".join(sorted(missing)))
    return Router(senders)


# ---------- Цикл доставки ----------

def _uuids(ids):
    return "{" + ",".join(ids) + "}"


def expand_outbox(db, limit=None):
    """Новые строки очереди → доставки на каждое активное устройство. Возвращает число строк."""
    with db.tx():
        rows = db.rows("SELECT id FROM notification_outbox WHERE status = 'pending' AND expanded_at IS NULL "
                       "ORDER BY created_at LIMIT %s::int FOR UPDATE SKIP LOCKED", [limit or config.PUSH_BATCH])
        if not rows:
            return 0
        ids = _uuids(r["id"] for r in rows)
        db.run("INSERT INTO push_deliveries (outbox_id, token_id, platform) "
               "SELECT o.id, t.id, t.platform FROM notification_outbox o "
               "JOIN push_tokens t ON t.user_id = o.user_id AND t.is_active "
               "WHERE o.id = ANY(%s::uuid[]) ON CONFLICT (outbox_id, token_id) DO NOTHING", [ids])
        db.run("UPDATE notification_outbox o SET expanded_at = now(), "
               "status = CASE WHEN EXISTS (SELECT 1 FROM push_deliveries d WHERE d.outbox_id = o.id) "
               "THEN 'pending' ELSE 'skipped' END, "
               "last_error = CASE WHEN EXISTS (SELECT 1 FROM push_deliveries d WHERE d.outbox_id = o.id) "
               "THEN NULL ELSE 'у студента нет устройств' END WHERE o.id = ANY(%s::uuid[])", [ids])
    return len(rows)


def _retry_wait(attempts, retry_after):
    wait = min(config.PUSH_RETRY_BASE * 2 ** max(attempts - 1, 0), config.PUSH_RETRY_MAX)
    return max(wait, retry_after or 0)


def send_due(db, sender, limit=None):
    """Отправляет доставки, которым пора. Возвращает число отправленных попыток."""
    db.run("UPDATE push_deliveries SET status = 'invalid', last_error = coalesce(last_error, 'токен удалён') "
           "WHERE status = 'pending' AND token_id IS NULL")
    with db.tx():
        batch = db.rows(
            "UPDATE push_deliveries d SET attempts = d.attempts + 1, "
            "next_attempt_at = now() + make_interval(secs => %s::double precision) "
            "FROM (SELECT id FROM push_deliveries WHERE status = 'pending' AND next_attempt_at <= now() "
            "      AND token_id IS NOT NULL ORDER BY next_attempt_at LIMIT %s::int FOR UPDATE SKIP LOCKED) due, "
            "notification_outbox o, push_tokens t "
            "WHERE d.id = due.id AND o.id = d.outbox_id AND t.id = d.token_id "
            "RETURNING d.id, d.attempts, d.platform, t.token, o.title, o.body, o.notification_id",
            [config.PUSH_LEASE, limit or config.PUSH_BATCH])
    if not batch:
        return 0
    by_id = {b["id"]: b for b in batch}
    messages = [Message(b["id"], b["platform"], b["token"], b["title"], b["body"],
                        {"notification_id": b["notification_id"] or "", "type": "schedule_change"}) for b in batch]
    try:
        results = sender.send(messages)
    except Exception as e:   # отправитель упал целиком: всё в повтор
        log.exception("отправка push")
        results = [Result(m.delivery_id, RETRY, f"{type(e).__name__}: {e}"[:200]) for m in messages]
    updates, invalid = [], []
    for r in results:
        attempts = by_id[r.delivery_id]["attempts"]
        if r.status == RETRY and attempts >= config.PUSH_MAX_ATTEMPTS:
            status = "failed"
        elif r.status == RETRY:
            status = "pending"
        else:
            status = r.status
        if status == INVALID:
            invalid.append(r.delivery_id)
        updates.append({"id": r.delivery_id, "status": status, "error": r.error,
                        "wait": _retry_wait(attempts, r.retry_after) if status == "pending" else 0})
        if r.status != SENT:
            log.info("push %s: %s %s", r.delivery_id, status, r.error)
    with db.tx():
        db.run("UPDATE push_deliveries d SET status = x.status, last_error = x.error, "
               "sent_at = CASE WHEN x.status = 'sent' THEN now() ELSE d.sent_at END, "
               "next_attempt_at = CASE WHEN x.status = 'pending' THEN now() + make_interval(secs => x.wait) "
               "ELSE d.next_attempt_at END "
               "FROM jsonb_to_recordset(%s::jsonb) AS x(id uuid, status text, error text, wait double precision) "
               "WHERE d.id = x.id", [updates])
        if invalid:   # недействительный токен больше не используем
            db.run("DELETE FROM push_tokens t USING push_deliveries d WHERE d.id = ANY(%s::uuid[]) "
                   "AND t.id = d.token_id", [_uuids(invalid)])
    return len(batch)


def finalize(db):
    """Закрывает строки очереди, у которых не осталось доставок в работе."""
    done = db.rows(
        "UPDATE notification_outbox o SET status = CASE WHEN s.sent > 0 THEN 'sent' ELSE 'failed' END, "
        "sent_at = s.first_sent, last_error = CASE WHEN s.sent = 0 THEN s.err END "
        "FROM (SELECT outbox_id, count(*) FILTER (WHERE status = 'sent') AS sent, "
        "             count(*) FILTER (WHERE status = 'pending') AS pending, min(sent_at) AS first_sent, "
        "             max(last_error) AS err "
        "      FROM push_deliveries WHERE outbox_id IN (SELECT id FROM notification_outbox "
        "        WHERE status = 'pending' AND expanded_at IS NOT NULL) GROUP BY outbox_id) s "
        "WHERE o.id = s.outbox_id AND s.pending = 0 RETURNING o.notification_id, o.status")
    sent = [d["notification_id"] for d in done if d["status"] == "sent" and d["notification_id"]]
    if sent:
        db.run("UPDATE notifications SET sent_at = now() WHERE id = ANY(%s::uuid[]) AND sent_at IS NULL",
               [_uuids(sent)])
    return len(done)


def deliver_once(db, sender, limit=None):
    """Один заход: разложить, отправить, закрыть. Возвращает объём сделанной работы."""
    return expand_outbox(db, limit) + send_due(db, sender, limit) + finalize(db)


def push_loop(db, sender, stop):
    """Отдельный поток Sync worker: «отправка push из очереди — постоянно» (раздел 8)."""
    while not stop.is_set():
        try:
            work = deliver_once(db, sender)
        except Exception:
            log.exception("цикл отправки push")
            db.close()
            work = 0
        stop.wait(0 if work else config.PUSH_TICK)
    db.close()
