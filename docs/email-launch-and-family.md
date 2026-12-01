# Email launch, shared reminders, voice and family safety

The launch client uses an email address (including Gmail) and a strong password. It does not require SMS or email OTP and does not implement Google OAuth. Email ownership remains unverified; never use the supplied address as proof of identity or a trusted recovery destination. Password reset for email-only accounts is not yet available. Authenticated password changes and password-confirmed deletion are supported.

## Launch configuration

Set `PHONE_OTP_ENABLED=False` and `EMAIL_OTP_ENABLED=False` in production. Paid Twilio and SMTP credentials are not required while these flags are false. OTP request and verification endpoints reject disabled channels. Future phone delivery uses the existing provider adapter, with `OTP_PROVIDER=production` and configured Twilio credentials before enabling `PHONE_OTP_ENABLED`. The client keeps phone authentication hidden unless built with `ENABLE_PHONE_AUTH=true`. Email OTP verification also has its own client flag, `ENABLE_EMAIL_OTP=true`.

Deploy all migrations, including nullable phone numbers and the new shared-reminder/family models:

```sh
python manage.py migrate --noinput
python manage.py collectstatic --noinput
```

## Django hosting handoff

The backend remains Django/ASGI in this repository. No production deployment or public backend URL is confirmed. Render was found as a compatible hosting integration and must be connected to the owner's account before provisioning can proceed. The AppDeploy runtime available in this session does not host this Django application unchanged.

Use the existing Dockerfile for the web service, PostgreSQL for the database, Redis for Channels/cache, and persistent private storage mounted at `/app/media`. The image listens on port 8000 unless the host supplies `PORT`. Set `DJANGO_SETTINGS_MODULE=config.settings.prod`, a unique `DJANGO_SECRET_KEY` of at least 50 characters, `DJANGO_ALLOWED_HOSTS` to the assigned hostname, `DATABASE_URL`, and `REDIS_URL` using the host's secret configuration. Keep HTTPS redirection enabled; enable `TRUST_PROXY_SSL_HEADER` only behind a proxy that strips untrusted forwarded headers. Configure readiness probes at `/api/v1/health/`. Only this non-user-data endpoint is exempt from HTTPS redirection so container-local HTTP probes work; all other requests retain HTTPS enforcement. The container probe uses the configured port and an allowed Host header.

Run migrations before accepting traffic. Do not publicly mount the media directory: attachment downloads must pass the authenticated Django permission checks. Verify volume ownership for the image's UID 1000 and backups before allowing uploads. Use the host's protected configuration fields for secrets, never source files or chat messages.

Schedule `python manage.py deliver_reminders` once per minute against the same production database. This creates in-app notifications even while push is disabled. Live push additionally requires Firebase project configuration, the optional `requirements-push.txt` dependencies, `REMINDER_PUSH_ENABLED=True`, and a scheduled `python manage.py send_reminder_push`. Both jobs are designed for repeated invocation. Keep push disabled until its credentials, device permission flow and delivery are tested.

After a live health check passes, build the phone client with `--dart-define=API_BASE_URL=https://YOUR_HOST/api/v1/`. Existing unconfigured CI APKs cannot connect to a backend. Firebase client defines are documented separately in the reminder/push rollout documentation. Rebuild the client after setting the URL; do not label an unconfigured APK as a working production app.

## Shared reminders

The chat/group reminder editor can invite current conversation members. The organizer gets a personal reminder immediately; each recipient must accept before a reminder is scheduled for them. Current group membership is checked again at acceptance. Pending group members are excluded. Creation supports up to 200 participants; later group joiners are not automatically enrolled. Participants manage their own reminder; only the organizer can cancel it for everyone. Shared reminders are cancelled and recreated to change their shared schedule. The title is intentionally shared with invitees; original message contents are not copied.

## Chat and presence

Direct chats support authenticated document attachments and voice messages. Voice recording is explicit, limited to 60 seconds, held in memory, previewable before sending and discarded when leaving the recorder. Android builds request microphone permission at recording time; browser recording needs a secure context. Native iOS recording still requires platform generation and its microphone usage declaration before an iOS build can be offered. Group attachments/voice are not included in this increment. Emoji insertion works in both text composers.

Foreground clients send presence heartbeats. Displayed online status expires after two minutes without a heartbeat and still respects the profile's privacy settings. Backgrounding sends an offline update when connectivity permits; network interruptions may delay this until expiry.

## Family safety boundaries

Family invitations are addressed to a username and have no effect until accepted by that account. Guardians may then restrict messages/calls to the child's saved contacts, disable group access, or prevent purchases/transfers. Both REST messaging and WebSocket sends use the communication permission checks. Only the accepted guardian may change controls. Either account can end the link. No guardian endpoint exposes private message contents.

This is a voluntary in-app safety link, not verified legal guardianship, age assurance, device control or a tamper-proof child lock. The child can manage their own saved contacts and unlink. Paid transfers/gifts remain disabled behind their existing rollout gates; family permission does not enable settlement.
