"""Разделы приложения: профиль, настройки, экзамены, прошлые сессии, ДЗ, справки (вход — test_auth.py)."""
from app import student
from conftest import call

ANNA = "anna.ivanova@example.test"


def test_me_has_contacts_and_semester_and_contacts_can_change(db, base_url):
    _, me, _ = call(base_url, "/api/v1/me")
    assert me["contacts"]["email"] == ANNA and me["contacts"]["phone"]
    assert me["semester"] in (5, 6), "Анна на 3 курсе"
    old = me["contacts"]
    status, body, _ = call(base_url, "/api/v1/me/contacts", "POST", {"phone": "+7 999 123-45-67", "email": "a@b.ru"})
    assert status == 200 and body == {"phone": "+7 999 123-45-67", "email": "a@b.ru"}
    _, me, _ = call(base_url, "/api/v1/me")
    assert me["contacts"]["phone"] == "+7 999 123-45-67"
    status, body, _ = call(base_url, "/api/v1/me/contacts", "POST", {"phone": "abc", "email": "a@b.ru"})
    assert status == 400 and body["error"]["code"] == "BAD_PHONE"
    status, body, _ = call(base_url, "/api/v1/me/contacts", "POST", {"phone": "+7 999 1234567", "email": "нет"})
    assert status == 400 and body["error"]["code"] == "BAD_EMAIL"
    call(base_url, "/api/v1/me/contacts", "POST", old)


def test_notification_settings(db, base_url):
    _, s, _ = call(base_url, "/api/v1/settings/notifications")
    assert s["schedule_changes"] is True and s["announcements"] is False
    _, s, _ = call(base_url, "/api/v1/settings/notifications", "POST", {"schedule_changes": False})
    assert s["schedule_changes"] is False
    status, _, _ = call(base_url, "/api/v1/settings/notifications", "POST", {"drop table": True})
    assert status == 400


def test_exams_only_upcoming_and_sorted(db, base_url):
    _, before, _ = call(base_url, "/api/v1/exams")
    db.run("INSERT INTO exams (source_id, group_id, subject_id, starts_at) "
           "SELECT 'exam-past-test', g.id, s.id, now() - interval '3 days' FROM study_groups g, subjects s "
           "WHERE g.code = 'ЛГ-О-231' AND s.code = 'LING' ON CONFLICT (source_id) DO NOTHING")
    _, body, _ = call(base_url, "/api/v1/exams")
    db.run("DELETE FROM exams WHERE source_id = 'exam-past-test'")
    dates = [e["starts_at"] for e in body["items"]]
    assert dates and dates == sorted(dates) and all(e["subject"] for e in body["items"])
    assert len(body["items"]) == len(before["items"]), "прошедший экзамен не показываем"


def test_past_sessions_show_only_exams_and_credits(db, base_url):
    _, body, _ = call(base_url, "/api/v1/grades/sessions")
    ss = body["sessions"]
    assert len(ss) == 4 and [s["semester"] for s in ss] == [body["current_semester"] - i for i in range(1, 5)]
    assert ss[0]["title"].endswith("2026")
    marks = {r["mark"] for s in ss for r in s["results"]}
    kinds = {r["kind"] for s in ss for r in s["results"]}
    assert kinds == {"Экзамен", "Зачёт"}, "текущие оценки («контрольная») не показываем"
    assert "зачёт" in marks and marks <= {"3", "4", "5", "зачёт"}
    assert all(len(r["date"]) == 10 for s in ss for r in s["results"]), "дата экзамена — для календаря сессий"


def test_homework_list_toggle_and_add(db, base_url):
    _, body, _ = call(base_url, "/api/v1/homework")
    items = {h["id"]: h for h in body["items"]}
    styl = "hw:83000000-0000-4000-8000-000000000003"
    own = "note:82000000-0000-4000-8000-000000000003"
    assert styl in items and items[styl]["author"] == "Андрей Крылов" and items[styl]["done"] is False
    assert own in items and items[own]["author"] == "Для себя"
    assert items["hw:83000000-0000-4000-8000-000000000005"]["done"] is True
    assert "note:82000000-0000-4000-8000-000000000001" not in items, "заметка без срока — не ДЗ"
    for hid in (styl, own):
        status, _, _ = call(base_url, "/api/v1/homework/done", "POST", {"id": hid, "done": True})
        assert status == 200
    _, body, _ = call(base_url, "/api/v1/homework")
    assert all(h["done"] for h in body["items"] if h["id"] in (styl, own))
    status, _, _ = call(base_url, "/api/v1/homework/done", "POST",
                        {"id": "hw:00000000-0000-4000-8000-000000000000", "done": True})
    assert status == 404
    status, body, _ = call(base_url, "/api/v1/homework", "POST",
                           {"subject": "Философия", "text": "Прочитать главу 3", "days": 3})
    assert status == 200
    _, after, _ = call(base_url, "/api/v1/homework")
    new = next(h for h in after["items"] if h["id"] == body["id"])
    assert new["subject"] == "Философия" and new["text"] == "Прочитать главу 3" and new["done"] is False
    status, _, _ = call(base_url, "/api/v1/homework", "POST", {"subject": "Философия", "text": " "})
    assert status == 400


def test_homework_of_other_student_is_not_touched(db, base_url):
    status, _, _ = call(base_url, "/api/v1/homework/done?as=elena.smirnova@example.test", "POST",
                        {"id": "note:82000000-0000-4000-8000-000000000003", "done": True})
    assert status == 404, "своё ДЗ Анны Елена отметить не может"


def test_document_request_is_order_only_and_reaches_mslu_once(db, base_url):
    """Справка — только заказ (вид, куда, сколько); статуса и PDF нет; Sync worker передаёт заявку в вуз."""
    from app.source import FixtureSource
    status, body, _ = call(base_url, "/api/v1/documents", "POST",
                           {"type": "В военкомат", "destination": "Военкомат ЦАО", "copies": 2})
    new = body["items"][0]
    assert status == 200 and (new["type"], new["destination"], new["copies"]) == ("В военкомат", "Военкомат ЦАО", 2)
    assert "status" not in new and new["sent_at"] is None, "статуса в приложении нет; в вуз ещё не ушла"
    for bad in ({"type": "Справка о доходах"}, {"type": "В военкомат", "copies": 0},
                {"type": "В военкомат", "copies": 9}, {"type": "В военкомат", "copies": "2"}):
        assert call(base_url, "/api/v1/documents", "POST", bad)[0] == 400
    _, notes, _ = call(base_url, "/api/v1/notifications")
    assert not [n for n in notes["items"] if n["title"].startswith("Справка")], "уведомлений о статусе нет"

    db.run("UPDATE mslu_fake.control SET value = 'down' WHERE key = 'mode'")
    assert student.send_document_requests(db, FixtureSource(db)) == 0
    assert "не отвечает" in db.row("SELECT last_error FROM document_requests WHERE id = %s::uuid", [new["id"]])["last_error"]
    db.run("UPDATE mslu_fake.control SET value = 'ok' WHERE key = 'mode'")
    assert student.send_document_requests(db, FixtureSource(db)) == 1, "вуз снова доступен — заявка ушла"
    assert student.send_document_requests(db, FixtureSource(db)) == 0, "второй раз не отправляется"
    got = db.row("SELECT * FROM mslu_fake.document_requests WHERE request_id = %s::uuid", [new["id"]])
    assert (got["document_type"], got["destination"], got["copies"], got["group_code"]) == \
        ("В военкомат", "Военкомат ЦАО", 2, "ЛГ-О-231")
    _, body, _ = call(base_url, "/api/v1/documents")
    assert body["items"][0]["sent_at"], "отметка «отправлена в вуз»"
    # worker упал после отправки, но до отметки: повтор с тем же id не создаёт вторую заявку у вуза
    db.run("UPDATE document_requests SET sent_to_mslu_at = NULL WHERE id = %s::uuid", [new["id"]])
    student.send_document_requests(db, FixtureSource(db))
    assert db.row("SELECT count(*) AS n FROM mslu_fake.document_requests")["n"] == 1


def test_app_update_notice_goes_to_notification_center_and_push_queue(db, base_url):
    """«Вышла версия»: на iPhone приложение само не обновляется — сообщаем в центре уведомлений (и push)."""
    status, body, _ = call(base_url, "/stand/app-update", "POST", {"version": "0.2.0", "platform": "bad"})
    assert status == 400
    status, body, _ = call(base_url, "/stand/app-update", "POST", {"version": "0.2.0", "platform": "ios"})
    assert status == 200 and body["recipients"] == 0, "без устройств iOS — некому"
    status, body, _ = call(base_url, "/stand/app-update", "POST", {"version": "0.2.0", "platform": "all"})
    assert status == 200 and body["recipients"] > 0
    _, n, _ = call(base_url, "/api/v1/notifications")
    upd = [x for x in n["items"] if x["type"] == "app_update"]
    assert upd and upd[0]["title"] == "Вышла версия 0.2.0" and "App Store" not in upd[0]["body"]
    assert db.row("SELECT count(*) AS n FROM notification_outbox o JOIN notifications x ON x.id = o.notification_id "
                  "WHERE x.notification_type = 'app_update'")["n"] == body["recipients"]


def test_future_sessions_come_from_curriculum_and_get_dates_later(db, base_url):
    """Будущие сессии видны по учебному плану заранее; дата появляется, когда вуз опубликует экзамен."""
    from app import sync
    from app.source import FixtureSource
    sync.sync_reference(db, FixtureSource(db, honor_mode=False))
    _, body, _ = call(base_url, "/api/v1/grades/plan")
    cur = body["current_semester"]
    assert [s["semester"] for s in body["sessions"]] == list(range(cur, 9)), "до 8-го семестра (бакалавриат очно)"
    assert body["sessions"][-1]["final"] and {i["control"] for i in body["sessions"][-1]["items"]} >= {"state_exam", "thesis"}
    first = body["sessions"][0]
    assert first["session_starts_on"] and first["session_ends_on"], "даты сессии из учебного календаря"
    controls = {i["control"] for i in first["items"]}
    assert controls == {"exam", "credit", "graded_credit", "coursework"}
    dated = [i for i in first["items"] if i["starts_at"]]
    undated = [i for i in first["items"] if not i["starts_at"]]
    assert dated and undated, "часть предметов с датой из расписания сессии, у остальных — «дата позже»"
    assert all(i["control"] != "coursework" for i in dated), "у курсовой даты экзамена нет"
    starts = [i["starts_at"] for i in dated]
    assert starts == sorted(starts) and first["items"][:len(dated)] == dated, "сначала с датами, по порядку"
    # вуз опубликовал дату ещё одного экзамена — она появляется в плане
    subj = next(i["subject"] for i in undated if i["control"] != "coursework")
    db.run("INSERT INTO exams (source_id, group_id, subject_id, starts_at) SELECT 'exam-plan-test', g.id, s.id, "
           "(SELECT session_starts_on FROM academic_periods WHERE session_starts_on >= now()::date "
           " ORDER BY starts_on LIMIT 1) + interval '10 hours' FROM study_groups g, subjects s "
           "WHERE g.code = 'ЛГ-О-231' AND s.title = %s::text", [subj])
    _, body, _ = call(base_url, "/api/v1/grades/plan")
    db.run("DELETE FROM exams WHERE source_id = 'exam-plan-test'")
    assert next(i for i in body["sessions"][0]["items"] if i["subject"] == subj)["starts_at"]


def test_study_program_limits_sessions_and_marks_final(db, base_url):
    """Число семестров зависит от уровня и формы: в последнем семестре следующей сессии нет, сессия — итоговая."""
    from app import sync
    from app.source import FixtureSource
    sync.sync_reference(db, FixtureSource(db, honor_mode=False))
    _, me, _ = call(base_url, "/api/v1/me")
    assert me["study"]["level"] == "bachelor" and me["study"]["form"] == "full_time"
    assert me["study"]["semesters_total"] == 8 and me["study"]["status"] == "studying"
    _, plan, _ = call(base_url, "/api/v1/grades/plan")
    assert len(plan["sessions"]) == 8 - plan["current_semester"] + 1 and not plan["sessions"][0]["final"]
    cur = plan["current_semester"]
    # та же группа, но срок кончается текущим семестром (например, магистратура или ускоренная программа)
    db.run("UPDATE study_groups SET semesters_total = %s::smallint, level = 'master' WHERE code = 'ЛГ-О-231'", [cur])
    try:
        _, plan, _ = call(base_url, "/api/v1/grades/plan")
        _, me, _ = call(base_url, "/api/v1/me")
    finally:
        db.run("UPDATE study_groups SET semesters_total = 8, level = 'bachelor' WHERE code = 'ЛГ-О-231'")
    assert [s["semester"] for s in plan["sessions"]] == [cur] and plan["sessions"][0]["final"]
    assert plan["semesters_total"] == cur and me["study"]["level"] == "master"
