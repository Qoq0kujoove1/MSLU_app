"""Генератор данных для нагрузочного теста (docs/review-answers.md, раздел 10).

    python -m app.loadgen key  /load/data/jwt.pem                 # ключ подписи токенов (до запуска API)
    python -m app.loadgen data --students 10000 --groups 500 --tokens /load/data/tokens.json
    python -m app.loadgen drop                                     # убрать нагрузочные данные

Что создаётся (всё помечено: группы «НТ-…», почта «…@load.test»):
- группы и студенты, по 2 языковые подгруппы (англ-1 / англ-2) в каждой группе;
- учётки в имитации AD (пароль mslu2026, как у демо-студентов);
- группы и шаблоны на семестр в имитации МГЛУ (18 шаблонов на группу, часть по
  чётным/нечётным неделям и по подгруппам);
- push-устройство каждому студенту (доставляет FakeSender);
- сессия каждому студенту и access-токен, подписанный ключом API, — в tokens.json
  ([{"t": токен, "g": группа, "l": логин}]). Так k6 не входит 10 тыс. раз через AD.
Группы ставятся в очередь синка со статусом never: первая загрузка — это и есть сценарий Т8.
"""
import argparse
import datetime as dt
import json
import secrets
import sys

from . import config, fixtures
from .auth import TokenSigner, token_hash
from .db import Db

PREFIX = "НТ"
DEMO_HASH = "pbkdf2_sha256$200000$bXNsdS1zdGFuZC1kZW1v$1PSJ9mTUl7aaV8VfMldeLgNsFpux4w6T9ck/oNRJlc8="   # mslu2026
BUILDINGS = [fixtures.O36, fixtures.O381, fixtures.O382, fixtures.ROS]
# (день, пара, предмет, тип, чётность, подгруппа)
PATTERN = [
    (1, 1, "ENG-PRACT", "practice", "every", "англ-1"), (1, 1, "GER-2", "practice", "every", "англ-2"),
    (1, 2, "LING", "lecture", "odd", None), (1, 2, "STYL", "lecture", "even", None),
    (1, 3, "TRANSL", "seminar", "every", None),
    (2, 2, "PHIL", "lecture", "every", None), (2, 3, "ENG-PRACT", "practice", "every", None),
    (3, 1, "TRANSL", "practice", "every", None), (3, 2, "LING", "seminar", "every", None),
    (3, 3, "GER-2", "practice", "odd", "англ-1"),
    (4, 2, "ENG-PRACT", "seminar", "every", None), (4, 3, "STYL", "seminar", "every", None),
    (4, 4, "PED", "lecture", "even", None),
    (5, 1, "IT-EDU", "seminar", "every", None), (5, 2, "ENG-PRACT", "practice", "every", "англ-1"),
    (5, 2, "GER-2", "practice", "every", "англ-2"), (5, 3, "PHIL", "seminar", "odd", None),
    (6, 2, "TRANSL", "practice", "every", None),
]


def make_key(path):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    pem = Ed25519PrivateKey.generate().private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                     serialization.NoEncryption())
    with open(path, "wb") as f:
        f.write(pem)
    print(f"ключ подписи: {path}")


def generate(db, students, groups, tokens_path=None, key_pem=None):
    today = dt.date.today()
    start = fixtures.periods(fixtures.academic_year(today))[0][2]
    fixtures.ensure_fixtures(db, today)
    with db.tx():
        db.run("INSERT INTO study_groups (code, program, course_year, faculty) "
               "SELECT %s::text || '-' || lpad(g::text, 3, '0'), 'Лингвистика', 1 + g %% 4, 'Нагрузочный тест' "
               "FROM generate_series(1, %s::int) g ON CONFLICT (code) DO NOTHING", [PREFIX, groups])
        db.run("INSERT INTO mslu_fake.groups (code, program, course_year, faculty) "
               "SELECT code, program, course_year, faculty FROM study_groups WHERE code LIKE %s::text "
               "ON CONFLICT (code) DO NOTHING", [PREFIX + "-%"])
        db.run("INSERT INTO app_users (email, display_name, role, ad_login) "
               "SELECT 'load' || lpad(i::text, 5, '0') || '@load.test', 'Нагрузка ' || i, 'student', "
               "'load' || lpad(i::text, 5, '0') FROM generate_series(1, %s::int) i ON CONFLICT (email) DO NOTHING",
               [students])
        # enrollment_year обязателен: миграция 02 при каждом запуске строит group_memberships из него.
        db.run("INSERT INTO students (user_id, group_id, student_number, enrollment_year) "
               "SELECT u.id, g.id, 'L' || lpad(i::text, 5, '0'), %s::int - g.course_year + 1 "
               "FROM generate_series(1, %s::int) i "
               "JOIN app_users u ON u.email = 'load' || lpad(i::text, 5, '0') || '@load.test' "
               "JOIN study_groups g ON g.code = %s::text || '-' || lpad((((i - 1) %% %s::int) + 1)::text, 3, '0') "
               "ON CONFLICT (user_id) DO NOTHING", [fixtures.academic_year(today), students, PREFIX, groups])
        db.run("INSERT INTO group_memberships (student_id, group_id, starts_at) "
               "SELECT id, group_id, make_timestamptz(enrollment_year, 9, 1, 0, 0, 0, 'Europe/Moscow') FROM students st "
               "WHERE st.student_number LIKE 'L%' AND NOT EXISTS "
               "(SELECT 1 FROM group_memberships gm WHERE gm.student_id = st.id)")
        # Запросы без параметров psycopg не разбирает: % в них пишется одним знаком.
        db.run("INSERT INTO student_subgroups (student_id, subgroup_code) "
               "SELECT st.id, 'англ-' || (1 + (substr(st.student_number, 2)::int % 2)) FROM students st "
               "WHERE st.student_number LIKE 'L%' AND NOT EXISTS "
               "(SELECT 1 FROM student_subgroups s WHERE s.student_id = st.id)")
        db.run("INSERT INTO mslu_fake.ad_accounts (sam_account_name, password_hash) "
               "SELECT ad_login, %s::text FROM app_users WHERE email LIKE '%%@load.test' "
               "ON CONFLICT (sam_account_name) DO NOTHING", [DEMO_HASH])
        pattern = [{"wd": wd, "pair": pair, "subj": subj, "title": fixtures.SUBJECTS[subj], "kind": kind,
                    "parity": parity, "sub": sub} for wd, pair, subj, kind, parity, sub in PATTERN]
        buildings = [{"i": i, "b": b} for i, b in enumerate(BUILDINGS)]
        db.run("INSERT INTO mslu_fake.schedule_templates (source_id, group_code, subgroup, subject_code, subject_title, "
               "kind, teacher_name, building, room, floor, weekday, pair, parity, valid_from) "
               "SELECT 'tpl-' || g.code || '-' || p.wd || '-' || p.pair || '-' || coalesce(p.sub, 'all') || '-' || p.parity, "
               "g.code, p.sub, p.subj, p.title, p.kind, 'Преподаватель ' || ((g.n * 3 + p.pair) %% 60 + 1), "
               # этаж — первая цифра номера аудитории, как в МГЛУ (и как у демо-аудиторий)
               "b.b, (100 + (g.n * 7 + p.wd * 3 + p.pair) %% 400)::text, "
               "(1 + (g.n * 7 + p.wd * 3 + p.pair) %% 400 / 100), p.wd, p.pair, p.parity, %s::date "
               "FROM (SELECT code, row_number() OVER (ORDER BY code) AS n FROM study_groups WHERE code LIKE %s::text) g "
               "CROSS JOIN jsonb_to_recordset(%s::jsonb) AS p(wd int, pair int, subj text, title text, kind text, "
               "parity text, sub text) "
               "JOIN jsonb_to_recordset(%s::jsonb) AS b(i int, b text) ON b.i = (g.n + p.pair) %% 4 "
               "ON CONFLICT (source_id) DO NOTHING", [start, PREFIX + "-%", pattern, buildings])
        db.run("INSERT INTO push_tokens (user_id, device_id, platform, token) "
               "SELECT id, 'load-phone', 'android', 'load-token-' || replace(id::text, '-', '') FROM app_users "
               "WHERE email LIKE '%@load.test' ON CONFLICT (user_id, device_id) DO NOTHING")
        db.run("INSERT INTO group_sync_state (group_id) SELECT id FROM study_groups WHERE code LIKE %s::text "
               "ON CONFLICT (group_id) DO NOTHING", [PREFIX + "-%"])
    counts = db.row("SELECT (SELECT count(*) FROM students WHERE student_number LIKE 'L%%') AS students, "
                    "(SELECT count(*) FROM study_groups WHERE code LIKE %s::text) AS groups, "
                    "(SELECT count(*) FROM mslu_fake.schedule_templates WHERE group_code LIKE %s::text) AS templates",
                    [PREFIX + "-%", PREFIX + "-%"])
    print(f"студентов {counts['students']}, групп {counts['groups']}, шаблонов {counts['templates']}")
    if tokens_path:
        write_tokens(db, tokens_path, key_pem)


def write_tokens(db, path, key_pem):
    """Сессия каждому нагрузочному студенту и access-токен в файл для k6."""
    signer = TokenSigner(key_pem)
    users = db.rows("SELECT u.id, u.ad_login, g.code, a.pwd_last_set FROM app_users u "
                    "JOIN students st ON st.user_id = u.id JOIN study_groups g ON g.id = st.group_id "
                    "JOIN mslu_fake.ad_accounts a ON a.sam_account_name = u.ad_login "
                    "WHERE u.email LIKE '%@load.test' ORDER BY u.ad_login")
    rows = [{"user_id": u["id"], "hash": token_hash(secrets.token_urlsafe(32)), "pwd": u["pwd_last_set"]}
            for u in users]
    with db.tx():
        db.run("DELETE FROM sessions s USING app_users u WHERE u.id = s.user_id AND u.email LIKE '%@load.test' "
               "AND s.device_id = 'load-phone'")
        sessions = db.rows(
            "INSERT INTO sessions (user_id, refresh_token_hash, device_id, device_name, expires_at, pwd_last_set, "
            "last_seen) SELECT x.user_id, x.hash, 'load-phone', 'k6', now() + make_interval(secs => %s::int), x.pwd, "
            "now() FROM jsonb_to_recordset(%s::jsonb) AS x(user_id uuid, hash text, pwd timestamptz) "
            "RETURNING id, user_id", [config.REFRESH_TTL, rows])
    session_of = {s["user_id"]: s["id"] for s in sessions}
    out = [{"t": signer.issue(u["id"], session_of[u["id"]], config.ACCESS_TTL)[0], "g": u["code"], "l": u["ad_login"]}
           for u in users]
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False)
    print(f"токенов {len(out)}: {path}")


def drop(db):
    with db.tx():
        db.script("""
DELETE FROM app_users WHERE email LIKE '%@load.test';
DELETE FROM mslu_fake.ad_accounts WHERE sam_account_name LIKE 'load%';
DELETE FROM mslu_fake.schedule_overrides WHERE group_code LIKE 'НТ-%';
DELETE FROM mslu_fake.schedule_templates WHERE group_code LIKE 'НТ-%';
DELETE FROM mslu_fake.groups WHERE code LIKE 'НТ-%';
DELETE FROM schedule_changes WHERE group_id IN (SELECT id FROM study_groups WHERE code LIKE 'НТ-%');
DELETE FROM schedule_events WHERE group_id IN (SELECT id FROM study_groups WHERE code LIKE 'НТ-%');
DELETE FROM schedule_overrides WHERE group_id IN (SELECT id FROM study_groups WHERE code LIKE 'НТ-%');
DELETE FROM schedule_templates WHERE group_id IN (SELECT id FROM study_groups WHERE code LIKE 'НТ-%');
DELETE FROM study_groups WHERE code LIKE 'НТ-%';
""")
    print("нагрузочные данные удалены")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="Данные для нагрузочного теста")
    sub = p.add_subparsers(dest="cmd", required=True)
    k = sub.add_parser("key")
    k.add_argument("path")
    d = sub.add_parser("data")
    d.add_argument("--students", type=int, default=10000)
    d.add_argument("--groups", type=int, default=500)
    d.add_argument("--tokens")
    sub.add_parser("drop")
    a = p.parse_args()
    if a.cmd == "key":
        make_key(a.path)
        sys.exit(0)
    db = Db(config.DSN)
    if a.cmd == "data":
        if a.tokens and not config.JWT_PRIVATE_KEY:
            sys.exit("Нужен MSLU_JWT_PRIVATE_KEY_FILE — тот же ключ, что у API")
        generate(db, a.students, a.groups, a.tokens, config.JWT_PRIVATE_KEY)
    else:
        drop(db)
