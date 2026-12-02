#!/usr/bin/env bash
set -euo pipefail
python -m tools.render_prepare
exec daphne -b 0.0.0.0 -p "${PORT:-10000}" --access-log /dev/null config.asgi:application
