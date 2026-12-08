"""Защита от SQL-инъекций.

1. Статическая проверка: во всём backend/app SQL передаётся в базу только строкой-константой.
   Места, где SQL собирается из частей, перечислены ниже с причиной, почему это безопасно.
   Новое такое место — тест падает: его нужно переписать на параметры или разобрать на ревью.
2. Проверка вживую: строки-атаки в каждом поле, которое приходит от клиента, сохраняются
   как текст, ничего не ломают, не выполняются (pg_sleep не ждёт) и не дают 500.
"""
import ast
import time
from pathlib import Path
from urllib.parse import quote

from conftest import ROOT, call

APP = ROOT / "backend" / "app"
SQL_CALLS = {"run", "row", "rows", "script", "execute"}
# Проверено вручную. Ключ — (файл, начало SQL). Значение — почему безопасно.
REVIEWED = {
    ("auth.py", "f'DELETE FROM push_tokens"): "where — одна из двух строк кода, значение — параметр",
    ("auth.py", "f'DELETE FROM sessions WHERE"): "то же",
    ("student.py", "f'UPDATE notification_settings SET {k}"): "k проверен по белому списку SETTINGS",
    ("student.py", "f\"SELECT {', '.join(SETTINGS)}"): "SETTINGS — константа кода",
    ("dbadmin.py", "f\"SELECT count(*) AS n FROM {t["): "только стенд; имена таблиц и колонок — из pg_catalog",
    ("dbadmin.py", "f\"SELECT * FROM {t['sql_name']}"): "то же; значения — параметры",
    ("dbadmin.py", "f\"UPDATE {t['sql_name']} SET"): "то же",
    ("dbadmin.py", "f\"DELETE FROM {t['sql_name']}"): "то же",
    ("dbadmin.py", "f\"SET LOCAL statement_timeout"): "константа кода",
    ("dbadmin.py", "f'SELECT * FROM (\\n{sql}"): "консоль стенда: одна команда SELECT в READ ONLY транзакции",
    ("loadtools.py", "f'DELETE FROM {table}"): "только стенд; table и ids — константы кода",
    ("loadtools.py", "f'DELETE FROM group_sync_state"): "то же",
    ("loadtools.py", "f'INSERT INTO group_sync_state"): "то же",
}
PASS_THROUGH = {"db.py", "pg_psycopg.py", "source.py", "worker.py"}   # обёртки: передают SQL дальше
NEVER_DYNAMIC = {"avatar.py", "student.py", "api.py", "auth.py"}   # API студента: только параметры


def _static(n):
    if isinstance(n, ast.Constant) and isinstance(n.value, str):
        return True
    if isinstance(n, ast.BinOp) and isinstance(n.op, ast.Add):
        return _static(n.left) and _static(n.right)
    if isinstance(n, ast.IfExp):
        return _static(n.body) and _static(n.orelse)
    return isinstance(n, ast.Name) and n.id.isupper()   # константа модуля: HEALTH_SQL и т. п.


def dynamic_sql():
    found = []
    for f in sorted(APP.glob("*.py")):
        for node in ast.walk(ast.parse(f.read_text(encoding="utf-8"))):
            if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                    and node.func.attr in SQL_CALLS and node.args and not _static(node.args[0])):
                found.append((f.name, node.lineno, ast.unparse(node.args[0])))
    return found


def test_sql_is_never_built_from_request_data():
    unexpected = []
    for name, line, src in dynamic_sql():
        if name in PASS_THROUGH or name == "migrate.py":
            continue
        if not any(name == f and src.startswith(start) for f, start in REVIEWED):
            unexpected.append(f"{name}:{line}: {src[:100]}")
    assert not unexpected, "SQL собирается из частей — нужны параметры (%s) или ревью:\n" + "\n".join(unexpected)
    assert not [d for d in dynamic_sql() if d[0] == "avatar.py"], "в аватаре только параметры"


PAYLOADS = ["'; DROP TABLE notes; --", "1' OR '1'='1", "x'); SELECT pg_sleep(3); --",
            "\\'; DELETE FROM app_users; --", "Robert'); DROP TABLE students;--", "%s %s::uuid", "$1"]


def _tables(db):
    return db.row("SELECT (SELECT count(*) FROM app_users) AS users, (SELECT count(*) FROM students) AS students, "
                  "to_regclass('public.notes') IS NOT NULL AS notes")


def test_attack_strings_are_stored_as_text_and_never_executed(db, base_url):
    before = _tables(db)
    t0 = time.monotonic()
    for p in PAYLOADS:
        status, body, _ = call(base_url, "/api/v1/homework", "POST", {"text": p, "subject": p, "days": 1})
        assert status == 200, (p, body)
        status, body, _ = call(base_url, "/api/v1/documents", "POST", {"type": "В военкомат", "destination": p})
        assert status == 200, (p, body)
    texts = {h["text"] for h in call(base_url, "/api/v1/homework")[1]["items"]}
    assert set(PAYLOADS) <= texts, "сохранено ровно то, что прислали"
    dests = {d["destination"] for d in call(base_url, "/api/v1/documents")[1]["items"]}
    assert set(PAYLOADS) <= dests
    assert time.monotonic() - t0 < 10, "pg_sleep не выполнялся"
    assert _tables(db) == before


def test_attack_strings_in_ids_params_and_headers_give_4xx_not_500(db, base_url):
    before = _tables(db)
    for p in PAYLOADS:
        for kind in ("note:", "hw:", ""):
            status, _, _ = call(base_url, "/api/v1/homework/done", "POST", {"id": kind + p, "done": True})
            assert status == 404, (kind, p, status)
        q = quote(p)
        for path in (f"/api/v1/me?as={q}", f"/api/v1/schedule?from={q}&to={q}",
                     f"/api/v1/notifications?after={q}", f"/api/v1/schedule?since_version={q}"):
            status, _, _ = call(base_url, path)
            assert 400 <= status < 500, (path, status)
        status, _, _ = call(base_url, "/api/v1/settings/notifications", "POST", {p: True})
        assert status == 400
    assert _tables(db) == before
