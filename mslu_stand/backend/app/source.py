"""Источник данных МГЛУ.

Sync worker знает только интерфейс MsluSource. Сейчас за ним стоит
FixtureSource (схема mslu_fake с выдуманными данными). Когда вуз даст доступ к
тестовой базе, появится вторая реализация с теми же методами, а остальной код
не изменится.

Расписание источник отдаёт одним из двух способов (docs/review-answers.md, раздел 5):
- готовые занятия по датам (fetch_group_lessons) — если у вуза есть такое представление;
- шаблоны, разовые изменения, практики и календарь (fetch_group_schedule +
  fetch_calendar) — тогда разворачиваем сами (app.expand).
Sync worker выбирает способ по тому, какие методы есть у источника.
"""
import datetime as dt
import random
from typing import Protocol

from .db import DbBusy, DbTimeout, DbUnavailable

MARGIN = dt.timedelta(days=14)


class SourceUnavailable(Exception):
    """Источник не ответил: сеть, VPN, база вуза на обслуживании."""


class MsluSource(Protocol):
    def fetch_group_lessons(self, group_code: str, date_from: str, date_to: str) -> list[dict]:
        """Готовые занятия группы с date_from (включительно) по date_to (не включая).

        Каждое занятие — словарь с ключами: source_id, subgroup, starts_at,
        ends_at, subject_code, subject_title, kind, teacher_name, building,
        room, floor, online_url, is_cancelled, changed_at.
        """
        ...


class TemplateSource(Protocol):
    def fetch_calendar(self) -> dict:
        """{"pair_times", "periods", "days", "buildings"}: звонки, учебные периоды
        с правилом чётности, особые дни (праздник, каникулы, перенос), корпуса."""
        ...

    def fetch_group_schedule(self, group_code: str, date_from, date_to) -> dict:
        """{"templates", "overrides", "practices"} группы. Шаблоны — все шаблоны группы
        за семестр, разовые изменения и практики — в окне ± 2 недели."""
        ...

    def fetch_exams(self) -> list[dict]:
        """Экзамены и зачёты сессии всех групп."""
        ...

    def fetch_curriculum(self) -> list[dict]:
        """Учебный план: группа, семестр, предмет, форма контроля (exam, credit, graded_credit, coursework)."""
        ...

    def fetch_groups(self) -> list[dict]:
        """Группы текущего семестра: code, program, course_year, faculty."""
        ...

    def probe(self) -> None:
        """Самый дешёвый запрос: источник жив? Иначе SourceUnavailable."""
        ...

    def submit_document_request(self, request: dict) -> None:
        """Единственная запись в МГЛУ: заявка на справку (id, document_type, destination, copies,
        student_number, display_name, code). Повтор с тем же id не создаёт вторую заявку."""
        ...


class FixtureSource:
    """Читает имитацию БД МГЛУ (схема mslu_fake) и слушается режима стенда.

    db — отдельное соединение «к вузу» со своими таймаутами (подключение 5 с,
    запрос 15 с, docs/review-answers.md, раздел 7). Таймаут, обрыв или
    недоступность базы — SourceUnavailable, как у настоящего источника.
    mslu_fake.control: mode (ok / empty / down), delay_ms — задержка ответа
    на стороне базы (pg_sleep), чтобы таймаут срабатывал по-настоящему, и
    error_rate — доля запросов, которые падают (нагрузочный тест).
    """

    def __init__(self, db, honor_mode=True):
        self.db = db
        self.honor_mode = honor_mode   # False — диспетчер видит данные «вуза» и при сбое

    def _rows(self, sql, params=()):
        try:
            return self.db.rows(sql, params)
        except (DbTimeout, DbUnavailable, DbBusy) as e:
            if isinstance(e, DbUnavailable):   # соединение оборвалось: следующее подключится заново
                self.db.close()
            raise SourceUnavailable(f"источник МГЛУ: {type(e).__name__}") from None

    def mode(self):
        r = self._rows("SELECT key, value FROM mslu_fake.control WHERE key IN ('mode', 'delay_ms', 'error_rate')")
        return {x["key"]: x["value"] for x in r}

    def _check(self):
        if not self.honor_mode:
            return True
        m = self.mode()
        if m.get("mode") == "down":
            raise SourceUnavailable("источник МГЛУ не отвечает")
        if random.random() < float(m.get("error_rate") or 0):   # доля сбоев для нагрузочного теста
            raise SourceUnavailable("источник МГЛУ: случайный сбой (error_rate)")
        delay = int(m.get("delay_ms") or 0)
        if delay:
            self._rows("SELECT pg_sleep(%s::double precision / 1000)", [delay])
        return m.get("mode") != "empty"

    def probe(self):
        self._check()

    def fetch_groups(self):
        if not self._check():
            return []
        return self._rows("SELECT code, program, course_year, faculty FROM mslu_fake.groups ORDER BY code")

    def fetch_calendar(self):
        if not self._check():
            return {"pair_times": [], "periods": [], "days": [], "buildings": []}
        return {
            "pair_times": self._rows("SELECT pair, starts, ends FROM mslu_fake.pair_times ORDER BY pair"),
            "periods": self._rows("SELECT * FROM mslu_fake.academic_periods ORDER BY starts_on"),
            "days": self._rows("SELECT * FROM mslu_fake.calendar_days ORDER BY day"),
            "buildings": self._rows("SELECT * FROM mslu_fake.buildings ORDER BY source_id"),
        }

    def fetch_group_schedule(self, group_code, date_from, date_to):
        if not self._check():   # «Пустой ответ»: как сбой у вуза
            return {"templates": [], "overrides": [], "practices": []}
        lo, hi = date_from - MARGIN, date_to + MARGIN
        return {
            # Все шаблоны группы, включая закрытые: по цепочке replaces_source_id строится стабильный id.
            "templates": self._rows(
                "SELECT * FROM mslu_fake.schedule_templates WHERE group_code = %s::text ORDER BY source_id",
                [group_code]),
            "overrides": self._rows(
                "SELECT * FROM mslu_fake.schedule_overrides WHERE group_code = %s::text "
                "AND day >= %s::date AND day < %s::date ORDER BY source_id", [group_code, lo, hi]),
            "practices": self._rows(
                "SELECT * FROM mslu_fake.practice_periods WHERE group_code = %s::text "
                "AND starts_on < %s::date AND ends_on >= %s::date", [group_code, hi, lo]),
        }

    def fetch_exams(self):
        if not self._check():
            return []
        return self._rows("SELECT * FROM mslu_fake.exams ORDER BY source_id")

    def fetch_curriculum(self):
        if not self._check():
            return []
        return self._rows("SELECT * FROM mslu_fake.curriculum ORDER BY source_id")

    def submit_document_request(self, request):
        self._check()
        self._rows(
            "INSERT INTO mslu_fake.document_requests (request_id, student_number, student_name, group_code, "
            "document_type, destination, copies) VALUES (%s::uuid, %s::text, %s::text, %s::text, %s::text, %s::text, "
            "%s::smallint) ON CONFLICT (request_id) DO NOTHING RETURNING request_id",
            [request["id"], request["student_number"], request["display_name"], request["code"],
             request["document_type"], request["destination"], request["copies"]])


