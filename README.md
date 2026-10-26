# Sankofa Connect — Backend

> An app where Africans can connect together ❤️

Django modular-monolith backend for **Sankofa Connect**, the African super-app
(messaging, calls, social feed, marketplace, business accounts, wallet/ledger,
virtual gifts, notifications, admin, analytics). This service is being built
incrementally, sprint by sprint, per `/docs/roadmap.md`.

> **Implementation status (through Sprint 4, as represented in source):** Sprint 1 establishes the project foundation; Sprint 2 implements authentication; Sprint 3 implements profiles and contacts; Sprint 4 implements 1:1 messaging, real-time WebSocket delivery, and configurable OTP delivery adapters. Other product domains (including groups, calls, social, marketplace, wallet, payments, gifts and notifications) remain planned/stubbed. Implementation does not imply production deployment or live provider credentials. Consult the actual routes and tests for supported behavior.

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
│   ├── authentication/         # Sprint 2 auth + Sprint 4 OTP provider adapters
│   ├── profiles/               # Sprint 3 profiles, privacy, blocking, presence
│   ├── contacts/               # Sprint 3 contact management
│   ├── messaging/              # Sprint 4 REST messaging + Channels consumer
│   ├── groups/, calls/, social/, stories/, marketplace/,
│   │   businesses/, orders/, wallet/, ledger/, payments/,
│   │   gifts/, notifications/, moderation/, administration/,
│   │   analytics/              # planned/stubbed domains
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
| `OTP_PROVIDER` | `console` (development default), `email` (SMTP only), `sms`/`twilio` (Twilio SMS only), or `production` (combined SMTP + Twilio); custom import paths are also supported. Real delivery requires credentials and provider configuration. Unconfigured adapters can log OTPs instead of delivering them: never treat that fallback as production-ready. |

## API

- Versioned under `/api/v1/`.
- Health check: `GET /api/v1/health/` → `{"status", "database", "cache", "service"}`.
- Country config (read-only): `GET /api/v1/countries/`.
- Errors follow a consistent JSON envelope: `{"detail": "...", "code": "..."}`
  (see `apps/core/exceptions.py` and `config/error_views.py`).
- Every response includes an `X-Request-ID` header (see
  `apps/core/middleware.py`) for log correlation; pass your own via the
  request's `X-Request-ID` header and it will be echoed back.

### Implemented Sprint 2–4 modules

- **Authentication (Sprint 2):** phone/email registration and verification, password and OTP login, password reset/change, account deactivation/reactivation, device/session management, JWT rotation/blacklisting, and scoped throttling. REST routes are mounted under `/api/v1/auth/`.
- **Profiles (Sprint 3):** own/public profile, username and availability lookup, avatar, presence, privacy settings, search, and blocking/unblocking under `/api/v1/profiles/`.
- **Contacts (Sprint 3):** list/create and contact detail operations under `/api/v1/contacts/`. Contact APIs do not themselves establish device-address-book permission or mobile-client sync.
- **Messaging (Sprint 4):** 1:1 conversations, message history and sending, attachment upload, read receipts, message edit/delete, replies, forwarding, reactions, and search under `/api/v1/messaging/`. Check serializers and permissions for request schemas and access rules; this is not a claim of group-chat support.
- **Real-time messaging (Sprint 4):** Django Channels + Redis channel layer and ASGI routing expose `/ws/messaging/`. The JWT access token is passed as a `token` query parameter. Authenticated clients can join/leave conversations, send text, report typing, and mark messages read; events include message, edit/delete, reaction, status, presence, and typing updates. Attachments use REST rather than WebSocket frames. Use WSS in production and protect tokens from URL/access logs. The existing Gunicorn WSGI Docker command alone does **not** serve WebSockets; an ASGI-capable deployment is required.
- **OTP delivery (Sprint 4):** provider adapters exist for console logging, SMTP email, Twilio SMS, and combined production routing. Selecting a provider is not evidence that external delivery is configured or verified. Missing Twilio credentials trigger log-only fallback; never use log-only OTP delivery in production.

### Known limitations and documentation follow-up

- Calls, group chats, social feed, marketplace, wallet/ledger, payments, gifts, and other future modules must not be presented as completed.
- Verify external SMS/email credentials, deliverability, and the production ASGI/WebSocket topology before deployment. Docker Compose remains a reference configuration not verified in the original sandbox.
- Review older architecture, API, security, roadmap, deployment, and external-services documents for stale Sprint 1–2 or stub-only statements; this README does not assert those files have been reconciled.
- Add/verify complete REST request/response examples, WebSocket event schemas, upload limits/storage policies, contact-sync privacy behavior, production token-handling guidance, and end-to-end deployment/test evidence.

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