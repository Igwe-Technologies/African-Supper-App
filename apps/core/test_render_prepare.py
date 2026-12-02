from unittest import skipUnless
from unittest.mock import Mock
from uuid import uuid4

from django.db import connection
from django.test import TransactionTestCase
from psycopg2.extensions import make_dsn

from tools.render_prepare import prepare


@skipUnless(connection.vendor == "postgresql", "Render uses PostgreSQL")
class RenderStartupTests(TransactionTestCase):
    def test_wake_skips_completed_setup_and_retries_a_failed_release(self):
        # Use Django's isolated test database, even when CI supplies a live DSN.
        settings = connection.settings_dict
        dsn = make_dsn(
            dbname=settings["NAME"],
            **{key.lower(): settings[key] for key in ("HOST", "PORT", "USER", "PASSWORD") if settings[key]},
        )
        initial, update = str(uuid4()), str(uuid4())
        setup = Mock()
        prepare(dsn, initial, setup)
        prepare(dsn, initial, setup)
        setup.assert_called_once_with()
        setup.side_effect = RuntimeError("setup interrupted")
        with self.assertRaises(RuntimeError):
            prepare(dsn, update, setup)
        setup.side_effect = None
        prepare(dsn, update, setup)
        prepare(dsn, update, setup)
        self.assertEqual(setup.call_count, 3)
