# Echo

**Connecting Beyond Our Imaginary Boundaries.**

Flutter client and privacy-focused Django API with PostgreSQL.

The production Flutter client lives in `mobile/`. The independent `flutter-app` branch is preserved in `archive/flutter-app/`. The earlier written-sharing screenshot workflow and its matching test are in `archive/verify-echo-polish-preview/`. The current screenshot workflow uses `mobile/preview/`.

## Development

Python 3.13 is the deployment/CI target. PostgreSQL 17 and Redis support the deployment. The self-contained test configuration also runs on Python 3.12 with SQLite and in-memory Channels/cache.

```sh
python -m venv .venv
. .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env
# Edit database, Redis and development settings before starting.
python manage.py migrate
python manage.py seed_countries
python manage.py seed_roles
python manage.py runserver
```

Alternatively, `docker compose up --build` starts PostgreSQL, Redis and Daphne. This is a **local development** stack, not a public production deployment. Private uploads are stored in a persistent volume and downloaded through authenticated endpoints. Never expose that volume through an unauthenticated web-server route.

## Checks

```sh
DJANGO_SETTINGS_MODULE=config.settings.test python manage.py test
DJANGO_SETTINGS_MODULE=config.settings.test python manage.py makemigrations --check --dry-run
ruff check .
black --check .
```

The backend workflow runs checks against PostgreSQL. The Flutter client has separate setup and validation instructions in [mobile/README.md](mobile/README.md). Its native platform projects and signing must be generated/configured with Flutter before use.

## Implemented backend capabilities

- Phone/email authentication, OTP delivery adapters, session-bound JWTs, immediate device revocation and password-reset revocation.
- Profiles, opt-in phone matching, contacts, privacy controls, blocking and authenticated media downloads.
- Direct text/media messages, reactions, history/search, forwarding and live Channels delivery; per-recipient serialization.
- Private-by-default Echoes, mixed-media publishing, ReEchoes, audience-controlled exports, picture galleries, and expiring statuses.
- Private groups, invitations requiring acceptance, removal/leave and paginated text history.
- Draft business profiles/listings, published catalogues and idempotent stock-reserving orders with restricted transitions.
- In-app reminders/inboxes, reports, permission-gated moderation and aggregate admin metrics.
- Call invitation/accept/decline/end metadata. **This is not audio/video transport.**
- Same-currency internal wallet transfers with locking, ownership, verification, market flags, limits and idempotency. **Disabled by default. No public balance-credit endpoint or live settlement.**
- Paginated own-data export, verified deletion requests and retention commands.

## Deployment and privacy

The confirmed product roadmap, including Afri Remind, Family Center and the **70/20/10** creator allocation, is preserved in [Product Master Plan](docs/product-master-plan.md). Gift sending remains unavailable until this split and its settlement rules are implemented.

Read [deployment](docs/deployment.md), [security](docs/security.md), [API overview](docs/api.md), and [remaining work](docs/remaining-work.md) before use. No claim of end-to-end encryption, audited financial compliance, or production readiness is made.

## Connected frontend

See [mobile/README.md](mobile/README.md) for the Flutter client and [frontend coverage](docs/frontend-coverage.md) for supported screens and integration boundaries. Set `API_BASE_URL` when building for your server.

See [Echo deployment and acceptance checks](docs/echo-release.md) for rollout and upgrade verification.

### Echo redesigned client

The [Echo redesign and release verification guide](docs/echo-redesign.md) maps the existing screens, new design system, navigation, local preferences, API compatibility, and before/after verification. It includes test and build steps and the remaining physical-device checks.

The [compact interface and release guide](docs/echo-compact-release.md) covers the follow-up across Community, Chats, Groups and You, with responsive checks and the Android publication process.

The [balanced interface and offline media guide](docs/echo-balanced-offline.md) describes spacing, local drafts, encrypted downloads, and the signed Android upgrade checks.
