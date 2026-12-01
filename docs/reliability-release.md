# Reliability release status and device acceptance

These changes require deployment of both the Django API and the updated client.
They are under review; do not describe source changes as installed on users' phones.

## Implemented in this branch

- A refresh request saves a random retry ID with its refresh credential before sending.
  The server can recover the latest replacement for the exact prior signed token and
  retry ID. Both are hashed in the receipt. Expired credentials, revoked/inactive
  sessions, wrong retry IDs and older rotations remain rejected. Receipts hold one
  generation per device and do not extend the original credential's validity.
- Long direct/group conversations continue polling. Refresh preserves loaded history
  by fetching through the previous oldest visible message. This correctness-first
  fallback can consume more bandwidth in long chats; incremental server cursors are
  a follow-up optimization. Conversation previews poll only while visible.
- Verified-email recovery uses expiring single-use codes, attempts/rate limits and
  session revocation. Unknown/unverified account requests share a generic response.
  EMAIL_OTP_ENABLED must remain false until a real SMTP provider is configured and
  delivery tested. Unverified linked email cannot be used for recovery.
- Sellers can submit one pending appeal and read only their own case history.
  Authorized staff review via Django admin, with a mandatory reason and audit fields.
  Staff cannot approve their own appeal. Approval restores posting without republishing
  prior listings or removing historical ratings. Enforcement starts a new purchase-rating
  window after approval, using the same 3-buyer / 2-star threshold. New low ratings
  can restrict the account again.

## Release status updated November 17, 2026

- The execution workspace is available again. All 288 Django tests passed locally;
  lint, formatting and migration consistency checks passed after correcting staff
  fixtures to supply the required phone identity.
- A persistent RSA-3072 Android signing key and its password are stored as encrypted
  GitHub Actions secrets. The private key is not committed to Git.
- android-release.yml builds a release APK on the reliability branch, runs Flutter
  analysis/tests, verifies the APK certificate against the configured key, checks
  packaged branding, and attaches the APK, checksum and signature report to a draft
  GitHub release. This uses release assets rather than the exhausted Actions artifact
  quota. A successful run and actual download must still be verified.
- The release versionCode starts at 101 and increases with the release workflow run
  number. Keep this counter monotonic if moving or replacing the release workflow.
- Firebase and SMTP remain unconfigured. Backend deployment and physical-device
  acceptance remain separate from signing/build success.
- Reminder commands already exist: python manage.py deliver_reminders followed by
  python manage.py send_reminder_push. They need a dependable scheduler and Firebase
  credentials. Running a loop in a sleeping free web service does not provide
  reliable background reminders. No paid scheduler has been provisioned.

## Secure setup needed

Keep the Android keystore and its recovery backup outside Git. Store signing material
in protected CI secrets, restrict who may run release jobs, and compare the packaged
certificate fingerprint against the retained release certificate. Increase versionCode
for each release. Test an update over the preceding release without uninstalling.
Switching from a differently signed debug APK may require removing that test installation;
do not claim it is a seamless upgrade.

Configure a Firebase Android app matching the package ID, client configuration,
server service-account credentials and notification permission flow. Keep service-account
credentials server-side. Confirm opt-out, logout, revocation and generic lock-screen
payloads before enabling push.

Configure SMTP and a sender identity in Render, then enable email OTP only after actual
test delivery. Never put SMTP passwords in the Flutter app. Verify a recovery email
on the account before testing forgotten-password recovery.

## Two-phone acceptance matrix

Status of every row below is NOT RUN. Record the build version, certificate fingerprint,
phone model/Android version, time, result and reproducible steps. Use dedicated test
accounts and synthetic messages/files; redact tokens and personal details.

| Scenario | Expected result |
| --- | --- |
| Sign in, force-close, reopen, reboot both phones | Restores each account without mixing identities |
| Lose the response after a successful refresh, then reopen | Recovers using the same saved retry ID |
| Logout or revoke a device during refresh | Remains signed out and cannot recover the revoked session |
| Weak network, airplane mode and reconnect | Clear retry state; no silent message loss or duplication |
| Load 100+ messages, then send more from the second phone | New direct/group messages arrive and loaded history stays available |
| Leave the conversation list open | Preview and unread count update |
| Send photo, document and 60-second voice note | Recipient can view/play; unrelated account is denied |
| Create shared reminder, lock phone and close app | Scheduled alert arrives only after scheduler/push setup; target remains private |
| Opt out of push or log out | No further account alerts to that installation |
| Reset password using verified email | New password works; old device sessions fail; code cannot be reused |
| Submit appeal, review as staff, approve/reject | Private reason/status; approval permits posting; drafts remain unpublished |
| Install signed update over previous signed release | Updates successfully with account session retained |

Automated tests and build checks do not count as real-phone results.
