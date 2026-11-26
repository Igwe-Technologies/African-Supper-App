# Echo redesign and release verification

The redesign builds on build 113 (3403868cf09d23304f563f9688b978e6c74f0909 on the connected frontend stack). Runtime connections stay on the current Django API and WebSocket channels. The design retains Echo’s terracotta, green, gold and ivory identity and the original mark, and adds a coordinated dark palette.

## Screen-by-screen audit and implementation plan

| Screen or route | Existing behavior and audit | Redesign plan |
| --- | --- | --- |
| Startup, sign-in, signup, code sign-in, reset, profile setup | Session retry preserves device state and signup idempotency. Startup uses a generic spinner. Authentication has a deep column of secondary actions and no resend countdown. Some OTP paths are deployment-gated. | Add a bounded startup ripple, a skippable introduction, compact step-specific auth layouts, accessible errors, exact six-digit entry, autofill and resend cooldown. Keep the idempotency key stable through reconnects. |
| Top-level Chats, Community, Market, Groups, You | Mobile destination bar and tablet rail exist. Switching tabs discards child state and scroll. The bottom bar does not show the existing conversation unread count. | Keep each visited tab mounted, pause background conversation polling, preserve unread counts and support tab back behavior without intercepting nested routes or deep links. |
| Shared forms, sheets, lists and dialogs | Frame and PageList are reused. Many designs use fixed colors. PageList eagerly builds every loaded row and performs repeated list scans during pagination. | Use centralized tokens and theme roles, improve status components, use lazy item construction, stable item identity, inline retry, semantic loading and accessible sheets. |
| Community feed, following, statuses, individual Echo, comments | Existing audience restrictions, ReEcho attribution, public cache and backend-confirmed interactions. Feed uses padded cards and large margins. Save and filtered search require real persistence/visibility rules. | Bring media to the content edges, refine creator headers and action grouping, preserve public/private boundaries, add bookmarks and Echo search only with authorization checks and storage scope. |
| Echo and status composer, contact selection, drafts, video trim | Native drafts, video trim/filter/caption and backend upload already exist. Mixed media ordering has no control. Failed upload retains text but retries resend earlier media. | Prioritize text, reorganize editable previews, add reorder controls, describe upload phases and retry state, preserve drafts and use the existing publish identifier. |
| Picture gallery, vertical videos, authorized exports | Gallery supports multi-photo zoom; video uses one active controller and authenticated streaming. Available quality variants and caption tracks depend on backend support. | Refine page and playback controls, speed, export state and thumbnails. Surface source quality accurately and avoid promising transcoded streams or subtitle tracks absent from the API. |
| Echo Card export | Watermarked attribution, author, full original body and pagination exist. Only color and date are customizable. | Add font and template choices to the real renderer. Preview/download/share use the same render and never edit creator identity or copy. |
| Direct chat, group chat, recording, forwarding, attachments, local downloads | Uses existing REST and direct chat WebSocket events; group chats have polling. Failed sends retain the input, with no always-on offline queue. | Improve bubbles, reply previews, status labels, composer, and attachment/voice progress using existing data. Keep explicit resend and server-confirmed send state. |
| Person, own profile and editing, Find people, Contacts, community discovery | Avatars, description, authorization-aware profile data, follow actions and phone discovery exist. No existing cover media or verified badge contract. | Add hierarchy, relevant supported sections and share affordances, debounce text search, keep search history local and avoid retaining phone lookups. |
| Notifications and staff surfaces | Per-user inbox, action routing and polling exist. Kind coverage depends on server payload. Staff access already permission-scoped. | Add category filters using actual event kinds, relative time, and visible/unread marks. Keep actor/media display within the existing permission payload. |
| Settings, Privacy, Security, linked identity, devices, data, family, help | Controls are functional but top-level links are flat. Privacy descriptions are generic. | Group settings and clarify each control, provide a persisted appearance preference, clearly mark destructive actions, preserve saved privacy options and sign-out behavior. |
| Reminders, reminder editor, shared invitations, family, Market, groups, wallet/creator | Native date/time selection, listing, roles, wallet/ledger analytics and notices exist. Some calling, payout and reminder provider paths are gated. | Improve shared component styling, prioritize upcoming/completed reminders and keep existing financial and deploy gates authoritative. |
| Terms, privacy policy, archived content, web and native | Existing legal text and legacy share links are preserved. The test repository generates platform folders in CI. | Keep package/app identifiers and signing config. Provide text scaling, reduced motion, safe areas and build/test coverage. |

## Verification gates

Run target tests after each related change, then run the complete Flutter suite, Django checks, web compilation and Android CI. On physical devices verify upgrade/session retention, interruption during signup and uploads, two-phone chat, notification delivery, actual microphone permissions, video/zoom controls, and foreground/background behavior. Record measured cold-start/frame timings on representative low-end hardware when available.

## Navigation and shared components

- **Chats** is the root tab. Open a conversation or start a new one. The list shows the latest visible message time and unread counts. Direct conversations retain the existing socket subscription, history, search, and read status. Groups keep their existing server refresh behavior.
- **Community** opens Feed, Following, and Status. Create opens the existing Echo/Status chooser. On a compatible API, Search Echoes and Saved Echoes are available without opening another app.
- **Market** and **Groups** retain their respective tab destinations. Their nested listing, order, business, invitation, and membership flows continue to use the original API.
- **You** groups account security, privacy, appearance, storage, notifications, community and creator tools, and help. Public profile and profile content remain their own nested routes. The device stores autoplay and Data saver separately. Data saver defers video loading until Play and takes precedence over autoplay.
- **Reminders** and the **notification inbox** remain available from the top bar. Notification destinations use the server-authorized route, including links to listings. Saved links keep the existing Echo and group-invitation route handlers.
- Previously visited tabs remain mounted. Back from a secondary root tab goes to Chats. Back from a pushed screen follows the navigator stack.
- See `mobile/lib/design_system.dart` for themes, semantic roles, spacing, motion, and typography. `ui.dart` provides shared notices, lazy lists, routes, and forms. `experience.dart` persists device appearance and onboarding. Platform fonts keep typography available offline and preserve Unicode fallback.

## Build and deployment

1. Start from the connected frontend stack. Use the repository-pinned Flutter 3.24.5 and Dart, Python 3.13, PostgreSQL 17, and the existing WebSocket server. Run `flutter pub get` from `mobile`.
2. Run backend lint, migration drift and tests. Run `flutter analyze --no-fatal-infos`, `flutter test`, the web build and Android build from the same candidate.
3. In staging, take a rollback snapshot and run the two additive migrations before distributing the redesigned client. The new UI checks server features separately from staff permissions. Existing clients can remain on the migrated API.
4. Follow [the established native build and signing steps](echo-release.md). Pin the intended API origin, preserve the Android application ID, signing certificate and iOS bundle ID, and use a version code higher than 113 for distribution. No live payment, OTP, push, or provider setting is required to preview the UI.
5. Before promotion, verify a signed in-place upgrade with existing data, sample dark and light themes, weak-network interruptions, permissions, and moderation. Do not infer device performance from a passing web or Android compile.

## Comparisons and measurement

The **Echo redesign comparison** pull-request workflow captures actual Flutter sign-in, Chats, Community and You views at 390 × 844 on the baseline and redesign, using identical synthetic Django fixtures. It marks screenshots by before/after and publishes image bytes to the private GitHub job log.

The list performance fixture supplies 100 rows. Build 113 constructed all 100 tile widgets before passing them to ListView. The redesign initially constructed 11 rows in the Flutter widget test. This measures widget construction for the fixture. Startup latency, frame times, memory, battery, and weak-network throughput still need physical-device measurements.

The focused tests exercise attachment retries at the Flutter and Django layers. The Flutter test retains the picked bytes and caption after a connection error and retries with the same client ID. The Django test verifies a replay produces one message and one attachment. Widget tests also cover keeping unsaved Echo edits, marking a notification read during a list fetch, restoring appearance preferences, and onboarding at 160% text size.

The review candidate passed all 56 Flutter tests on Flutter 3.24.5 and all 327 Django tests locally on SQLite. The Flutter suite checks the contrast of input borders, form text, and primary buttons in both themes. The pull request runs the PostgreSQL suite, web compile, Android debug build, and screenshot integration separately.

## Limits of this release candidate

- Video speed and the existing burned-in caption tools are supported. The current API exposes one encoded video rendition and no selectable caption tracks. Adaptive quality, separate subtitle tracks, and resumable downloads are not claimed.
- Profile photos and permission-gated counts are shown. A cover-photo asset, verified-social badge, or separate browsing route requires a supported backend field. Username sharing uses the existing discovery flow.
- Pending chat attachments can be retried while the conversation is open. Supported direct and group uploads reuse the original send ID. Older servers require the sender to check the conversation before retrying an unconfirmed upload. Automatic background sending and attachment recovery after restarting the app are unavailable.
- OTP auto-entry depends on device autofill and a configured server provider. Financial availability, scheduled delivery, and payment or payout logic remain controlled by the existing backend. Platform fonts preserve English, Krio and Unicode input/rendering. Existing UI copy is in English.
- iOS signing, physical Android upgrades, accessibility with a device screen reader, and representative network/performance checks remain to be recorded prior to production distribution.

## File groups

- **New Flutter components:** `mobile/lib/design_system.dart`, `experience.dart`, `screens/welcome.dart`, `test/redesign_test.dart`, `preview/redesign_comparison.dart`.
- **Updated Flutter screens:** `main.dart`, `branding.dart`, `ui.dart`, `api.dart`, plus `screens/{account,auth,chat,community,market,organizer,people,voice,wallet}.dart` and `community/{clip,composer,echo_cards,gallery,video_feed}.dart`.
- **Group and family screens:** `screens/groups.dart` clarifies group permissions and separates member removal and deletion from everyday actions. `screens/family.dart` uses Echo branding in the existing consent dialog.
- **Backend:** authentication handshake, core list/filter/notification API, messaging model and send path, profile-detail visibility and social bookmarks. See the PR file list for exact paths and the two additive migrations.
- **Delivery and checks:** this guide, README, the browser-width comparison workflow, and focused backend contract tests.
