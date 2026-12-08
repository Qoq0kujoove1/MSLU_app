"""Управление базой на стенде: просмотр таблиц, правка строки, SQL на чтение.

В настоящем приложении этих маршрутов нет. Они нужны, чтобы на показе открыть
«что лежит в базе» и поменять что-нибудь руками, например отключить студенту
учётную запись и увидеть 403 на телефоне.

Видны две схемы: public (наша БД) и mslu_fake (имитация БД МГЛУ). Имена таблиц
и колонок сверяются с pg_catalog, в SQL попадают только после этой проверки.
"""
import re

from .http import ApiError

SCHEMAS = ("public", "mslu_fake")
PAGE_MAX = 200
CONSOLE_LIMIT = 200
CONSOLE_TIMEOUT = "3s"

# Что важно знать о таблице, прежде чем её править.
NOTES = {
    "mslu_fake.schedule_templates": "Шаблоны занятий «в вузе». Правка (аудитория, пара, чётность) дойдёт до "
                                    "нашей базы через Sync worker и придёт одним уведомлением «Расписание по "
                                    "предмету изменено».",
    "mslu_fake.schedule_overrides": "Разовые изменения «в вузе» на дату: cancel, change, extra.",
    "mslu_fake.calendar_days": "Праздники, каникулы и переносы (transfer + as_weekday).",
    "mslu_fake.academic_periods": "Семестры и правило чётности: неделя с parity_anchor — anchor_parity.",
    "mslu_fake.lessons": "Устарела с v4: расписание теперь шаблоны (schedule_templates). Не читается.",
    "mslu_fake.ad_accounts": "Имитация AD. pwd_last_set = now() или locked = true — сессия закроется при продлении.",
    "mslu_fake.control": "Режим источника (ok / empty / down), режим AD и сдвиг часов стенда в секундах.",
    "public.schedule_events": "Наша копия расписания. Её пишет Sync worker: ручная правка перезапишется "
                              "при следующем синке, уведомления не будет. Меняйте расписание в "
                              "mslu_fake.schedule_templates или в диспетчерской.",
    "public.schedule_templates": "Наша копия шаблонов вуза. Пишет Sync worker.",
    "public.schedule_changes": "Журнал «было/стало». Пишет Sync worker.",
    "public.group_sync_state": "Статус и версия расписания группы, очередь синка. next_run_at = now() — "
                               "синк сейчас же.",
    "public.app_users": "account_status = 'deactivated' — телефон получит 403 ACCOUNT_DISABLED.",
    "public.notification_settings": "schedule_changes = false — студенту не приходят уведомления о заменах.",
    "public.notifications": "Уведомления студентов. На стенде их «доставляет» страница телефона.",
}

EXAMPLES = [
    ("Журнал изменений",
     "SELECT detected_at, change_type, old->>'room' AS было, new->>'room' AS стало\n"
     "FROM schedule_changes ORDER BY detected_at DESC"),
    ("Очередь синка",
     "SELECT g.code, s.status, s.schedule_version, s.next_run_at, s.priority\n"
     "FROM group_sync_state s JOIN study_groups g ON g.id = s.group_id ORDER BY s.next_run_at"),
    ("Студенты и подгруппы",
     "SELECT u.display_name, u.email, u.account_status, g.code,\n"
     "  (SELECT string_agg(subgroup_code, ', ') FROM student_subgroups sg\n"
     "   WHERE sg.student_id = st.id AND sg.ends_at IS NULL) AS подгруппы\n"
     "FROM students st JOIN app_users u ON u.id = st.user_id JOIN study_groups g ON g.id = st.group_id\n"
     "ORDER BY g.code, u.display_name"),
    ("Уведомления",
     "SELECT u.display_name, n.title, n.body, n.is_read, n.created_at\n"
     "FROM notifications n JOIN app_users u ON u.id = n.user_id ORDER BY n.created_at DESC"),
]


def ident(name):
    return '"' + name.replace('"', '""') + '"'


def db_error(e):
    """Ошибка PostgreSQL → понятный ответ 400 вместо 500."""
    text = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
    return ApiError(400, "DB_ERROR", text[:300])


def tables(db):
    return db.rows(
        "SELECT n.nspname AS schema, c.relname AS name, n.nspname || '.' || c.relname AS full_name, "
        "(xpath('/row/n/text()', query_to_xml('SELECT count(*) AS n FROM ' || quote_ident(n.nspname) || '.' "
        "  || quote_ident(c.relname), false, true, '')))[1]::text::bigint AS rows, "
        "coalesce((SELECT json_agg(a.attname ORDER BY k.ord) FROM pg_index i "
        "  CROSS JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS k(attnum, ord) "
        "  JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = k.attnum "
        "  WHERE i.indrelid = c.oid AND i.indisprimary), '[]'::json) AS pk "
        "FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
        "WHERE c.relkind IN ('r', 'p') AND n.nspname = ANY(%s::text[]) "
        "ORDER BY n.nspname DESC, c.relname", ["{" + ",".join(SCHEMAS) + "}"])


def table_info(db, full_name):
    """Проверяет имя по каталогу и возвращает таблицу с колонками."""
    t = next((t for t in tables(db) if t["full_name"] == full_name), None)
    if t is None:
        raise ApiError(404, "TABLE_NOT_FOUND", "Таблица не найдена")
    t["columns"] = db.rows(
        "SELECT a.attname AS name, format_type(a.atttypid, a.atttypmod) AS type, NOT a.attnotnull AS nullable, "
        "a.atthasdef AS has_default FROM pg_attribute a "
        "WHERE a.attrelid = %s::regclass AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum",
        [ident(t["schema"]) + "." + ident(t["name"])])
    t["sql_name"] = ident(t["schema"]) + "." + ident(t["name"])
    t["note"] = NOTES.get(full_name)
    return t


def as_param(value, col_type):
    """Массив приходит из JSON списком, PostgreSQL ждёт литерал {…}. Остальное приводит db._prep."""
    if isinstance(value, list) and col_type.endswith("[]"):
        return "{" + ",".join("NULL" if v is None else
                              '"' + str(v).replace("\\", "\\\\").replace('"', '\\"') + '"' for v in value) + "}"
    return value


def pk_where(t, pk):
    if not t["pk"]:
        raise ApiError(400, "NO_PRIMARY_KEY", "У таблицы нет первичного ключа: строку не определить")
    if not isinstance(pk, dict) or set(pk) != set(t["pk"]):
        raise ApiError(400, "BAD_PK", "pk: значения всех колонок первичного ключа " + ", ".join(t["pk"]))
    types = {c["name"]: c["type"] for c in t["columns"]}
    where = " AND ".join(f"{ident(k)} = %s::{types[k]}" for k in t["pk"])
    return where, [pk[k] for k in t["pk"]]


def make_routes(db):
    def list_tables(request, body):
        return {"tables": [dict(t, note=NOTES.get(t["full_name"])) for t in tables(db)],
                "examples": [{"title": a, "sql": b} for a, b in EXAMPLES]}

    def browse(request, body):
        q = request.query_params
        t = table_info(db, q.get("name", ""))
        cols = {c["name"] for c in t["columns"]}
        try:
            limit = min(PAGE_MAX, max(1, int(q.get("limit", 50))))
            offset = max(0, int(q.get("offset", 0)))
        except ValueError:
            raise ApiError(400, "BAD_PARAMS", "limit и offset — числа")
        sort = q.get("sort")
        if sort and sort not in cols:
            raise ApiError(400, "BAD_PARAMS", "sort: такой колонки нет")
        order = [ident(sort) + (" DESC" if q.get("desc") == "1" else "")] if sort else [ident(k) for k in t["pk"]]
        where, params = "", []
        if q.get("q"):
            where, params = "WHERE t::text ILIKE %s::text", ["%" + q["q"] + "%"]
        total = db.row(f"SELECT count(*) AS n FROM {t['sql_name']} t {where}", params)["n"]
        rows = db.rows(f"SELECT * FROM {t['sql_name']} t {where} "
                       f"{'ORDER BY ' + ', '.join(order) if order else ''} LIMIT {limit} OFFSET {offset}", params)
        return {"table": {k: t[k] for k in ("schema", "name", "full_name", "pk", "columns", "note")},
                "total": total, "limit": limit, "offset": offset, "rows": rows}

    def update_row(request, body):
        t = table_info(db, body.get("table", ""))
        where, params = pk_where(t, body.get("pk"))
        values = body.get("set")
        types = {c["name"]: c["type"] for c in t["columns"]}
        if not isinstance(values, dict) or not values:
            raise ApiError(400, "BAD_PARAMS", "set: какие колонки поменять")
        unknown = [k for k in values if k not in types]
        if unknown:
            raise ApiError(400, "BAD_PARAMS", "Нет колонок: " + ", ".join(unknown))
        sets = ", ".join(f"{ident(k)} = %s::{types[k]}" for k in values)
        try:
            rows = db.rows(f"UPDATE {t['sql_name']} SET {sets} WHERE {where} RETURNING *",
                           [as_param(v, types[k]) for k, v in values.items()] + params)
        except Exception as e:
            raise db_error(e)
        if not rows:
            raise ApiError(404, "ROW_NOT_FOUND", "Строка не найдена, возможно её уже изменили")
        return {"row": rows[0]}

    def delete_row(request, body):
        t = table_info(db, body.get("table", ""))
        where, params = pk_where(t, body.get("pk"))
        try:
            rows = db.rows(f"DELETE FROM {t['sql_name']} WHERE {where} RETURNING *", params)
        except Exception as e:
            raise db_error(e)
        if not rows:
            raise ApiError(404, "ROW_NOT_FOUND", "Строка не найдена")
        return {"deleted": rows[0]}

    def console(request, body):
        """SQL только на чтение: одна команда, транзакция READ ONLY, таймаут и лимит строк."""
        sql = str(body.get("sql") or "").strip().rstrip(";").strip()
        if not sql:
            raise ApiError(400, "BAD_PARAMS", "Пустой запрос")
        if ";" in sql:
            raise ApiError(400, "ONE_STATEMENT", "Одна команда за раз, без точки с запятой внутри")
        if not re.match(r"\(*\s*(select|with|values|table)\b", sql, re.I):
            raise ApiError(400, "READ_ONLY", "Консоль только читает: запрос начинается с SELECT или WITH. "
                                             "Строку можно изменить на вкладке «Таблица»")
        try:
            with db.tx():
                db.run("SET TRANSACTION READ ONLY")
                db.run(f"SET LOCAL statement_timeout = '{CONSOLE_TIMEOUT}'")
                # Без параметров: так % в запросе пользователя не путается с плейсхолдером.
                rows = db.rows(f"SELECT * FROM (\n{sql}\n) AS console LIMIT {CONSOLE_LIMIT + 1}")
        except Exception as e:  # db.tx уже откатил транзакцию
            if "read-only transaction" in str(e):
                raise ApiError(400, "READ_ONLY", "Консоль только читает, а запрос пытается изменить данные")
            raise db_error(e)
        return {"rows": rows[:CONSOLE_LIMIT], "truncated": len(rows) > CONSOLE_LIMIT,
                "columns": list(rows[0]) if rows else []}

    return [("/stand/db/tables", list_tables, ["GET"]), ("/stand/db/table", browse, ["GET"]),
            ("/stand/db/row", update_row, ["POST"]), ("/stand/db/row/delete", delete_row, ["POST"]),
            ("/stand/db/sql", console, ["POST"])]
