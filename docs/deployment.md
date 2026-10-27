# Deployment runbook

## Before staging

1. Provision PostgreSQL 17, Redis, a private persistent media volume and encrypted backups. Apply all migrations with an account permitted to change schema.
2. Configure a unique `DJANGO_SECRET_KEY` with at least 50 characters. Existing sessions must sign in again following the session-key migration.
3. Set `DJANGO_SETTINGS_MODULE=config.settings.prod`, explicit hosts/origins, `DATABASE_URL`, `REDIS_URL`, `OTP_PROVIDER=production`, Twilio credentials and a real SMTP backend/host. Use a secret manager. Never commit `.env`.
4. Start Daphne against `config.asgi:application`. Configure HTTPS/WSS and WebSocket proxying. `TRUST_PROXY_SSL_HEADER=True` is safe only when a trusted proxy strips client-provided forwarding headers.
5. Serve admin static assets separately after `collectstatic`; never serve private media publicly. S3 is not wired up: persistent private filesystem storage is currently implemented.
6. Keep `WALLET_TRANSFERS_ENABLED=False` until provider settlement, independent security review and reconciliation exist. Do not seed spendable balances in production.
7. Run `check --deploy`, migrations, tests and a staging smoke test for OTP, token expiry/revocation, uploads, blocking, socket delivery and deletions.

Production startup rejects missing critical signing/OTP settings. The container health probe uses HTTP; behind production TLS redirect configure an internal health probe appropriately or disable redirect only on a trusted private network behind a proxy that enforces HTTPS. Compose explicitly selects development settings and binds DB/Redis ports to loopback. Do not expose it directly to the Internet.

## Scheduled jobs

- Every minute: `python manage.py deliver_reminders` (private in-app notifications, **not device push**).
- Every few minutes: `python manage.py process_deletions`.
- Daily: `python manage.py purge_expired` and `python manage.py flushexpiredtokens`.

Run only one scheduler initially; deletion and reminder rows are locked to prevent duplicate processing. Monitor failures. Provide TLS proxy/access-log configuration that strips query strings on WebSocket requests. Query tokens must never reach analytics or error reports. Limit upload request sizes at the proxy as well as the application.

## Rollout

Back up before migrations. Deploy to staging and validate before production. Roll back application code only with a migration compatibility plan; do not drop populated financial tables. No automatic production deployment or merge is part of this change.
