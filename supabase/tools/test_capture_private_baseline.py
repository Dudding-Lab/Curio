import hashlib
from pathlib import Path
import tempfile
import unittest
from capture_private_baseline import (
    HOST, ROOT, private_target, read_only_environment, validate_history,
)


class BaselineCaptureContract(unittest.TestCase):
    def test_history_integrity(self):
        body = "select 1;\\n"
        row = {"version": "20260101000000", "name": "fixture", "body": body}
        expected = {**row, "bytes": len(body.encode()),
                    "body_sha256": hashlib.sha256(body.encode()).hexdigest()}
        validate_history([row], [expected])
        for changed in ([], [{**row, "body": "select 2;"}],
                        [{**row, "name": "other"}]):
            with self.assertRaises(ValueError):
                validate_history(changed, [expected])

    def test_guarded_libpq_environment(self):
        source = {"PGHOST": HOST, "PGUSER": "reader", "PGPASSWORD": "fixture"}
        env = read_only_environment(source)
        self.assertEqual(env["PGSSLMODE"], "verify-full")
        self.assertIn("default_transaction_read_only=on", env["PGOPTIONS"])
        for change in ({"PGHOST": "example.com"}, {"PGPORT": "6543"},
                       {"PGHOSTADDR": "127.0.0.1"}, {"PGSERVICE": "other"},
                       {"PGOPTIONS": "-c default_transaction_read_only=off"}):
            with self.assertRaises(ValueError):
                read_only_environment({**source, **change})

    def test_reject_repository_output_and_existing_directory(self):
        with self.assertRaises(ValueError):
            private_target(ROOT / "private")
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            with self.assertRaises(ValueError):
                private_target(path)
            self.assertEqual(private_target(path / "capture"), path / "capture")
            (path / ".git").mkdir()
            with self.assertRaises(ValueError):
                private_target(path / "capture")


if __name__ == "__main__":
    unittest.main()
