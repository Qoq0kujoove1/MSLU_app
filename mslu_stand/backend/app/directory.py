"""Каталог учётных записей вуза (Active Directory).

Пароль проверяет только AD: сервер делает LDAP bind под логином студента и
сразу забывает пароль (docs/review-answers.md, раздел 1). У AD мы читаем
только статус учётки: дату смены пароля (pwdLastSet), отключена ли она или
заблокирована, и кто изменился с момента X (whenChanged).

Код входа знает только интерфейс Directory. На стенде за ним стоит
FakeDirectory (таблица mslu_fake.ad_accounts), в настоящем развёртывании —
LdapDirectory (ldap3, только LDAPS). Пароль ни одна реализация не логирует
и не сохраняет.
"""
import base64
import datetime as dt
import hashlib
import hmac
import os
import re
import ssl
import time
from dataclasses import dataclass
from typing import Protocol

OK, INVALID, DISABLED, LOCKED = "ok", "invalid", "disabled", "locked"
LOGIN_RE = re.compile(r"[a-z0-9][a-z0-9._-]{0,63}")
UTC = dt.timezone.utc


class DirectoryUnavailable(Exception):
    """AD не ответил: сеть, таймаут, контроллер домена недоступен."""


@dataclass(frozen=True)
class Account:
    login: str
    pwd_last_set: dt.datetime | None
    disabled: bool
    locked: bool
    when_changed: dt.datetime | None = None

    @property
    def active(self):
        return not (self.disabled or self.locked)


def normalize_login(raw):
    """«Anna.Ivanova», «anna.ivanova@mslu.ru», «MSLU\\anna.ivanova» → «anna.ivanova».

    Всё, что не похоже на логин, — None: такой строки не будет ни в фильтре LDAP,
    ни в запросе к базе.
    """
    s = str(raw or "").strip().lower()
    s = s.rsplit("\\", 1)[-1].split("@", 1)[0]
    return s if LOGIN_RE.fullmatch(s) else None


class Directory(Protocol):
    def authenticate(self, login: str, password: str) -> str:
        """LDAP bind под логином студента: OK, INVALID, DISABLED или LOCKED."""
        ...

    def account(self, login: str) -> Account | None:
        """Статус учётки служебной учёткой (только чтение)."""
        ...

    def changes_since(self, since: dt.datetime) -> list[Account]:
        """Учётки, у которых whenChanged позже since (часовая сверка)."""
        ...


# ---------- Имитация AD для стенда ----------

def hash_password(password, salt=None, iterations=200_000):
    salt = salt or os.urandom(16)
    h = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, iterations)
    return f"pbkdf2_sha256${iterations}${base64.b64encode(salt).decode()}${base64.b64encode(h).decode()}"


def verify_password(password, stored):
    try:
        _, iterations, salt, expected = stored.split("$")
        h = hashlib.pbkdf2_hmac("sha256", password.encode(), base64.b64decode(salt), int(iterations))
    except ValueError:
        return False
    return hmac.compare_digest(base64.b64encode(h).decode(), expected)


_DUMMY_HASH = hash_password("unused", b"timing-equalizer")


def _ts(v):
    return dt.datetime.fromisoformat(v) if v else None


class FakeDirectory:
    """AD стенда: таблица mslu_fake.ad_accounts и режим mslu_fake.control.ad_mode (ok / down)."""

    def __init__(self, db, delay=0.0):
        self.db = db
        self.delay = delay   # имитация задержки AD (нагрузочный тест: 0,3 с)

    def _check(self):
        if self.delay:
            time.sleep(self.delay)
        r = self.db.row("SELECT value FROM mslu_fake.control WHERE key = 'ad_mode'")
        if r and r["value"] == "down":
            raise DirectoryUnavailable("AD вуза не отвечает")

    def _row(self, login):
        return self.db.row(
            "SELECT sam_account_name, password_hash, pwd_last_set, disabled, locked, when_changed "
            "FROM mslu_fake.ad_accounts WHERE sam_account_name = %s::text", [login])

    @staticmethod
    def _account(r):
        return Account(r["sam_account_name"], _ts(r["pwd_last_set"]), r["disabled"], r["locked"],
                       _ts(r["when_changed"]))

    def authenticate(self, login, password):
        self._check()
        login = normalize_login(login)
        r = self._row(login) if login else None
        # Хеш считается и для несуществующего логина: по времени ответа не понять, есть ли учётка.
        if not verify_password(password or "", r["password_hash"] if r else _DUMMY_HASH) or not r or not password:
            return INVALID
        if r["disabled"]:
            return DISABLED
        if r["locked"]:
            return LOCKED
        return OK

    def account(self, login):
        self._check()
        login = normalize_login(login)
        r = self._row(login) if login else None
        return self._account(r) if r else None

    def changes_since(self, since):
        self._check()
        rows = self.db.rows(
            "SELECT sam_account_name, password_hash, pwd_last_set, disabled, locked, when_changed "
            "FROM mslu_fake.ad_accounts WHERE when_changed > %s::timestamptz ORDER BY when_changed", [since])
        return [self._account(r) for r in rows]

    # Действия «администратора AD» на стенде и в тестах.
    def set_password(self, login, password):
        self.db.run("UPDATE mslu_fake.ad_accounts SET password_hash = %s::text, pwd_last_set = clock_timestamp() "
                    "WHERE sam_account_name = %s::text", [hash_password(password), login])

    def set_flags(self, login, disabled=None, locked=None):
        self.db.run("UPDATE mslu_fake.ad_accounts SET disabled = coalesce(%s::boolean, disabled), "
                    "locked = coalesce(%s::boolean, locked) WHERE sam_account_name = %s::text",
                    [disabled, locked, login])


# ---------- Настоящий AD через ldap3 ----------

UAC_ACCOUNTDISABLE = 0x2
FILETIME_EPOCH = dt.datetime(1601, 1, 1, tzinfo=UTC)
ATTRS = ["sAMAccountName", "pwdLastSet", "userAccountControl", "lockoutTime", "whenChanged"]


def _first(v):
    if isinstance(v, (list, tuple)):
        v = v[0] if v else None
    return v.decode() if isinstance(v, bytes) else v


def filetime(v):
    """pwdLastSet и lockoutTime в AD — число интервалов по 100 нс с 1601 года. 0 — «не задано»."""
    v = _first(v)
    if v is None or isinstance(v, dt.datetime):
        return v if not (isinstance(v, dt.datetime) and v.year <= 1601) else None
    n = int(v)
    return FILETIME_EPOCH + dt.timedelta(microseconds=n // 10) if n > 0 else None


def generalized_time(v):
    """whenChanged: «20261117093000.0Z» → datetime UTC."""
    v = _first(v)
    if v is None or isinstance(v, dt.datetime):
        return v
    return dt.datetime.strptime(v.split(".")[0].rstrip("Z"), "%Y%m%d%H%M%S").replace(tzinfo=UTC)


def to_generalized_time(t):
    return t.astimezone(UTC).strftime("%Y%m%d%H%M%S.0Z")


def account_from_entry(attrs):
    uac = int(_first(attrs.get("userAccountControl")) or 0)
    return Account(login=str(_first(attrs.get("sAMAccountName"))).lower(),
                   pwd_last_set=filetime(attrs.get("pwdLastSet")),
                   disabled=bool(uac & UAC_ACCOUNTDISABLE),
                   locked=filetime(attrs.get("lockoutTime")) is not None,
                   when_changed=generalized_time(attrs.get("whenChanged")))


def bind_failure(result):
    """Код отказа bind. AD пишет причину в сообщении: data 52e — неверный пароль,
    533 — учётка отключена, 775 — заблокирована, 532/773 — пароль истёк или его нужно сменить."""
    if result.get("result") != 49:   # не invalidCredentials: сервер занят, недоступен и т. п.
        raise DirectoryUnavailable(f"LDAP bind: {result.get('description')}")
    msg = str(result.get("message") or "")
    if "data 533" in msg:
        return DISABLED
    if "data 775" in msg:
        return LOCKED
    return INVALID


class LdapDirectory:
    """AD вуза по LDAPS. Вход — bind под учёткой студента, чтение статуса — служебной учёткой.

    user_bind — шаблон имени для bind студента: «{login}@mslu.local» (UPN) или DN.
    """

    def __init__(self, url, base_dn, service_user, service_password, user_bind, ca_file=None,
                 connect_timeout=5, receive_timeout=10, server=None, client_strategy=None):
        import ldap3
        self.ldap3 = ldap3
        if server is None:
            if not url.lower().startswith("ldaps://"):
                raise ValueError("К AD подключаемся только по LDAPS (ldaps://…)")
            tls = ldap3.Tls(validate=ssl.CERT_REQUIRED, ca_certs_file=ca_file)
            server = ldap3.Server(url, use_ssl=True, tls=tls, connect_timeout=connect_timeout, get_info=ldap3.NONE)
        self.server = server
        self.strategy = client_strategy or ldap3.SYNC
        self.base_dn, self.user_bind = base_dn, user_bind
        self.service_user, self.service_password = service_user, service_password
        self.receive_timeout = receive_timeout

    def _bind(self, user, password):
        conn = self.ldap3.Connection(self.server, user=user, password=password, client_strategy=self.strategy,
                                     receive_timeout=self.receive_timeout, read_only=True, raise_exceptions=False)
        try:
            ok = conn.bind()
        except self.ldap3.core.exceptions.LDAPException as e:
            raise DirectoryUnavailable(f"AD недоступен: {type(e).__name__}") from None
        return conn, ok

    def _service(self):
        conn, ok = self._bind(self.service_user, self.service_password)
        if not ok:
            conn.unbind()
            raise DirectoryUnavailable("служебная учётка AD не вошла")
        return conn

    def authenticate(self, login, password):
        login = normalize_login(login)
        # Пустой пароль AD принимает как анонимный вход («успешный» bind). Отсекаем до LDAP.
        if not login or not password:
            return INVALID
        conn, ok = self._bind(self.user_bind.format(login=login), password)
        try:
            return OK if ok else bind_failure(conn.result)
        finally:
            conn.unbind()

    def _search(self, flt):
        """Поиск служебной учёткой, страницами по 500 (AD больше 1000 за раз не отдаёт)."""
        def page_cookie(result):
            paged = (result.get("controls") or {}).get("1.2.840.113556.1.4.319") or {}
            return (paged.get("value") or {}).get("cookie")

        conn = self._service()
        try:
            entries, cookie = [], None
            while True:
                conn.search(self.base_dn, flt, attributes=ATTRS, paged_size=500, paged_cookie=cookie)
                entries += [e["attributes"] for e in conn.response or [] if e.get("type") == "searchResEntry"]
                cookie = page_cookie(conn.result)
                if not cookie:
                    break
            return [account_from_entry(a) for a in entries]
        except self.ldap3.core.exceptions.LDAPException as e:
            raise DirectoryUnavailable(f"AD: {type(e).__name__}") from None
        finally:
            conn.unbind()

    def account(self, login):
        from ldap3.utils.conv import escape_filter_chars
        login = normalize_login(login)
        if not login:
            return None
        found = self._search(f"(&(objectClass=user)(sAMAccountName={escape_filter_chars(login)}))")
        return found[0] if found else None

    def changes_since(self, since):
        return self._search(f"(&(objectClass=user)(whenChanged>={to_generalized_time(since)}))")
