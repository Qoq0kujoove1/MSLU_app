# Руководство администратора

**MSLU App, версия 0.1.0** · сервер, база, Sync worker

Для того, кто разворачивает систему и следит за ней. Устройство системы — в [архитектуре](architecture.md), API и сценарий показа — в [README стенда](../mslu_stand/README.md).

> **До боевого запуска не хватает подключения к данным МГЛУ.** Sync worker версии 0.1.0 всегда читает имитацию (`FixtureSource`, схема `mslu_fake`): настоящий источник нужно написать по интерфейсу `MsluSource` в `backend/app/source.py`. Одной настройкой `MSLU_SOURCE_DSN` он не включается.

## 1. Из чего состоит

| Сервис | Контейнер | Что делает |
|---|---|---|
| PostgreSQL 16 | `mslu-postgres` | Все данные, очереди синхронизации и push |
| API | `mslu-app` | Отвечает приложению, порт 8000 |
| Sync worker | `mslu-worker` | Забирает расписание, ищет изменения, сверяет учётки, шлёт push |

Тома: `mslu_pgdata` — база, `mslu_keys` — ключ подписи входа на стенде.

## 2. Тестовый стенд

Нужен Docker с Compose.

```bash
cd mslu_stand
docker compose up --build -d
docker compose ps          # у mslu-postgres и mslu-worker должно быть healthy
```

| Адрес | Что там |
|---|---|
| http://localhost:8000 | Диспетчерская: время, замены, сбои «вуза» |
| http://localhost:8000/phone | Приложение студента (веб-прототип) |
| http://localhost:8000/app/ | Приложение на Flutter — после сборки `tools/build_flutter.ps1` и пересборки образа |
| http://localhost:8000/db | Таблицы базы и SQL на чтение |
| http://localhost:8000/healthz | Состояние системы |

Вход для показа: `anna.ivanova` / `mslu2026`.

**Стенд нельзя открывать в интернет:** диспетчерская и `/db` работают без пароля.

## 3. Боевой режим

`docker-compose.yml` в репозитории настроен как стенд, и файл `.env` в нём к сервисам не подключён. Для сервера добавьте рядом `docker-compose.prod.yml`:

```yaml
services:
  postgres:
    ports: !reset []                       # база не видна снаружи
  app:
    env_file: .env
    environment:
      MSLU_STAND_MODE: "0"
      MSLU_JWT_CREATE_KEY: "0"
      MSLU_JWT_PRIVATE_KEY_FILE: /run/secrets/jwt_ed25519.pem
    volumes:
      - ./secrets:/run/secrets:ro
    ports: !override ["127.0.0.1:8000:8000"]   # снаружи — только через Nginx
  worker:
    container_name: !reset null            # иначе не запустить несколько
    env_file: .env
    environment:
      MSLU_STAND_MODE: "0"
      MSLU_BACKOFF_BASE: "60"
      MSLU_BACKOFF_MAX: "1800"
      MSLU_PROBE_INTERVAL: "60"
    volumes:
      - ./secrets:/run/secrets:ro
```

Порядок:

1. Скопируйте `.env.example` в `.env`, замените все `CHANGE_ME` и добавьте строку `MSLU_DB_PASSWORD=<пароль базы>`: из неё compose собирает `MSLU_DSN`.
2. Создайте ключи в папке `secrets/`:
   ```bash
   openssl genpkey -algorithm ed25519 -out secrets/jwt_ed25519.pem
   openssl ecparam -name prime256v1 -genkey -noout -out secrets/vapid.pem   # Web Push
   ```
   Туда же положите сертификат вуза `mslu_ca.pem` и ключи FCM и APNs, если нужны.
3. Запустите:
   ```bash
   docker compose -f docker-compose.yml -f docker-compose.prod.yml up --build -d
   ```
4. Проверьте, что `/`, `/db` и `/stand/overview` отвечают 404, а `/api/v1/me` без токена — 401.

Дальше в командах для краткости написано `docker compose`; на сервере добавляйте оба `-f`.

**Известные особенности версии 0.1.0**

- Миграции заливают демо-студентов и имитацию вуза в любую базу, в том числе боевую. До работы с настоящими данными их нужно убрать из набора `db/`.
- `/phone` отдаётся и в боевом режиме. Данных без входа он не показывает.
- `/app/` без сборки Flutter отвечает 500.

### Nginx

TLS завершается на Nginx. Минимальная конфигурация, адрес и сертификаты замените своими:

```nginx
server {
    listen 443 ssl;
    server_name app.example.ru;
    ssl_certificate     /etc/nginx/certs/fullchain.pem;
    ssl_certificate_key /etc/nginx/certs/privkey.pem;
    client_max_body_size 1m;

    location ~ ^/(stand|db)(/|$) { return 404; }
    location = /healthz { allow 127.0.0.1; deny all; proxy_pass http://127.0.0.1:8000; }
    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
    }
}
server {
    listen 80;
    server_name app.example.ru;
    return 301 https://$host$request_uri;
}
```

## 4. Настройки

Полный список с пояснениями — в [`.env.example`](../mslu_stand/.env.example). Главное:

| Переменная | Для сервера | Что задаёт |
|---|---|---|
| `MSLU_STAND_MODE` | `0` | `1` открывает диспетчерскую, `/db` и вход без пароля |
| `MSLU_API_WORKERS` | по числу ядер | Процессы API, около 300 запросов/с на каждый. Больше одного — только с ключом JWT из файла |
| `MSLU_ACCESS_TTL`, `MSLU_REFRESH_TTL` | `8h`, `30d` | Срок токена и срок входа |
| `MSLU_DIRECTORY` | `ldap` | Настоящий AD; `fake` — имитация |
| `MSLU_LDAP_URL` | `ldaps://…` | Адрес AD, только LDAPS |
| `MSLU_LDAP_SERVICE_USER` | учётка на чтение | Читает статус студентов |
| `MSLU_POLL_FAST` / `_WEEK` / `_SLOW` | `300` / `3600` / `86400` | Опрос групп, секунды: пары сегодня и завтра / на неделе / остальные |
| `MSLU_STALE_AFTER` | `900` | Когда студент увидит «Нет связи с МГЛУ» |
| `MSLU_NIGHTLY_AT` | `03:00` | Ночная сверка, московское время |
| `MSLU_PUSH` | `real` | `fake` ничего наружу не отправляет |

После изменения `.env` выполните `docker compose up -d`: контейнеры пересоздадутся.

## 5. Наблюдение

```bash
curl -s http://127.0.0.1:8000/healthz
docker compose logs app --tail 50
docker compose logs worker --tail 50
docker compose exec worker python -m app.worker --check   # пульс worker'а
```

| `status` | HTTP | Что значит |
|---|---|---|
| `ok` | 200 | Всё работает |
| `degraded` | 200 | API отвечает, но есть проблемы, они перечислены в `problems` |
| `fail` | 503 | База недоступна |

Проверяйте поле `status`, а не только код ответа: при `degraded` код тоже 200.

| Причина в `problems` | Что делать |
|---|---|
| Нет пульса Sync worker | `docker compose ps`, журнал worker'а, `docker compose restart worker` |
| Данные групп с парами сегодня не обновлялись | Журнал worker'а: ошибки источника или нехватка worker'ов |
| Источник МГЛУ недоступен | Сеть и учётка к базе вуза. Worker сам проверяет её раз в минуту и догонит |
| Групп со сбоем или устаревших N из M | Чаще всего то же; если источник в порядке — журнал worker'а по этим группам |

Зависший больше чем на 2 минуты worker выходит сам, и Docker его поднимает. Не хватает одного — с файлом из раздела 3: `docker compose up -d --scale worker=3`.

## 6. Резервные копии

```bash
# копия
docker compose exec -T postgres pg_dump -U mslu -Fc mslu_app > mslu_$(date +%F).dump

# восстановление в новую базу, старая остаётся нетронутой
docker compose exec -T postgres createdb -U mslu mslu_restore
docker compose exec -T postgres pg_restore -U mslu -d mslu_restore --no-owner < mslu_2026-12-27.dump
```

Выполняйте в bash: PowerShell 5.1 портит двоичный файл при `>`. Копии содержат персональные данные, храните их зашифрованными. Папку `secrets/` и `.env` копируйте отдельно: без ключа JWT всем придётся войти заново.

Старые записи worker удаляет сам: уведомления через 90 дней, журнал замен через 180, журналы синхронизации и закрытые сессии через 30.

## 7. Обновление

1. Сделайте резервную копию.
2. Получите новую версию: `git pull`.
3. `docker compose up --build -d`. Миграции применятся при запуске.
4. Проверьте `/healthz` и вход.

Обратных миграций нет: откат — это прежняя версия кода и восстановление из копии.

> `docker compose down` останавливает систему и сохраняет данные. **`docker compose down -v` удаляет базу.**

## 8. Доступ студентов

- Учётные записи ведёт вуз. Отдельных паролей у приложения нет.
- Студента отключили в AD — сессия закроется при продлении токена или при ежечасной сверке, не позже чем через час.
- Закрыть все входы студента сразу:
  ```sql
  UPDATE sessions SET revoked_at = now(), revoke_reason = 'account_disabled'
  WHERE user_id = (SELECT id FROM app_users WHERE email = '<почта>') AND revoked_at IS NULL;
  ```
- Сменить ключ JWT (например, при утечке): замените файл и перезапустите API. Старые токены станут недействительны, и всем студентам придётся войти заново с паролем.

## 9. Частые проблемы

| Признак | Причина и решение |
|---|---|
| Вход отвечает 503 `DIRECTORY_UNAVAILABLE` | Не отвечает AD: адрес, порт 636, сертификат в `MSLU_LDAP_CA_FILE` |
| API не стартует с несколькими процессами | Не задан общий ключ `MSLU_JWT_PRIVATE_KEY_FILE` |
| После смены `MSLU_DB_PASSWORD` нет связи с базой | В существующем томе старый пароль: `ALTER USER mslu PASSWORD '…'` |
| Ответы 503 с `Retry-After` под нагрузкой | Заняты соединения с базой или процессор: `MSLU_API_WORKERS`, `MSLU_DB_POOL_MAX` |
| Push не уходят | `MSLU_PUSH=real`, файлы ключей, ошибки в таблице `push_deliveries`. Приложение 0.1.0 само ещё не регистрирует устройство |

Ошибки запуска стенда на ноутбуке разобраны в [START.md](../mslu_stand/START.md).

## 10. Проверка после установки

Тесты сервера создают отдельную базу `mslu_test` и рабочую не трогают. Запускайте их на стенде, не на боевом сервере.

```bash
# тесты сервера и покрытие
docker compose run --rm app sh -c "pip install -q pytest-cov && python -m pytest -q --cov=app --cov-report=term /srv/tests"

# сквозные тесты в Chrome: стенд запущен, нужен Node.js 20+. Стенд будет сброшен
cd tests/frontend && npm install && npm test
```

Последний прогон, 27 декабря 2026 года: **130 из 130** тестов сервера, покрытие **89 %**; **38 из 38** сквозных тестов. Разбор — в [СРС, раздел 7](srs.md#7-проверка).

Конфигурации из раздела 3 проверены так: боевой режим API запущен отдельно (закрытые адреса отвечают 404), файл compose и Nginx прошли проверку синтаксиса, копия базы снята и восстановлена. Целиком на сервере с настоящими AD и сертификатами они не запускались.
