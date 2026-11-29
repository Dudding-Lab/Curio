"""Read-only capture of schema and historical migration bodies to PRIVATE storage.

Requires PostgreSQL 17+ client tools and explicitly authorized direct
production read-only access configured with libpq environment variables.
Never runs any exported SQL, connects to staging, or repairs history.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
REF = "tgawxheqrcqhcvxaexvd"
HOST = f"db.{REF}.supabase.co"
MANIFEST = ROOT / "docs/baselines/supabase_migration_fingerprints_2026-11-29.json"
SCHEMAS = ("public", "kovunela", "kovunela_catalog")
HISTORY_QUERY = """select coalesce(json_agg(json_build_object(
  'version',version,'name',name,'body',array_to_string(statements,E'\\n'))
  order by version),'[]'::json)
from supabase_migrations.schema_migrations"""


def private_target(path: Path, root: Path = ROOT) -> Path:
    target = path.expanduser().resolve()
    root = root.resolve()
    if target == root or root in target.parents or (target / ".git").exists():
        raise ValueError("Output must be outside the repository")
    for ancestor in target.parents:
        if (ancestor / ".git").exists():
            raise ValueError("Output must be outside any Git checkout")
    if target.exists():
        raise ValueError("Use a new private output directory")
    return target


def read_only_environment(source: dict[str, str]) -> dict[str, str]:
    # Do not inherit alternate libpq routing or user-specified PGOPTIONS.
    if source.get("PGHOST") != HOST or source.get("PGPORT", "5432") != "5432":
        raise ValueError("Expected direct connection to the inventoried source project")
    if source.get("PGDATABASE", "postgres") != "postgres":
        raise ValueError("Expected postgres database")
    if not source.get("PGUSER"):
        raise ValueError("PGUSER must be explicitly configured")
    if any(source.get(key) for key in (
        "PGHOSTADDR", "PGSERVICE", "PGSERVICEFILE", "PGOPTIONS",
    )):
        raise ValueError("Ambiguous libpq routing/configuration")
    env = {k: v for k, v in source.items() if not k.startswith("PG")}
    for key in ("PGUSER", "PGPASSWORD", "PGPASSFILE", "PGSSLROOTCERT"):
        if key in source:
            env[key] = source[key]
    env.update(PGHOST=HOST, PGPORT="5432", PGDATABASE="postgres",
               PGSSLMODE="verify-full", PGCONNECT_TIMEOUT="15",
               PGOPTIONS="-c default_transaction_read_only=on",
               PGCLIENTENCODING="UTF8")
    return env


def validate_history(records: list[dict], expected: list[dict]) -> None:
    if len(records) != len(expected):
        raise ValueError("Migration history changed; capture a new inventory")
    for row, entry in zip(records, expected):
        body = row.get("body")
        if not isinstance(body, str):
            raise ValueError("Missing migration body")
        raw = body.encode("utf-8")
        if (row.get("version") != entry["version"]
                or row.get("name") != entry["name"]
                or len(raw) != entry["bytes"]
                or hashlib.sha256(raw).hexdigest() != entry["body_sha256"]):
            raise ValueError("Migration fingerprint mismatch; do not reuse this inventory")


def capture(command: list[str], env: dict[str, str], output: Path) -> None:
    # Exclusive file, private process umask. Never print SQL or connection errors
    # (which may contain sensitive definitions or credentials) to shared logs.
    with output.open("xb") as handle:
        subprocess.run(command, env=env, stdout=handle, stderr=subprocess.DEVNULL,
                       check=True, timeout=300)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source-ref", required=True)
    parser.add_argument("--acknowledge-private-read-only-export", action="store_true")
    args = parser.parse_args()
    if args.source_ref != REF or not args.acknowledge_private_read_only_export:
        parser.error("Explicit inventoried source and private-export acknowledgment required")
    try:
        target = private_target(args.output)
        env = read_only_environment(dict(os.environ))
        if not shutil.which("psql") or not shutil.which("pg_dump"):
            raise ValueError("Install compatible PostgreSQL client tools")
        expected = json.loads(MANIFEST.read_text())["migration_fingerprints"]
        os.umask(0o077)
        target.mkdir(mode=0o700, parents=False, exist_ok=False)
        psql = ["psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1"]
        # All commands use explicit direct routing + TLS verification and
        # default read-only transactions. Credentials are never arguments.
        capture(psql + ["-c", "show transaction_read_only"], env, target / "read_only.txt")
        if (target / "read_only.txt").read_text().strip() != "on":
            raise ValueError("Connection did not establish read-only mode")
        capture(psql + ["-c", HISTORY_QUERY], env, target / "historical_sql.json")
        validate_history(json.loads((target / "historical_sql.json").read_text()), expected)
        capture(["pg_dump", "--schema-only", "--no-password",
                 *[f"--schema={schema}" for schema in SCHEMAS]],
                env, target / "application_schema.private.sql")
        # Separate connections cannot prove one consistent cross-command
        # snapshot. Recheck history, and review DDL drift separately.
        capture(psql + ["-c", HISTORY_QUERY], env, target / "history_recheck.json")
        validate_history(json.loads((target / "history_recheck.json").read_text()), expected)
        (target / "history_recheck.json").unlink()
        meta = {"source_ref": REF, "schema_only": True,
                "files": {name: hashlib.sha256((target / name).read_bytes()).hexdigest()
                          for name in ("historical_sql.json", "application_schema.private.sql")},
                "review_required": True, "restore_tested": False}
        with (target / "capture_manifest.json").open("x") as handle:
            json.dump(meta, handle, indent=2)
        print("Private export captured; NOT approved for replay or Git.")
        return 0
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print(f"BLOCKED: {type(error).__name__}; incomplete output is not approved.",
              file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
