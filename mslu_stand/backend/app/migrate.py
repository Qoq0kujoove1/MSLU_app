"""Миграции: ждёт базу и применяет SQL-скрипты из db/. Все скрипты идемпотентны.

API и Sync worker стартуют одновременно и оба вызывают migrate(). Advisory lock
PostgreSQL пускает их по очереди: второй применит те же скрипты повторно, это
безопасно.
"""
import logging
import time

from . import clock, config, fixtures, sync

log = logging.getLogger("mslu")
MIGRATIONS = ["01_init.sql", "02_migration_v2.sql", "03_migration_v3.sql", "04_fake_mslu.sql",
              "05_seed_demo.sql", "06_app_sections.sql", "07_migration_v4.sql", "08_migration_v4_schedule.sql",
              "09_migration_v4_worker.sql", "10_migration_v4_push.sql", "11_migration_v4_documents.sql",
              "12_migration_v4_avatars.sql", "13_migration_v4_curriculum.sql",
              "14_migration_v4_study_program.sql"]
LOCK_ID = 2026111701


def migrate(db, attempts=60):
    for i in range(attempts):
        try:
            db.run("SELECT 1")
            break
        except Exception as e:
            db.close()
            if i == attempts - 1:
                raise
            log.info("база ещё не готова: %s", str(e).strip()[:80])
            time.sleep(1)
    db.run("SELECT pg_advisory_lock(%s::bigint)", [LOCK_ID])
    try:
        for name in MIGRATIONS:
            db.script((config.DB_DIR / name).read_text(encoding="utf-8"))
        fixtures.ensure_fixtures(db, clock.now(db).date())
        sync.ensure_states(db)
    finally:
        db.run("SELECT pg_advisory_unlock(%s::bigint)", [LOCK_ID])
