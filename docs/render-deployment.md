# Sankofa Connect on Render

The root `render.yaml` defines the initial deployment in **Archibald's workspace** (`tea-dbithq7b9u1s73cfkh20`). Source: `VNACI/African-Supper-App`, branch `feat/connected-frontend`. Both frontend and Django remain in this repository. This Blueprint deploys the backend; build the Flutter app with its live API URL after health verification.

## Apply the Blueprint

1. Open https://dashboard.render.com/blueprint/new?repo=https://github.com/VNACI/African-Supper-App in Archibald's workspace.
2. Authorize Render's GitHub access to the private repository if prompted.
3. Select **feat/connected-frontend**, with Blueprint path **render.yaml**. The default `main` branch does not yet contain this work.
4. Review the resources and displayed charges, then Apply/Create Blueprint. The API, persistent uploads, non-expiring Postgres plan, and cron job are paid resources. Redis uses the free cache plan. No resources are created merely by committing this file.
5. Wait for the API deployment to become Live. Verify `/api/v1/health/` returns HTTP 200 with database/cache `ok`.
6. Confirm a scheduled reminder run succeeds. On first provisioning the scheduler may run before the API's database migrations finish; its migration check safely fails until the database is ready.

Resources share Frankfurt for private connectivity. Postgres and Redis deny all external connections. There is no automatic account/admin creation, sample account or seeded chat data. Only country configuration and permission roles are seeded. OTP, push and transfers stay disabled.

## Runtime and secrets

Render's native Python runtime uses `.python-version` (`3.13`, latest corresponding patch). The build installs `requirements-render.txt` and collects static files. Pre-deploy applies migrations and seeds reference data. `tools/render-start.sh` checks the persistent media directory then starts Daphne on Render's assigned port. WhiteNoise serves only collected static assets; private media continues through authenticated Django download views.

The shared environment group generates `SANKOFA_SECRET_SEED`. `config.settings.render` derives the same stable Django signing key for the API and cron job. Do not regenerate the seed during routine deploys; doing so invalidates sessions and changes cryptographic keys. No secret values are committed. The Render hostname is added to allowed hosts and CSRF origins; wildcard host/CORS access stays disabled. Custom domains require explicit configuration later.

The one-GB upload disk persists across deploys. A disk-bound web service has deploy interruptions and is limited to a single instance. Monitor capacity; increase storage before it fills. Free Redis is a small non-persistent cache: chats/accounts/reminders remain in Postgres, but cache/presence/rate-limit state can reset on restart. Upgrade Redis before significant public traffic.

Auto-deploy is off for this first rollout so edits to the working branch do not silently redeploy the public service. After the reviewed branches are merged, deliberately change both service branch fields and the Blueprint's source branch to the intended release branch. Deploy only reviewed, tested commits.

## Verification and remaining setup

Local checks: current Render JSON Schema validation, production-settings startup, static asset collection, and regression tests. Render CLI validation was attempted but requires a separate CLI login; the connected MCP session does not authenticate the local CLI. Render's Blueprint page must finish platform validation before creation.

After provisioning, verify email signup/login, a two-user chat and authenticated file upload/download, shared-reminder acceptance and delivery, family permissions, and persistence across a restart. Do not publish a working-phone download until `API_BASE_URL` points at the verified service. No live endpoint is claimed by this document.

Live push still needs Firebase credentials/client configuration and its delivery worker. For account deletion/retention, schedule `process_deletions` and `purge_expired` from a runtime with access to the same media disk; a separate Render cron cannot mount the API's disk. These maintenance commands must be reviewed and configured before broad public launch. Email-only password recovery remains unavailable until a verified recovery channel is implemented.
