"""Развёртывание расписания: шаблоны + календарь + разовые изменения → занятия на даты.

Правило из docs/review-answers.md, раздел 4. Дата D попадает в расписание группы G, если:
1. D входит в учебный период и не праздник и не каникулы;
2. у G на D нет практики (во время практики повторяющихся занятий нет);
3. чётность недели D считается по правилу периода (academic_periods), не в коде;
4. берутся шаблоны с тем же днём недели и чётностью, D внутри срока действия шаблона;
5. если D — перенос («учимся по расписанию другого дня»), берётся тот день недели;
6. поверх накладываются разовые изменения: отмена, перенос, замена аудитории или преподавателя;
7. добавляются разовые занятия без шаблона.

Стабильный id занятия = id шаблона + дата. Если вуз изменил занятие «с даты»
(старый шаблон закрыт, новый ссылается на него через replaces_source_id), id
берётся от первого шаблона цепочки: то же занятие остаётся тем же, а не
«удалили и создали». У разовых занятий id свой, от вуза.

Функция чистая: на входе данные источника, на выходе список занятий в формате
MsluSource.fetch_group_lessons (плюс template_id и override_id).
"""
import datetime as dt

from .clock import MSK

MARGIN = dt.timedelta(days=14)   # перенос может привести занятие в окно из-за его границ


def _d(v):
    return v if isinstance(v, dt.date) or v is None else dt.date.fromisoformat(v)


to_date = _d   # «2026-11-04» или date → date


def _t(v):
    return v if isinstance(v, dt.time) else dt.time.fromisoformat(v)


def monday(day):
    return day - dt.timedelta(days=day.weekday())


def period_of(periods, day):
    for p in periods:
        if _d(p["starts_on"]) <= day <= _d(p["ends_on"]):
            return p
    return None


def week_parity(period, day):
    """'odd' или 'even'. Неделя с parity_anchor имеет чётность anchor_parity, дальше по очереди."""
    weeks = (monday(day) - monday(_d(period["parity_anchor"]))).days // 7
    same = weeks % 2 == 0
    anchor = period.get("anchor_parity") or "odd"
    return anchor if same else ("even" if anchor == "odd" else "odd")


def teaching_weekday(calendar, day):
    """День недели, по расписанию которого учимся в день D, или None (не учимся)."""
    period = period_of(calendar["periods"], day)
    if period is None:
        return None, None
    special = calendar["days"].get(day)
    if special and special["kind"] in ("holiday", "vacation"):
        return None, period
    if special and special["kind"] == "transfer":
        return int(special["as_weekday"]), period
    return day.isoweekday(), period


def _at(calendar, day, pair):
    starts, ends = calendar["pairs"][int(pair)]
    return (dt.datetime.combine(day, _t(starts), MSK).isoformat(),
            dt.datetime.combine(day, _t(ends), MSK).isoformat())


def _latest(*values):
    vs = [v for v in values if v]
    return max(vs) if vs else None


def _apply_place(lesson, o):
    if o.get("building") or o.get("room"):
        lesson.update(building=o.get("building"), room=o.get("room"), floor=o.get("floor"), online_url=None)
    elif o.get("online_url"):
        lesson.update(building=None, room=None, floor=None, online_url=o["online_url"])
    if o.get("teacher_name"):
        lesson["teacher_name"] = o["teacher_name"]


def prepare_calendar(pair_times, periods, days):
    """Справочники источника → вид, удобный для развёртывания."""
    return {"pairs": {int(p["pair"]): (p["starts"], p["ends"]) for p in pair_times},
            "periods": list(periods),
            "days": {_d(x["day"]): x for x in days}}


def expand(calendar, data, date_from, date_to):
    """Занятия группы со стартом в [date_from, date_to).

    data: {"templates": [...], "overrides": [...], "practices": [...]} одной группы.
    """
    templates = {t["source_id"]: t for t in data["templates"]}

    def root(t):
        seen = {t["source_id"]}
        while t.get("replaces_source_id") in templates and t["replaces_source_id"] not in seen:
            t = templates[t["replaces_source_id"]]
            seen.add(t["source_id"])
        return t["source_id"]

    roots = {sid: root(t) for sid, t in templates.items()}
    overrides, extras = {}, []
    for o in data.get("overrides", []):
        if o["action"] == "extra":
            extras.append(o)
        else:
            overrides[(o["template_source_id"], _d(o["day"]))] = o
    practices = [(_d(p["starts_on"]), _d(p["ends_on"])) for p in data.get("practices", [])]

    out = []
    day, last = date_from - MARGIN, date_to + MARGIN
    while day < last:
        weekday, period = teaching_weekday(calendar, day)
        on_practice = any(a <= day <= b for a, b in practices)
        if weekday is not None and not on_practice:
            parity = week_parity(period, day)
            for t in templates.values():
                if int(t["weekday"]) != weekday or t.get("parity", "every") not in ("every", parity):
                    continue
                if day < _d(t["valid_from"]) or (t.get("valid_to") and day > _d(t["valid_to"])):
                    continue
                starts, ends = _at(calendar, day, t["pair"])
                lesson = {"source_id": f"{roots[t['source_id']]}:{day.isoformat()}", "template_id": t["source_id"],
                          "override_id": None, "lesson_date": day.isoformat(), "subgroup": t.get("subgroup"), "starts_at": starts, "ends_at": ends,
                          "subject_code": t["subject_code"], "subject_title": t["subject_title"], "kind": t["kind"],
                          "teacher_name": t.get("teacher_name"), "building": t.get("building"),
                          "room": t.get("room"), "floor": t.get("floor"), "online_url": t.get("online_url"),
                          "is_cancelled": False, "changed_at": t.get("changed_at")}
                o = overrides.get((t["source_id"], day))
                if o:
                    lesson["override_id"] = o["source_id"]
                    lesson["changed_at"] = _latest(t.get("changed_at"), o.get("changed_at"))
                    if o["action"] == "cancel":
                        lesson["is_cancelled"] = True
                    else:
                        if o.get("new_day") or o.get("pair"):
                            lesson["starts_at"], lesson["ends_at"] = _at(
                                calendar, _d(o.get("new_day")) or day, o.get("pair") or t["pair"])
                        _apply_place(lesson, o)
                out.append(lesson)
        day += dt.timedelta(days=1)

    for o in extras:
        day = _d(o["day"])
        starts, ends = _at(calendar, day, o["pair"])
        lesson = {"source_id": o["source_id"], "template_id": None, "override_id": o["source_id"],
                  "lesson_date": day.isoformat(),
                  "subgroup": o.get("subgroup"), "starts_at": starts, "ends_at": ends,
                  "subject_code": o["subject_code"], "subject_title": o["subject_title"],
                  "kind": o.get("kind") or "other", "teacher_name": None, "building": None, "room": None,
                  "floor": None, "online_url": None, "is_cancelled": False, "changed_at": o.get("changed_at")}
        _apply_place(lesson, o)
        out.append(lesson)

    lo = dt.datetime.combine(date_from, dt.time(0), MSK)
    hi = dt.datetime.combine(date_to, dt.time(0), MSK)
    out = [l for l in out if lo <= dt.datetime.fromisoformat(l["starts_at"]) < hi]
    return sorted(out, key=lambda l: (l["starts_at"], l["source_id"]))
