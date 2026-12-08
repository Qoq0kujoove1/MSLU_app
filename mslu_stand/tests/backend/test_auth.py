"""Вход через AD и сессии (этап 1, docs/review-answers.md, разделы 1–2).

AD — имитация (mslu_fake.ad_accounts) за интерфейсом Directory. Настоящая
реализация LdapDirectory проверяется на встроенной имитации сервера ldap3.
"""
import datetime as dt
import hashlib
import logging
import secrets

import jwt
import pytest

from app import directory as d
from app.auth import TokenSigner
from app.directory import FakeDirectory
from conftest import DEMO_PASSWORD, call

ANNA, ANNA_EMAIL = "anna.ivanova", "anna.ivanova@example.test"


def login(url, user=ANNA, password=DEMO_PASSWORD, **extra):
    return call(url, "/api/v1/auth/login", "POST", dict(login=user, password=password, **extra))


def refresh(url, token):
    return call(url, "/api/v1/auth/refresh", "POST", {"refresh_token": token})


def code(body):
    return body["error"]["code"]


@pytest.fixture()
def ad(db):
    """Имитация AD. После теста пароль Анны снова демо-пароль."""
    fake = FakeDirectory(db)
    yield fake
    fake.set_password(ANNA, DEMO_PASSWORD)


def test_login_success_issues_tokens_and_session(db, base_url, ad):
    status, body, _ = login(base_url, "Anna.Ivanova@mslu.ru", device_id="phone-1", device_name="iPhone")
    assert status == 200 and body["token_type"] == "Bearer" and body["user"]["email"] == ANNA_EMAIL
    assert body["expires_in"] == 8 * 3600, "токен доступа живёт 8 часов по умолчанию"
    assert jwt.get_unverified_header(body["access_token"])["alg"] == "EdDSA"
    claims = jwt.decode(body["access_token"], options={"verify_signature": False})
    user_id = db.row("SELECT id FROM app_users WHERE email = %s::text", [ANNA_EMAIL])["id"]
    assert claims["sub"] == user_id and claims["exp"] - claims["iat"] == 8 * 3600

    s = db.row("SELECT refresh_token_hash, device_id, pwd_last_set, "
               "extract(epoch FROM expires_at - now()) / 86400 AS days FROM sessions WHERE id = %s::uuid",
               [claims["sid"]])
    assert s["refresh_token_hash"] == hashlib.sha256(body["refresh_token"].encode()).hexdigest()
    assert body["refresh_token"] not in str(s), "в базе только хеш refresh"
    assert s["device_id"] == "phone-1" and 29.9 < s["days"] <= 30
    assert dt.datetime.fromisoformat(s["pwd_last_set"]) == ad.account(ANNA).pwd_last_set

    status, me, _ = call(base_url, "/api/v1/me", token=body["access_token"])
    assert status == 200 and me["email"] == ANNA_EMAIL


def test_login_failures(db, base_url):
    wrong = login(base_url, password="not-the-password")
    unknown = login(base_url, user="nobody.here")
    assert wrong[0] == unknown[0] == 401 and code(wrong[1]) == "INVALID_CREDENTIALS"
    assert wrong[1] == unknown[1], "по ответу не понять, есть ли такой логин"
    assert login(base_url, password="")[0] == 400
    assert call(base_url, "/api/v1/auth/login", "POST", {"login": ANNA})[0] == 400
    assert login(base_url, user="a*)(uid=*")[0] == 400, "фильтр LDAP из логина не собрать"
    status, body, _ = login(base_url, user="irina.pavlova")
    assert status == 403 and code(body) == "STUDENTS_ONLY", "преподаватели — после MVP"
    db.run("UPDATE app_users SET account_status = 'deactivated' WHERE email = %s::text", [ANNA_EMAIL])
    status, body, _ = login(base_url)
    assert status == 403 and code(body) == "ACCOUNT_DISABLED"
    assert db.row("SELECT count(*) AS n FROM sessions")["n"] == 0


def test_without_stand_mode_api_needs_token(db, prod_url):
    status, body, headers = call(prod_url, "/api/v1/me")
    assert status == 401 and code(body) == "AUTH_REQUIRED" and headers["WWW-Authenticate"].startswith("Bearer")
    assert call(prod_url, f"/api/v1/me?as={ANNA_EMAIL}")[0] == 401, "?as= работает только на стенде"
    for path in ("/stand/overview", "/db", "/"):
        assert call_raw_status(prod_url + path) == 404, f"{path} есть только на стенде"

    _, tokens, _ = login(prod_url)
    status, me, _ = call(prod_url, "/api/v1/me?as=elena.smirnova@example.test", token=tokens["access_token"])
    assert status == 200 and me["email"] == ANNA_EMAIL, "с токеном ?as= игнорируется"

    claims = jwt.decode(tokens["access_token"], options={"verify_signature": False})
    forged, _ = TokenSigner().issue(claims["sub"], claims["sid"], 3600)
    status, body, _ = call(prod_url, "/api/v1/me", token=forged)
    assert status == 401 and code(body) == "TOKEN_INVALID", "токен, подписанный чужим ключом"


def call_raw_status(url):
    import urllib.error
    import urllib.request
    try:
        with urllib.request.urlopen(url) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def test_stand_mode_keeps_as_param(db, base_url):
    status, me, _ = call(base_url, "/api/v1/me?as=elena.smirnova@example.test")
    assert status == 200 and me["email"] == "elena.smirnova@example.test"


def test_refresh_rotates_token(db, base_url):
    _, first, _ = login(base_url)
    status, second, _ = refresh(base_url, first["refresh_token"])
    assert status == 200 and second["refresh_token"] != first["refresh_token"]
    assert call(base_url, "/api/v1/me", token=second["access_token"])[0] == 200
    old_hash = hashlib.sha256(first["refresh_token"].encode()).hexdigest()
    assert db.row("SELECT count(*) AS n FROM session_refresh_history WHERE token_hash = %s::text", [old_hash])["n"] == 1
    assert db.row("SELECT refreshed_at IS NOT NULL AS ok FROM sessions")["ok"]


def test_reused_refresh_closes_whole_session(db, base_url):
    _, first, _ = login(base_url)
    _, second, _ = refresh(base_url, first["refresh_token"])
    status, body, _ = refresh(base_url, first["refresh_token"])
    assert status == 401 and code(body) == "REFRESH_REUSED"
    status, body, _ = refresh(base_url, second["refresh_token"])
    assert status == 401 and code(body) == "SESSION_REVOKED", "новый refresh тоже не работает"
    status, body, _ = call(base_url, "/api/v1/me", token=second["access_token"])
    assert status == 401 and code(body) == "SESSION_REVOKED", "и токен доступа отозван сразу"
    assert db.row("SELECT revoke_reason FROM sessions")["revoke_reason"] == "refresh_reused"


def test_password_change_in_ad_closes_session_on_refresh(db, base_url, ad):
    _, tokens, _ = login(base_url)
    ad.set_password(ANNA, "new-password-1")
    assert call(base_url, "/api/v1/me", token=tokens["access_token"])[0] == 200, \
        "до продления (или часовой сверки) токен доступа ещё работает"
    status, body, _ = refresh(base_url, tokens["refresh_token"])
    assert status == 401 and code(body) == "PASSWORD_CHANGED"
    assert call(base_url, "/api/v1/me", token=tokens["access_token"])[0] == 401
    assert login(base_url)[0] == 401, "старый пароль не подходит"
    status, again, _ = login(base_url, password="new-password-1")
    assert status == 200 and refresh(base_url, again["refresh_token"])[0] == 200


def test_locked_or_disabled_account(db, base_url, ad):
    _, tokens, _ = login(base_url)
    ad.set_flags(ANNA, locked=True)
    status, body, _ = refresh(base_url, tokens["refresh_token"])
    assert status == 403 and code(body) == "ACCOUNT_DISABLED"
    assert db.row("SELECT revoke_reason FROM sessions")["revoke_reason"] == "account_disabled"
    assert call(base_url, "/api/v1/me", token=tokens["access_token"])[0] == 401
    status, body, _ = login(base_url)
    assert status == 403 and code(body) == "ACCOUNT_LOCKED"
    ad.set_flags(ANNA, locked=False, disabled=True)
    status, body, _ = login(base_url)
    assert status == 403 and code(body) == "ACCOUNT_DISABLED"


def test_logout(db, base_url):
    _, tokens, _ = login(base_url, device_id="phone-1")
    status, _, _ = call(base_url, "/api/v1/auth/logout", "POST", {}, token=tokens["access_token"])
    assert status == 200 and db.row("SELECT count(*) AS n FROM sessions")["n"] == 0, "сессия устройства удалена"
    assert call(base_url, "/api/v1/me", token=tokens["access_token"])[0] == 401
    status, body, _ = refresh(base_url, tokens["refresh_token"])
    assert status == 401 and code(body) == "REFRESH_INVALID"
    _, tokens, _ = login(base_url)
    call(base_url, "/api/v1/auth/logout", "POST", {"refresh_token": tokens["refresh_token"]})
    assert db.row("SELECT count(*) AS n FROM sessions")["n"] == 0, "выход по refresh, если доступ уже истёк"


def test_second_login_on_same_device_replaces_session(db, base_url):
    login(base_url, device_id="phone-1")
    login(base_url, device_id="phone-1")
    login(base_url, device_id="tablet")
    assert db.row("SELECT count(*) AS n FROM sessions")["n"] == 2


def test_expired_refresh(db, base_url):
    _, tokens, _ = login(base_url)
    db.run("UPDATE sessions SET expires_at = now() - interval '1 second'")
    status, body, _ = refresh(base_url, tokens["refresh_token"])
    assert status == 401 and code(body) == "REFRESH_EXPIRED"


def test_expired_access_token(db, base_url, stand_app):
    _, tokens, _ = login(base_url)
    claims = jwt.decode(tokens["access_token"], options={"verify_signature": False})
    expired, _ = stand_app.state.auth.signer.issue(claims["sub"], claims["sid"], -10)
    status, body, headers = call(base_url, "/api/v1/me", token=expired)
    assert status == 401 and code(body) == "TOKEN_EXPIRED" and "invalid_token" in headers["WWW-Authenticate"]
    status, _, _ = call(base_url, "/api/v1/auth/logout", "POST", {}, token=expired)
    assert status == 200 and db.row("SELECT count(*) AS n FROM sessions")["n"] == 0, "выйти можно и с истёкшим"


def test_session_record_is_checked_on_every_request(db, base_url):
    _, tokens, _ = login(base_url)
    assert call(base_url, "/api/v1/schedule", token=tokens["access_token"])[0] == 200
    db.run("UPDATE sessions SET revoked_at = now()")
    status, body, _ = call(base_url, "/api/v1/schedule", token=tokens["access_token"])
    assert status == 401 and code(body) == "SESSION_REVOKED", "отзыв действует сразу, без ожидания 8 часов"


def test_ad_down_on_refresh_keeps_session(db, base_url):
    _, tokens, _ = login(base_url)
    db.run("UPDATE mslu_fake.control SET value = 'down' WHERE key = 'ad_mode'")
    status, body, headers = refresh(base_url, tokens["refresh_token"])
    assert status == 503 and code(body) == "DIRECTORY_UNAVAILABLE" and headers["Retry-After"]
    assert login(base_url)[0] == 503
    db.run("UPDATE mslu_fake.control SET value = 'ok' WHERE key = 'ad_mode'")
    assert refresh(base_url, tokens["refresh_token"])[0] == 200, "сбой AD не выкинул студента"


def test_password_is_never_stored_or_logged(db, base_url, ad, caplog, capfd):
    good, bad = "Pw-" + secrets.token_hex(8), "Bad-" + secrets.token_hex(8)
    ad.set_password(ANNA, good)
    loggers = [logging.getLogger(n) for n in ("", "uvicorn", "uvicorn.error", "uvicorn.access", "mslu")]
    levels = [lg.level for lg in loggers]
    for lg in loggers:
        lg.setLevel(logging.DEBUG)
    caplog.set_level(logging.DEBUG)
    try:
        assert login(base_url, password=bad)[0] == 401
        status, tokens, _ = login(base_url, password=good)
        assert status == 200
        refresh(base_url, tokens["refresh_token"])
        call(base_url, "/api/v1/auth/logout", "POST", {}, token=tokens["access_token"])
    finally:
        for lg, level in zip(loggers, levels):
            lg.setLevel(level)
    out = capfd.readouterr()
    logged = caplog.text + "".join(f"{r.msg}{r.args}{r.exc_text}" for r in caplog.records) + out.out + out.err
    assert "вход anna.ivanova: ok" in logged and "вход anna.ivanova: invalid" in logged, "логи перехвачены"
    assert good not in logged and bad not in logged, "пароль не попал в логи"

    tables = db.rows("SELECT table_schema || '.' || table_name AS t FROM information_schema.tables "
                     "WHERE table_schema IN ('public', 'mslu_fake') AND table_type = 'BASE TABLE'")
    for t in tables:
        schema, name = t["t"].split(".")
        hit = db.row(f'SELECT count(*) AS n FROM "{schema}"."{name}" x WHERE x::text LIKE %s::text OR x::text LIKE %s::text',
                     [f"%{good}%", f"%{bad}%"])
        assert hit["n"] == 0, f"пароль нашёлся в {t['t']}"


def test_fake_directory_changes_since(db, ad):
    since = dt.datetime.fromisoformat(db.row("SELECT clock_timestamp() AS t")["t"])
    ad.set_flags("elena.smirnova", disabled=True)
    changed = ad.changes_since(since)
    assert [a.login for a in changed] == ["elena.smirnova"] and changed[0].disabled


# ---------- LdapDirectory на имитации сервера ldap3 ----------

BASE = "ou=students,dc=mslu,dc=test"


@pytest.fixture()
def ldap_dir():
    import ldap3
    server = ldap3.Server("mock_ad")
    admin = ldap3.Connection(server, client_strategy=ldap3.MOCK_SYNC)
    admin.strategy.add_entry("cn=svc,dc=mslu,dc=test", {"userPassword": "svc-secret", "sAMAccountName": "svc"})
    set_2026_11_01 = (dt.datetime(2026, 11, 1, tzinfo=dt.timezone.utc) - d.FILETIME_EPOCH) // dt.timedelta(microseconds=1) * 10
    admin.strategy.add_entry(f"cn=anna.ivanova,{BASE}", {
        "objectClass": "user", "sAMAccountName": "anna.ivanova", "userPassword": "anna-secret",
        "pwdLastSet": str(set_2026_11_01), "userAccountControl": "512", "lockoutTime": "0",
        "whenChanged": "20261117090000.0Z"})
    admin.strategy.add_entry(f"cn=old.student,{BASE}", {
        "objectClass": "user", "sAMAccountName": "old.student", "userPassword": "x",
        "pwdLastSet": "0", "userAccountControl": "514", "lockoutTime": "0", "whenChanged": "20261001000000.0Z"})
    return d.LdapDirectory("", BASE, "cn=svc,dc=mslu,dc=test", "svc-secret", "cn={login}," + BASE,
                           server=server, client_strategy=ldap3.MOCK_SYNC)


def test_ldap_directory_bind_and_status(ldap_dir):
    assert ldap_dir.authenticate("Anna.Ivanova", "anna-secret") == d.OK
    assert ldap_dir.authenticate("anna.ivanova", "wrong") == d.INVALID
    assert ldap_dir.authenticate("anna.ivanova", "") == d.INVALID, "пустой пароль — не анонимный вход"
    assert ldap_dir.authenticate("*)(cn=*", "x") == d.INVALID
    anna = ldap_dir.account("anna.ivanova")
    assert anna.pwd_last_set == dt.datetime(2026, 11, 1, tzinfo=dt.timezone.utc) and anna.active
    assert anna.when_changed == dt.datetime(2026, 11, 17, 9, 0, tzinfo=dt.timezone.utc)
    old = ldap_dir.account("old.student")
    assert old.disabled and old.pwd_last_set is None
    assert ldap_dir.account("nobody") is None


def test_ldap_bind_failure_codes_and_only_ldaps():
    msg = "80090308: LdapErr: DSID-0C09044E, comment: AcceptSecurityContext error, data {}, v4563"
    assert d.bind_failure({"result": 49, "message": msg.format("52e")}) == d.INVALID
    assert d.bind_failure({"result": 49, "message": msg.format("533")}) == d.DISABLED
    assert d.bind_failure({"result": 49, "message": msg.format("775")}) == d.LOCKED
    with pytest.raises(d.DirectoryUnavailable):
        d.bind_failure({"result": 52, "description": "unavailable"})
    with pytest.raises(ValueError):
        d.LdapDirectory("ldap://dc1.mslu.local", BASE, "svc", "x", "{login}@mslu.local")
    assert d.to_generalized_time(dt.datetime(2026, 11, 17, 12, 0, tzinfo=dt.timezone.utc)) == "20261117120000.0Z"
