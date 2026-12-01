# Echo branding

**Connecting Beyond Our Imaginary Boundaries.**

[echo.json](assets/branding/echo.json) is the source of truth for the Echo name,
tagline, logo paths, palette and shared content terms. The full logo keeps the
original Sankofa bird, community figures and colors with an Echo wordmark.

Run `python tools/echo_brand.py` from the repository root after editing the
brand file. The generated Flutter constants compile into the app. Django reads the
same brand configuration for templates, emails and exports. Release workflows
run `python tools/echo_brand.py --check` to catch drift.

The original emblem appears on the launcher, Echo Cards and watermarks. The
full logo appears on sign-in and About. After creating a
native Flutter project, run `python tools/android_brand.py --platform android`
or `--platform ios` from the root to apply launcher icons and the display name.
Use `--platform web` for the browser app name, PWA manifest, page metadata and
icons. The script requires Pillow. Preserve the previously distributed app
identifiers and signing credentials when generating a replacement build.

An Echo is an original publication. A ReEcho redistributes that original inside
Echo. Sharing sends a link, the authorized original text or its Echo Card outside
the feed. Use
`EchoWords` in Flutter for action labels. Existing API routes and model names
continue to use `post` and `repost`.
