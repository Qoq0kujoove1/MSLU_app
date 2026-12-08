"""Расписание из шаблонов (этап 2, docs/review-answers.md, разделы 3–4).

Развёртывание проверяется на фиксированных датах осени 2026 года, синк — на
источнике в памяти (TemplateListSource) с датами от «сейчас» и на имитации
МГЛУ (FixtureSource + fixtures).
"""
import datetime as dt
from urllib.parse import quote

from app import expand, fixtures, stand, sync
from app.clock import MSK, parse
from app.source import FixtureSource
from conftest import ANNA, ELENA, GROUP_CODE, GROUP_ID, call, semester_now

D = dt.date
PAIRS = [{"pair": n, "starts": a, "ends": b} for n, (a, b) in fixtures.PAIRS.items()]


def period(start, end, anchor=None, parity="odd", sid="sem"):
    return {"source_id": sid, "title": sid, "starts_on": start, "ends_on": end,
            "parity_anchor": anchor or start, "anchor_parity": parity}


AUTUMN = period("2026-09-01", "2026-12-30")


def tpl(sid, weekday, pair, parity="every", subject=("LING", "Общее языкознание"), room="101",
        valid_from="2026-09-01", valid_to=None, replaces=None, subgroup=None, group=GROUP_CODE):
    return {"source_id": sid, "group_code": group, "subgroup": subgroup, "subject_code": subject[0],
            "subject_title": subject[1], "kind": "lecture", "teacher_name": "Сергей Волков",
            "building": "Остоженка 38с1", "room": room, "floor": 1, "online_url": None, "weekday": weekday,
            "pair": pair, "parity": parity, "valid_from": valid_from, "valid_to": valid_to,
            "replaces_source_id": replaces, "changed_at": None}


def cal(periods=(AUTUMN,), days=()):
    return expand.prepare_calendar(PAIRS, periods, days)


def on(calendar, templates, day, overrides=(), practices=()):
    """Занятия одного дня."""
    data = {"templates": list(templates), "overrides": list(overrides), "practices": list(practices)}
    return expand.expand(calendar, data, day, day + dt.timedelta(days=1))


# ---------- Развёртывание: семь случаев из раздела 4 ----------

def test_holiday_in_the_middle_of_the_week():
    c = cal(days=[{"day": "2026-11-04", "kind": "holiday", "as_weekday": None, "title": "День народного единства"}])
    week = [tpl("t-tue", 2, 1), tpl("t-wed", 3, 1), tpl("t-thu", 4, 1)]
    assert on(c, week, D(2026, 11, 4)) == [], "в праздник занятий нет"
    assert len(on(c, week, D(2026, 11, 3))) == 1 and len(on(c, week, D(2026, 11, 5))) == 1
    assert len(on(c, week, D(2026, 11, 11))) == 1, "через неделю среда обычная"


def test_transferred_workday_uses_other_weekday_schedule():
    c = cal(days=[{"day": "2026-11-07", "kind": "transfer", "as_weekday": 3, "title": "Перенос"}])
    week = [tpl("t-wed", 3, 2), tpl("t-sat", 6, 4, subject=("TRANSL", "Перевод"))]
    sat = on(c, week, D(2026, 11, 7))
    assert [l["template_id"] for l in sat] == ["t-wed"], "суббота по расписанию среды, своих субботних пар нет"
    assert sat[0]["source_id"] == "t-wed:2026-11-07" and sat[0]["starts_at"].startswith("2026-11-07T11:10")


def test_first_week_of_semester_starting_midweek():
    c = cal(periods=[period("2026-09-02", "2026-12-30")])   # среда
    week = [tpl("mon-odd", 1, 1, "odd"), tpl("tue", 2, 1), tpl("thu-odd", 4, 1, "odd"),
            tpl("thu-even", 4, 2, "even", subject=("STYL", "Стилистика"))]
    assert on(c, week, D(2026, 8, 31)) == [] and on(c, week, D(2026, 9, 1)) == [], "до начала семестра пар нет"
    assert [l["template_id"] for l in on(c, week, D(2026, 9, 3))] == ["thu-odd"], "неполная первая неделя нечётная"
    assert on(c, week, D(2026, 9, 7)) == [], "вторая неделя чётная: пары по нечётным нет"
    assert [l["template_id"] for l in on(c, week, D(2026, 9, 10))] == ["thu-even"]


def test_practice_of_one_group_does_not_touch_neighbour():
    c = cal()
    practice = [{"source_id": "pr-1", "group_code": "ПП-О-241", "starts_on": "2026-11-16", "ends_on": "2026-11-29",
                 "kind": "Педагогическая практика"}]
    extra = {"source_id": "x-1", "group_code": "ПП-О-241", "template_source_id": None, "day": "2026-11-17",
             "action": "extra", "pair": 6, "subject_code": "PED", "subject_title": "Педагогика", "kind": "other",
             "building": "Остоженка 36", "room": "110", "floor": 1, "changed_at": None}
    a = [tpl("a-tue", 2, 1, group="ПП-О-241")]
    b = [tpl("b-tue", 2, 1, group="ЛГ-О-231")]
    assert [l["source_id"] for l in on(c, a, D(2026, 11, 17), [extra], practice)] == ["x-1"], \
        "у группы на практике повторяющихся пар нет, разовое занятие остаётся"
    assert len(on(c, b, D(2026, 11, 17))) == 1, "соседняя группа учится как обычно"
    assert len(on(c, a, D(2026, 12, 1), practices=practice)) == 1, "после практики пары вернулись"


def test_parity_changes_by_week_not_by_month():
    c = cal()   # 1 сентября 2026 — вторник, неделя 31.08–06.09 нечётная
    odd = [tpl("tue-odd", 2, 1, "odd"), tpl("thu-odd", 4, 1, "odd")]
    assert len(on(c, odd, D(2026, 9, 29))) == 1 and len(on(c, odd, D(2026, 10, 1))) == 1, \
        "29 сентября и 1 октября — одна неделя (пятая, нечётная)"
    assert on(c, odd, D(2026, 10, 6)) == [] and on(c, odd, D(2026, 10, 8)) == []
    assert expand.week_parity(AUTUMN, D(2026, 12, 28)) == "even", "18-я неделя: 119 дней от 31 августа"
    spring = period("2027-02-09", "2027-05-31")
    assert expand.week_parity(spring, D(2027, 2, 28)) == "odd" and expand.week_parity(spring, D(2027, 3, 1)) == "even"


def test_template_changed_from_date_keeps_lesson_ids():
    c = cal()
    chain = [tpl("t1", 2, 2, valid_to="2026-11-23"), tpl("t1~", 2, 2, room="202", valid_from="2026-11-24", replaces="t1")]
    before, after = on(c, chain, D(2026, 11, 17)), on(c, chain, D(2026, 11, 24))
    assert before[0]["room"] == "101" and after[0]["room"] == "202" and after[0]["template_id"] == "t1~"
    assert after[0]["source_id"] == "t1:2026-11-24", "id от первого шаблона цепочки: то же занятие, не новое"


def test_one_off_overrides_on_top_of_template():
    c = cal()
    t = [tpl("t", 2, 2)]
    base = {"group_code": GROUP_CODE, "template_source_id": "t", "day": "2026-11-17", "changed_at": None}
    room = dict(base, source_id="o1", action="change", building="Остоженка 36", room="212", floor=2)
    l = on(c, t, D(2026, 11, 17), [room])[0]
    assert (l["source_id"], l["room"], l["override_id"]) == ("t:2026-11-17", "212", "o1")
    assert on(c, t, D(2026, 11, 24), [room])[0]["room"] == "101", "разовая замена — только на свою дату"
    moved = on(c, t, D(2026, 11, 17), [dict(base, source_id="o2", action="change", pair=4)])[0]
    assert moved["source_id"] == "t:2026-11-17" and moved["starts_at"].startswith("2026-11-17T14:30")
    assert on(c, t, D(2026, 11, 17), [dict(base, source_id="o3", action="cancel")])[0]["is_cancelled"]


# ---------- Синк из шаблонов ----------

class TemplateListSource:
    """Источник с шаблонами в памяти. Календарь: один период вокруг «сейчас», чётность от текущей недели."""

    def __init__(self, now, templates):
        self.templates, self.overrides, self.practices, self.days = templates, [], [], []
        start = now.date() - dt.timedelta(days=60)
        self.periods = [period(start.isoformat(), (now.date() + dt.timedelta(days=90)).isoformat(),
                               anchor=now.date().isoformat())]

    def fetch_calendar(self):
        return {"pair_times": PAIRS, "periods": self.periods, "days": self.days, "buildings": []}

    def fetch_group_schedule(self, group_code, date_from, date_to):
        mine = lambda rows: [dict(r) for r in rows if r["group_code"] == group_code]
        return {"templates": mine(self.templates), "overrides": mine(self.overrides),
                "practices": mine(self.practices)}

    def fetch_exams(self):
        return []


def run(db, source, now):
    with db.tx():
        return sync.sync_group(db, source, GROUP_ID, GROUP_CODE, now)


def notes(db, user):
    return db.rows("SELECT title, body FROM notifications WHERE user_id = %s::uuid ORDER BY created_at", [user])


def count(db, sql, params=()):
    return db.row(f"SELECT count(*) AS n FROM ({sql}) x", params)["n"]


def week_source(now):
    """Пара по общему языкознанию каждый будний день и перевод по дню «завтра»."""
    start = (now.date() - dt.timedelta(days=60)).isoformat()
    tomorrow = (now + dt.timedelta(days=1)).isoweekday()
    ts = [tpl(f"ling-{wd}", wd, 1, valid_from=start) for wd in range(1, 6)]
    ts.append(tpl("transl", tomorrow, 3, subject=("TRANSL", "Теория и практика перевода"), room="202", valid_from=start))
    return TemplateListSource(now, ts)


def test_template_sync_first_load_and_mirror(db, now):
    src = week_source(now)
    res = run(db, src, now)
    assert res["status"] == "ok" and res["initial"] and count(db, "SELECT 1 FROM notifications") == 0
    events = db.rows("SELECT source_id, template_source_id, lesson_date FROM schedule_events WHERE template_source_id IS NOT NULL")
    assert events and all(e["source_id"] == f"{e['template_source_id']}:{e['lesson_date']}" for e in events)
    assert count(db, "SELECT 1 FROM schedule_templates WHERE group_id = %s::uuid", [GROUP_ID]) == 6
    assert run(db, src, now)["changes"] == 0, "повторный проход без изменений"


def test_template_change_mid_semester_gives_one_notification(db, now):
    src = week_source(now)
    run(db, src, now)
    since = now.date() + dt.timedelta(days=8)
    old = next(t for t in src.templates if t["source_id"] == "transl")
    old["valid_to"] = (since - dt.timedelta(days=1)).isoformat()
    src.templates.append(dict(old, source_id="transl~", room="415", building="Остоженка 38с2",
                              valid_from=since.isoformat(), valid_to=None, replaces_source_id="transl"))
    events_before = count(db, "SELECT 1 FROM schedule_events")
    res = run(db, src, now)
    assert res["changes"] >= 1 and count(db, "SELECT 1 FROM schedule_events") == events_before, \
        "занятия те же (стабильный id), новых строк нет"
    journal = db.rows("SELECT change_type, new->>'room' AS room FROM schedule_changes")
    assert journal and all(j["change_type"] == "replaced" and j["room"] == "415" for j in journal), \
        "в журнале каждая дата"
    anna = notes(db, ANNA)
    first = min(parse(e["starts_at"]) for e in db.rows(
        "SELECT starts_at FROM schedule_events WHERE template_source_id = 'transl~'")).astimezone(MSK)
    assert len(anna) == 1 and anna[0]["title"] == "Расписание по предмету изменено"
    assert f"с {first.day} {sync.MONTHS[first.month - 1]}" in anna[0]["body"] and "ауд. 415" in anna[0]["body"], \
        "одно уведомление «изменено с …», хотя изменение дальше 7 дней"


def test_one_off_change_over_template_notifies_by_date_within_7_days(db, now):
    src = week_source(now)
    run(db, src, now)
    tomorrow, far = now.date() + dt.timedelta(days=1), now.date() + dt.timedelta(days=9)   # 9 дней: за горизонтом, но в окне
    far_tpl = next(t["source_id"] for t in src.templates if t["source_id"].startswith("ling-")
                   and int(t["weekday"]) == far.isoweekday()) if far.isoweekday() <= 5 else None
    src.overrides.append({"source_id": "o-near", "group_code": GROUP_CODE, "template_source_id": "transl",
                          "day": tomorrow.isoformat(), "action": "change", "building": "Остоженка 36",
                          "room": "212", "floor": 2, "changed_at": None})
    if far_tpl:
        src.overrides.append({"source_id": "o-far", "group_code": GROUP_CODE, "template_source_id": far_tpl,
                              "day": far.isoformat(), "action": "cancel", "changed_at": None})
    run(db, src, now)
    anna = notes(db, ANNA)
    assert len(anna) == 1 and anna[0]["title"] == "Замена аудитории" and "ауд. 212" in anna[0]["body"], \
        "разовое изменение — уведомление по дате, дальнее — только в журнал"
    if far_tpl:
        assert count(db, "SELECT 1 FROM schedule_changes WHERE change_type = 'cancelled'") == 1
    assert count(db, "SELECT 1 FROM schedule_overrides") == len(src.overrides), "копия разовых изменений"


def test_practice_start_is_not_rejected_as_truncated_answer(db, now):
    src = week_source(now)
    run(db, src, now)
    src.practices.append({"source_id": "pr", "group_code": GROUP_CODE, "starts_on": (now.date() - dt.timedelta(days=30)).isoformat(),
                          "ends_on": (now.date() + dt.timedelta(days=60)).isoformat(), "kind": "Практика"})
    res = run(db, src, now)
    assert res["status"] == "ok" and not res["rejected"], "занятий стало ноль законно: шаблоны на месте"
    assert count(db, "SELECT 1 FROM schedule_events WHERE status <> 'cancelled' AND starts_at >= now()") == 0
    assert count(db, "SELECT 1 FROM practice_periods") == 1


def test_lost_templates_are_rejected(db, now):
    src = week_source(now)
    run(db, src, now)
    src.templates = src.templates[:1]
    res = run(db, src, now)
    assert res["rejected"] and "шаблонов" in res["error"]
    assert count(db, "SELECT 1 FROM schedule_events WHERE status = 'cancelled'") == 0
    src.templates, src.periods = [], []
    assert run(db, src, now)["rejected"], "пустой календарь тоже не применяется"


def test_subgroup_template_change_reaches_only_that_subgroup(db, now):
    start = (now.date() - dt.timedelta(days=60)).isoformat()
    src = TemplateListSource(now, [tpl(f"ling-{wd}", wd, 1, valid_from=start) for wd in range(1, 6)] +
                             [tpl("ger2", (now + dt.timedelta(days=1)).isoweekday(), 4, subgroup="нем-2",
                                  subject=("GER-2", "Немецкий"), valid_from=start)])
    run(db, src, now)
    src.templates[-1]["room"] = "306"
    run(db, src, now)
    assert notes(db, ANNA) == [] and len(notes(db, ELENA)) == 1


# ---------- Имитация МГЛУ (fixtures) и диспетчер ----------

def test_fixtures_holiday_transfer_practice_and_parity(db):
    today = semester_now(db).date()
    y = fixtures.academic_year(today)
    fixtures.ensure_fixtures(db, today)
    nov4 = D(y, 11, 4)
    assert stand.source_day(db, GROUP_CODE, nov4)[0] == [] and "единства" in stand.source_day(db, GROUP_CODE, nov4)[1]["special"]
    transfer = db.row("SELECT day, as_weekday FROM mslu_fake.calendar_days WHERE kind = 'transfer'")
    if transfer:
        lessons, info = stand.source_day(db, GROUP_CODE, D.fromisoformat(transfer["day"]))
        assert lessons and info["as_weekday"] == nov4.isoweekday()
        weekdays = db.rows("SELECT DISTINCT weekday FROM mslu_fake.schedule_templates WHERE source_id = ANY(%s::text[])",
                           ["{" + ",".join(l["template_id"] for l in lessons) + "}"])
        assert [w["weekday"] for w in weekdays] == [nov4.isoweekday()], "суббота по расписанию дня праздника"
    p = db.row("SELECT starts_on FROM mslu_fake.practice_periods")
    day = D.fromisoformat(p["starts_on"]) + dt.timedelta(days=1)   # вторник практики
    assert stand.source_day(db, "ПП-О-241", day)[0] == [] and stand.source_day(db, "ПП-О-241", day)[1]["practice"]
    assert stand.source_day(db, GROUP_CODE, day)[0], "у соседней группы занятия есть"
    mondays = [D(y, 9, 1) + dt.timedelta(days=(7 - D(y, 9, 1).weekday()) % 7 + 7 * k) for k in range(2)]
    subjects = [{l["subject_code"] for l in stand.source_day(db, GROUP_CODE, m)[0]} for m in mondays]
    assert ("LING" in subjects[0]) != ("LING" in subjects[1]), "лекция по нечётным, через неделю — по чётным"


def test_dispatcher_template_from_date_and_one_off_override(db, base_url):
    now = semester_now(db)
    fixtures.ensure_fixtures(db, now.date())
    tid = fixtures.template_id(GROUP_CODE, 2, 2, None, "every")
    tue = now.date() + dt.timedelta(days=(1 - now.weekday()) % 7 + 7)   # вторник через неделю и больше
    status, row, _ = call(base_url, "/stand/template", "POST",
                          {"template_id": tid, "from": tue.isoformat(), "building": "Остоженка 38с2", "room": "415", "floor": 4})
    assert status == 200 and row["replaces_source_id"] == tid and row["valid_from"] == tue.isoformat()
    before = next(l for l in stand.source_day(db, GROUP_CODE, tue - dt.timedelta(days=7))[0] if l["subject_code"] == "TRANSL")
    after = next(l for l in stand.source_day(db, GROUP_CODE, tue)[0] if l["subject_code"] == "TRANSL")
    assert before["room"] == "202" and after["room"] == "415" and after["source_id"] == f"{tid}:{tue.isoformat()}"

    status, _, _ = call(base_url, "/stand/override", "POST",
                        {"template_id": after["template_id"], "day": tue.isoformat(), "action": "cancel"})
    assert status == 200
    assert next(l for l in stand.source_day(db, GROUP_CODE, tue)[0] if l["subject_code"] == "TRANSL")["is_cancelled"]
    call(base_url, "/stand/override", "POST", {"template_id": after["template_id"], "day": tue.isoformat(), "action": "restore"})
    assert db.row("SELECT count(*) AS n FROM mslu_fake.schedule_overrides")["n"] == 0
    status, body, _ = call(base_url, "/stand/override", "POST",
                           {"template_id": after["template_id"], "day": tue.isoformat(), "action": "later"})
    assert status == 200 and body["pair"] == 3
    _, ov, _ = call(base_url, f"/stand/overview?group={quote(GROUP_CODE)}&date={tue.isoformat()}")
    assert ov["day"]["parity"] in ("odd", "even") and any(l["override_id"] for l in ov["source_lessons"])


def test_reference_sync_mirrors_calendar_buildings_and_exams(db, base_url):
    now = semester_now(db)
    fixtures.ensure_fixtures(db, now.date())
    db.run("UPDATE mslu_fake.exams SET consultation_at = starts_at - interval '1 day', consultation_room = '212' "
           "WHERE source_id = 'exam-231-2'")
    assert sync.sync_reference(db, FixtureSource(db)) > 0
    y = fixtures.academic_year(now.date())
    assert db.row("SELECT kind FROM calendar_days WHERE day = %s::date", [D(y, 11, 4)])["kind"] == "holiday"
    assert db.row("SELECT count(*) AS n FROM pair_times")["n"] == len(fixtures.PAIRS)
    assert db.row("SELECT count(*) AS n FROM academic_periods WHERE parity_anchor IS NOT NULL")["n"] >= 2
    assert db.row("SELECT count(*) AS n FROM classrooms c JOIN buildings b ON b.id = c.building_id")["n"] > 0
    assert db.row("SELECT consultation_room FROM exams WHERE source_id = 'exam-231-2'")["consultation_room"] == "212"
    db.run("UPDATE mslu_fake.control SET value = 'empty' WHERE key = 'mode'")
    assert sync.sync_reference(db, FixtureSource(db)) == 0
    assert db.row("SELECT count(*) AS n FROM pair_times")["n"] == len(fixtures.PAIRS), "пустой ответ справочники не стирает"
