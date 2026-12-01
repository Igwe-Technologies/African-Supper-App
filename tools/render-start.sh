#!/usr/bin/env bash
set -euo pipefail
# The disk is available only at runtime, not during build or pre-deploy.
mkdir -p "${SANKOFA_MEDIA_ROOT:-/var/data/media}"
test -w "${SANKOFA_MEDIA_ROOT:-/var/data/media}"
exec daphne -b 0.0.0.0 -p "${PORT:-10000}" --access-log /dev/null config.asgi:application
