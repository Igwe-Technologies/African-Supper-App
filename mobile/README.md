# Echo frontend

**Connecting Beyond Our Imaginary Boundaries.**

Flutter 3.24.5 / Dart 3.5 client for the Django API. The generic placeholder list has been replaced with feature-specific screens. No demo accounts, fabricated balances or mock production data are included.

## Connected screens

- Phone/email password and OTP login, SMS registration, password reset and reactivation.
- Conversations, direct chat, WebSocket updates/typing with polling fallback, earlier-message pagination, replies, edits, forwarding, reactions, read receipts and deletion. File-picker attachments and authenticated image preview / explicit export of other file types.
- Echoes support writing, pictures and video in the same publication. ReEchoes reference the original and preserve audience rules. Picture galleries, creator-authorized watermarked exports and Echo Cards are connected to the backend. Status updates expire after 24 hours.
- Text/area search and nearest-first results from optional approximate public trading coordinates. Listings, draft/published visibility, stock/price/currency editing, order requests, seller acceptance, buyer receipt confirmation and cancellation. Order submission keeps its idempotency key on retries. No checkout payment is claimed.
- Business profiles, group creation/rename/delete, invitations, membership management and text group messages.
- Date/time reminder editor, reminder management, notification inbox and read state. Reminders use UTC over the API and local time on screen. Private chat/message/group/listing links, long-press actions, quick times, completion and rescheduling are supported. Android push registration and a server delivery queue are implemented but disabled until Firebase and the server jobs are configured; see [phone testing](../docs/reminders-and-phone-testing.md).
- Profile details, usernames, avatar upload/removal, country selection, contact search/add/rename/remove, opt-in saved-phone matching during account setup or later from New chat, privacy controls, blocking and session revocation. Phone matching sends normalized numbers for a one-time match; the address book and contact names are not stored. People appear only when their phone-discovery and message privacy settings allow it.
- Email verification, password change, deactivation, OTP-verified account deletion and paginated export of the backend's supported data resources.
- Wallet balances/history, capability-gated internal transfers and gift catalogue. Transfers remain disabled by default. Deposits, withdrawals, gift sending and live call media remain unavailable.
- Own reports, call invitation history, and permission-gated staff moderation / aggregate analytics.

## Configure and run

```sh
cd mobile
flutter pub get
flutter create --platforms=android,ios,web --org=org.sankofa --project-name=sankofa_connect .
# From the repository root, with Pillow installed, apply each generated platform:
# python tools/android_brand.py --platform android
# python tools/android_brand.py --platform ios
# python tools/android_brand.py --platform web
flutter analyze --no-fatal-infos
flutter test
flutter run --dart-define=API_BASE_URL=https://YOUR-SERVER/api/v1/
```

`API_BASE_URL` must include the API prefix and use HTTPS in release builds. There is deliberately no hard-coded live URL. The owner chose to configure it later. Debug localhost, 127.0.0.1 and Android emulator 10.0.2.2 may use HTTP; enable cleartext only in the Android debug manifest if needed. WebSocket connections use the same server origin at `/ws/messaging/` and `/ws/notifications/`.

For web, host the compiled app on the same origin as the API, or configure the backend's exact CORS allowlist for the frontend origin. Do not enable wildcard authenticated CORS. Proxy `/api/v1/` to Django and `/ws/messaging/` to ASGI, with WebSocket upgrade headers. Remove or redact query strings from proxy/access logs because the existing socket protocol uses short-lived access tokens during its handshake.

```sh
flutter build web --release --pwa-strategy=none \
  --dart-define=API_BASE_URL=https://YOUR-SERVER/api/v1/
```

No offline service worker is enabled. Serve the web shell with `Cache-Control: no-store`; do not cache API/media responses. Configure TLS, the real app identifier and store signing before a release. Android needs `android.permission.INTERNET` in the main manifest; set `android:allowBackup="false"` and avoid broad storage/contact permissions. The OS file picker is used instead of scanning device storage or contacts.

## Privacy and verification

The app stores refresh credentials and a minimal account snapshot in platform
secure storage. Native devices can open locally saved chats while reconnecting.
Public Echoes are eligible for a bounded, 24-hour on-device feed cache. Restricted
Echoes and statuses require server access. External exports always check
authorization online. Local Echo Drafts and opened chat files use app-private
storage. Signing out clears this app's local account storage. Passwords are never
saved. Web builds do not persist media offline. Access tokens remain in memory.
Use the same API base URL across upgrades to preserve session storage scope.

CI runs Dart formatting, Flutter analysis, client/widget tests a release web compilation and an Android debug APK build. The downloadable CI artifacts have no server URL and are not deployments. The Android artifact is debug-signed for verification, not a store release. Backend contract tests cover privacy-masked identities, group member access and permission/capability flags. Native device behavior, file sharing, real OTP delivery, production WebSockets/proxies and accessibility still need staging/device verification. Native iOS signing and App Store/Play Store publication are not performed.

See [Echo deployment and acceptance checks](../docs/echo-release.md) for the production rollout.

## Language, birthdays and testing

Go to **You → Language** to use English, French or the phone language. The choice is stored per device. Core navigation, Community, chat controls and the new screens have French labels. Older screens and server error messages fall back to English.

Long-press a text message in direct or group chat to translate it locally with Google ML Kit. The first use downloads model files over Wi-Fi by default. The text itself stays on the device and the original remains visible. The native translation bridge is available on Android and iOS. For iOS, the generated native project needs the minimum target and architecture settings in the plugin setup guide. Physical devices are required to verify the first model download and actual translations.

**You → Birthday** stores only a month and day. Echo can greet the user in their private inbox. Group sharing is off by default. Enabling it shares the occasion with accepted members of current and future groups on the birthday, subject to blocks and group permissions. A group’s **Birthdays** menu offers templates that @mention the recipient. The birthday day uses Freetown time. February 29 birthdays use February 28 in non-leap years.

A birthday gift shows the coin tier and exact currency price before confirmation. The purchase is debited from the sender’s Echo Wallet, and the recipient, platform and creator pool receive the 70/20/10 split atomically. The client persists the request ID before charging and retains it when a response is lost.
