"""Sync worker: сценарии из CLAUDE.md, раздел «Расписание и синхронизация»."""
import datetime as dt

from app import sync
from app.clock import parse
from conftest import ANNA, ELENA, GROUP_CODE, GROUP_ID


def run(db, source, now, **kw):
    with db.tx():
        return sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now, **kw)


def state(db):
    return db.row("SELECT * FROM group_sync_state WHERE group_id = %s::uuid", [GROUP_ID])


def our(db, sid):
    return db.row(
        "SELECT e.*, c.building, c.room FROM schedule_events e LEFT JOIN classrooms c ON c.id = e.classroom_id "
        "WHERE e.source_id = %s::text", [sid])


def count(db, table, where="TRUE"):
    return db.row(f"SELECT count(*) AS n FROM {table} WHERE {where}")["n"]


def notes_for(db, user_id):
    return db.rows("SELECT title, body FROM notifications WHERE user_id = %s::uuid ORDER BY created_at", [user_id])


def test_first_load_creates_lessons_without_push(db, source, now):
    res = run(db, source, now)
    assert res["status"] == "ok" and res["initial"]
    assert count(db, "schedule_events") == 6
    assert state(db)["schedule_version"] == 1
    assert count(db, "notifications") == 0, "первая загрузка не должна слать уведомления"
    assert count(db, "schedule_changes") == 0


def test_second_run_without_changes_keeps_version(db, source, now):
    run(db, source, now)
    res = run(db, source, now)
    assert res["changes"] == 0
    assert state(db)["schedule_version"] == 1
    assert count(db, "schedule_changes") == 0


def test_room_replacement(db, source, now):
    run(db, source, now)
    source.get("t-1").update(building="Остоженка 38с1", room="101", floor=1)
    res = run(db, source, now)
    assert res["changes"] == 1
    row = our(db, "t-1")
    assert (row["building"], row["room"], row["status"]) == ("Остоженка 38с1", "101", "replaced")
    change = db.row("SELECT change_type, old, new FROM schedule_changes")
    assert change["change_type"] == "replaced"
    assert change["old"]["room"] == "408" and change["new"]["room"] == "101"
    assert state(db)["schedule_version"] == 2
    note = notes_for(db, ANNA)
    assert len(note) == 1 and note[0]["title"] == "Замена аудитории"
    assert "Остоженка 38с1, ауд. 101" in note[0]["body"] and "было: Остоженка 36, ауд. 408" in note[0]["body"]
    assert count(db, "notification_outbox", "status = 'pending'") == 4, "по одному на студента группы"


def test_teacher_replacement(db, source, now):
    run(db, source, now)
    source.get("t-1")["teacher_name"] = "Ирина Павлова"
    run(db, source, now)
    assert notes_for(db, ANNA)[0]["title"] == "Замена преподавателя"


def test_cancellation_keeps_row(db, source, now):
    run(db, source, now)
    source.get("t-2")["is_cancelled"] = True
    run(db, source, now)
    assert our(db, "t-2")["status"] == "cancelled", "занятие помечается, а не удаляется"
    assert count(db, "schedule_events") == 6
    assert notes_for(db, ANNA)[0]["title"] == "Пара отменена"


def test_restore_after_cancellation(db, source, now):
    run(db, source, now)
    source.get("t-2")["is_cancelled"] = True
    run(db, source, now)
    source.get("t-2")["is_cancelled"] = False
    run(db, source, now)
    assert our(db, "t-2")["status"] == "scheduled"
    assert [n["title"] for n in notes_for(db, ANNA)] == ["Пара отменена", "Пара состоится"]


def test_time_move_keeps_lesson_id(db, source, now):
    run(db, source, now)
    before = our(db, "t-3")
    l = source.get("t-3")
    l["starts_at"] = (parse(l["starts_at"]) + dt.timedelta(minutes=100)).isoformat()
    l["ends_at"] = (parse(l["ends_at"]) + dt.timedelta(minutes=100)).isoformat()
    run(db, source, now)
    after = our(db, "t-3")
    assert after["id"] == before["id"], "при стабильном id перенос — это не «удалили и создали»"
    assert after["status"] == "moved" and parse(after["starts_at"]) == parse(l["starts_at"])
    assert count(db, "schedule_events") == 6
    note = notes_for(db, ANNA)[0]
    assert note["title"] == "Перенос пары" and "14:30" in note["body"] and "было: завтра 12:50" in note["body"]


def test_empty_source_response_is_not_applied(db, source, now):
    run(db, source, now)
    source.lessons = []
    res = run(db, source, now)
    assert res["rejected"] and res["status"] == "failed"
    assert count(db, "schedule_events", "status <> 'cancelled'") == 6, "расписание осталось прежним"
    assert count(db, "notifications") == 0
    assert state(db)["schedule_version"] == 1
    assert "изменения не применены" in state(db)["last_error"]


def test_truncated_source_response_is_not_applied(db, source, now):
    run(db, source, now)
    source.lessons = source.lessons[:2]
    res = run(db, source, now)
    assert res["rejected"]
    assert count(db, "schedule_events", "status = 'cancelled'") == 0
    assert count(db, "notifications") == 0


def test_recovery_after_rejected_response(db, source, now):
    run(db, source, now)
    full, source.lessons = source.lessons, []
    run(db, source, now)
    source.lessons = full
    res = run(db, source, now)
    assert res["status"] == "ok" and res["changes"] == 0
    assert state(db)["error_count"] == 0 and state(db)["last_error"] is None


def test_lesson_deleted_in_source_is_marked_cancelled(db, source, now):
    run(db, source, now)
    source.lessons = [l for l in source.lessons if l["source_id"] != "t-4"]
    res = run(db, source, now)
    assert res["changes"] == 1 and not res["rejected"]
    assert our(db, "t-4")["status"] == "cancelled"
    assert notes_for(db, ANNA)[0]["title"] == "Пара отменена"


def test_changes_of_one_run_collapse_into_one_push(db, source, now):
    run(db, source, now)
    source.get("t-1").update(room="212", floor=2)
    source.get("t-2")["is_cancelled"] = True
    res = run(db, source, now)
    assert res["changes"] == 2
    notes = notes_for(db, ANNA)
    assert len(notes) == 1, "два изменения за проход — одно уведомление"
    assert notes[0]["title"] == "Изменения в расписании: 2"
    assert "Замена аудитории" in notes[0]["body"] and "Пара отменена" in notes[0]["body"]
    assert state(db)["schedule_version"] == 2, "одно повышение версии на проход"


def test_subgroup_change_notifies_only_that_subgroup(db, source, now):
    run(db, source, now)
    source.get("t-5").update(room="305")
    run(db, source, now)
    assert notes_for(db, ANNA) == [], "Анна в подгруппе нем-1, занятие нем-2 её не касается"
    assert len(notes_for(db, ELENA)) == 1


def test_far_future_change_is_logged_but_not_pushed(db, source, now):
    run(db, source, now)
    source.get("t-far").update(room="110", floor=1)
    run(db, source, now)
    assert count(db, "schedule_changes") == 1
    assert count(db, "notifications") == 0, "уведомляем только об изменениях в ближайшие дни"


def test_disabled_notifications_are_respected(db, source, now):
    run(db, source, now)
    db.run("UPDATE notification_settings SET schedule_changes = FALSE WHERE user_id = %s::uuid", [ANNA])
    source.get("t-1").update(room="212", floor=2)
    run(db, source, now)
    assert notes_for(db, ANNA) == [] and len(notes_for(db, ELENA)) == 1


def test_source_unavailable_keeps_data_and_marks_stale(db, source, now):
    run(db, source, now)
    source.down = True
    res = run(db, source, now, stale_after=0)
    assert res["status"] == "stale" and res["error"]
    assert count(db, "schedule_events", "status <> 'cancelled'") == 6, "последнее известное расписание на месте"
    assert state(db)["error_count"] == 1
    source.down = False
    assert run(db, source, now)["status"] == "ok"


def test_source_unavailable_on_cold_start_stays_never(db, source, now):
    source.down = True
    res = run(db, source, now)
    assert res["status"] == "never"
    assert count(db, "schedule_events") == 0


def test_conflicting_floor_of_one_room_does_not_flap(db, source, now):
    """Найдено нагрузочным тестом: две группы с разным этажом у одной аудитории переписывали его
    по очереди, и каждый проход давал «замену» всех занятий в этой аудитории у обеих групп."""
    other = db.row("SELECT id, code FROM study_groups WHERE code = 'ПП-О-241'")
    clash = dict(source.get("t-1"), source_id="other-1", group_code=other["code"], floor=3)   # та же 408, этаж 3
    source.lessons.append(clash)

    def both():
        with db.tx():
            a = sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now)
        with db.tx():
            b = sync.sync_group(db, source, other["id"], other["code"], now)
        return a["changes"] + b["changes"]
    both()
    assert both() == 0 and both() == 0, "без правок в источнике изменений нет"
    assert count(db, "schedule_changes") == 0 and count(db, "notifications") == 0


def test_queue_picks_priority_group_first(db, source, now):
    sync.ensure_states(db)
    db.run("UPDATE group_sync_state SET next_run_at = now() + interval '1 hour'")
    db.run("UPDATE group_sync_state SET priority = 1 WHERE group_id = %s::uuid", [GROUP_ID])
    results = sync.run_due(db, source, lambda: now)
    assert [r["group"] for r in results] == [GROUP_CODE], "по требованию синкается только запрошенная группа"
    assert state(db)["priority"] == 0
