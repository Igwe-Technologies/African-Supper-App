# Echo compact interface

## Source audit

Android build 113 was built from `3403868`. The full redesign candidate `79e82e3` was merged at `4079b91`; build 114's installed client and the currently deployed API use that merged tree. The compact release starts from that tree, including the prior authorization, offline, media, session and retry behavior.

| Surface | Finding in build 114 | Compact release scope |
| --- | --- | --- |
| Community | Two rows before content, a tall Status strip, and engagement actions that wrap | One control band where space permits, compact author and audience details, expandable text, and one engagement row |
| Chats | Each conversation has a padded card and timestamp below the preview | Continuous rows, trailing timestamps and badges, and a compact entry to search |
| Conversation | Presence banners, a full action menu on each bubble, and a two-row composer take space | Presence in the title, grouped bubbles, dates, direct long-press actions and a responsive composer |
| Groups | Two tall quick actions and padded group cards, with no list previews | Shared conversation rows, compact controls, and previews based on existing visibility rules |
| You | A tall profile card and repeated nested settings cards | Compact profile, supported shortcuts and flat settings sections |
| Market | Existing tab and routes | Preserve the current app flows |
| Remaining screens | Login, welcome, media, reminders and detailed settings already use shared tokens | Retain feature-specific layouts and controls while sharing the compact styles where appropriate |

Use 4, 8, 12, 16 and 24 logical pixels for spacing and retain 48 logical pixels for main touch targets. The existing logo, palette, theme, app identifiers and primary tab order stay in use.

## Navigation and behavior

- **Chats** opens private conversations. Use the top controls for All, Unread, search and New chat. Open the conversation menu for profile, search and reminders. Message actions remain available by long press and through accessibility actions.
- **Community** keeps Feed, Following and Status. The creation menu opens the existing Echo or Status composer. Eligible Echoes show all five actions side by side. An action keeps its touch target and accessibility label when the available width calls for icons alone.
- **Market** keeps its existing routes and workflows.
- **Groups** opens group conversations, invitations and the existing join flow. Group details hold member management, permissions, reminders and shared voice notes. List previews and unread notification counts use the same visible-message rules as group history.
- **You** keeps existing profile and account routes, with shortcuts and settings arranged by purpose.

## Verification and release

Run `flutter analyze --no-fatal-infos` and `flutter test` in `mobile/`. The engagement regression covers 320, 360, 390 and 430 logical pixels at 1.0× and 1.8× text scale, plus restrictions on private Echoes. The narrow keyboard test exercises navigation and an unsent multiline draft. The comparison workflow renders the baseline and update against a disposable Django database.

On the 390 × 844 comparison fixture, the first Echo starts at 155 logical pixels from the top, compared with 316 in build 114. The first text-only Echo uses 180 logical pixels of height, compared with 274. These measurements describe layout density. CPU, memory and battery measurements require a device profile.

Run Django tests using `DJANGO_SETTINGS_MODULE=config.settings.test python manage.py test`, plus Ruff, Black and the migration check from the [root development guide](../README.md). The API changes are additive and require no migration. The Group list test verifies blocked-message exclusion, unread counts and access restrictions for nonmembers.

The [Android release workflow](../.github/workflows/android-release.yml) builds a signed APK from the release branch. Use the existing app ID and signing certificate, confirm a higher Android version code, and verify the published APK against the recorded SHA-256. Include New, Improved, Fixed and Updating sections in the matching `android-build-<number>` release notes. The [official download page](https://echo-app-guide.lunarguide1.chatgpt.site/) reads those notes and lists published Android builds.

## Verification limits

Chat and group search operates on loaded conversations and supports pagination. Unsent message text is retained when moving between screens in the current session. Group unread badges reflect the available unread message notifications, so a muted group may show fewer unread messages. Verify physical-device upgrades, screen-reader behavior, native media playback and battery and memory costs on representative low-end Android phones before treating them as confirmed.
