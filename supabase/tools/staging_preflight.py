"""Offline, read-only staging preflight. No SQL execution or cloud writes."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]
INVENTORY = ROOT / "docs/baselines/supabase_staging_inventory_2026-11-29.json"
PRODUCTION = "tgawxheqrcqhcvxaexvd"
# Other known account projects must never be treated as Konvuela staging.
EXCLUDED = {
    PRODUCTION, "uxjmvgidrkklzejgkcmr", "bmmwpcrmydwvqqlxteyj",
    "welqzajddeyjjcidddpf", "mqatjcawtgukgmnqshrq", "qserjneiozhmoehqfyet",
}


def validate_target(ref: str, url: str) -> None:
    if not re.fullmatch(r"[a-z]{20}", ref) or ref in EXCLUDED:
        raise ValueError("Expected distinct, explicitly approved Konvuela staging ref")
    parsed = urlsplit(url)
    if (parsed.scheme != "https" or parsed.netloc != f"{ref}.supabase.co"
            or parsed.path not in ("", "/") or parsed.query or parsed.fragment):
        raise ValueError("Staging endpoint does not match the approved ref")


def git_blob(path: Path) -> str:
    data = path.read_bytes()
    return hashlib.sha1(f"blob {len(data)}\0".encode("ascii") + data).hexdigest()


def inventory_errors(root: Path, inventory: dict) -> list[str]:
    errors = []
    for folder, records in (
        ("migrations", inventory["repository_migrations"]),
        ("proposed_migrations", inventory["proposed_migrations"]),
    ):
        actual = {p.relative_to(root).as_posix()
                  for p in (root / "supabase" / folder).glob("*.sql")}
        expected = {r["path"] for r in records}
        if actual != expected:
            errors.append(f"{folder}: file set differs from captured inventory")
        for record in records:
            path = root / record["path"]
            if not path.is_file() or git_blob(path) != record["blob"]:
                errors.append(f"Changed or missing: {record['path']}")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--staging-ref", required=True)
    parser.add_argument("--staging-url", required=True)
    args = parser.parse_args()
    try:
        validate_target(args.staging_ref, args.staging_url)
        inventory = json.loads(INVENTORY.read_text())
        errors = inventory_errors(ROOT, inventory)
    except (ValueError, OSError) as error:
        print(f"BLOCKED: {error}")
        return 2
    for error in errors:
        print(f"BLOCKED: {error}")
    print(f"Remote-only historical versions: {len(inventory['remote_only'])}")
    print(f"Repository-only historical versions: {len(inventory['repository_only'])}")
    print(f"Matching versions (not verified SQL equivalence): {len(inventory['matching_versions'])}")
    print(f"Proposed, not deployed: {len(inventory['proposed_migrations'])}")
    # This is an inventory preflight, NOT deployment approval. It deliberately
    # cannot pass while historical migration reconciliation is outstanding.
    if inventory["remote_only"] or inventory["repository_only"] or errors:
        print("BLOCKED: reconcile baseline, restore rehearsal, and real Auth/RLS first.")
        return 2
    print("Inventory matches; independent staging and backup approval still required.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
