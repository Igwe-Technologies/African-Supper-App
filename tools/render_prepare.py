"""Run Render's migrations and reference-data setup once per deployed revision."""

import os
from contextlib import closing

import psycopg2


def initialize():
    import django
    from django.core.management import call_command
    from django.db import connections

    django.setup()
    try:
        call_command("migrate", interactive=False)
        call_command("seed_countries")
        call_command("seed_roles")
    finally:
        connections.close_all()


def prepare(database_url, revision, run_setup=initialize):
    # Hold a transaction-scoped lock on a separate connection. Django migrations
    # keep their own transaction boundaries, including non-atomic migrations.
    with closing(psycopg2.connect(database_url)) as connection, connection:
        with connection.cursor() as cursor:
            cursor.execute("SELECT pg_advisory_xact_lock(1162037327, 1)")
            cursor.execute(
                "CREATE TABLE IF NOT EXISTS echo_render_bootstrap ("
                "singleton boolean PRIMARY KEY CHECK (singleton), revision text NOT NULL)"
            )
            cursor.execute("SELECT revision FROM echo_render_bootstrap WHERE singleton")
            row = cursor.fetchone()
            if revision and row == (revision,):
                print("Database setup already completed for this release.", flush=True)
                return
            run_setup()
            # The release is ready only after all three commands have succeeded.
            # Without a release ID, leave an empty marker and check again next boot.
            cursor.execute(
                "INSERT INTO echo_render_bootstrap (singleton, revision) VALUES (TRUE, %s) "
                "ON CONFLICT (singleton) DO UPDATE SET revision = EXCLUDED.revision",
                (revision or "",),
            )
    print("Database setup completed.", flush=True)


if __name__ == "__main__":
    prepare(os.environ["DATABASE_URL"], os.environ.get("RENDER_GIT_COMMIT"))
