# Reminders, nearby listings and Android testing

## Implemented in this change

- Long-press a chat, group or marketplace listing to create a private linked reminder.
- Long-press a message for a bottom-sheet action menu. Direct messages retain reply,
  forward, reactions and permitted edits/deletes; group messages offer copy and reminder.
- Visible message menus and the chat header alarm provide alternatives to long-press.
- Reminder quick times, local-time date picker, completion, rescheduling and deletion.
- Links resolve against current membership, ownership, blocks and message deletion.
  They open the conversation (not a guaranteed scroll to an old message) or listing.
  Message bodies are never copied into reminder records.
- Marketplace text search, optional trading-area filtering and nearest-first ordering
  using approximate public trading coordinates. No GPS permission or device tracking.
  Coordinates are optional and limited to two decimal places. Nearby search explicitly
  excludes unlocated listings. Distances are straight-line estimates, not road routes.
- Android notification opt-in/opt-out with Firebase configuration gating and generic
  notification content. Firebase SDK initialization occurs only after consent.
- A server-side push queue with bounded retry and session-revocation checks.

## Deployment requirements

Run migrations, then schedule BOTH commands every minute:

```
python manage.py deliver_reminders
python manage.py send_reminder_push
```

In-app delivery is available without Firebase. To enable Android push:

1. Install `requirements-push.txt` on the worker.
2. Set `GOOGLE_APPLICATION_CREDENTIALS` to a server-only service-account credential
   file with permission to send FCM messages. Never commit the file or put it in Flutter.
3. Enable the project's FCM HTTP v1 service and set `REMINDER_PUSH_ENABLED=true`.
4. Build Android with `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_SENDER_ID`,
   and `FIREBASE_PROJECT_ID` as dart-defines for the registered Android app.
5. The Android manifest must include INTERNET and POST_NOTIFICATIONS permissions,
   and `firebase_messaging_auto_init_enabled=false` plus
   `firebase_analytics_collection_enabled=false` metadata under application.
   The CI workflow adds the metadata; firebase_messaging merges its notification permission.
6. Sign in and explicitly enable phone alerts under Afri Remind. Test allowed/denied
   permissions, foreground/background, token rotation, logout and device revocation.

FCM receives only the device registration and a generic alert, never reminder titles,
message bodies or precise locations. Tapping an OS notification opens the app; open
Afri Remind after signing in. In-app reminder notifications also open Afri Remind.
The in-memory login session may require signing in again after process termination.
Push delivery is best effort, not an alarm guarantee. Failed sends retry up to five
attempts. A crash after provider acceptance but before recording success can resend;
Android collapse/tag values reduce duplicate visible alerts. Pending alerts are
cancelled on reschedule, completion or deletion. Already delivered OS alerts cannot
be recalled. Purge old successful/exhausted queue rows according to retention policy.
Revocation prevents future worker sends; a send already accepted by FCM can arrive.
This change has no iOS/web push implementation and has not been tested against a
real Firebase project or a physical phone.

## Test APK

GitHub Actions → Flutter → Artifacts → `sankofa-android-debug-unconfigured`.
Download the ZIP while signed into GitHub with repository access, extract
`app-debug.apk`, and install on Android after allowing installs from that source.
This is a debug build for private testing, not a store release.

The default CI artifact intentionally contains no server URL or Firebase identifiers.
It can display sign-in but cannot authenticate or test backend operations. Build with
`--dart-define=API_BASE_URL=https://YOUR_SERVER/api/v1/` after deploying the Django
backend from this same repository. A second backend repository is not needed.

## Deferred expansion

Video publishing enhancements and creator payouts remain outside the active UI scope.
Preserve the agreed intended split: receiver 70%, Sankofa 20%, creator pool 10%.
The pool is shared equally PER QUALIFYING VIDEO, not per creator, with quality and
anti-fraud qualification rather than likes alone. Reward period, thresholds and the
fee/refund calculation basis must be specified before a settlement implementation.
No creator earnings, fake balances or automatic payouts are enabled by this change.
