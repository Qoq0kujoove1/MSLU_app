"""Производительность и push (этап 4, docs/review-answers.md, разделы 8 и 10).

Провайдеры (FCM, APNs, Web Push) проверяются без сети: HTTP подменён
(httpx.MockTransport и поддельная сессия requests). Живые FCM/APNs не вызывались.
"""
import base64
import json
import os
import uuid

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec, rsa

from app import api, config, push, sync
from conftest import ANNA, DEMO_PASSWORD, GROUP_CODE, GROUP_ID, call

ANDROID = "fcm-token-" + "a" * 30


def load(db, source, now):
    with db.tx():
        return sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now)


def device(base_url, token, platform="android", device_id="phone-1"):
    return call(base_url, "/api/v1/devices", "POST", dict(platform=platform, token=token, device_id=device_id))


def one(db, sql, params=()):
    return db.row(sql, params)


# ---------- Кэш расписания ----------

def test_schedule_cache_hit_until_version_grows(db, base_url, source, now):
    load(db, source, now)
    _, first, h1 = call(base_url, "/api/v1/schedule")
    _, second, h2 = call(base_url, "/api/v1/schedule")
    assert (h1["X-Cache"], h2["X-Cache"]) == ("miss", "hit") and first["lessons"] == second["lessons"]
    source.get("t-1").update(room="999")
    load(db, source, now)   # версия 2
    _, third, h3 = call(base_url, "/api/v1/schedule")
    assert h3["X-Cache"] == "miss", "версия выросла — кэш сброшен"
    assert any(l["room"] == "999" for l in third["lessons"]) and third["sync"]["schedule_version"] == 2
    assert call(base_url, "/api/v1/schedule")[2]["X-Cache"] == "hit"


def test_etag_gives_short_304_until_version_grows(db, base_url, source, now):
    import urllib.error
    import urllib.request
    load(db, source, now)
    _, _, h = call(base_url, "/api/v1/schedule")
    etag = h["ETag"]

    def get(tag):
        req = urllib.request.Request(base_url + "/api/v1/schedule", headers={"If-None-Match": tag})
        try:
            with urllib.request.urlopen(req) as r:
                return r.status, r.read(), r.headers
        except urllib.error.HTTPError as e:
            return e.code, e.read(), e.headers
    status, body, _ = get(etag)
    assert status == 304 and body == b"", "версия та же — ответ без тела"
    source.get("t-1").update(room="999")
    load(db, source, now)
    status, body, headers = get(etag)
    assert status == 200 and headers["ETag"] != etag and b"999" in body


def test_cache_drops_old_versions_and_is_bounded():
    c = api.ScheduleCache(size=3)
    c.put(("g", 1, "a", "b", ()), ["v1"])
    c.put(("g", 2, "a", "b", ()), ["v2"])
    assert c.get(("g", 1, "a", "b", ())) is None and c.get(("g", 2, "a", "b", ())) == ["v2"]
    for i in range(5):
        c.put((f"other{i}", 1, "a", "b", ()), [i])
    assert len(c.items) == 3


# ---------- Массовая запись уведомлений ----------

def test_notifications_are_written_in_constant_number_of_queries(db, source, now, monkeypatch):
    """Число запросов к базе при рассылке не растёт с числом студентов."""
    def statements(n_extra):
        load(db, source, now)
        source.get("t-1")["room"] = f"r{n_extra}"
        calls = []
        for name in ("run", "rows"):
            orig = getattr(type(db), name)
            monkeypatch.setattr(db, name, lambda *a, _o=orig, **k: calls.append(1) or _o(db, *a, **k))
        load(db, source, now)
        monkeypatch.undo()
        return len(calls)

    small = statements(0)
    users = [str(uuid.uuid4()) for _ in range(40)]
    try:
        for i, uid in enumerate(users):
            db.run("INSERT INTO app_users (id, email, display_name, role) VALUES (%s::uuid, %s::text, 'Тест', 'student')",
                   [uid, f"bulk{i}@example.test"])
            db.run("INSERT INTO students (user_id, group_id) VALUES (%s::uuid, %s::uuid)", [uid, GROUP_ID])
        db.run("DELETE FROM notifications; DELETE FROM notification_outbox")
        big = statements(40)
        assert one(db, "SELECT count(*) AS n FROM notifications")["n"] == 44
        assert one(db, "SELECT count(*) AS n FROM notification_outbox WHERE notification_id IS NOT NULL")["n"] == 44
        assert big == small, f"запросов {big} при 44 студентах и {small} при 4"
    finally:
        db.run("DELETE FROM app_users WHERE id = ANY(%s::uuid[])", ["{" + ",".join(users) + "}"])


# ---------- Отправитель ----------

def change(db, source, now):
    load(db, source, now)
    source.get("t-2")["is_cancelled"] = True
    load(db, source, now)


def test_sender_retries_temporary_error_then_delivers(db, base_url, source, now):
    assert device(base_url, "flaky-" + ANDROID)[0] == 200
    change(db, source, now)
    sender = push.FakeSender()
    push.deliver_once(db, sender)
    d = one(db, "SELECT status, attempts, last_error, extract(epoch FROM next_attempt_at - now()) AS wait "
                "FROM push_deliveries")
    assert d["status"] == "pending" and d["attempts"] == 1 and "503" in d["last_error"]
    assert 25 < d["wait"] <= 30, "повтор через 30 с"
    assert one(db, "SELECT status FROM notification_outbox WHERE user_id = %s::uuid", [ANNA])["status"] == "pending"
    assert push.deliver_once(db, sender) == 0, "до срока повтора не трогаем"
    db.run("UPDATE push_deliveries SET next_attempt_at = now()")
    push.deliver_once(db, sender)
    d = one(db, "SELECT status, attempts, last_error FROM push_deliveries")
    assert (d["status"], d["attempts"], d["last_error"]) == ("sent", 2, None)
    o = one(db, "SELECT o.status, o.sent_at, n.sent_at AS note_sent FROM notification_outbox o "
                "JOIN notifications n ON n.id = o.notification_id WHERE o.user_id = %s::uuid", [ANNA])
    assert o["status"] == "sent" and o["sent_at"] and o["note_sent"]
    assert len(sender.sent) == 1 and sender.sent[0].title == "Пара отменена"


def test_sender_deletes_invalid_token_and_keeps_good_one(db, base_url, source, now):
    device(base_url, "invalid-" + ANDROID, device_id="old-phone")
    device(base_url, ANDROID, device_id="new-phone")
    change(db, source, now)
    push.deliver_once(db, push.FakeSender())
    assert [t["device_id"] for t in db.rows("SELECT device_id FROM push_tokens")] == ["new-phone"], \
        "недействительный токен удалён"
    rows = db.rows("SELECT status, token_id IS NULL AS gone, last_error FROM push_deliveries ORDER BY status")
    assert rows[0]["status"] == "invalid" and rows[0]["gone"] and rows[0]["last_error"] == "Unregistered"
    assert rows[1]["status"] == "sent"
    assert one(db, "SELECT status FROM notification_outbox WHERE user_id = %s::uuid", [ANNA])["status"] == "sent"


def test_only_invalid_token_fails_outbox_row(db, base_url, source, now):
    device(base_url, "invalid-" + ANDROID)
    change(db, source, now)
    push.deliver_once(db, push.FakeSender())
    o = one(db, "SELECT status, last_error FROM notification_outbox WHERE user_id = %s::uuid", [ANNA])
    assert o == {"status": "failed", "last_error": "Unregistered"}


def test_sender_gives_up_after_max_attempts(db, base_url, source, now, monkeypatch):
    monkeypatch.setattr(config, "PUSH_MAX_ATTEMPTS", 3)

    class Down:
        def send(self, messages):
            return [push.Result(m.delivery_id, push.RETRY, "FCM 503 UNAVAILABLE", retry_after=120) for m in messages]
    device(base_url, ANDROID)
    change(db, source, now)
    waits = []
    for _ in range(3):
        db.run("UPDATE push_deliveries SET next_attempt_at = now()")
        push.deliver_once(db, Down())
        waits.append(one(db, "SELECT extract(epoch FROM next_attempt_at - now()) AS w FROM push_deliveries")["w"])
    d = one(db, "SELECT status, attempts, last_error FROM push_deliveries")
    assert d == {"status": "failed", "attempts": 3, "last_error": "FCM 503 UNAVAILABLE"}
    assert 115 < waits[0] <= 120, "Retry-After провайдера сильнее нашей паузы"
    assert one(db, "SELECT status FROM notification_outbox WHERE user_id = %s::uuid", [ANNA])["status"] == "failed"


def test_sender_takes_batches_of_500(db, base_url):
    device(base_url, ANDROID)
    db.run("INSERT INTO notification_outbox (user_id, title, body) "
           "SELECT %s::uuid, 'Массовая новость', 'Текст' FROM generate_series(1, 1200)", [ANNA])

    class Counting:
        batches = []

        def send(self, messages):
            self.batches.append(len(messages))
            return [push.Result(m.delivery_id, push.SENT) for m in messages]
    sender = Counting()
    while push.deliver_once(db, sender):
        pass
    assert sender.batches == [500, 500, 200]
    assert one(db, "SELECT count(*) AS n FROM notification_outbox WHERE status = 'sent'")["n"] == 1200


def test_student_without_devices_is_skipped(db, source, now):
    change(db, source, now)
    push.deliver_once(db, push.FakeSender())
    assert one(db, "SELECT count(*) AS n FROM notification_outbox WHERE status <> 'skipped'")["n"] == 0


def test_router_reports_unconfigured_platform():
    r = push.Router({"android": push.FakeSender()}).send([push.Message("1", "ios", "a" * 64, "t", "b"),
                                                          push.Message("2", "android", ANDROID, "t", "b")])
    assert {x.delivery_id: x.status for x in r} == {"1": push.FAILED, "2": push.SENT}
    assert "ios" in r[1].error


# ---------- Регистрация устройства ----------

def test_device_registration_validates_and_moves_token(db, base_url):
    assert device(base_url, "short")[0] == 400
    assert device(base_url, "z" * 64, platform="ios")[0] == 400, "токен APNs — hex"
    assert device(base_url, {"endpoint": "http://x", "keys": {"p256dh": "a", "auth": "b"}}, platform="web")[0] == 400
    assert device(base_url, ANDROID, device_id="")[0] == 400
    sub = {"endpoint": "https://push.example/abc", "keys": {"p256dh": "BPk", "auth": "xyz"}, "extra": 1}
    assert device(base_url, sub, platform="web", device_id="safari")[0] == 200
    stored = one(db, "SELECT platform, token FROM push_tokens WHERE device_id = 'safari'")
    assert stored["platform"] == "web" and json.loads(stored["token"]) == {k: sub[k] for k in ("endpoint", "keys")}
    device(base_url, ANDROID)
    device(base_url, ANDROID.replace("a", "b"))   # тот же телефон, новый токен
    assert one(db, "SELECT count(*) AS n FROM push_tokens WHERE device_id = 'phone-1'")["n"] == 1
    status, _, _ = call(base_url, "/api/v1/devices?as=elena.smirnova@example.test", "POST",
                        {"platform": "android", "token": ANDROID.replace("a", "b"), "device_id": "phone-1"})
    assert status == 200
    owners = db.rows("SELECT u.email FROM push_tokens t JOIN app_users u ON u.id = t.user_id "
                     "WHERE t.token = %s::text", [ANDROID.replace("a", "b")])
    assert [o["email"] for o in owners] == ["elena.smirnova@example.test"], "телефон сменил владельца"


def test_logout_removes_device_push_token(db, base_url):
    _, tokens, _ = call(base_url, "/api/v1/auth/login", "POST",
                        {"login": "anna.ivanova", "password": DEMO_PASSWORD, "device_id": "phone-9"})
    status, body, _ = call(base_url, "/api/v1/devices", "POST", {"platform": "android", "token": ANDROID},
                           token=tokens["access_token"])
    assert status == 200 and body["device_id"] == "phone-9", "устройство берётся из сессии"
    call(base_url, "/api/v1/auth/logout", "POST", {}, token=tokens["access_token"])
    assert one(db, "SELECT count(*) AS n FROM push_tokens")["n"] == 0, "после выхода push на телефон не идёт"


# ---------- FCM, APNs, Web Push без сети ----------

def _pem(key):
    return key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                             serialization.NoEncryption()).decode()


def test_fcm_sender_requests_and_error_mapping():
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    cred = {"project_id": "mslu-app", "client_email": "push@mslu-app.iam.gserviceaccount.com",
            "token_uri": "https://oauth2.googleapis.com/token", "private_key": _pem(key)}
    seen, tokens = [], iter(["at-1", "at-2"])

    def handler(req):
        if req.url.host == "oauth2.googleapis.com":
            assertion = dict(x.split("=") for x in req.content.decode().split("&"))["assertion"]
            claims = jwt.decode(assertion, key.public_key(), algorithms=["RS256"], audience=cred["token_uri"])
            assert claims["scope"] == push.FcmSender.SCOPE
            return httpx.Response(200, json={"access_token": next(tokens), "expires_in": 3600})
        body = json.loads(req.content)["message"]
        seen.append((req.headers["authorization"], body["token"]))
        t = body["token"]
        if t == "expired-auth" and req.headers["authorization"] == "Bearer at-1":
            return httpx.Response(401, json={"error": {"status": "UNAUTHENTICATED"}})
        if t == "gone":
            return httpx.Response(404, json={"error": {"status": "NOT_FOUND", "details": [{"errorCode": "UNREGISTERED"}]}})
        if t == "busy":
            return httpx.Response(503, headers={"Retry-After": "7"}, json={"error": {"status": "UNAVAILABLE"}})
        if t == "bad-payload":
            return httpx.Response(400, json={"error": {"status": "INVALID_ARGUMENT", "message": "data too big"}})
        assert body["notification"] == {"title": "Пара отменена", "body": "текст"} and body["data"]["type"] == "x"
        return httpx.Response(200, json={"name": "projects/mslu-app/messages/1"})

    s = push.FcmSender(cred, client=httpx.Client(transport=httpx.MockTransport(handler)), workers=1)
    msgs = [push.Message(t, "android", t, "Пара отменена", "текст", {"type": "x"})
            for t in ("ok", "gone", "busy", "bad-payload", "expired-auth")]
    res = {r.delivery_id: r for r in s.send(msgs)}
    assert {k: v.status for k, v in res.items()} == {"ok": "sent", "gone": "invalid", "busy": "retry",
                                                     "bad-payload": "failed", "expired-auth": "sent"}
    assert res["busy"].retry_after == 7
    assert ("Bearer at-2", "expired-auth") in seen, "на 401 токен доступа обновлён и запрос повторён"


def test_apns_sender_requests_and_error_mapping():
    key = ec.generate_private_key(ec.SECP256R1())
    issued = []

    def handler(req):
        token = req.headers["authorization"].removeprefix("bearer ")
        claims = jwt.decode(token, key.public_key(), algorithms=["ES256"])
        issued.append(claims["iat"])
        assert jwt.get_unverified_header(token)["kid"] == "KEY123" and claims["iss"] == "TEAM99"
        assert req.headers["apns-topic"] == "ru.mslu.app" and req.headers["apns-push-type"] == "alert"
        assert req.url.host == "api.sandbox.push.apple.com"
        dev = req.url.path.rsplit("/", 1)[1]
        payload = json.loads(req.content)
        assert payload["aps"]["alert"]["title"] == "Перенос пары"
        if dev.startswith("1"):
            return httpx.Response(410, json={"reason": "Unregistered"})
        if dev.startswith("2"):
            return httpx.Response(429, json={"reason": "TooManyRequests"})
        if dev.startswith("3") and len(issued) == 1:
            return httpx.Response(403, json={"reason": "ExpiredProviderToken"})
        return httpx.Response(200)

    s = push.ApnsSender(_pem(key), "KEY123", "TEAM99", "ru.mslu.app", sandbox=True,
                        client=httpx.Client(transport=httpx.MockTransport(handler)), workers=1)
    ids = {"0" * 64: "sent", "1" * 64: "invalid", "2" * 64: "retry", "not-hex/../x": "invalid"}
    res = {r.delivery_id: r.status for r in s.send([push.Message(t, "ios", t, "Перенос пары", "b") for t in ids])}
    assert res == ids
    s2 = push.ApnsSender(_pem(key), "KEY123", "TEAM99", "ru.mslu.app", sandbox=True,
                         client=httpx.Client(transport=httpx.MockTransport(handler)), workers=1)
    issued.clear()
    assert s2.send([push.Message("x", "ios", "3" * 64, "Перенос пары", "b")])[0].status == "sent", \
        "ExpiredProviderToken — новый JWT и повтор"


class FakeResponse:
    """Как requests.Response: pywebpush читает status_code, reason, text."""

    def __init__(self, status):
        self.status_code, self.text, self.headers = status, "", {}
        self.reason = {201: "Created", 410: "Gone", 503: "Service Unavailable"}.get(status, "")


class FakeSession:
    def __init__(self):
        self.calls = []

    def post(self, url, data=None, headers=None, timeout=None, **kw):
        self.calls.append((url, headers, data))
        if "gone" in url:
            return FakeResponse(410)
        if "busy" in url:
            return FakeResponse(503)
        return FakeResponse(201)


def _subscription(name):
    client_key = ec.generate_private_key(ec.SECP256R1())
    p256dh = client_key.public_key().public_bytes(serialization.Encoding.X962,
                                                  serialization.PublicFormat.UncompressedPoint)
    b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
    return json.dumps({"endpoint": f"https://web.push.apple.com/{name}", "keys": {"p256dh": b64(p256dh),
                                                                                  "auth": b64(os.urandom(16))}})


def test_webpush_sender_encrypts_signs_and_maps_errors():
    vapid = _pem(ec.generate_private_key(ec.SECP256R1()))
    session = FakeSession()
    s = push.WebPushSender(vapid, "mailto:support@mslu.example", session=session, workers=1)
    msgs = [push.Message(n, "web", _subscription(n), "Замена аудитории", "b") for n in ("ok", "gone", "busy")]
    msgs.append(push.Message("broken", "web", "{не json", "t", "b"))
    res = {r.delivery_id: r.status for r in s.send(msgs)}
    assert res == {"ok": "sent", "gone": "invalid", "busy": "retry", "broken": "invalid"}
    url, headers, data = session.calls[0]
    assert headers["content-encoding"] == "aes128gcm" and headers["authorization"].startswith("vapid t=")
    assert "Замена аудитории".encode() not in data, "текст уходит зашифрованным"
    pub = push.vapid_public_key(vapid)
    assert len(base64.urlsafe_b64decode(pub + "==")) == 65, "applicationServerKey — точка P-256 без сжатия"
