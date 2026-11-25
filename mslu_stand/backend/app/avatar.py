"""Аватар студента: GET / PUT / DELETE /api/v1/me/avatar.

Аватар виден только самому студенту: адреса «чужого» аватара нет, пользователь
берётся из access-токена (на стенде — из ?as=), а не из запроса.

Защита загрузки:
- размер: тело больше MAX_UPLOAD отклоняется (413) до чтения по Content-Length,
  а без него — как только прочитано больше лимита (http.read_capped);
- содержимое: файл открывается только парсерами JPEG, PNG и WebP; размеры
  проверяются по заголовку до декодирования (защита от «бомбы» — маленького файла
  с огромной картинкой); картинка декодируется и перекодируется заново в JPEG
  256×256 без метаданных. В базу попадают только наши байты: EXIF (в том числе
  GPS из фото с телефона), чужие блоки и приклеенные к файлу скрипты отбрасываются;
- частота: не больше UPLOADS_PER_HOUR загрузок в час, считаются и неудачные;
- SQL: только параметры (%s с приведением типа), байты передаются как base64.
"""
import base64
import datetime as dt
import hashlib
import io
import logging

from PIL import Image, ImageOps, UnidentifiedImageError
from starlette.responses import Response

from .api import current_student
from .http import ApiError

log = logging.getLogger("mslu.avatar")
MAX_UPLOAD = 512 * 1024          # байт; телефон шлёт уже уменьшенный JPEG на 15–40 КБ
MAX_SIDE = 4096                  # px по большей стороне
MAX_PIXELS = 16_000_000
MIN_SIDE = 32
OUT_SIDE = 256
FORMATS = ("JPEG", "PNG", "WEBP")
UPLOADS_PER_HOUR = 20
Image.MAX_IMAGE_PIXELS = MAX_PIXELS   # и сам Pillow откажется открыть «бомбу»


def normalize(data):
    """Байты от клиента → JPEG 256×256 без метаданных. Иначе ApiError 400."""
    try:
        with Image.open(io.BytesIO(data), formats=FORMATS) as im:
            w, h = im.size
            if min(w, h) < MIN_SIDE or max(w, h) > MAX_SIDE or w * h > MAX_PIXELS:
                raise ApiError(400, "BAD_IMAGE_SIZE",
                               f"Картинка от {MIN_SIDE}×{MIN_SIDE} до {MAX_SIDE}×{MAX_SIDE} точек.")
            im.draft("RGB", (OUT_SIDE * 2, OUT_SIDE * 2))   # JPEG: декодировать сразу уменьшенным
            im = ImageOps.exif_transpose(im).convert("RGB")
            s = min(im.size)
            left, top = (im.width - s) // 2, (im.height - s) // 2
            im = im.crop((left, top, left + s, top + s)).resize((OUT_SIDE, OUT_SIDE), Image.LANCZOS)
            out = io.BytesIO()
            im.save(out, "JPEG", quality=85, optimize=True)   # exif не передаём — метаданных нет
            return out.getvalue()
    except ApiError:
        raise
    except (UnidentifiedImageError, Image.DecompressionBombError, OSError, SyntaxError, ValueError, EOFError):
        raise ApiError(400, "BAD_IMAGE", "Нужна картинка JPEG, PNG или WebP.") from None


def make_routes(db):
    def count_upload(user_id):
        """Счётчик загрузок за час; окно начинается с первой загрузки. Превышение — 429."""
        r = db.row(
            "INSERT INTO avatar_upload_limits AS l (user_id, window_start, uploads) VALUES (%s::uuid, now(), 1) "
            "ON CONFLICT (user_id) DO UPDATE SET "
            "window_start = CASE WHEN l.window_start < now() - interval '1 hour' THEN now() ELSE l.window_start END, "
            "uploads = CASE WHEN l.window_start < now() - interval '1 hour' THEN 1 ELSE l.uploads + 1 END "
            "RETURNING uploads, "
            "greatest(1, ceil(extract(epoch FROM window_start + interval '1 hour' - now())))::int AS retry",
            [user_id])
        if r["uploads"] > UPLOADS_PER_HOUR:
            raise ApiError(429, "TOO_MANY_UPLOADS", f"Не больше {UPLOADS_PER_HOUR} загрузок в час.",
                           headers={"Retry-After": str(r["retry"])})

    def avatar(request, body):
        m = current_student(db, request)
        if request.method == "PUT":
            count_upload(m["user_id"])
            image = normalize(body)
            sha = hashlib.sha256(image).hexdigest()
            db.run("INSERT INTO user_avatars (user_id, image, sha256) "
                   "VALUES (%s::uuid, decode(%s::text, 'base64'), %s::text) "
                   "ON CONFLICT (user_id) DO UPDATE SET image = EXCLUDED.image, sha256 = EXCLUDED.sha256, "
                   "updated_at = now()", [m["user_id"], base64.b64encode(image).decode(), sha])
            log.info("аватар обновлён: пользователь %s, %d байт", m["user_id"], len(image))
            return {"etag": f'"{sha}"', "bytes": len(image), "side": OUT_SIDE}
        if request.method == "DELETE":
            db.run("DELETE FROM user_avatars WHERE user_id = %s::uuid", [m["user_id"]])
            return {"deleted": True}
        row = db.row("SELECT encode(image, 'base64') AS b64, sha256 FROM user_avatars WHERE user_id = %s::uuid",
                     [m["user_id"]])
        if row is None:
            raise ApiError(404, "NO_AVATAR", "Аватар не загружен")
        etag = f'"{row["sha256"]}"'
        headers = {"ETag": etag, "Cache-Control": "private, no-cache", "X-Content-Type-Options": "nosniff",
                   "Content-Security-Policy": "default-src 'none'; sandbox",
                   "Content-Disposition": 'inline; filename="avatar.jpg"'}
        if etag in [t.strip() for t in request.headers.get("if-none-match", "").split(",")]:
            return Response(status_code=304, headers=headers)
        return Response(base64.b64decode(row["b64"]), media_type="image/jpeg", headers=headers)

    avatar.raw_body = MAX_UPLOAD   # тело PUT — байты картинки, не JSON; больше лимита — 413
    return [("/api/v1/me/avatar", avatar, ["GET", "PUT", "DELETE"])]
