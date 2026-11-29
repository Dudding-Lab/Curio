# Phase 31.1 — source recovery before clean staging baseline

Read-only catalog inspection 2026-11-29 confirms 32 stored migration
statement bodies, all with byte lengths and SHA-256 fingerprints.
Two are flagged by heuristic external-job/sensitive-pattern review:
20261106165837 and 20261107072620. A negative heuristic result is not
proof of safety. Do not replay the history; it includes intermediate
states and scheduled work. The matching GitHub version includes comments,
and a matching version is not proof of identical SQL.

Current metadata: 36/36 application tables have RLS enabled; 55 routines
in three application schemas, 30 SECURITY DEFINER routines. Two public
definers, has_household_role(uuid,text) and is_household_member(uuid),
are anon-executable; both compare membership to auth.uid(). This is a
least-privilege review item, not a proven data exposure. Verify their
policy dependencies before proposing any revoke. Do not change production.

Added a private capture tool using PostgreSQL client tools. It rejects
alternative libpq routing, sets read-only defaults and verifies the TLS
hostname, writes outside all Git working trees with private permissions,
checks historical SQL against captured SHA-256 metadata, and exports only
application-schema DDL (not rows, Auth identities, vault values or cron
job rows). DDL and historical statements may themselves contain secrets;
keep them restricted and encrypted at rest by the operator. No automated
redaction is claimed. Export omits extension configuration, external jobs,
Auth/storage policies outside app schemas and seed/reference rows;
inspect dependencies separately. Capture is not a full database backup,
not a transactionally consistent combined snapshot, and not a restore.

Operator procedure (in a restricted environment with approved read-only
direct database credentials and PostgreSQL 17+ clients):
- Set PGHOST to db.tgawxheqrcqhcvxaexvd.supabase.co, PGUSER and
  PGPASSFILE (or authorized password environment), use trusted CA.
- Run python3 supabase/tools/capture_private_baseline.py --source-ref
  tgawxheqrcqhcvxaexvd --acknowledge-private-read-only-export --output
  /secure/private/new-capture (existing private parent, new child).
- Inspect and sanitize DDL and history; explicitly exclude jobs and
  secrets. Reconcile required reference data and privileges. Use the
  result to generate a NEW baseline for a disposable environment.
- Review and test a separate real backup/restore with synthetic users,
  then apply reviewed proposals in staging only.

The previous staging preflight remains blocked by migration drift.
The private export tool was authored but not executed against production:
no PostgreSQL clients, Docker, or authorized direct connection in this
runtime. No new project/branch or charge. Supabase main and GitHub main
unchanged. Synthetic tests are added; latest CI runs remain unavailable.
