<p align="center">
  <img src="docs/screenshots/banner.png" alt="MSLU App — расписание, оценки, домашние задания и карта корпусов МГЛУ" width="100%">
</p>

<p align="center">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3-0175C2?logo=dart&logoColor=white">
  <img alt="Python" src="https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white">
  <img alt="PostgreSQL" src="https://img.shields.io/badge/PostgreSQL-16-4169E1?logo=postgresql&logoColor=white">
  <img alt="Docker" src="https://img.shields.io/badge/Docker-compose-2496ED?logo=docker&logoColor=white">
  <img alt="Платформы" src="https://img.shields.io/badge/Android%20·%20iPhone-1F4FD8">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-FFB938"></a>
</p>

**MSLU App** — мобильное приложение для студентов Московского государственного лингвистического университета (МГЛУ). Какая пара идёт, где аудитория, когда экзамен и что задали — открыл и сразу видно.

> **Статус:** рабочий прототип. Приложение и сервер работают на тестовых данных; подключение к системам университета — следующий этап.

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="Как выглядит приложение" width="640"><br>
  <sub>Ролик целиком (1 мин, со звуком) — в <a href="../../releases/latest">последнем релизе</a>.</sub>
</p>

## Возможности

| | |
|---|---|
| **Главная** | Пара, которая идёт сейчас: сколько осталось, аудитория и этаж. Дальше — остальные пары дня, окна, ближайшие задания и экзамены |
| **Расписание** | День, неделя и месяц; листание свайпом; замены, отмены и смена корпуса видны сразу |
| **Карточка пары** | Время, аудитория, преподаватель, тип занятия, ссылка на дистанционную пару и маршрут до корпуса |
| **Оценки** | Текущая сессия, календарь экзаменов по месяцам, учебный план на будущие семестры |
| **Домашние задания** | Свои задания со сроками, напоминания, выполненные сворачиваются |
| **Карта корпусов** | Планы Остоженки, Комсомольского и Ростокино: где вход, сколько этажей, как добраться |
| **Профиль** | Светлая и тёмная тема, шесть стилей иконки, вход по лицу или отпечатку, справка об обучении |
| **Уведомления** | Замены пар, новые оценки и новые версии приложения |

## Скриншоты

<p align="center">
  <img src="docs/screenshots/home.png" width="19%" alt="Главная">
  <img src="docs/screenshots/schedule.png" width="19%" alt="Расписание">
  <img src="docs/screenshots/lesson.png" width="19%" alt="Карточка пары">
  <img src="docs/screenshots/grades.png" width="19%" alt="Оценки">
  <img src="docs/screenshots/homework.png" width="19%" alt="Домашние задания">
</p>
<p align="center">
  <img src="docs/screenshots/map.png" width="19%" alt="Карта корпусов">
  <img src="docs/screenshots/icons.png" width="19%" alt="Стили иконки">
</p>

## Как устроено

<p align="center"><img src="docs/architecture.png" alt="Схема архитектуры" width="85%"></p>

- **Приложение** (`mobile/`) — Flutter: Android и веб-версия для iPhone из одного кода.
- **Сервер** (`mslu_stand/`) — Python (Starlette), PostgreSQL. API для приложения, вход через Active Directory вуза, push-уведомления.
- **Sync worker** — отдельный сервис: забирает данные университета, сохраняет у себя и находит изменения, чтобы прислать уведомление о замене пары.
- Телефоны к системам вуза напрямую не обращаются — нагрузка на них не зависит от числа студентов.

Подробно — [docs/architecture.md](docs/architecture.md).

## Быстрый старт

**Тестовый стенд** — сервер, база с тестовыми данными и веб-версия приложения одной командой (нужен Docker):

```bash
cd mslu_stand
docker compose up --build
```

Откройте http://localhost:8000 — диспетчерская стенда: можно двигать часы, менять расписание и смотреть, как изменение доходит до телефона. Вход в приложение: `anna.ivanova` / `mslu2026`.

**Приложение** (нужен [Flutter SDK](https://docs.flutter.dev/get-started/install)):

```bash
cd mobile
flutter pub get
flutter test
flutter run --dart-define=MSLU_API=http://10.0.2.2:8000   # эмулятор Android и стенд на этом компьютере
```

## Структура

```
mobile/        приложение на Flutter: экраны, данные, тесты
mslu_stand/    сервер, Sync worker, база, тесты API и нагрузки, веб-прототип
design/        прототип интерфейса, логотип, токены дизайна, иконки, фото корпусов
docs/          описание поведения приложения, архитектура, как добраться до корпусов
```

## Документация

- [СТРС — требования заинтересованных сторон](docs/strs.md)
- [СРС — требования к программе, тесты и покрытие](docs/srs.md)
- [Требования в формате OpenSpec](openspec/specs)
- [Руководство администратора](docs/admin-guide.md)
- [Руководство пользователя](docs/user-guide.md)
- [Поведение приложения, экран за экраном](docs/app-spec.md)
- [Архитектура и вход](docs/architecture.md)
- [Тестовый стенд: запуск, API, сценарий показа](mslu_stand/README.md)
- [Приложение: запуск и устройство кода](mobile/README.md)
- [Логотип и фирменный стиль](design/brand/README.md)
- [Как вносить изменения](CONTRIBUTING.md)

## Команда

- Product Designer & Team Lead — [Qoq0kujoove1](https://github.com/Qoq0kujoove1)
- Backend Developer — [evgeni27flov-oss](https://github.com/evgeni27flov-oss)
- Frontend Developer — [yareeeh](https://github.com/yareeeh)
- DevOps & Security Engineer — [sd1o71](https://github.com/sd1o71)

## Лицензия

MIT — см. [LICENSE](LICENSE). Шрифты Golos Text и Source Serif 4 — под лицензией SIL OFL (`mobile/assets/fonts`).
