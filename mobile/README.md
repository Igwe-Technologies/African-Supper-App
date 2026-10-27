# Mobile client — early integration build

Flutter source for Android/iOS. This is a first integration client, not a finished store release. It supports password sign-in, SMS registration, text chat via polling, private post creation, marketplace browsing, groups, invitations, private inboxes and privacy controls. Tokens stay in memory; users sign in again after the process exits. No advertising/tracking SDK or automatic contact upload is included.

With Flutter installed:

```sh
cd mobile
flutter create --platforms=android,ios --project-name=sankofa_connect .
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=https://YOUR-SERVER/api/v1/
```

Add Android Internet permission in the generated main manifest before a release build. Use your registered bundle/application IDs and signing configuration. HTTPS is required outside debug localhost/emulator builds. Do not disable certificate validation. For Android emulator development, use `http://10.0.2.2:8000/api/v1/` and an explicitly debug-only cleartext network policy.

Still required before release: native platform/signing setup, Flutter SDK validation, complete pagination and offline synchronization, call media transport, attachment UI, payment-provider UI, device push delivery, accessibility/device QA and full account-data workflows in the UI. Live calls/payments are deliberately not simulated.
