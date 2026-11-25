# Нагрузочное тестирование

Сценарии Т1–Т8 из `docs/review-answers.md`, раздел 10, на k6. Результаты
прогонов — в `docs/load-test-report.md` (только реально измеренное).

## Что поднимается

`docker-compose.load.yml` — отдельный проект `mslu-load` (обычный стенд на 8000 не
трогается): PostgreSQL (порт 5440), API (порт 8020), Sync worker и k6 (профиль
`tools`). API ограничен 1 ядром, worker — 0,5, PostgreSQL — 1 (целевой сервер —
2 ядра / 4 ГБ на всё). Настройки стенда: имитация AD отвечает за 300 мс,
опрос групп с парами сегодня/завтра — раз в 45 с.

Данные (`python -m app.loadgen`): 10 тыс. студентов в 500 группах (группы
`НТ-001…НТ-500`, по 2 подгруппы), 18 шаблонов на группу на семестр, push-устройство
каждому студенту, сессия и access-токен каждому — в `load/data/tokens.json`.
Ключ подписи и токены — в `load/data/` (в репозиторий не попадают).

## Запуск (PowerShell или bash, из папки `mslu_stand/load`)

```bash
# 1. ключ подписи токенов (до запуска API: API читает его при старте)
docker compose -f docker-compose.load.yml build
docker compose -f docker-compose.load.yml run --rm --no-deps -e MSLU_JWT_PRIVATE_KEY_FILE= app python -m app.loadgen key /load/data/jwt.pem

# 2. стенд и данные
docker compose -f docker-compose.load.yml up -d
docker compose -f docker-compose.load.yml exec app python -m app.loadgen data --students 10000 --groups 500 --tokens /load/data/tokens.json

# 3. сценарий (пример — Т1), отчёт k6 в results/
docker compose -f docker-compose.load.yml run --rm k6 run --summary-export /load/results/t1.json scenarios/t1_morning.js

# в конце
docker compose -f docker-compose.load.yml down -v
```

Параметры передаются переменными: `docker compose ... run --rm -e RATE=100 -e HOLD=3m k6 run ...`.

| Файл | Сценарий | Параметры (по умолчанию — как в разделе 10) | Успех |
|---|---|---|---|
| `t1_morning.js` | Т1 утренний пик: `me`, `schedule` со `since_version`, `notifications` | `RATE=200`, `RAMP=5m`, `HOLD=10m` | p95 < 100 мс, ошибок < 0,5 % |
| `t2_limit.js` | Т2 предел: растим нагрузку до отказа | `MAX=2000`, `RAMP=10m` | останавливается сам на 1 % ошибок или p95 > 1 с |
| `t3_push_storm.js` | Т3 шторм push: правка шаблона у групп + реакция студентов + фон Т1 | `GROUPS=15` (≈300 студентов) или `500` (10 тыс.), `REACT_RATE`, `RATE=200` | push p95 < 5 с, API держит Т1 |
| `t4_soak.js` | Т4 долгая работа: 20 запросов/с и правка раз в минуту | `RATE=20`, `DURATION=8h` | нет ошибок, память и соединения не растут |
| `t5_slow_source.js` | Т5 медленный, потом упавший МГЛУ на фоне Т1 | `DELAY_MS=10000`, `DOWN_AFTER=600`, `MEASURE_AFTER_DOWN=300`, `DURATION=30m` | API p95 < 100 мс, группы `stale` |
| `t6_mass_login.js` | Т6 массовый вход, AD 300 мс | `RATE=5`, `DURATION=15m` | вход p95 < 1 с |
| `t7_sync_volume.js` | Т7 объём синка: изменения в вузе по 500 группам | `CHANGES=50` в минуту, `DURATION=1h`, `LAG_LIMIT=60` | p95 лага < 60 с на стенде (600 в бою) |
| `t8_semester_start.js` | Т8 начало семестра: все группы в очереди без данных | `RESET=1`, `MAX=2h` | все группы `ok`, ни одного push |

## Что меряется вне k6

k6 видит только HTTP. Лаг синка (изменено в вузе → обнаружено нашим синком, с этого
момента видно в API) и задержка push (строка очереди → отправлено) берутся из базы:
`GET /stand/load/stats?window=секунды` (только стенд). Т3, Т7 и Т8 сами забирают их
в конце и проверяют пороги.

Т4: память и соединения смотреть во время прогона:

```bash
docker stats --no-stream
docker compose -f docker-compose.load.yml exec postgres psql -U mslu -d mslu_app -c "SELECT state, count(*) FROM pg_stat_activity GROUP BY 1"
```

## Ограничения этого стенда

- Генератор нагрузки, API и база на одной машине и мешают друг другу. Полный
  прогон — на отдельном сервере, нагрузка с другой машины (раздел 10).
- Push уходит в имитацию (`FakeSender`): меряется наша очередь и отправитель, а не
  FCM/APNs.
- AD — имитация с задержкой 300 мс, а не OpenLDAP.
