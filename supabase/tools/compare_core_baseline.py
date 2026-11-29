"""Fail on drift in selected current-core schema fingerprints."""
import csv
import json
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def compare(actual):
    expected = json.loads((ROOT / "docs/baselines/supabase_core_schema_fingerprints_2026-11-29.json").read_text())["objects"]
    def keyed(rows):
        result = {(row["kind"], row["object_key"]): row["sha256"] for row in rows}
        if len(result) != len(rows):
            raise ValueError("Duplicate schema fingerprint")
        return result
    a, e = keyed(actual), keyed(expected)
    errors = []
    for key in sorted(e.keys() - a.keys()):
        errors.append(f"Missing: {key}")
    for key in sorted(a.keys() - e.keys()):
        errors.append(f"Unexpected: {key}")
    for key in sorted(a.keys() & e.keys()):
        if a[key] != e[key]:
            errors.append(f"Definition/privilege drift: {key}")
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("actual", type=Path)
    args = parser.parse_args()
    with args.actual.open(newline="", encoding="utf-8") as handle:
        errors = compare(list(csv.DictReader(handle)))
    for error in errors:
        print(error)
    if errors:
        raise SystemExit(2)
    print("Selected core catalog fingerprints match; not full schema or release approval.")
