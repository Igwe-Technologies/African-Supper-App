# Echo web distribution

The existing Render service serves the public guide at `/` and the production Flutter client at `/app/`. Django continues to handle `/api/v1/`, staff routes and private media. The public directory contains only browser release assets.

## Updating the website

Copy the verified guide and Flutter web release from the official website distribution into `web/public/`. The initial distribution matches website commit `9aa9d6d7a6303f865a0417e00c4d0352d3812cf7` (website version 7). The Flutter source is in `mobile/`. Build with `--base-href=/app/ --pwa-strategy=none` and the production `API_BASE_URL`. Regenerate the gzip siblings of `main.dart.js` and `assets/NOTICES` whenever their originals change. WhiteNoise selects a compressed copy when the browser accepts it.

Deploy the existing Render service. Verify the guide, the app and its JavaScript, and confirm `/api/v1/health/` still returns healthy. Verify account requests through the browser release and keep Android verification separate.
