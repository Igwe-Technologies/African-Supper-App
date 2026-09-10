# Sankofa Connect — Mobile App (Flutter)

Flutter client for **Sankofa Connect**, the African super-app (messaging,
calls, social feed, marketplace, business accounts, wallet, virtual gifts,
notifications). Built incrementally, sprint by sprint — see
`/docs/roadmap.md` at the project root.

> **Sprint 1 scope**: this README documents the *project foundation* only —
> app shell, navigation, theme, networking client, and config. Feature
> screens (chat, marketplace, wallet, social, etc.) are currently
> placeholders and will be implemented in later sprints.

## Tech Stack

| Component | Version (locked) |
|---|---|
| Flutter | 3.35.4 |
| Dart | 3.9.2 |
| State management | `provider` 6.1.5+1 |
| Networking | `http` 1.5.0 |
| Local key-value storage | `shared_preferences` 2.5.3 |

**⚠️ Version lock**: This project targets the exact Flutter/Dart versions
above for stability across the team and CI. Do not run `flutter upgrade` or
bump these versions without a deliberate, documented decision (see
`/docs/decisions.md`).

## Project Structure

```
flutter_app/
├── lib/
│   ├── main.dart                     # App entrypoint, MultiProvider setup
│   ├── core/
│   │   ├── config/                   # AppConfig (API base URL via --dart-define, etc.)
│   │   ├── network/                  # ApiClient (HTTP wrapper, error handling)
│   │   ├── theme/                    # AppTheme, AppColors (Material 3)
│   │   ├── routing/                  # MainShell (5-tab bottom navigation)
│   │   └── widgets/                  # Shared reusable widgets (e.g. PlaceholderScaffold)
│   ├── features/
│   │   ├── home/presentation/         # Home tab (feed placeholder)
│   │   ├── chats/presentation/        # Messaging tab (placeholder — future sprint)
│   │   ├── market/presentation/       # Marketplace tab (placeholder — future sprint)
│   │   ├── wallet/presentation/       # Wallet tab (placeholder — future sprint)
│   │   └── profile/presentation/      # Profile tab (placeholder — future sprint)
│   └── shared/
│       └── models/                    # Shared data models (cross-feature)
├── test/
│   └── widget_test.dart               # Smoke test: app boots, 5-tab shell renders
├── android/, ios/, web/, linux/, macos/, windows/  # Platform runners
├── pubspec.yaml
└── .github/workflows/ci.yml           # Mobile CI pipeline
```

## Prerequisites

- Flutter SDK 3.35.4 (Dart 3.9.2 bundled)
- Chrome (for web preview) and/or Android SDK (for Android builds)

## Local Setup

```bash
cd flutter_app

# 1. Install dependencies
flutter pub get

# 2. Run static analysis (should report 0 issues)
flutter analyze

# 3. Run tests
flutter test

# 4a. Run for web (fast iteration / preview)
flutter run -d chrome
#   — or, for an optimized release build served statically:
#   `--no-web-resources-cdn` bundles CanvasKit locally instead of
#   fetching it from Google's CDN at runtime - keeps first load fast
#   and working even when that external CDN is slow/unreachable for a
#   given user (see web/index.html's static boot-splash comment for
#   the full "why" behind this + the pre-Flutter loading screen).
flutter build web --release --no-web-resources-cdn
python3 -m http.server 5060 --directory build/web --bind 0.0.0.0

# 4b. Run on a connected Android device/emulator
flutter run -d android
```

### Pointing at a non-default backend

The API base URL defaults to `http://127.0.0.1:8000/api/v1` (see
`lib/core/config/app_config.dart`) and can be overridden at build/run time
without code changes:

```bash
flutter run -d chrome --dart-define=API_BASE_URL=https://staging.sankofaconnect.example.com/api/v1
flutter build web --release --dart-define=API_BASE_URL=https://api.sankofaconnect.example.com/api/v1
```

## Testing

```bash
flutter test
```

`test/widget_test.dart` verifies the app boots and the 5-tab bottom
navigation shell renders correctly, including tab switching.

## Linting & Formatting

```bash
dart format --output=none --set-exit-if-changed .   # check formatting (CI-style)
dart format .                                         # apply formatting
flutter analyze                                       # static analysis (flutter_lints ruleset)
```

Both are enforced in CI (`.github/workflows/ci.yml`).

## CI

`.github/workflows/ci.yml` runs on every push/PR to `main`: dependency
install → format check → `flutter analyze` → `flutter test` → release web
build, using the pinned Flutter 3.35.4 toolchain.

## Design System

Colors and theme live in `lib/core/theme/app_theme.dart`
(`AppColors`/`AppTheme.light`), built on Material Design 3, using a
terracotta/deep-green/gold palette reflecting the product's African-market
identity (see `/docs/architecture.md` for the full design rationale).

## Further Documentation

Product/architecture/process documentation lives in `/docs` at the project
root (sibling of `flutter_app/`), including: `architecture.md`, `api.md`,
`user-roles.md`, `testing.md`, `ci-cd.md`, `roadmap.md`, `decisions.md`.
