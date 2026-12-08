"""Инструменты нагрузочного теста (этап 5): генератор данных, /stand/load/*, сбои имитации МГЛУ.

Генератор проверяется в малом масштабе (40 студентов, 4 группы); данные убираются после теста.
"""
import json

import pytest
from cryptography.hazmat.primitives import serialization

from app import auth, config, loadgen, sync
from app.migrate import migrate
from app.source import FixtureSource, SourceUnavailable
from conftest import DEMO_PASSWORD, call, semester_now


@pytest.fixture()
def load_data(db, stand_app, tmp_path):
    """Нагрузочные данные, подписанные ключом тестового API. После теста удаляются."""
    pem = stand_app.state.auth.signer.key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    path = tmp_path / "tokens.json"
    semester_now(db)
    loadgen.generate(db, 40, 4, str(path), pem)
    yield json.loads(path.read_text(encoding="utf-8"))
    loadgen.drop(db)


def n(db, sql):
    return db.row(f"SELECT count(*) AS n FROM ({sql}) x")["n"]


def test_generator_makes_consistent_data_and_valid_tokens(db, base_url, load_data):
    assert n(db, "SELECT 1 FROM students WHERE student_number LIKE 'L%'") == 40
    assert n(db, "SELECT 1 FROM study_groups WHERE code LIKE 'НТ-%'") == 4
    assert n(db, "SELECT 1 FROM mslu_fake.schedule_templates WHERE group_code LIKE 'НТ-%'") == 4 * len(loadgen.PATTERN)
    assert n(db, "SELECT 1 FROM student_subgroups s JOIN students st ON st.id = s.student_id "
                 "WHERE st.student_number LIKE 'L%'") == 40
    assert n(db, "SELECT 1 FROM students WHERE student_number LIKE 'L%' AND enrollment_year IS NULL") == 0
    assert n(db, "SELECT 1 FROM push_tokens t JOIN app_users u ON u.id = t.user_id WHERE u.email LIKE '%@load.test'") == 40
    floors = db.rows("SELECT DISTINCT room, floor FROM mslu_fake.schedule_templates WHERE group_code LIKE 'НТ-%'")
    assert all(int(f["room"][0]) == f["floor"] for f in floors), "этаж — первая цифра номера"
    assert len(load_data) == 40 and {"t", "g", "l"} <= set(load_data[0])
    status, me, _ = call(base_url, "/api/v1/me", token=load_data[0]["t"])
    assert status == 200 and me["group"]["code"] == load_data[0]["g"], "токен k6 проходит проверку API"
    migrate(db)   # миграция 02 строит group_memberships из enrollment_year: повторный запуск не падает
    status, _, _ = call(base_url, "/api/v1/auth/login", "POST", {"login": load_data[1]["l"], "password": DEMO_PASSWORD})
    assert status == 200, "нагрузочные студенты входят через имитацию AD (Т6)"


def test_load_change_stats_and_cold_start(db, base_url, load_data):
    src = FixtureSource(db)
    while sync.run_due(db, src, lambda: semester_now(db)):
        pass
    _, s, _ = call(base_url, "/stand/load/stats?window=600")
    assert s["groups"] == {"ok": 4} and s["changes"] == 0
    status, body, _ = call(base_url, "/stand/load/change", "POST", {"groups": 2, "mode": "override"})
    assert status == 200 and 1 <= body["changed"] <= 2
    db.run("UPDATE group_sync_state SET next_run_at = now()")
    sync.run_due(db, src, lambda: semester_now(db))
    _, s, _ = call(base_url, "/stand/load/stats?window=600")
    assert s["changes"] == body["changed"] and len(s["lags"]) == s["changes"] and s["lag_p"][1] >= 0
    _, t, _ = call(base_url, "/stand/load/change", "POST", {"groups": 4, "mode": "template"})
    assert t["changed"] == 4
    _, cold, _ = call(base_url, "/stand/load/cold-start", "POST", {})
    _, s, _ = call(base_url, "/stand/load/stats?window=600")
    assert cold["groups"] == 4 and s["groups"] == {"never": 4} and s["changes"] == 0


def test_fake_source_error_rate_and_mode_params(db, base_url):
    status, body, _ = call(base_url, "/stand/mode", "POST", {"delay_ms": 0, "error_rate": 1})
    assert status == 200 and body == {"delay_ms": "0", "error_rate": "1.0"}
    with pytest.raises(SourceUnavailable):
        FixtureSource(db).fetch_calendar()
    call(base_url, "/stand/mode", "POST", {"error_rate": 0})
    assert FixtureSource(db).fetch_calendar()["pair_times"]
    assert call(base_url, "/stand/mode", "POST", {"error_rate": "много"})[0] == 400
    assert call(base_url, "/stand/mode", "POST", {"mode": "сломан"})[0] == 400
    assert call(base_url, "/stand/mode", "POST", {})[0] == 400


def test_several_api_processes_need_shared_jwt_key(db, monkeypatch):
    monkeypatch.setattr(config, "API_WORKERS", 2)
    monkeypatch.setattr(config, "JWT_PRIVATE_KEY", None)
    with pytest.raises(RuntimeError, match="MSLU_API_WORKERS"):
        auth.build(db, stand_mode=True)
    monkeypatch.setattr(config, "API_WORKERS", 1)
    assert auth.build(db, stand_mode=True).stand_mode
