"""Аватар на сервере: загрузка, перекодирование, лимиты размера и частоты, доступ только к своему."""
import http.client
import io
import urllib.error
import urllib.request
from urllib.parse import urlsplit

from PIL import Image

from app import avatar

ELENA = "?as=elena.smirnova@example.test"


def img(size=(600, 400), fmt="PNG", color=(232, 85, 60), **save):
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, fmt, **save)
    return buf.getvalue()


def send(base_url, path, method="GET", data=None, headers=None, token=None):
    h = dict(headers or {})
    if token:
        h["Authorization"] = "Bearer " + token
    req = urllib.request.Request(base_url + path, method=method, data=data, headers=h)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers


def declare(base_url, path, method, length, content_type):
    """Только заголовки с заявленным Content-Length, тело не отправляется: ответ возможен, лишь если сервер
    отказал до чтения. С телом сервер закрыл бы соединение раньше, чем клиент его дошлёт, и тест иногда падал бы."""
    u = urlsplit(base_url)
    c = http.client.HTTPConnection(u.hostname, u.port, timeout=10)
    try:
        c.putrequest(method, path)
        c.putheader("Content-Type", content_type)
        c.putheader("Content-Length", str(length))
        c.endheaders()
        r = c.getresponse()
        return r.status, r.read()
    finally:
        c.close()


def test_upload_is_reencoded_to_jpeg_256_and_only_owner_sees_it(db, base_url):
    status, body, _ = send(base_url, "/api/v1/me/avatar", "PUT", img(), {"Content-Type": "image/png"})
    assert status == 200, body
    status, data, h = send(base_url, "/api/v1/me/avatar")
    assert status == 200 and h["Content-Type"] == "image/jpeg"
    assert h["X-Content-Type-Options"] == "nosniff" and "default-src 'none'" in h["Content-Security-Policy"]
    assert "private" in h["Cache-Control"]
    out = Image.open(io.BytesIO(data))
    assert out.format == "JPEG" and out.size == (256, 256), "квадрат 256, JPEG"
    status, _, _ = send(base_url, "/api/v1/me/avatar", headers={"If-None-Match": h["ETag"]})
    assert status == 304, "не изменился — не качаем заново"
    status, _, _ = send(base_url, "/api/v1/me/avatar" + ELENA)
    assert status == 404, "у другого студента своего аватара нет, чужой не отдаётся"
    status, _, _ = send(base_url, "/api/v1/me/avatar", "DELETE")
    assert status == 200 and send(base_url, "/api/v1/me/avatar")[0] == 404


def test_exif_and_gps_are_stripped_and_appended_payload_dropped(db, base_url):
    exif = Image.Exif()
    exif[0x8825] = {1: "N", 2: (55.0, 44.0, 0.0), 3: "E", 4: (37.0, 36.0, 0.0)}   # GPS
    exif[0x010F] = "PhoneMaker"
    payload = b"<script>alert(1)</script><?php system($_GET['c']); ?>"
    data = img(fmt="JPEG", exif=exif.tobytes()) + payload   # «полиглот»: JPEG с приклеенным скриптом
    status, body, _ = send(base_url, "/api/v1/me/avatar", "PUT", data, {"Content-Type": "image/jpeg"})
    assert status == 200, body
    stored = send(base_url, "/api/v1/me/avatar")[1]
    assert not Image.open(io.BytesIO(stored)).getexif(), "метаданных (и GPS) нет"
    assert b"<script>" not in stored and b"<?php" not in stored, "в базе только наши байты"


def test_too_large_body_rejected_before_reading(db, base_url):
    status, body = declare(base_url, "/api/v1/me/avatar", "PUT", avatar.MAX_UPLOAD + 1, "image/jpeg")
    assert status == 413 and b"TOO_LARGE" in body
    # заявили мало, а шлём кусками без Content-Length: всё равно обрывается на лимите
    u = urlsplit(base_url)
    c = http.client.HTTPConnection(u.hostname, u.port, timeout=10)
    c.putrequest("PUT", "/api/v1/me/avatar")
    c.putheader("Transfer-Encoding", "chunked")
    c.endheaders()
    for size in (avatar.MAX_UPLOAD, 1):   # ровно на байт больше лимита; конца тела нет — сервер его не ждёт
        c.send(b"%x\r\n%s\r\n" % (size, b"\x00" * size))
    r = c.getresponse()
    assert r.status == 413
    c.close()
    assert send(base_url, "/api/v1/me/avatar")[0] == 404, "ничего не сохранилось"


def test_not_an_image_bomb_and_wrong_formats_rejected(db, base_url):
    cases = {
        "текст и SQL": b"'; DROP TABLE user_avatars; --",
        "SVG со скриптом": b'<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
        "GIF": img(fmt="GIF"),
        "битый PNG": img()[:200],
    }
    for name, data in cases.items():
        status, body, _ = send(base_url, "/api/v1/me/avatar", "PUT", data)
        assert status == 400 and b"BAD_IMAGE" in body, name
    # «бомба»: файл в несколько килобайт, а картинка 10 000 × 10 000
    buf = io.BytesIO()
    Image.new("1", (10000, 10000)).save(buf, "PNG")
    assert len(buf.getvalue()) < avatar.MAX_UPLOAD
    status, body, _ = send(base_url, "/api/v1/me/avatar", "PUT", buf.getvalue())
    assert status == 400 and b"BAD_IMAGE" in body, "размеры проверяются до декодирования"
    status, body, _ = send(base_url, "/api/v1/me/avatar", "PUT", img((16, 16)))
    assert status == 400 and b"BAD_IMAGE_SIZE" in body
    assert db.row("SELECT count(*) AS n FROM user_avatars")["n"] == 0


def test_upload_rate_limit_counts_failures_and_survives_delete(db, base_url):
    small = img((64, 64))
    for i in range(avatar.UPLOADS_PER_HOUR - 1):
        assert send(base_url, "/api/v1/me/avatar", "PUT", small)[0] == 200, i
    send(base_url, "/api/v1/me/avatar", "DELETE")   # удаление не сбрасывает счётчик
    assert send(base_url, "/api/v1/me/avatar", "PUT", b"not an image")[0] == 400   # неудачная тоже считается
    status, body, h = send(base_url, "/api/v1/me/avatar", "PUT", small)
    assert status == 429 and b"TOO_MANY_UPLOADS" in body and int(h["Retry-After"]) > 0
    assert send(base_url, "/api/v1/me/avatar" + ELENA, "PUT", small)[0] == 200, "лимит у каждого свой"


def test_needs_login_in_production_and_blocked_account(db, base_url, prod_url):
    assert send(prod_url, "/api/v1/me/avatar")[0] == 401
    assert send(prod_url, "/api/v1/me/avatar", "PUT", img())[0] == 401
    assert send(prod_url, "/api/v1/me/avatar?as=anna.ivanova@example.test")[0] == 401, "?as= только на стенде"
    db.run("UPDATE app_users SET account_status = 'deactivated' WHERE email = 'anna.ivanova@example.test'")
    assert send(base_url, "/api/v1/me/avatar", "PUT", img())[0] == 403


def test_json_endpoints_have_body_limit(db, base_url):
    status, body = declare(base_url, "/api/v1/homework", "POST", 70000, "application/json")
    assert status == 413 and b"TOO_LARGE" in body
