# Arij — план развития

> Актуально на 26.11.2026. Этот файл — единая точка входа для любой сессии.
> Статусы этапов и журнал обновляются по мере выполнения.

## 1. Где проект сейчас

| Область | Состояние |
|---|---|
| Репозиторий | `Hitikov/task_tracker_oridj`, `main` = `2e00a3a` |
| Релизы | `v2.0.0` … `v2.1.0` — APK + AAB + Windows zip + `ArijSetup-x64.exe` + Web zip + `SHA256SUMS.txt`; `v2.1.0` опубликован 25.11.2026 |
| CI/CD | `lint → test + backend (PostgreSQL service) → build-android + build-windows + build-web`; Release требует `API_BASE_URL` (`https://<домен>` или `http://<IP>`) и release-подпись Android, E2E не пропускаются молча, есть smoke-проверки артефактов |
| Тесты | 296 серверных (11 skipped без живой БД) + 119 клиентских, зелёные |
| Клиент | `ApiClient` (dio), secure storage, Riverpod, экраны входа/проектов и участников, Backlog и Kanban с drag & drop, история статусов, поиск и фильтры, автообновления, адаптивная вёрстка |
| Backend | `arij_server`: `/health`, миграции, JWT/Argon2id auth, CRUD проектов/задач, доска, смена статусов и история переходов |
| Docker | `docker-compose.yml` с PostgreSQL 16 + сервер, скрипты `scripts/dev-*.ps1`, `docs/local-dev.md`; прод — Caddy (`deploy/`) |
| Issues | 0 открытых (10 issues этапа 0 закрыты; labels и milestones сохранены) |
| Документы | `docs/MVP.md`, `docs/ROADMAP.md`, `docs/architecture.md`, ADR-0001, OpenAPI 3.1, отчёты `docs/reports/stage-0.md` … `stage-5.md` |

**Главный разрыв:** этапы 0–7 завершены, релиз `v2.1.0` опубликован 25.11.2026
(APK/AAB, Windows, Web, `SHA256SUMS.txt`). Аудит безопасности закрыл критические
дефекты, этап 6 добавил экран участников (M-07), историю статусов и Web-сборку.
Ближайший критический путь — зрелость инфраструктуры (бэкапы, мониторинг,
пагинация, rate limiting), затем post-MVP по снятии scope freeze. См.
[этап 4](reports/stage-4.md) и [этап 5](reports/stage-5.md).

## 2. Принципы

1. **Вертикальные срезы.** Каждый этап даёт демонстрируемый сценарий, а не слой
   «сначала весь backend, потом весь frontend».
2. **Contract-first.** OpenAPI и схема БД фиксируются до параллельной работы.
3. **Один этап — одна ветка.** Ветка этапа создаётся от актуального `main`.
4. **PR + зелёный CI.** В `main` попадает только проверенный код.
5. **Scope freeze.** Reports, Calendar, Timeline, real-time — только post-MVP.
   Для этапа 8 снято ограничение на узкий срез AI: агент создаёт/изменяет задачи
   и меняет статус; MCP-мост и аналитика через агента остаются post-MVP.
6. **Секреты — только в env.** `.env` не коммитится; в репозитории лежит `.env.example`.

## 3. Ветки и этапы

| Этап | Ветка | Срок | Результат | Статус |
|---|---|---|---|---|
| 0. Фундамент | `feature/stage-0-foundation` | 16–21 ноября | чистый репозиторий, ADR, OpenAPI, `server/`, Docker, backend CI | завершён |
| 1. Auth → проекты | `feature/stage-1-auth-projects` | 22–28 ноября | регистрация → вход → создание проекта → данные в PostgreSQL | завершён |
| 2. Задачи → Backlog | `feature/stage-2-tasks-backlog` | 29 ноября – 5 декабря | Epic/Task/Subtask, номер, исполнитель, дедлайн, Backlog | завершён |
| 3. Kanban | `feature/stage-3-kanban` | 6–12 декабря | колонки, drag & drop, смена статуса | завершён |
| 4. Полировка MVP | `feature/stage-4-mvp-polish` | 13–19 декабря | валидация, E2E/API-тесты, UI-состояния, документация | завершён (`fbc2635`, PR #28) |
| 5. Релиз 2.0.x | `release/v2.0.*`, `feature/app-updates`, `feature/ui-polish` | 20–26 декабря | APK/AAB, Windows-установщик, обновления, адаптивный UI | завершён (`d5204a0`, PR #29–#34) |
| 6. Безопасность и хвосты MVP | `release/v2.0.5-security`, `feature/stage-6-mvp-tails` | 25–30 ноября | исправления аудита, релиз `v2.0.5`, экран участников (M-07), история статусов, Web-сборка | завершён (`28c2503`, PR #36–#38) |
| 7. Релиз 2.1.0 | `release/v2.1.0` | 25 ноября | публикация результатов этапа 6, Web-артефакт в релизе | завершён (`v2.1.0` = `cf4d2f7`, PR #39–#40) |
| 8. ИИ-агент | `feature/stage-8-ai-agent` | после 26 ноября | plan → preview → confirm; инструменты над TaskService; локальная Gemma через Tailscale; ADR-0002 | в работе |

Этапы 4–5 выполнены досрочно, 21.11.2026. Фактические результаты — в отчётах
[stage-4.md](reports/stage-4.md) и [stage-5.md](reports/stage-5.md).
Буфер 27–31 декабря остаётся запланированным на исправления по итогам демо,
без новых функций.
Сроки сдвинуты на 4 дня относительно первой версии плана: этап 0 завершён 21.11.

## 4. Этап 0 — фундамент

### Цель

Подготовить репозиторий и каркас серверной части так, чтобы этап 1 начинался
с готового контракта, пакета `server/`, локального PostgreSQL и CI.

### Пять параллельных потоков

Для этапа 0 запускаются 5 агентов на модели
**DeepSeek V4.1 Flash Free Max** (`opencode/deepseek-v4.1-flash-free#max`).
Каждый агент работает в отдельном worktree и отдельной ветке, затем изменения
ревьюятся и вливаются в `feature/stage-0-foundation`.

| № | Поток | Ветка агента | Зона ответственности | Результат |
|---|---|---|---|---|
| 1 | Гигиена репозитория | `agent/stage-0-repo-hygiene` | `.env`, `.idea`, `*.iml`, `.gitignore`, README, CONTRIBUTING, шаблоны issue/PR | репозиторий без секретов и мусора, понятный quick start |
| 2 | ADR + OpenAPI | `agent/stage-0-adr-api` | `docs/adr/0001-backend-stack.md`, `docs/api/openapi.yaml`, `docs/architecture.md` | зафиксированы стек, схема БД, REST-контракт, формат ошибок |
| 3 | Каркас сервера | `agent/stage-0-server-skeleton` | `server/`: `pubspec.yaml`, `bin/server.dart`, конфиг, логирование, CORS, `/health`, тесты, `Dockerfile` | сервер собирается и отвечает на `/health` |
| 4 | Docker + PostgreSQL | `agent/stage-0-docker` | `docker-compose.yml`, `.env.example`, `scripts/dev-*.ps1`, `docs/local-dev.md` | `docker compose up` поднимает PostgreSQL и сервер |
| 5 | Backend CI | `agent/stage-0-ci` | `.github/workflows/ci.yml` (job `backend`), при необходимости отдельный workflow | CI проверяет format/analyze/test серверного пакета |

### Общий контракт этапа 0

**Серверный пакет:** `server/`, имя пакета `arij_server`, Dart 3.x.

**Стек:** `shelf`, `shelf_router`, `postgres`, `dotenv`, `logging`, `test`.
Клиентский Drift остаётся только локальным кэшем; сервер работает с PostgreSQL
через `postgres` и SQL-миграции.

**Переменные окружения:**

| Переменная | Назначение | Пример |
|---|---|---|
| `SERVER_HOST` | адрес сервера | `0.0.0.0` |
| `SERVER_PORT` | порт сервера | `8080` |
| `DB_HOST` | хост PostgreSQL | `localhost` |
| `DB_PORT` | порт PostgreSQL | `5432` |
| `DB_NAME` | имя БД | `arij` |
| `DB_USER` | пользователь БД | `arij` |
| `DB_PASSWORD` | пароль БД | `arij_dev_password` |
| `JWT_SECRET` | секрет подписи JWT | случайная строка ≥ 32 символов |

**Health-check:** `GET /health` → `200 OK`

```json
{
  "status": "ok",
  "service": "arij-server",
  "version": "0.1.0",
  "time": "2026-11-15T12:00:00.000Z"
}
```

**Формат ошибок:**

```json
{
  "error": {
    "code": "validation_error",
    "message": "Некорректные данные запроса",
    "details": {
      "field": "email"
    }
  }
}
```

**Будущий API (фиксируется в OpenAPI на этапе 0, реализуется на этапе 1):**

- `POST /api/v1/auth/register`
- `POST /api/v1/auth/login`
- `GET /api/v1/auth/me`
- `GET /api/v1/projects`
- `POST /api/v1/projects`
- `GET /api/v1/projects/{id}`
- `PATCH /api/v1/projects/{id}`
- `DELETE /api/v1/projects/{id}`
- `GET /api/v1/projects/{id}/members`
- `POST /api/v1/projects/{id}/members`
- `DELETE /api/v1/projects/{id}/members/{userId}`

**Аутентификация:** `Authorization: Bearer <JWT>`. Пароли — Argon2id или bcrypt,
не SHA-256.

**Схема БД этапа 1:** `users`, `projects`, `project_members`.
На этапе 2 добавляются `task_types`, `statuses`, `tasks`.

### Definition of Done этапа 0

- `.env`, `.idea/`, `*.iml` не отслеживаются; есть `.env.example`.
- README содержит быстрый старт и структуру проекта.
- ADR-001 и OpenAPI лежат в `docs/`.
- `server/` собирается, `/health` отвечает, есть тест.
- `docker compose up` поднимает PostgreSQL и сервер.
- В CI есть job `backend` с format/analyze/test.
- Все пять веток проверены и влиты в `feature/stage-0-foundation`.
- Написан отчёт `docs/reports/stage-0.md`.

## 5. Этап 1 — Auth → проекты

### Цель

Первый сквозной сценарий: регистрация → вход → создание проекта → проект
сохраняется в PostgreSQL после перезапуска.

### Backend

- Миграции `users`, `projects`, `project_members`.
- Регистрация, вход, `GET /auth/me`; Argon2id/bcrypt, JWT.
- CRUD проектов и участников.
- Валидация, единый формат ошибок, тесты.
- Интеграционные тесты с PostgreSQL в CI.

### Клиент

- `ApiClient` на `dio`, базовый URL через `--dart-define=API_BASE_URL`.
- `flutter_secure_storage` для токена.
- Riverpod (или Bloc — выбрать одно) для состояния сессии.
- Реальные экраны входа и регистрации.
- Экран списка проектов и создание проекта.
- Состояния loading/empty/error.

### Definition of Done

- Пользователь регистрируется, входит и выходит.
- Создаёт проект и видит его после перезапуска приложения.
- Токен хранится безопасно, запросы идут через REST.
- CI зелёный, есть API- и widget-тесты.

## 6. Этап 2 — Задачи → Backlog

### Цель

Создание и просмотр задач в Backlog.

### Backend

- Схема `task_types`, `statuses`, `tasks`.
- Enums `task_priority`, `user_role`, `task_kind`.
- `task_kind` (epic/task/subtask) отдельно от `task_type` (bug/feature/custom).
- Нумерация задач в проекте, иерархия, исполнитель, дедлайн.
- CRUD задач, статусы, типы, валидация, тесты.

### Клиент

- Форма создания/редактирования задачи.
- Backlog с сортировкой и базовой фильтрацией.
- Карточка задачи, удаление, смена полей.
- Тесты.

### Definition of Done

- Можно создать Epic → Task → Subtask.
- Задача получает уникальный номер в проекте.
- Backlog показывает задачи и сохраняет изменения.

## 7. Этап 3 — Kanban

### Цель

Наглядная работа со статусами.

### Backend

- Смена статуса задачи, история переходов (если успеваем).
- API для получения доски.

### Клиент

- Колонки Kanban по статусам.
- Drag & drop, оптимистичное обновление и откат при ошибке.
- Синхронизация с Backlog.

### Definition of Done

- Задача проходит To Do → In Progress → Done.
- Статус сохраняется и виден после перезагрузки.

## 8. Этап 4 — Полировка MVP

### Цель

Довести основной сценарий до стабильного состояния.

### Работы

- Участники и базовые роли (owner/member; расширенные роли — при наличии времени).
- Валидация, состояния loading/empty/error, поиск и фильтры.
- E2E-сценарии, API-тесты, рост покрытия.
- Документация: README, API, архитектура, сценарий демо.
- Фикс `RenderFlex` на 1500×800 и тест на это разрешение.

### Definition of Done

- Основные сценарии MVP проходят без ручных правок.
- Документация готова к защите.
- Критические ошибки исправлены.

**Результат:** завершён 21.11.2026, PR #28 (`fbc2635`). Подробности —
[отчёт по этапу 4](reports/stage-4.md).

## 9. Этап 5 — Релиз 2.0.0

### Цель

Воспроизводимый релиз, который можно показать и установить.

### Работы

- Уникальный `applicationId` вместо `com.example.*`.
- Release-подпись Android через секреты.
- Версия `2.0.0+N`, сборка Web в CI.
- Smoke-тест APK/Windows/Web.
- GitHub Release `v2.0.0` с APK, AAB, Windows zip, Web-архивом и checksums.
- Release notes и сценарий демо.

### Definition of Done

- Релиз опубликован, файлы скачиваются, checksums сходятся.
- APK устанавливается, Windows-архив запускается.
- Демо проходит по сценарию MVP.

**Результат:** завершён 21.11.2026, PR #29–#34 (`d5204a0`), опубликованы
`v2.0.0` … `v2.0.3`. На момент этапа 5 Web-сборка и Nginx не были реализованы:
развёртывание сделано на Caddy, расхождение зафиксировано в
[отчёте по этапу 5](reports/stage-5.md). Позже Web-сборка добавлена этапом 6 и
опубликована в `v2.1.0`; Nginx в прод-контур так и не вошёл — используется Caddy.

## 10. Управление issues

> На 26.11.2026 открытых issues нет: 10 issues этапа 0 закрыты. Таблица ниже
> фиксирует исторические решения по управлению.

| Состояние на 25.11 | Действие |
|---|---|
| #3 Backend Infrastructure | оставить эпиком, добавить checklist и labels |
| #5 + #9 | объединить в «Backend skeleton + `/health`» |
| #12 (closed) | переоткрыть как «PostgreSQL в docker-compose для dev/CI» |
| #13 + #14 | объединить в «Подключение к PostgreSQL + env» |
| #6 | оставить как ADR-спайк на 1 день |
| #7 + #8 | объединить в «Миграции: создание и применение» |
| #11 | сделать umbrella/milestone, разбить на конкретные схемы |
| #15 | оставить, разделить `task_kind` и `task_type` |
| Новые | JWT-auth, projects/members, tasks, Kanban, OpenAPI, Docker/Nginx, backend CI, клиентский API-слой, реальный auth, экраны проектов и задач, release signing, RenderFlex, repo hygiene |

Milestones: **MVP: backend**, **MVP: client**, **v2.0.0**.
Labels: `epic`, `backend`, `db`, `api`, `frontend`, `ci`, `docs`, `bug`, `p1`, `p2`.

## 11. Риски

| Риск | Что делать |
|---|---|
| 6 недель, backend с нуля | вертикальные срезы, contract-first, scope freeze |
| Расползание scope | AI/MCP, Reports, Calendar, Timeline, real-time — только post-MVP |
| Безопасность | `.env` вне индекса, Argon2id/bcrypt, демо-вход за флагом |
| Рассогласование команды | labels, milestones, assignees, ежедневная синхронизация, PR-ревью |
| Релизные долги | `applicationId` и release-подпись — до `v2.0.0` |
| Мало тестов на API | PostgreSQL service в CI + интеграционные тесты с этапа 1 |
| Уязвимости цепочки обновлений | SHA256 fail-closed, установка только после согласия, обязательная release-подпись |
| Передача JWT по открытому HTTP | Preferred HTTPS-домен; для IP допустим HTTP с явным предупреждением и cleartext только для этого адреса в Android |
| Прошедшие релизы с дефектами | выпуск `v2.0.5` с исправлениями и обновлёнными release notes |

## 12. Журнал

| Дата | Этап | Что сделано | Ветка/PR |
|---|---|---|---|
| 15.11.2026 | 0 | создан план, запущены 5 агентов | `feature/stage-0-foundation` |
| 21.11.2026 | 0 | влиты все 5 потоков: гигиена, ADR/OpenAPI, `server/`, Docker, CI; проверки зелёные | `feature/stage-0-foundation`, PR #19 |
| 21.11.2026 | 0 | этап 0 влит в `main`; архитектура дополнена картой текущего кода и целевым клиентским слоем | `main` (`cdd8cc2`), PR #19 |
| 21.11.2026 | 1 | создана ветка `feature/stage-1-auth-projects`, начаты миграции и слой БД | `feature/stage-1-auth-projects` |
| 21.11.2026 | 1 | миграции и слой PostgreSQL проверены на живом Docker, влиты в ветку этапа; отчёт `docs/reports/stage-1-db.md` | `d92e8a0` |
| 21.11.2026 | 1 | влиты auth (Argon2id + JWT) и PostgreSQL service в CI; обновлена контрольная точка `docs/reports/stage-1-checkpoint.md` | `dd0bb21` |
| 21.11.2026 | 1 | влиты проекты/участники и аудит зависимостей; роуты подключены; e2e через Docker пройден, CI зелёный | `6344967` |
| 21.11.2026 | 1 | влит клиентский слой (dio, secure storage, Riverpod, экраны); все проверки зелёные | `a18edf8` |
| 21.11.2026 | 1 | этап 1 влит в `main` после зелёного CI (`ebff6de`), PR #21 | `5606cfc` |
| 21.11.2026 | 2 | создана ветка `feature/stage-2-tasks-backlog`, начата работа над задачами | `feature/stage-2-tasks-backlog` |
| 21.11.2026 | 2 | влиты миграции, серверный API и клиентский Backlog; e2e Epic→Task→Subtask пройден; отчёт `docs/reports/stage-2.md` | `847c473` |
| 21.11.2026 | 2 | этап 2 влит в `main` после зелёного CI, PR #23 | `a213ef2` |
| 21.11.2026 | 3 | создана ветка `feature/stage-3-kanban`, начата работа над доской | `feature/stage-3-kanban` |
| 21.11.2026 | 3 | влиты API доски и клиентский Kanban; e2e To Do → Done и сохранение после рестарта; отчёт `docs/reports/stage-3.md` | `b84426e` |
| 21.11.2026 | 3 | этап 3 влит в `main` после зелёного CI, PR #26 | `cb8ea1f` |
| 21.11.2026 | 4 | создана ветка `feature/stage-4-mvp-polish`, начата полировка MVP | `feature/stage-4-mvp-polish` |
| 21.11.2026 | 4 | влиты E2E/API-тесты, UI-полировка, поиск и явные async-состояния; отчёт `docs/reports/stage-4.md` | `fbc2635`, PR #28 |
| 21.11.2026 | 5 | релизы `v2.0.0`–`v2.0.3`: APK/AAB, Windows-установщик, `API_BASE_URL`, проверка обновлений, адаптивная вёрстка; отчёт `docs/reports/stage-5.md` | `d5204a0`, PR #29–#34 |
| 22.11.2026 | — | сверка плана с фактическим состоянием, синхронизация README/ROADMAP/local-dev/ci-cd | `main` |
| 22.11.2026 | — | автоматическое обновление Windows/Android из GitHub Releases, стабильная release-подпись и возрастающий `versionCode`; описание — [docs/auto-update.md](auto-update.md) | `main` |
| 23.11.2026 | — | подготовка релиза `v2.0.4`: версия `2.0.4+5`, секреты подписи добавлены в GitHub | `feature/auto-update` |
| 25.11.2026 | 6 | аудит 5 агентами и исправления: приоритет `critical`, 401/сессия, валидации и лимиты API, fail-closed обновления с согласия, HTTPS и release-подпись, PostgreSQL в release CI, деплой с `main`; 283 серверных и 97 клиентских тестов зелёные | `release/v2.0.5-security` |
| 25.11.2026 | 6 | синхронизация плана с фактом, подготовка версии `2.0.5+6` и Windows-установщика | `release/v2.0.5-security` |
| 25.11.2026 | 6 | опубликован релиз `v2.0.5` (APK/AAB, Windows, `SHA256SUMS.txt`), backend обновлён на прод-сервере | `v2.0.5`, PR #36–#37 |
| 25.11.2026 | 6 | этап 6 завершён 5 параллельными агентами: M-07, история статусов, Web-сборка, smoke-тесты, `docs/runbook.md`; 296 серверных и 119 клиентских тестов зелёные | `28c2503`, PR #38 |
| 25.11.2026 | 7 | подготовка релиза `v2.1.0`: версия `2.1.0+7`, синхронизация документации | `release/v2.1.0` |
| 25.11.2026 | 7 | опубликован `v2.1.0`: APK/AAB, Windows, Web, `SHA256SUMS.txt`; исправлена Web-сборка (Drift исключён из стартапа) | `v2.1.0` = `cf4d2f7`, PR #39–#40 |
| 26.11.2026 | — | сверка архитектурных документов с кодом и фактами GitHub: актуализированы README, ROADMAP, architecture, ci-cd, отчёт этапа 5 | `main` = `2e00a3a` |
| 29.11.2026 | 8 | принят ADR-0002, добавлены контракт `/api/v1/agent/*`, миграция `0008`, серверный шлюз с локальной Gemma, клиентский экран и тесты с фейком | `feature/stage-8-ai-agent` |
