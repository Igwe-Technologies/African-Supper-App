#!/usr/bin/env bash
set -euo pipefail
# Free Render has no pre-deploy command; initialize before accepting requests.
python manage.py migrate --noinput
python manage.py seed_countries
python manage.py seed_roles
exec daphne -b 0.0.0.0 -p "${PORT:-10000}" --access-log /dev/null config.asgi:application
