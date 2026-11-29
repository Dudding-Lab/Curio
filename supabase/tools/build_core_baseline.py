"""Generate a disposable PostgreSQL core baseline candidate, never deploy it."""
from pathlib import Path
import argparse
import re

from verify_recovered_history import verify, ROOT

# Omit obsolete legacy public.items catalogue, schedule-only migration,
# superseded SECURITY DEFINER wrapper and legacy household trigger grant.
OMIT = {
    "20261106160938", "20261106165837", "20261107113027", "20261107195644",
}
QUEUE = "20261106161054"
DEDUP = "20261107072620"
LEGACY_REMOVAL = """
drop trigger if exists item_catalog_sync on public.items;
drop trigger if exists item_catalog_before_delete on public.items;
drop function if exists public.sync_item_to_catalog();
drop function if exists public.remove_item_catalog_contribution();
drop table if exists public.catalog_contributions;
drop table if exists public.catalog_entries;

"""
CRON_MARKER = "-- A separate schedule ensures this stage never changes the existing"
GUARD = """-- GENERATED CORE BASELINE CANDIDATE. DISPOSABLE CI ONLY.
\\set ON_ERROR_STOP on
begin;
do $$ begin
  if current_database() <> 'konvuela_history_ci'
     or inet_server_addr() is null
     or not (inet_server_addr() <<= inet '127.0.0.0/8'
             or inet_server_addr() <<= inet '172.16.0.0/12')
     or to_regnamespace('kovunela') is not null
     or to_regnamespace('kovunela_catalog') is not null
     or to_regclass('auth.users') is null
     or exists (select 1 from pg_extension where extname='pg_cron')
  then raise exception 'Expected fresh disposable core CI database'; end if;
end $$;
"""


def transform(version, body):
    if version == QUEUE:
        if not body.startswith(LEGACY_REMOVAL):
            raise ValueError("Unexpected legacy removal prefix")
        body = body[len(LEGACY_REMOVAL):]
    elif version == DEDUP:
        if body.count(CRON_MARKER) != 1:
            raise ValueError("Unexpected schedule boundary")
        body, schedule = body.split(CRON_MARKER, 1)
        if schedule.count("select cron.schedule(") != 1 or not schedule.rstrip().endswith(");"):
            raise ValueError("Unexpected scheduled suffix")
    if re.search(r"\bcron\s*\.|\bpg_cron\b|\bpublic\s*\.\s*items\b|\bpublic\s*\.\s*catalog_entries\b", body, re.I):
        raise ValueError(f"Unexpected legacy or scheduling reference: {version}")
    return body


def build():
    manifest = verify()
    records = sorted(manifest["records"], key=lambda row: row["version"])
    if len(records) != 32 or not OMIT.issubset({row["version"] for row in records}):
        raise ValueError("Unexpected history inventory")
    fragments = [GUARD]
    for row in records:
        version = row["version"]
        if version in OMIT:
            continue
        if row.get("quarantined") and version != DEDUP:
            raise ValueError("Unexpected quarantined migration")
        body = (ROOT / row["path"]).read_text(encoding="utf-8")
        fragments.append(f"-- Source version: {version}\n{transform(version, body)}\n")
    if len(fragments) != 29:
        raise ValueError("Unexpected candidate fragment count")
    return "\n".join(fragments) + "\ncommit;\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    if ROOT == output or ROOT in output.parents:
        parser.error("Generated SQL must remain outside the repository")
    with output.open("x", encoding="utf-8") as handle:
        handle.write(build())
    print("Generated 28 reviewed source fragments; not deployment approval.")
