"""Verify all archived historical SQL against source fingerprints; no SQL execution."""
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
    if len(versions) != len(set(versions)) or set(versions) != set(expected) or manifest["remaining"]:
        raise ValueError("Incomplete or duplicate recovered history")
    actual = {p.relative_to(ROOT).as_posix() for p in ARCHIVE.rglob("*")
              if p.is_file() and (p.name.endswith(".sql") or p.name.endswith(".sql.txt"))}
    if actual != {r["path"] for r in records}:
        raise ValueError("Unexpected archive files")
    for record in records:
        original = expected[record["version"]]
        quarantine = original["needs_sensitive_review"] or original["external_job_review"]
        if bool(record.get("quarantined")) != quarantine:
            raise ValueError("Quarantine classification mismatch")
        if record["name"] != original["name"]:
            raise ValueError("Name mismatch")
        path = ROOT / record["path"]
        directory = ARCHIVE / "quarantine" if quarantine else ARCHIVE
        suffix = ".sql.txt" if quarantine else ".sql"
        if path.parent != directory or path.name != f"{record['version']}_{record['name']}{suffix}" or path.is_symlink():
            raise ValueError("Invalid archive path")
        data = path.read_bytes()
        if len(data) != original["bytes"] or hashlib.sha256(data).hexdigest() != original["body_sha256"]:
            raise ValueError(f"Historical byte mismatch: {path.name}")
        if record["sha256"] != original["body_sha256"] or record["bytes"] != original["bytes"]:
            raise ValueError("Manifest fingerprint mismatch")
    for field, count in (("reviewed_prefix", 9), ("reviewed_extended_prefix", 20)):
        if manifest[field] != sorted(expected)[:count]:
            raise ValueError("Replay list is not the expected contiguous prefix")
        if any(expected[v]["needs_sensitive_review"] or expected[v]["external_job_review"] for v in manifest[field]):
            raise ValueError("Quarantined SQL in replay prefix")
    print(f"Verified {len(records)} historical bodies including quarantined originals; no deployment approval.")
    return manifest


if __name__ == "__main__":
    verify()
