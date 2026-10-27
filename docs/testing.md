# Verification

The test configuration uses SQLite and in-memory cache/Channels unless `DATABASE_URL` is supplied. It does not contact SMS, SMTP or payment services. Set `DJANGO_SETTINGS_MODULE=config.settings.test`.

The suite covers prior authentication/profile/contact/message behavior plus session revocation, invalid UUIDs, private file access, deleted attachments, presence masking, opaque usernames, private feed audiences, ownership, invitation acceptance, order idempotency/stock restoration, reminder deduplication, account deletion, staff boundaries and wallet validation/idempotency.

These tests do not replace PostgreSQL race tests, Redis fan-out tests, Docker deployment checks, provider sandbox tests or native device testing. The backend workflow uses PostgreSQL 17. Run all staging checks before enabling any financial capability. Flutter has a startup widget test but needs an installed SDK to execute.
