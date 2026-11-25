"""Управление базой на стенде: список таблиц, просмотр, правка, удаление, SQL на чтение."""
from app import clock, fixtures, sync
from app.source import FixtureSource
from conftest import GROUP_CODE, GROUP_ID, call, semester_now

ANNA_EMAIL = "anna.ivanova@example.test"


def test_tables_lists_both_schemas_with_counts_and_keys(db, base_url):
    status, body, _ = call(base_url, "/stand/db/tables")
    assert status == 200
    t = {x["full_name"]: x for x in body["tables"]}
    assert "public.app_users" in t and "mslu_fake.lessons" in t
    assert t["public.app_users"]["pk"] == ["id"]
    users = db.row("SELECT count(*) AS n FROM app_users")["n"]
    assert t["public.app_users"]["rows"] == users and users > 0
    assert t["public.schedule_events"]["note"], "у таблиц, которые пишет Sync worker, есть предупреждение"
    assert body["examples"]


def test_browse_search_sort_and_paging(db, base_url):
    _, body, _ = call(base_url, "/stand/db/table?name=public.app_users&q=anna.ivanova")
    assert body["total"] == 1 and body["rows"][0]["email"] == ANNA_EMAIL
    assert any(c["name"] == "account_status" and c["type"] == "text" for c in body["table"]["columns"])
    _, body, _ = call(base_url, "/stand/db/table?name=public.app_users&sort=email&desc=1&limit=2")
    emails = [r["email"] for r in body["rows"]]
    assert len(emails) == 2 and emails == sorted(emails, reverse=True) and body["total"] > 2
    _, page2, _ = call(base_url, "/stand/db/table?name=public.app_users&sort=email&desc=1&limit=2&offset=2")
    assert not set(emails) & {r["email"] for r in page2["rows"]}


def test_browse_rejects_unknown_table_and_column(db, base_url):
    status, body, _ = call(base_url, "/stand/db/table?name=pg_catalog.pg_authid")
    assert status == 404 and body["error"]["code"] == "TABLE_NOT_FOUND", "видны только public и mslu_fake"
    status, body, _ = call(base_url, '/stand/db/table?name=public.app_users&sort=email"%20--')
    assert status == 400


def test_disable_account_from_db_page_gives_403_on_phone(db, base_url):
    """Сценарий показа: отключили учётку в базе — телефон получает ACCOUNT_DISABLED."""
    uid = db.row("SELECT id FROM app_users WHERE email = %s::text", [ANNA_EMAIL])["id"]
    status, body, _ = call(base_url, "/stand/db/row", "POST",
                           {"table": "public.app_users", "pk": {"id": uid}, "set": {"account_status": "deactivated"}})
    assert status == 200 and body["row"]["account_status"] == "deactivated"
    status, body, _ = call(base_url, "/api/v1/me")
    assert status == 403 and body["error"]["code"] == "ACCOUNT_DISABLED"


def test_update_errors_are_readable(db, base_url):
    uid = db.row("SELECT id FROM app_users WHERE email = %s::text", [ANNA_EMAIL])["id"]
    status, body, _ = call(base_url, "/stand/db/row", "POST",
                           {"table": "public.app_users", "pk": {"id": uid}, "set": {"account_status": "zzz"}})
    assert status == 400 and body["error"]["code"] == "DB_ERROR", "нарушение CHECK — 400, а не 500"
    status, body, _ = call(base_url, "/stand/db/row", "POST",
                           {"table": "public.app_users", "pk": {"id": uid}, "set": {"no_such": 1}})
    assert status == 400
    status, body, _ = call(base_url, "/stand/db/row", "POST",
                           {"table": "public.app_users", "pk": {"email": ANNA_EMAIL}, "set": {"account_status": "active"}})
    assert status == 400 and body["error"]["code"] == "BAD_PK"
    assert db.row("SELECT account_status FROM app_users WHERE id = %s::uuid", [uid])["account_status"] == "active"


def test_edit_in_fake_mslu_reaches_student_through_sync(db, base_url):
    """Правка шаблона в mslu_fake со страницы базы идёт обычным путём: Sync worker → одно уведомление."""
    now = semester_now(db)
    fixtures.ensure_fixtures(db, now.date())
    sync.ensure_states(db)
    src = FixtureSource(db)
    sync.run_due(db, src, lambda: clock.now(db))
    target = fixtures.template_id(GROUP_CODE, 2, 2, None, "every")   # вт, 2-я пара, перевод
    status, _, _ = call(base_url, "/stand/db/row", "POST",
                        {"table": "mslu_fake.schedule_templates", "pk": {"source_id": target},
                         "set": {"room": "999"}})
    assert status == 200
    db.run("UPDATE group_sync_state SET next_run_at = now()")
    sync.run_due(db, src, lambda: clock.now(db))
    _, body, _ = call(base_url, "/api/v1/notifications")
    assert body["unread"] == 1 and body["items"][0]["title"] == "Расписание по предмету изменено"
    assert "999" in body["items"][0]["body"]


def test_delete_row_and_foreign_key_error(db, base_url):
    uid = db.row("SELECT id FROM app_users WHERE email = %s::text", [ANNA_EMAIL])["id"]
    nid = db.row("INSERT INTO notifications (user_id, notification_type, title, body) "
                 "VALUES (%s::uuid, 'schedule_change', 'Тест', 'Тест') RETURNING id", [uid])["id"]
    status, body, _ = call(base_url, "/stand/db/row/delete", "POST", {"table": "public.notifications", "pk": {"id": nid}})
    assert status == 200 and body["deleted"]["id"] == nid
    assert db.row("SELECT count(*) AS n FROM notifications")["n"] == 0
    status, body, _ = call(base_url, "/stand/db/row/delete", "POST",
                           {"table": "public.study_groups", "pk": {"id": GROUP_ID}})
    assert status == 400 and body["error"]["code"] == "DB_ERROR", "группу со студентами удалить нельзя"
    assert db.row("SELECT count(*) AS n FROM study_groups WHERE id = %s::uuid", [GROUP_ID])["n"] == 1


def test_sql_console_reads(db, base_url):
    status, body, _ = call(base_url, "/stand/db/sql", "POST",
                           {"sql": "SELECT email FROM app_users WHERE email LIKE 'anna%' ORDER BY email;"})
    assert status == 200 and body["rows"] == [{"email": ANNA_EMAIL}] and body["columns"] == ["email"]
    _, body, _ = call(base_url, "/stand/db/sql", "POST", {"sql": "SELECT generate_series(1, 500) AS n"})
    assert len(body["rows"]) == 200 and body["truncated"] is True


def test_sql_console_cannot_write(db, base_url):
    before = db.row("SELECT count(*) AS n FROM app_users")["n"]
    for sql in ["DELETE FROM app_users",
                "WITH d AS (DELETE FROM app_users RETURNING *) SELECT * FROM d",
                "SELECT 1; DELETE FROM app_users",
                "SELECT 1) AS x; DELETE FROM app_users; SELECT (1",
                "SELECT lo_create(0)"]:  # синтаксически SELECT, но пишет: держит READ ONLY
        status, body, _ = call(base_url, "/stand/db/sql", "POST", {"sql": sql})
        assert status == 400, sql
    assert db.row("SELECT count(*) AS n FROM app_users")["n"] == before
    for sql in ["DELETE FROM app_users", "SELECT lo_create(0)"]:
        _, body, _ = call(base_url, "/stand/db/sql", "POST", {"sql": sql})
        assert body["error"]["code"] == "READ_ONLY", "понятное сообщение вместо syntax error"
    status, _, _ = call(base_url, "/stand/db/sql", "POST", {"sql": "SELECT 1 AS ok"})
    assert status == 200, "после ошибок соединение снова работает"
