"""Offline integrity verification for explicitly recovered historical SQL."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ARCHIVE = ROOT / "supabase/recovered_history"


def verify():
    manifest = json.loads((ARCHIVE / "manifest.json").read_text())
    source = json.loads((ROOT / "docs/baselines/supabase_migration_fingerprints_2026-11-29.json").read_text())
    expected = {r["version"]: r for r in source["migration_fingerprints"]}
    records = manifest["records"]
    versions = [r["version"] for r in records]
    if len(versions) != len(set(versions)):
        raise ValueError("Duplicate recovered version")
    if set(p.relative_to(ROOT).as_posix() for p in ARCHIVE.glob("*.sql")) != {r["path"] for r in records}:
        raise ValueError("Unexpected archive files")
    for record in records:
        original = expected[record["version"]]
        if original["needs_sensitive_review"] or original["external_job_review"]:
            raise ValueError("Unreviewed external-job history")
        if record["name"] != original["name"]:
            raise ValueError("Name mismatch")
        path = ROOT / record["path"]
        if path.parent != ARCHIVE or path.name != f"{record['version']}_{record['name']}.sql":
            raise ValueError("Invalid archive path")
        data = path.read_bytes()
        if len(data) != original["bytes"] or hashlib.sha256(data).hexdigest() != original["body_sha256"]:
            raise ValueError(f"Historical byte mismatch: {path.name}")
    if manifest["reviewed_prefix"] != sorted(expected)[:9]:
        raise ValueError("Prefix is not the first nine versions")
    if not set(manifest["reviewed_prefix"]).issubset(versions):
        raise ValueError("Missing reviewed prefix")
    print(f"Verified {len(records)} historical SQL bodies; no deployment approval.")
    return manifest


if __name__ == "__main__":
    verify()
