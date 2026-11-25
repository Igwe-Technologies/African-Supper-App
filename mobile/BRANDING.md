# Echo branding

**Connecting Beyond Our Imaginary Boundaries.**

[echo.json](assets/branding/echo.json) is the source of truth for the Echo name,
tagline, logo path, palette and shared content terms. The signal mark uses the
existing terracotta, forest green, gold and warm cream product palette.

Run `python tools/echo_brand.py` from the repository root after editing the
brand file. The generated Flutter constants compile into the app. Django reads the
same brand configuration for templates, emails and exports. Release workflows
run `python tools/echo_brand.py --check` to catch drift.

The PNG mark is bundled with the app and stamped into exports. After creating a
native Flutter project, run `python tools/android_brand.py --platform android`
or `--platform ios` from the root to apply launcher icons and the display name.
Use `--platform web` for the browser app name, PWA manifest, page metadata and
icons. The script requires Pillow. Preserve the previously distributed app
identifiers and signing credentials when generating a replacement build.

An Echo is an original publication. A ReEcho redistributes that original inside
Echo. Sharing sends a link or an authorized export outside the feed. Use
`EchoWords` in Flutter for action labels. Existing API routes and model names
continue to use `post` and `repost`.
