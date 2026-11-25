# Echo backend - production image.
#
# Multi-stage build keeps the final image lean (no compiler toolchain in
# the runtime layer). Matches the version-locked stack documented in
# /docs/dev-environments.md (Python 3.13, Django 5.2 LTS).

# ---- Build stage: install Python deps into a venv ----
FROM python:3.13-slim AS builder

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libpq-dev \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install --no-cache-dir --upgrade pip \
    && pip install --no-cache-dir -r requirements.txt

# ---- Runtime stage ----
FROM python:3.13-slim AS runtime

# Runtime-only system dependency for psycopg2 (libpq)
RUN apt-get update \
    && apt-get install -y --no-install-recommends fonts-dejavu-core libpq5 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 1000 appuser

COPY --from=builder /opt/venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DJANGO_SETTINGS_MODULE=config.settings.prod

WORKDIR /app
COPY . .

RUN mkdir -p /app/staticfiles /app/media \
    && chown -R appuser:appuser /app

USER appuser

EXPOSE 8000

# Health check hits the same endpoint used by the load balancer / CI
# (see /docs/deployment.md §7). Container orchestrators use this to
# decide when the app is ready to receive traffic.
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD python tools/container_healthcheck.py

# ASGI serves HTTP and WebSockets; hosting platforms may supply PORT.
CMD ["sh", "-c", "exec daphne -b 0.0.0.0 -p ${PORT:-8000} --access-log /dev/null config.asgi:application"]
