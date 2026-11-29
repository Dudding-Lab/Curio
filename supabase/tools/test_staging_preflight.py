import unittest
from staging_preflight import validate_target, inventory_errors, ROOT, INVENTORY
import json


class StagingPreflightContract(unittest.TestCase):
    def test_production_and_unrelated_projects_are_rejected(self):
        for ref in ("tgawxheqrcqhcvxaexvd", "qserjneiozhmoehqfyet",
                    "uxjmvgidrkklzejgkcmr"):
            with self.assertRaises(ValueError):
                validate_target(ref, f"https://{ref}.supabase.co")

    def test_exact_target_required(self):
        ref = "abcdefghijklmnopqrst"
        validate_target(ref, f"https://{ref}.supabase.co")
        for url in ("http://" + ref + ".supabase.co",
                    "https://" + ref + ".supabase.co.evil.example",
                    "https://tgawxheqrcqhcvxaexvd.supabase.co",
                    f"https://{ref}.supabase.co?key=test"):
            with self.assertRaises(ValueError):
                validate_target(ref, url)

    def test_snapshot_matches_repository_bytes(self):
        inventory = json.loads(INVENTORY.read_text())
        self.assertEqual(inventory_errors(ROOT, inventory), [])
        self.assertEqual(len(inventory["remote_migrations"]), 32)
        self.assertEqual(len(inventory["remote_only"]), 31)
        self.assertEqual(len(inventory["repository_only"]), 4)
        self.assertEqual(len(inventory["matching_versions"]), 1)
        self.assertEqual(len(inventory["proposed_migrations"]), 7)


if __name__ == "__main__":
    unittest.main()
