# Free Sankofa Connect testing: Render + Neon

This configuration is for testing, not a production launch. The user has requested no paid hosting. The root `render.yaml` now contains only a **free Render web service** and **free Key Value cache**. It creates no paid database, upload disk, worker or cron job. Do not apply the earlier paid configuration.

## Required connections

Render is connected to the confirmed Archibald's workspace (`tea-dbithq7b9u1s73cfkh20`). Neon still needs to be connected to provision its free PostgreSQL project. Keep Neon on its Free plan; do not enable paid upgrades. Connection credentials must pass through the connected provider or Render's protected environment fields, never chat or source control.

`DATABASE_URL` is a required secret from Neon, using the provider's recommended TLS connection string. The Blueprint prompts for it because it is an external database. There is no insecure SQLite fallback in this configuration. Render's generated secret seed stays in its environment group.

## Apply after Neon is ready

Open https://dashboard.render.com/blueprint/new?repo=https://github.com/VNACI/African-Supper-App in Archibald's workspace. Choose **feat/connected-frontend**, Blueprint path **render.yaml**, and verify both compute plans say **Free**. Authorize private GitHub repository access if prompted. No paid resource should appear.

The API uses native Python 3.13, installs `requirements-render.txt`, and collects static assets. Free Render does not support a pre-deploy command, so startup applies migrations and seeds country/role reference data before starting Daphne. No test users, passwords or chats are seeded. Redis accepts internal connections only; Neon is external and must use TLS.

Disable Blueprint **Auto Sync** in its settings if changes should require manual review. Service auto-deploy is off, but Blueprint configuration changes can otherwise still sync. After merging the reviewed work, deliberately select the release branch for the Blueprint and service.

## Test limitations

- Free Render sleeps after inactivity; first access can be slow. This is not dependable always-on messaging infrastructure.
- **Uploads are blocked** until private persistent object storage is connected. Documents, voice notes, images and videos must not silently save to ephemeral disk. Multipart/binary uploads return `503 storage_unavailable`; the storage backend also refuses writes. Existing recording/attachment UI receives that explanatory error. Text messages and JSON API actions remain available.
- Reminder records and shared invitations remain usable. **Automatic background reminder delivery is not configured** because this setup has no paid cron/worker. Manual test delivery can run against the test database. Do not promise scheduled push alerts.
- Firebase push, SMS/email OTP and money transfers remain disabled.
- Free Redis is a small non-persistent cache; cache/presence/rate-limit state can reset. Durable account/chat/reminder records belong in Neon.
- Neon and Render have free usage quotas. Keep free plans and confirm billing/spend settings before use; no promise of unlimited capacity is made.
- Email-only password recovery and production retention/deletion scheduling still need completion before broad public launch.

After the API becomes Live, verify `/api/v1/health/`, signup/login, two-user text chat, groups, shared reminder invitations and family permissions. Then build the Flutter APK with its verified `API_BASE_URL`. Until then, no live service or functional phone login is claimed.

## Validation

The free Blueprint is checked against Render's published JSON Schema. Local tests verify production settings, missing-secret rejection, explicit upload refusal, and continued JSON requests. Full CLI platform validation requires separate CLI authentication; the connected Render plugin does not authenticate the local CLI. Render will also validate the Blueprint before creating resources.
