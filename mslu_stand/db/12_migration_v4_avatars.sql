-- Миграция v4, часть 6: аватар студента на сервере. Только добавляет таблицы, идемпотентна.
-- Картинку сервер сам перекодирует в JPEG 256×256 без метаданных (app/avatar.py). CHECK здесь —
-- вторая линия защиты: даже если проверка в коде сломается, большой файл в базу не попадёт.
BEGIN;

CREATE TABLE IF NOT EXISTS user_avatars (
    user_id UUID PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
    image BYTEA NOT NULL CHECK (octet_length(image) BETWEEN 100 AND 131072),
    sha256 TEXT NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Лимит загрузок отдельно от самой картинки: удаление аватара не сбрасывает счётчик.
CREATE TABLE IF NOT EXISTS avatar_upload_limits (
    user_id UUID PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
    window_start TIMESTAMPTZ NOT NULL DEFAULT now(),
    uploads INTEGER NOT NULL DEFAULT 0 CHECK (uploads >= 0)
);

COMMIT;
