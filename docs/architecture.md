# Архитектура проекта

- **Проект:** Arij
- **Статус:** принят (этап 0, фиксирует контракт до реализации)
- **Дата:** 2026-11-21
- **Связанные документы:** [ROADMAP](ROADMAP.md), [ADR-0001](adr/0001-backend-stack.md), [OpenAPI](api/openapi.yaml)

## 1. Назначение

Документ описывает целевую архитектуру Arij: Flutter-клиент, Dart-сервер на `shelf`,
PostgreSQL, контейнерное окружение и правила, по которым развиваются API и схема БД.
Детали REST-контракта — в [OpenAPI 3.1](api/openapi.yaml); выбор серверного стека —
в [ADR-0001](adr/0001-backend-stack.md).

## 2. Контекст системы

```mermaid
flowchart LR
    subgraph Client["Flutter Client"]
        UI["UI<br/>Flutter"]
        ApiClient["ApiClient<br/>dio + JWT"]
        Cache[("Drift / SQLite<br/>локальный кэш")]
        UI --> ApiClient
        UI <--> Cache
    end

    subgraph Docker["Docker Compose"]
        Caddy["Caddy<br/>Flutter Web + reverse proxy<br/>только прод (deploy/)"]
        Server["Arij Server<br/>Dart + shelf"]
        DB[("PostgreSQL 16")]
        Caddy -->|"/api/*, /health"| Server
        Server -->|"SQL через пакет postgres<br/>пул соединений"| DB
        Server -.->|"healthcheck"| DB
    end

    ApiClient -->|"REST /api/v1<br/>Authorization: Bearer JWT"| Caddy
    ApiClient -.->|"локальная разработка<br/>http://localhost:8080"| Server
```

### Компоненты

| Компонент | Ответственность | Этап |
|---|---|---|
| Flutter Client | UI, локальный кэш Drift/SQLite, вызовы REST через `ApiClient` | 1 |
| Arij Server (`shelf`) | HTTP API, валидация, бизнес-логика, JWT, доступ к PostgreSQL | 0–1 |
| PostgreSQL | Единственный источник истины для пользователей, проектов, задач | 1 |
| Docker Compose | Локальный запуск сервера и БД одной командой | 0 |
| Caddy | Раздача Flutter Web и reverse proxy `/api/*`, `/health` в проде (`deploy/`) | 5–6 |

Drift на клиенте — **только локальный кэш**. Он не определяет серверную схему и не
синхронизируется с PostgreSQL напрямую: все изменения проходят через REST API.

### Docker Compose

| Сервис | Сборка/образ | Порты | Назначение |
|---|---|---|---|
| `postgres` | `postgres:16` | `5432` (только dev) | PostgreSQL, именованный volume `arij_pgdata` |
| `server` | `./server` (Dockerfile) | `8080` | Dart-сервер `arij_server`; применяет миграции при старте |
| `caddy` (только `deploy/docker-compose.prod.yml`) | `caddy:alpine` + `deploy/Caddyfile` | `80`/`443` | Flutter Web и reverse proxy `/api/*`, `/health` в проде |

`docker compose up` (корневой файл) поднимает `postgres` и `server`. Сервер ждёт
готовности PostgreSQL (healthcheck) и применяет миграции; в dev клиент ходит напрямую
на `http://localhost:8080`. Продовой контур описан в `deploy/`: Caddy раздаёт статику
Flutter Web и проксирует `/api/*` и `/health` на сервер. Наружу публикуется только
Caddy; порт PostgreSQL в production не открывается. Nginx в контур не входит.

## 3. Слои сервера

Редактируемые файлы схемы: [architecture.drawio](architecture.drawio) — модули,
подписи и связи в виде отдельных элементов draw.io; [architecture.puml](architecture.puml)
— тот же набор компонентов и связей в виде UML/PlantUML-исходника. Читаемое
представление структуры — диаграмма Mermaid ниже.

```mermaid
flowchart TB
    R["routes<br/>shelf_router"] --> S["services<br/>бизнес-логика"]
    S --> Repo["repositories<br/>SQL и маппинг"]
    Repo --> DB[("db<br/>пул + транзакции")]
    DB --> PG[("PostgreSQL")]
```

| Слой | Что делает | Что запрещено |
|---|---|---|
| `routes` | Разбирает HTTP-запрос, валидирует вход, вызывает сервис, формирует статус и JSON | SQL, бизнес-правила, прямые зависимости от `postgres` |
| `services` | Бизнес-правила, проверка прав, транзакции, координация репозиториев | Знание о `shelf.Request`, HTTP-статусах и JSON-конверте |
| `repositories` | Параметризованный SQL, маппинг строк в модели, выборки | Решение о HTTP-коде и правах доступа |
| `db` | Пул соединений, транзакции, применение миграций | Бизнес-логика |

Направление зависимостей — только вниз: `routes → services → repositories → db`.
Ошибки слоёв преобразуются в единый формат на границе `routes`/middleware.

## 4. Аутентификация и авторизация

```mermaid
sequenceDiagram
    autonumber
    participant C as Flutter Client
    participant S as Arij Server
    participant DB as PostgreSQL

    C->>S: POST /api/v1/auth/register {email, password, name}
    S->>S: Валидация + Argon2id/bcrypt
    S->>DB: INSERT users
    DB-->>S: user
    S-->>C: 201 AuthResponse {token, user}
    C->>C: secure storage

    C->>S: GET /api/v1/auth/me<br/>Authorization: Bearer JWT
    S->>S: middleware: подпись, exp, sub
    S->>DB: SELECT user by id
    DB-->>S: user
    S-->>C: 200 User

    C->>S: GET /api/v1/projects<br/>Authorization: Bearer JWT
    S->>S: middleware: user context
    S->>DB: SELECT projects через project_members
    DB-->>S: rows
    S-->>C: 200 Project[]
```

Правила:

1. Регистрация и вход — единственные операции, выдающие JWT; `/health` публичен.
2. Пароли хранятся только как Argon2id- или bcrypt-хэш. SHA-256 и открытый текст
   запрещены.
3. JWT подписывается `JWT_SECRET` (≥ 32 символа, только env), содержит `sub` (UUID
   пользователя), `iat`, `exp`. Время жизни — из конфигурации, для dev допустимо 24 часа.
4. Клиент хранит токен в `flutter_secure_storage` и передаёт его в заголовке
   `Authorization: Bearer <JWT>`.
5. Middleware проверяет подпись и срок действия, затем загружает пользователя и
   кладёт его в контекст запроса. Отсутствие/просрочка токена → `401 unauthorized`.
6. Авторизация по проекту: владелец (`owner`) может изменять проект и управлять
   участниками; участник (`member`) видит проект и его данные. Нарушение → `403 forbidden`.
7. Ошибки аутентификации не раскрывают, существует ли email: вход всегда возвращает
   `401 invalid_credentials`.

## 5. Структура каталогов `server/`

Целевая структура пакета `arij_server` (Dart 3.x). Имена файлов внутри слоёв —
ориентир, а не жёсткий контракт.

```text
server/
├── bin/
│   └── server.dart              # точка входа: env, пул, миграции, запуск shelf
├── lib/
│   └── src/
│       ├── config/
│       │   └── env.dart         # SERVER_*, DB_*, JWT_SECRET
│       ├── app.dart             # сборка pipeline: middleware + router
│       ├── routes/
│       │   ├── health_routes.dart
│       │   ├── auth_routes.dart
│       │   ├── project_routes.dart
│       │   └── member_routes.dart
│       ├── middleware/
│       │   ├── auth_middleware.dart
│       │   ├── cors_middleware.dart
│       │   ├── error_middleware.dart
│       │   └── logging_middleware.dart
│       ├── db/
│       │   ├── database.dart    # пул, транзакции
│       │   └── migrations.dart  # раннер пронумерованных SQL-файлов
│       ├── services/
│       │   ├── auth_service.dart
│       │   └── project_service.dart
│       ├── repositories/
│       │   ├── user_repository.dart
│       │   ├── project_repository.dart
│       │   └── member_repository.dart
│       └── models/              # DTO и доменные модели
├── migrations/
│   ├── 0001_users.sql
│   ├── 0002_projects.sql
│   └── 0003_project_members.sql
├── test/
├── pubspec.yaml
├── Dockerfile
└── README.md
```

- `bin/server.dart` читает env, создаёт пул, применяет миграции и запускает HTTP-сервер.
- `app.dart` не содержит бизнес-логики: только порядок middleware и маршруты.
- SQL-файлы лежат вне `lib/`, чтобы их можно было монтировать/копировать в Docker и
  применять отдельной командой в CI.
- Тесты: unit для сервисов, интеграционные для маршрутов с PostgreSQL.

## 6. Схема БД этапа 1

Полная схема фиксируется миграциями; ниже — целевые таблицы и ограничения.

### `users`

| Колонка | Тип | Ограничения |
|---|---|---|
| `id` | `uuid` | PK, `gen_random_uuid()` |
| `email` | `citext` | NOT NULL, UNIQUE |
| `password_hash` | `text` | NOT NULL |
| `name` | `text` | NOT NULL, длина 1–100 |
| `created_at` | `timestamptz` | NOT NULL, default `now()` |
| `updated_at` | `timestamptz` | NOT NULL, default `now()` |

### `projects`

| Колонка | Тип | Ограничения |
|---|---|---|
| `id` | `uuid` | PK, `gen_random_uuid()` |
| `key` | `text` | NOT NULL, UNIQUE, `^[A-Z][A-Z0-9]{1,9}$` |
| `name` | `text` | NOT NULL, длина 1–100 |
| `description` | `text` | NULL, до 2000 символов |
| `owner_id` | `uuid` | NOT NULL, FK → `users(id)` ON DELETE RESTRICT |
| `created_at` | `timestamptz` | NOT NULL, default `now()` |
| `updated_at` | `timestamptz` | NOT NULL, default `now()` |

Ключ проекта глобально уникален: он используется в номерах задач (`ARIJ-1`) и не
меняется после создания.

### `project_members`

| Колонка | Тип | Ограничения |
|---|---|---|
| `project_id` | `uuid` | FK → `projects(id)` ON DELETE CASCADE |
| `user_id` | `uuid` | FK → `users(id)` ON DELETE CASCADE |
| `role` | `text` | NOT NULL, default `member`; `CHECK (role IN ('owner','member'))` |
| `joined_at` | `timestamptz` | NOT NULL, default `now()` |

- PK: `(project_id, user_id)`.
- Индекс `project_members(user_id)` — для списка «мои проекты».
- Частичный уникальный индекс `UNIQUE (project_id) WHERE role = 'owner'` гарантирует,
  что у проекта не больше одного владельца.
- Владелец проекта также хранится в `project_members` с ролью `owner`; запись в
  `projects` и `project_members` создаётся в одной транзакции. Это упрощает проверку
  доступа и список участников.
- Инвариант: у проекта ровно один `owner` в рамках MVP.

Для `users.email` нужен `CREATE EXTENSION IF NOT EXISTS citext` (первая миграция).
`gen_random_uuid()` входит в PostgreSQL 13+ и доступен в образе `postgres:16` без
`pgcrypto`.

На этапе 2 добавляются enum `task_kind`, `task_priority`, `user_role`, таблицы
`task_types`, `statuses`, `tasks`; на этапе 3 — история переходов статусов (если
успеваем). `user_role` вводится на этапе 2 вместе с расширением ролей; на этапе 1
роль ограничена CHECK-констрейнтом.

## 7. `task_kind` и `task_type` (этап 2)

Это **разные измерения** задачи, их нельзя смешивать в одном поле.

| Понятие | Что означает | Где хранится | Значения |
|---|---|---|---|
| `task_kind` | Структурная роль в иерархии | enum `task_kind`, колонка `tasks.kind` | `epic`, `task`, `subtask` |
| `task_type` | Классификация для фильтров и отображения | таблица `task_types`, FK `tasks.type_id` | `bug`, `feature`, `custom` (настраиваемые в проекте) |

Правила:

1. `kind` — фиксированный enum, влияет на допустимые связи и нумерацию.
2. `type` — сущность проекта, которую можно расширять без миграции enum.
3. `epic` не имеет родителя; `task` может быть без родителя или внутри `epic`;
   `subtask` всегда имеет родителя-`task`.
4. `type_id` должен ссылаться на тип того же проекта; удаление используемого типа
   запрещено (`ON DELETE RESTRICT`).
5. В API используются поля `kind` и `typeId`; в документации допустимо название
   `task_type` для сущности/таблицы.

Почему не одно поле: `epic` — это не «тип бага», а уровень иерархии. Одно поле
породило бы недопустимые состояния (`epic` + `bug`), сломало бы иерархию и не
позволило бы добавлять пользовательские типы.

## 8. Принципы

### Contract-first

- Источник истины — [OpenAPI](api/openapi.yaml). Изменение контракта начинается с
  правки спецификации, затем реализуется на сервере и клиенте.
- Все прикладные маршруты версионируются префиксом `/api/v1`; `/health` остаётся
  корневым.
- Формат ошибок единый: `{"error":{"code","message","details"}}`. Новые коды —
  snake_case, добавляются в описание схемы `ErrorDetails`.
- Успешные ответы не оборачиваются в дополнительный конверт: ресурс возвращается
  напрямую, список — JSON-массивом.

### Миграции только вперёд

- Файлы `NNNN_name.sql` применяются по возрастанию номера ровно один раз.
- Уже применённая миграция не редактируется и не удаляется; исправление — новая
  миграция.
- Откат — через резервную копию или компенсирующую миграцию, не через `down`-скрипт.
- CI прогоняет все миграции на пустой PostgreSQL; сервер применяет их идемпотентно
  при старте (или отдельной командой перед запуском).

### Единые ошибки и коды

- `validation_error` → 400, `unauthorized` → 401, `forbidden` → 403,
  `*_not_found` → 404, `*_taken`/`*_exists` → 409, `internal_error` → 500.
- `message` пригоден для пользователя, `details` — структурированный контекст.
- В ответах нет stack trace, SQL, паролей, токенов и внутренних путей.
- Непредвиденные исключения логируются с request id и превращаются в
  `500 internal_error` без утечки деталей.

### Безопасность и конфигурация

- Секреты (`DB_PASSWORD`, `JWT_SECRET`) — только в env; `.env` не коммитится.
- CORS настраивается явно; в dev допустим localhost-источник Flutter Web.
- В production трафик идёт через Caddy (`deploy/`) с HTTPS; сервер не публикует порт БД наружу.
- Health-check не требует аутентификации и не раскрывает версию PostgreSQL.

### Локальная разработка

`docker compose up` поднимает PostgreSQL и сервер; переменные окружения берутся из
`.env` (шаблон — `.env.example`). Клиент ходит на `http://localhost:8080`, базовый URL
задаётся через `--dart-define=API_BASE_URL`. Продовой reverse proxy — Caddy в `deploy/`.

## 9. Текущая кодовая база (`main`)

Состояние на 26.11.2026: `main` = `2e00a3a`, этапы 0–7 завершены, релиз `v2.1.0`
опубликован. Целевая схема разделов 3 и 10 реализована; серверное API, JWT-авторизация
и клиентский слой работают, а не запланированы.

| Путь | Назначение |
|---|---|
| `lib/main.dart`, `lib/app/` | точка входа, `MaterialApp`, тема |
| `lib/api/api_client.dart`, `api_error.dart` | Dio-клиент `/api/v1`, Bearer-перехватчик, разбор ошибок, сброс сессии при 401 |
| `lib/auth/` | `auth_repository.dart`, `token_store.dart` (`flutter_secure_storage`); `demo_auth.dart` — только под флагом `DEMO_MODE` |
| `lib/state/` | провайдеры Riverpod: auth, projects, tasks, members, task history |
| `lib/repositories/`, `lib/models/` | доменные репозитории и DTO проектов, задач, статусов, участников |
| `lib/pages/`, `lib/widgets/` | экраны входа, проектов, Backlog, Kanban, истории статусов, участников; навигация |
| `lib/updates/` | проверка и установка обновлений из GitHub Releases |
| `lib/database/`, `lib/models/person.dart`, `lib/repositories/person_repository.dart`, `lib/api/person_controller.dart` | legacy-слой Drift/SQLite: остаётся локальным кэшем/демо, основным UI не используется |
| `server/lib/src/` | `routes/`, `services/`, `repositories/`, `db/`, `middleware/`, `http/`, `models/`, `config/` |
| `server/migrations/` | пронумерованные SQL-миграции `0000`–`0007` (включая историю смены статусов) |
| `test/`, `server/test/` | клиентские (119) и серверные (296) тесты, включая интеграционные с PostgreSQL |
| `deploy/`, `.github/workflows/` | прод-контур Caddy, CI и Release |

Итог: клиент многослойный (`pages → state → repositories → ApiClient → REST`), сервер
следует схеме `routes → services → repositories → db`. Описание состояния на этапе 0
(демо-вход и локальный CRUD без API) сохранено в [stage-0.md](reports/stage-0.md).

## 10. Клиентская архитектура (целевая)

```mermaid
flowchart TB
    UI["pages / widgets<br/>Flutter"] --> ST["state<br/>Riverpod или Bloc"]
    ST --> REPO["repositories<br/>контракты домена"]
    REPO --> API["ApiClient<br/>dio + JWT"]
    REPO --> CACHE[("Drift / SQLite<br/>локальный кэш")]
    API -->|"REST /api/v1"| SRV["Arij Server"]
```

Правила:

1. UI не знает ни об HTTP, ни о БД: только state и доменные модели.
2. Управление состоянием — один подход: Riverpod (предпочтительно) или Bloc.
   Выбирается на этапе 1 и не смешивается.
3. `ApiClient` на `dio`: базовый URL через `--dart-define=API_BASE_URL`,
   перехватчик `Authorization: Bearer`, единый разбор конверта ошибок, выход при `401`.
4. Токен — только `flutter_secure_storage`; не хранить в `SharedPreferences`.
5. Drift — только кэш: запись через API, чтение из кэша при недоступности сервера.
   Схема кэша не обязана совпадать с серверной.
6. Модели клиента отражают схемы API; маппинг DTO ↔ домен — в репозиториях.
7. Пользователю показываются доменные ошибки; технические детали — в лог.

## 11. Поверхность API

| Этап | Маршруты |
|---|---|
| 0 | `GET /health` |
| 1 | `POST /auth/register`, `POST /auth/login`, `GET /auth/me`; `GET/POST /projects`; `GET/PATCH/DELETE /projects/{id}`; `GET/POST /projects/{id}/members`; `DELETE /projects/{id}/members/{userId}` |
| 2 | `GET/POST /projects/{id}/tasks`; `GET/PATCH/DELETE /tasks/{id}`; фильтры бэклога |
| 3 | смена статуса `PATCH /tasks/{id}/status`; данные для Kanban `GET /projects/{id}/board` |
| 5 | Flutter Web раздаётся Caddy (`deploy/`), `/api/v1` → сервер |
| 6 | `GET /tasks/{id}/history`; экран управления участками проекта (M-07, клиент) |
| 8 | `POST /agent/plans`, `POST /agent/plans/{planId}/apply` (только при `AI_AGENT_ENABLED=true`) |

Полный список из 15 путей зафиксирован в [OpenAPI](api/openapi.yaml) и совпадает с
маршрутами в `server/lib/src/app.dart` (разница только в синтаксисе плейсхолдеров:
`{id}` в OpenAPI и `<id>` в `shelf_router`).

Контракт — источник истины: изменение начинается с [OpenAPI](api/openapi.yaml),
затем реализуется на сервере и клиенте.

## 12. Развёртывание и релизы

- **CI:** GitHub Actions на `ubuntu-latest`/`windows-latest` (self-hosted runner —
  опция), `lint → test → build-android + build-windows + build-web`, отдельный job
  `backend` (`dart format/analyze/test` с PostgreSQL-сервисом).
- **Release:** тег `v*` → APK + AAB + Windows zip + установщик + Web zip +
  `SHA256SUMS.txt`; обязательны `API_BASE_URL` и release-подпись Android.
- **Прод:** Flutter Web за Caddy (`deploy/`) с HTTPS; Caddy проксирует `/api/v1` и
  `/health` на сервер. Порт PostgreSQL наружу не публикуется.
- **Конфигурация:** `.env` не коммитится, в репозитории — `.env.example`; секреты
  только в окружении или секрет-менеджере.

## 13. Полировка MVP (этап 4)

- **Роли:** `owner` и `member` проекта. Owner управляет проектом и участниками,
  member видит проект и данные. Расширенные роли (admin/viewer) — post-MVP.
- **Валидация:** единые правила на клиенте и сервере — email, имя 1–100, пароль
  8–128, key проекта `^[A-Z][A-Z0-9]{1,9}$`, иерархия задач, тип/статус проекта.
  Клиент не отправляет заведомо невалидные запросы; сервер всё равно проверяет.
- **Состояния UI:** каждый асинхронный список имеет `loading`, `empty` и `error`
  с кнопкой повтора. Ошибки сервера разбираются в `ApiClient` в доменные.
- **Оптимистичные обновления:** Kanban и Backlog меняют состояние локально
  и откатываются при ошибке запроса.
- **Тесты:** unit на сервисы/провайдеры, API-тесты на граничные случаи,
  интеграционный E2E-сценарий на живой PostgreSQL, widget-тест на 1500×800
  (отсутствие `RenderFlex`/overflow).
- **Демо:** сценарий проверки MVP описан в [demo-scenario.md](demo-scenario.md).

## 14. Источники контекста

- Дерево репозитория GitHub на `main` (клиент, тесты, workflows).
- `README.md`, [MVP](MVP.md), [USER_STORY](USER_STORY.md), [ROADMAP](ROADMAP.md).
- Issues: #3 (эпик backend), #5–#9, #11, #13–#15.
- [ADR-0001](adr/0001-backend-stack.md) и [OpenAPI](api/openapi.yaml).

## 15. ИИ-агент (этап 8)

Решение зафиксировано в [ADR-0002](adr/0002-llm-agent-integration.md).

```mermaid
flowchart TB
    UI["Flutter: AgentPage<br/>запрос + preview + подтверждение"] -->|"POST /api/v1/agent/plans<br/>POST /plans/{id}/apply"| AR["AgentRoutes"]
    AR --> AS["AgentService<br/>plan → confirm → execute"]
    AS --> LLM["LlmClient<br/>GemmaLlmClient (LM Studio)"]
    AS --> REG["ToolRegistry<br/>6 инструментов"]
    AS --> TS["TaskService / ProjectService / BoardService"]
    TS --> DB[("PostgreSQL")]
```

- Модель Gemma запускается на отдельном ПК в LM Studio и доступна серверу через
  приватную сеть Tailscale (`GEMMA_BASE_URL`); сервер не хранит ключ модели,
  а `GEMMA_API_KEY` при необходимости передаётся как Bearer.
- Инструменты агента — адаптеры над существующими сервисами: `create_task`,
  `update_task`, `change_task_status`, плюс три read-only инструмента.
  Удаление задач агенту недоступно.
- Изменения применяются только после `confirm: true`; `planId` обеспечивает
  идемпотентность, `expires_at` ограничивает срок действия плана.
- Миграция `0008_agent_plans.sql` добавляет `agent_plans` и `agent_operations`;
  текст пользовательского запроса в аудит не попадает.
- `AI_AGENT_ENABLED=false` по умолчанию: при выключенном флаге маршруты не
  регистрируются; клиентский пункт меню управляется `AI_AGENT_UI`.
