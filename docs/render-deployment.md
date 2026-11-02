# Free Sankofa Connect testing: Render + Neon

This configuration is for testing, not a production launch. The user has requested no paid hosting. The root `render.yaml` now contains only a **free Render web service** and **free Key Value cache**. It creates no paid database, upload disk, worker or cron job. Do not apply the earlier paid configuration.

## Live test deployment — November 2, 2026

Created directly through the connected Render and Neon tools with the user's explicit permission to store database credentials and the Django signing seed in Render's environment settings. No credentials are committed here.

- Render workspace: Archibald's workspace (`tea-dbithq7b9u1s73cfkh20`).
- Free API service: `srv-dbjvatqjnfac73955ps0` — https://sankofa-connect-api.onrender.com
- Successful deploy: `dep-dbjvau2jnfac73955qog`, application commit `259334aac96a49a26e229098380312d3100a4cb3`.
- Free Redis cache: `red-dbjv9t8u01pc738jriig`, Frankfurt, external IP allow list empty.
- Neon project: `young-cloud-12284776` (`sankofa-connect-test`), PostgreSQL 17, AWS Frankfurt, in Archibald's Free organization.

The public `/api/v1/health/` returned HTTP 200 with database and cache healthy. The GitHub Deployment smoke check independently confirmed health and HTTP 401 on unauthenticated `/api/v1/auth/me/`. This verifies readiness and the authentication boundary, not every feature or physical phone behaviour.

These resources are managed directly, **not by an applied Blueprint**. `render.yaml` is a reference for recreating the free setup. Do not apply it blindly over this deployment or create duplicate services. Preserve the existing environment values when making changes. Auto-deploy is off; source changes require an explicit deploy after review.

The service uses native Python 3.13, installs `requirements-render.txt`, and collects static assets. Startup applies migrations and seeds country/role reference data before starting Daphne. No demo users, passwords or chats were seeded. PostgreSQL uses the Neon TLS connection string; Redis is internal. The shared secret seed must stay stable across deploys.

The Flutter CI builds now include `API_BASE_URL=https://sankofa-connect-api.onrender.com/api/v1/`. Download the `sankofa-android-debug-test` artifact from a successful Flutter run. Artifacts expire after seven days; old `unconfigured` artifacts still cannot connect. The API root is not a frontend webpage; use the health path to check backend readiness.

## Test limitations

- Free Render sleeps after inactivity; first access can be slow. This is not dependable always-on messaging infrastructure.
- **Uploads are blocked** until private persistent object storage is connected. Documents, voice notes, images and videos must not silently save to ephemeral disk. Multipart/binary uploads return `503 storage_unavailable`; the storage backend also refuses writes. Existing recording/attachment UI receives that explanatory error. Text messages and JSON API actions remain available.
- Reminder records and shared invitations remain usable. **Automatic background reminder delivery is not configured** because this setup has no paid cron/worker. Manual test delivery can run against the test database. Do not promise scheduled push alerts.
- Firebase push, SMS/email OTP and money transfers remain disabled.
- Free Redis is a small non-persistent cache; cache/presence/rate-limit state can reset. Durable account/chat/reminder records belong in Neon.
- Neon and Render have free usage quotas. Keep free plans and confirm billing/spend settings before use; no promise of unlimited capacity is made.
- Email-only password recovery and production retention/deletion scheduling still need completion before broad public launch.

Before inviting more testers, verify `/api/v1/health/`, signup/login, two-user text chat, groups, shared reminder invitations and family permissions. Phone microphone, uploads and live push have not been verified; upload and push features remain disabled for this free test deployment.

## Validation

The free Blueprint is checked against Render's published JSON Schema. Local tests verify production settings, missing-secret rejection, explicit upload refusal, and continued JSON requests. Full CLI platform validation requires separate CLI authentication; the connected Render plugin does not authenticate the local CLI. Render will also validate the Blueprint before creating resources.
