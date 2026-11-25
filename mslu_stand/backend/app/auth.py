"""Вход, токены и сессии (docs/review-answers.md, раздел 2).

- Вход: LDAP bind через Directory. Пароль живёт только в этом запросе: не
  сохраняется, не логируется, в базу не попадает.
- Access — JWT EdDSA (Ed25519), срок MSLU_ACCESS_TTL (8 часов). Подпись
  асимметричная: проверить токен можно открытым ключом.
- Refresh — случайная строка, срок MSLU_REFRESH_TTL (30 дней, считается от
  последнего продления). В базе только SHA-256. При каждом продлении выдаётся
  новый; старый уходит в session_refresh_history, и повторное его
  использование закрывает всю сессию.
- Каждый запрос проверяет не только подпись токена, но и запись в sessions:
  отозванная сессия получает отказ сразу, сколько бы ни жил токен.
- Продление спрашивает AD: сменили пароль (pwdLastSet новее, чем при входе),
  отключили или заблокировали учётку — сессия закрывается.
"""
import datetime as dt
import hashlib
import logging
import secrets
import time
import uuid

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from . import config
from .directory import INVALID, LOCKED, OK, DirectoryUnavailable, normalize_login
from .http import ApiError

TOUCH_EVERY = 300   # секунд: как часто обновлять sessions.last_seen (не на каждый запрос)
log = logging.getLogger("mslu.auth")   # пишет логин и результат, но не пароль и не токены


def _unauthorized(code, message):
    return ApiError(401, code, message, {"WWW-Authenticate": f'Bearer error="invalid_token", error_description="{code}"'})


def _unavailable():
    return ApiError(503, "DIRECTORY_UNAVAILABLE", "Сервер входа вуза не отвечает. Попробуйте через минуту.",
                    {"Retry-After": "30"})


def token_hash(token):
    return hashlib.sha256(token.encode()).hexdigest()


class TokenSigner:
    """Подпись и проверка access-токенов. Без ключа (только стенд) создаёт ключ в памяти."""

    def __init__(self, private_pem=None, issuer=config.JWT_ISSUER):
        if private_pem:
            self.key = serialization.load_pem_private_key(private_pem.encode(), password=None)
            if not isinstance(self.key, Ed25519PrivateKey):
                raise ValueError("MSLU_JWT_PRIVATE_KEY: нужен ключ Ed25519")
        else:
            self.key = Ed25519PrivateKey.generate()
        self.public_key = self.key.public_key()
        self.issuer = issuer

    def issue(self, user_id, session_id, ttl):
        now = int(time.time())
        claims = {"iss": self.issuer, "sub": user_id, "sid": session_id, "iat": now, "exp": now + ttl,
                  "jti": uuid.uuid4().hex}
        return jwt.encode(claims, self.key, algorithm="EdDSA"), now + ttl

    def verify(self, token):
        try:
            return jwt.decode(token, self.public_key, algorithms=["EdDSA"], issuer=self.issuer,
                              options={"require": ["exp", "iat", "sub", "sid", "iss"]})
        except jwt.ExpiredSignatureError:
            raise _unauthorized("TOKEN_EXPIRED", "Срок токена истёк, продлите его.") from None
        except jwt.InvalidTokenError:
            raise _unauthorized("TOKEN_INVALID", "Токен недействителен. Войдите снова.") from None


class Auth:
    def __init__(self, db, directory, signer, stand_mode=False, access_ttl=None, refresh_ttl=None):
        self.db, self.directory, self.signer = db, directory, signer
        self.stand_mode = stand_mode
        self.access_ttl = access_ttl or config.ACCESS_TTL
        self.refresh_ttl = refresh_ttl or config.REFRESH_TTL

    # ---------- Кто делает запрос ----------

    def identify(self, request):
        """{"user_id": …} по токену или, только в режиме стенда, {"email": …} по ?as=."""
        header = request.headers.get("authorization", "")
        if header.lower().startswith("bearer "):
            claims = self.signer.verify(header[7:].strip())
            self._check_session(claims)
            return {"user_id": claims["sub"], "session_id": claims["sid"]}
        if self.stand_mode:
            return {"email": request.query_params.get("as") or request.headers.get("x-demo-user")
                    or config.DEFAULT_USER}
        raise _unauthorized("AUTH_REQUIRED", "Нужен вход.")

    def _check_session(self, claims):
        s = self.db.row(
            "SELECT user_id, extract(epoch FROM now() - coalesce(last_seen, created_at)) AS idle FROM sessions "
            "WHERE id = %s::uuid AND revoked_at IS NULL AND expires_at > now()", [claims["sid"]])
        if s is None or s["user_id"] != claims["sub"]:
            raise _unauthorized("SESSION_REVOKED", "Сессия закрыта. Войдите снова.")
        if s["idle"] > TOUCH_EVERY:
            self.db.run("UPDATE sessions SET last_seen = now(), last_used_at = now() WHERE id = %s::uuid",
                        [claims["sid"]])

    # ---------- Вход, продление, выход ----------

    def _tokens(self, user_id, session_id, refresh, refresh_expires_at, user=None):
        access, exp = self.signer.issue(user_id, session_id, self.access_ttl)
        out = {"token_type": "Bearer", "access_token": access, "expires_in": self.access_ttl,
               "refresh_token": refresh, "refresh_expires_at": refresh_expires_at}
        if user:
            out["user"] = {"email": user["email"], "display_name": user["display_name"]}
        return out

    def login(self, request, body):
        login = normalize_login(body.get("login"))
        password = body.get("password")
        if not login or not isinstance(password, str) or not password:
            raise ApiError(400, "BAD_PARAMS", "Введите логин и пароль.")
        try:
            result = self.directory.authenticate(login, password)
            account = self.directory.account(login) if result == OK else None
        except DirectoryUnavailable:
            raise _unavailable() from None
        finally:
            password = body["password"] = None   # дальше пароль не нужен нигде
        log.info("вход %s: %s", login, result)
        if result == INVALID:
            raise ApiError(401, "INVALID_CREDENTIALS", "Неверный логин или пароль. Проверьте раскладку и Caps Lock.")
        if result == LOCKED:
            raise ApiError(403, "ACCOUNT_LOCKED", "Учётная запись заблокирована. Обратитесь в ИТ-службу вуза.")
        if account is None or not account.active:
            raise ApiError(403, "ACCOUNT_DISABLED", "Учётная запись отключена")
        user = self.db.row("SELECT id, email, display_name, role, account_status FROM app_users "
                           "WHERE lower(ad_login) = %s::text", [login])
        if user is None or user["role"] != "student":
            raise ApiError(403, "STUDENTS_ONLY", "Приложение пока только для студентов.")
        if user["account_status"] != "active":
            raise ApiError(403, "ACCOUNT_DISABLED", "Учётная запись отключена")
        device_id = str(body.get("device_id") or "")[:200] or None
        refresh = secrets.token_urlsafe(32)
        with self.db.tx():
            if device_id:   # одна сессия на устройство: повторный вход заменяет прежнюю
                self.db.run("DELETE FROM sessions WHERE user_id = %s::uuid AND device_id = %s::text",
                            [user["id"], device_id])
            s = self.db.row(
                "INSERT INTO sessions (user_id, refresh_token_hash, device_id, device_name, expires_at, "
                "pwd_last_set, last_seen, last_used_at) "
                "VALUES (%s::uuid, %s::text, %s::text, %s::text, now() + make_interval(secs => %s::int), "
                "%s::timestamptz, now(), now()) RETURNING id, expires_at",
                [user["id"], token_hash(refresh), device_id, str(body.get("device_name") or "")[:200] or None,
                 self.refresh_ttl, account.pwd_last_set])
            # Новая группа (перевод, первый вход) — сразу в очередь синка с приоритетом (раздел 6).
            self.db.run("INSERT INTO group_sync_state (group_id, priority) "
                        "SELECT group_id, 1 FROM students WHERE user_id = %s::uuid "
                        "ON CONFLICT (group_id) DO UPDATE SET priority = 1 WHERE group_sync_state.status = 'never'",
                        [user["id"]])
        return self._tokens(user["id"], s["id"], refresh, s["expires_at"], user)

    def refresh(self, request, body):
        token = body.get("refresh_token")
        if not isinstance(token, str) or not token:
            raise ApiError(400, "BAD_PARAMS", "Нужен refresh_token.")
        h = token_hash(token)
        error = None
        with self.db.tx():
            s = self.db.row(
                "SELECT s.id, s.user_id, s.revoked_at IS NULL AS open, s.expires_at > now() AS alive, "
                "s.pwd_last_set, u.ad_login, u.account_status "
                "FROM sessions s JOIN app_users u ON u.id = s.user_id "
                "WHERE s.refresh_token_hash = %s::text FOR UPDATE OF s", [h])
            if s is None:
                old = self.db.row("SELECT session_id FROM session_refresh_history WHERE token_hash = %s::text", [h])
                if old is None:
                    raise _unauthorized("REFRESH_INVALID", "Сессия не найдена. Войдите снова.")
                # Старый refresh пришёл второй раз: его скопировали. Закрываем сессию целиком.
                self._revoke(old["session_id"], "refresh_reused")
                error = _unauthorized("REFRESH_REUSED", "Сессия закрыта из соображений безопасности. Войдите снова.")
            elif not s["open"]:
                raise _unauthorized("SESSION_REVOKED", "Сессия закрыта. Войдите снова.")
            elif not s["alive"]:
                raise _unauthorized("REFRESH_EXPIRED", "Вы давно не заходили. Войдите снова.")
            else:
                error = self._check_directory(s)
                if error is None:
                    new = secrets.token_urlsafe(32)
                    self.db.run("INSERT INTO session_refresh_history (token_hash, session_id) "
                                "VALUES (%s::text, %s::uuid)", [h, s["id"]])
                    r = self.db.row(
                        "UPDATE sessions SET refresh_token_hash = %s::text, refreshed_at = now(), last_seen = now(), "
                        "last_used_at = now(), expires_at = now() + make_interval(secs => %s::int) "
                        "WHERE id = %s::uuid RETURNING expires_at", [token_hash(new), self.refresh_ttl, s["id"]])
        if error:   # отзыв сессии уже сохранён, теперь отказ
            raise error
        return self._tokens(s["user_id"], s["id"], new, r["expires_at"])

    def _check_directory(self, s):
        """Сверка с AD при продлении. Вернёт ошибку и отзовёт сессию, если доступ закрыт."""
        try:
            acc = self.directory.account(s["ad_login"])
        except DirectoryUnavailable:
            raise _unavailable() from None   # сессию не трогаем: сбой у вуза — не повод выкидывать студента
        if acc is None or not acc.active or s["account_status"] != "active":
            self._revoke(s["id"], "account_disabled")
            return ApiError(403, "ACCOUNT_DISABLED", "Учётная запись отключена")
        known = dt.datetime.fromisoformat(s["pwd_last_set"]) if s["pwd_last_set"] else None
        if acc.pwd_last_set and (known is None or acc.pwd_last_set > known):
            self._revoke(s["id"], "password_changed")
            return _unauthorized("PASSWORD_CHANGED", "Пароль изменён. Войдите с новым паролем.")
        return None

    def _revoke(self, session_id, reason):
        log.warning("сессия %s закрыта: %s", session_id, reason)
        self.db.run("UPDATE sessions SET revoked_at = now(), revoke_reason = %s::text "
                    "WHERE id = %s::uuid AND revoked_at IS NULL", [reason, session_id])

    def logout(self, request, body):
        """«Выйти»: сессия этого устройства удаляется. Хватает access или refresh-токена."""
        sid = None
        if request.headers.get("authorization", "").lower().startswith("bearer "):
            try:
                sid = self.signer.verify(request.headers["authorization"][7:].strip())["sid"]
            except ApiError as e:
                if e.code != "TOKEN_EXPIRED":
                    raise
                sid = jwt.decode(request.headers["authorization"][7:].strip(), self.signer.public_key,
                                 algorithms=["EdDSA"], options={"verify_exp": False})["sid"]
        if sid:
            where, arg = "id = %s::uuid", sid
        elif isinstance(body.get("refresh_token"), str):
            where, arg = "refresh_token_hash = %s::text", token_hash(body["refresh_token"])
        elif not self.stand_mode:
            raise _unauthorized("AUTH_REQUIRED", "Нужен вход.")
        else:
            return {"ok": True}
        with self.db.tx():
            # push этого устройства больше не нужен: на телефоне вышли
            self.db.run(f"DELETE FROM push_tokens t USING sessions s WHERE s.{where} AND t.user_id = s.user_id "
                        "AND t.device_id = s.device_id", [arg])
            self.db.run(f"DELETE FROM sessions WHERE {where}", [arg])
        return {"ok": True}

    def routes(self):
        return [("/api/v1/auth/login", self.login, ["POST"]), ("/api/v1/auth/refresh", self.refresh, ["POST"]),
                ("/api/v1/auth/logout", self.logout, ["POST"])]


AD_OVERLAP = dt.timedelta(minutes=5)   # курсор с перекрытием: часы AD и наши могут расходиться


def reconcile_directory(db, directory):
    """Сверка с AD раз в час (docs/review-answers.md, раздел 1).

    Одним запросом берём учётки, изменённые после прошлой сверки (whenChanged),
    и закрываем их сессии: учётка отключена или заблокирована — все сессии,
    пароль сменили — сессии, начатые до смены. Курсор — в sync_state.
    """
    state = db.row("SELECT cursor_value FROM sync_state WHERE source_name = 'ad' AND scope_key = 'global'")
    if state and state["cursor_value"]:
        since = dt.datetime.fromisoformat(state["cursor_value"]) - AD_OVERLAP
    else:   # первая сверка: смотрим за срок жизни refresh-токена
        since = dt.datetime.now(dt.timezone.utc) - dt.timedelta(seconds=config.REFRESH_TTL)
    changed = directory.changes_since(since)
    closed = 0
    for acc in changed:
        if not acc.active:
            rows = db.rows("UPDATE sessions s SET revoked_at = now(), revoke_reason = 'account_disabled' "
                           "FROM app_users u WHERE u.id = s.user_id AND lower(u.ad_login) = %s::text "
                           "AND s.revoked_at IS NULL RETURNING s.id", [acc.login])
        elif acc.pwd_last_set:
            rows = db.rows("UPDATE sessions s SET revoked_at = now(), revoke_reason = 'password_changed' "
                           "FROM app_users u WHERE u.id = s.user_id AND lower(u.ad_login) = %s::text "
                           "AND s.revoked_at IS NULL AND (s.pwd_last_set IS NULL OR s.pwd_last_set < %s::timestamptz) "
                           "RETURNING s.id", [acc.login, acc.pwd_last_set])
        else:
            rows = []
        closed += len(rows)
        for r in rows:
            log.warning("сессия %s закрыта сверкой с AD", r["id"])
    newest = max((a.when_changed for a in changed if a.when_changed), default=None)
    if newest or not state:
        db.run("INSERT INTO sync_state (source_name, scope_key, cursor_value, last_synced_at, last_success_at) "
               "VALUES ('ad', 'global', %s::text, now(), now()) ON CONFLICT (source_name, scope_key) DO UPDATE SET "
               "cursor_value = coalesce(EXCLUDED.cursor_value, sync_state.cursor_value), "
               "last_synced_at = now(), last_success_at = now(), last_error = NULL, updated_at = now()",
               [(newest or since).isoformat()])
    return {"changed": len(changed), "sessions_closed": closed}


def build_directory(db, stand_mode):
    """Каталог учёток из настроек: имитация (только стенд) или AD вуза по LDAPS."""
    from .directory import FakeDirectory, LdapDirectory
    if config.DIRECTORY == "fake":
        if not stand_mode:
            raise RuntimeError("Имитация AD (MSLU_DIRECTORY=fake) только для стенда")
        return FakeDirectory(db, delay=config.FAKE_AD_DELAY)
    return LdapDirectory(config.LDAP_URL, config.LDAP_BASE_DN, config.LDAP_SERVICE_USER,
                         config.LDAP_SERVICE_PASSWORD, config.LDAP_USER_BIND, config.LDAP_CA_FILE)


def build(db, stand_mode):
    """Auth из настроек окружения. Без режима стенда нужны настоящий ключ и настоящий AD."""
    if not stand_mode and not config.JWT_PRIVATE_KEY:
        raise RuntimeError("Нужен MSLU_JWT_PRIVATE_KEY или MSLU_JWT_PRIVATE_KEY_FILE (см. .env.example)")
    if not config.JWT_PRIVATE_KEY and config.API_WORKERS > 1:
        # Ключ в памяти у каждого процесса свой: токен одного процесса не прошёл бы проверку в другом.
        raise RuntimeError("MSLU_API_WORKERS > 1 требует общий ключ: MSLU_JWT_PRIVATE_KEY_FILE")
    return Auth(db, build_directory(db, stand_mode), TokenSigner(config.JWT_PRIVATE_KEY), stand_mode)
