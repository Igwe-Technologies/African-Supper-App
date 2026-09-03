# Sankofa Connect — Backend

> An app where Africans can connect together ❤️

Django modular-monolith backend for **Sankofa Connect**, the African super-app
(messaging, calls, social feed, marketplace, business accounts, wallet/ledger,
virtual gifts, notifications, admin, analytics). This service is being built
incrementally, sprint by sprint, per `/docs/roadmap.md`.

> **Sprint 1 scope**: this README documents the *project foundation*
> (project skeleton, DB, cache, API versioning, logging, error handling, CI,
> tests, Docker reference config). **Sprint 2** adds the `apps.authentication`
> module in full: registration, phone/email login (password + OTP), password
> reset/change, account deactivation/reactivation, device/session management,
> JWT issuance with rotation/blacklisting, and scoped rate-limiting (22
> endpoints, 60 backend tests — see `/docs/api.md` and `/docs/security.md`).
> Remaining feature modules (messaging, marketplace, wallet, social, etc.)
> are intentionally empty stub apps until later sprints —
> see `/docs/roadmap.md` for the sprint plan.

## Tech Stack

| Component        | Version                                  |
|-------------------|------------------------------------------|
| Python             | 3.13                                      |
| Django             | 5.2.17 (LTS)                              |
| Django REST Framework | 3.15.2                                 |
| djangorestframework-simplejwt | 5.3.1                          |
| PostgreSQL         | 17                                         |
| Redis              | 8                                          |
| gunicorn           | 23.0.0 (production WSGI server)           |

See `/docs/decisions.md` for rationale on version choices (e.g. Django 5.2 LTS
over 6.1).

## Architecture

Modular monolith: every business capability lives in its own Django app under
`apps/`, each independently testable and designed to be extractable into a
separate service later without a rewrite. See `/docs/architecture.md` for the
full system design.

```
backend/
├── config/                  # Project-wide configuration
│   ├── settings/
│   │   ├── base.py          # Shared settings (env-driven)
│   │   ├── dev.py            # Local development overrides
│   │   └── prod.py           # Production hardening overrides
│   ├── urls.py               # Root URL conf, mounts /api/v1/
│   ├── error_views.py         # Project-wide JSON 404/500 handlers
│   ├── wsgi.py / asgi.py
├── apps/
│   ├── core/                  # Shared base models, middleware, exception handler, health check
│   ├── country_config/         # Multi-country config: Currency, Country, MobileMoneyProvider, feature flags
│   ├── users/                  # Custom User model (phone-number identity)
│   ├── authentication/         # (stub — Sprint 2+) login, OTP, sessions
│   ├── profiles/, contacts/, messaging/, groups/, calls/,
│   │   social/, stories/, marketplace/, businesses/, orders/,
│   │   wallet/, ledger/, payments/, gifts/, notifications/,
│   │   moderation/, administration/, analytics/    # (stubs — future sprints)
├── requirements.txt            # Runtime dependencies
├── requirements-dev.txt        # + lint/format/audit tooling (ruff, black, pip-audit)
├── Dockerfile                  # Multi-stage production image (reference; see note below)
├── docker-compose.yml          # db + redis + backend orchestration (reference; see note below)
├── pyproject.toml              # black + ruff configuration
└── .github/workflows/ci.yml    # Backend CI pipeline
```

## Prerequisites (native/local development)

This sandbox/dev environment does **not** run Docker, so local development
runs PostgreSQL and Redis as native processes rather than containers. In a
normal developer machine or CI runner, Docker Compose (see below) can be used
instead.

- Python 3.13
- PostgreSQL 17
- Redis 8

## Local Setup (native, no Docker)

```bash
# 1. Create and activate a virtualenv
cd backend
python3 -m venv venv
source venv/bin/activate

# 2. Install dependencies
pip install -r requirements-dev.txt   # includes runtime + lint/format/audit tools
# (use `pip install -r requirements.txt` alone for a production-only install)

# 3. Configure environment variables
cp .env.example .env
# edit .env with local DB/Redis credentials — see "Environment Variables" below

# 4. Start PostgreSQL and Redis (sandbox-specific; use your OS's normal
#    service manager on a real machine, e.g. `systemctl start postgresql redis`)
sudo pg_ctlcluster 17 main start
sudo redis-server --daemonize yes

# 5. Create the database (first time only)
sudo -u postgres psql -c "CREATE USER sankofa_admin WITH PASSWORD 'sankofa_dev_pass_2025';"
sudo -u postgres psql -c "CREATE DATABASE sankofa_db OWNER sankofa_admin;"

# 6. Run migrations
python manage.py migrate

# 7. Seed baseline country/currency/feature-flag data (Sierra Leone)
python manage.py seed_countries

# 8. Create a superuser (optional, for /admin/)
python manage.py createsuperuser

# 9. Run the development server
python manage.py runserver 0.0.0.0:8000
```

The API is now available at `http://localhost:8000/api/v1/`.

## Local Setup (Docker Compose — reference)

A `Dockerfile` and `docker-compose.yml` are included as forward-looking,
production-shaped reference configuration (multi-stage build, non-root user,
healthchecks). **They have not been executed in this sandbox, which has no
Docker daemon available** — they are provided for use on a developer machine,
staging server, or CI runner that does have Docker installed, and will be
exercised for real starting with the deployment sprint. See
`/docs/dev-environments.md` and `/docs/deployment.md` for details.

```bash
cp .env.example .env   # edit as needed
docker compose up --build
```

## Environment Variables

All secrets and environment-specific values are read via `django-environ`
from `.env` (never committed — see `.gitignore`). `.env.example` documents
every variable with placeholder values. Key variables:

| Variable | Purpose |
|---|---|
| `DJANGO_SECRET_KEY` | Django cryptographic signing key |
| `DJANGO_SETTINGS_MODULE` | `config.settings.dev` or `config.settings.prod` |
| `DJANGO_DEBUG` | `True`/`False` |
| `DATABASE_URL` | e.g. `postgres://user:pass@host:5432/dbname` |
| `REDIS_URL` | e.g. `redis://localhost:6379/0` |
| `CORS_ALLOWED_ORIGINS` | Comma-separated allowed origins (prod only) |
| `OTP_PROVIDER` | OTP delivery adapter (Sprint 2). `console` (default) logs the code to the server log instead of sending real SMS/email — no SMS gateway contracted yet. |

## API

- Versioned under `/api/v1/`.
- Health check: `GET /api/v1/health/` → `{"status", "database", "cache", "service"}`.
- Country config (read-only): `GET /api/v1/countries/`.
- Errors follow a consistent JSON envelope: `{"detail": "...", "code": "..."}`
  (see `apps/core/exceptions.py` and `config/error_views.py`).
- Every response includes an `X-Request-ID` header (see
  `apps/core/middleware.py`) for log correlation; pass your own via the
  request's `X-Request-ID` header and it will be echoed back.

Full API module breakdown: `/docs/api.md`.

## Testing

```bash
source venv/bin/activate
python manage.py test --verbosity=2
```

## Linting & Formatting

```bash
ruff check .          # lint
ruff check . --fix    # auto-fix safe issues
black --check .       # verify formatting
black .               # apply formatting
```

Both are enforced in CI (`.github/workflows/ci.yml`).

## CI

`.github/workflows/ci.yml` runs on every push/PR to `main`:
lint (ruff) → format check (black) → `manage.py check` → migrations
drift check → tests → dependency audit (non-blocking). Spins up ephemeral
PostgreSQL 17 and Redis 8 service containers.

## Useful Management Commands

```bash
python manage.py migrate               # apply migrations
python manage.py makemigrations        # generate new migrations
python manage.py seed_countries        # seed Sierra Leone country/currency/provider/feature-flag data
python manage.py seed_roles            # seed staff Django Groups (Moderator, Finance Officer, Platform Administrator)
python manage.py createsuperuser       # create an admin user
python manage.py check                 # system checks
```

## Further Documentation

Product/architecture/process documentation lives in `/docs` at the project
root (sibling of `backend/`), including: `architecture.md`, `database.md`,
`api.md`, `security.md`, `testing.md`, `ci-cd.md`, `git-strategy.md`,
`deployment.md`, `dev-environments.md`, `roadmap.md`, `decisions.md`,
`risks.md`, `legal-compliance.md`, `product-backlog.md`, `user-roles.md`.