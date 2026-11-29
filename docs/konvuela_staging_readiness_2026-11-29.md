# Phase 31 — staging readiness and migration reconciliation

Read-only inventory 2026-11-29: production Curio is ACTIVE_HEALTHY,
but the only Supabase branch is main (MIGRATIONS_FAILED). No staging
project or branch was available. The 32 remote migration records match
the earlier November 7 manifest by version/name; each has one stored
statement-array entry and no rollback entries. Bodies were not exported.
GitHub contains five historical migration files; only one version matches
remote history, 31 remote-only and four repository-only. Seven proposals
are not applied. Matching versions do not prove equal SQL.

The JSON inventory stores version/name and Git blob hashes, not user data,
SQL bodies or credentials. The offline preflight checks an explicitly
approved separate project ref and exact HTTPS URL, rejects known production
and other project refs, verifies local migration bytes and fails with
exit 2 until the histories are reconciled. It does not authenticate a
project or certify a branch. The test suite is intentionally synthetic.

## Release gates in order

1. Review Supabase branch migration logs; do not reset/delete production,
   repair migration history or rerun historical files in production.
2. Approve a separate non-production resource and any cost before creation.
   Prefer data-free staging; never copy production personal rows.
3. Export reviewed schema-only DDL into a restricted workspace including
   public, kovunela, kovunela_catalog, relevant roles, grants, policies,
   routines, triggers and reviewed extension requirements. Historical
   statements may be inspected privately and sanitized; no raw secrets,
   private records, vault values or live cron commands in Git.
4. Reconcile against the current schema and migration history; use a
   clean baseline for NEW environments, never fabricate historical SQL.
   Disable external jobs and production credentials on staging.
5. Verify backup and restore in isolation with synthetic data and test
   identities, including auth/RLS, storage policies and catalog visibility.
6. Apply the seven reviewed proposals in order ONLY on staging after
   preconditions, then run advisors and actual two-user API tests.
   Verify rejected foreign-account access, retry/replay, conflicts,
   deletion feed, catalog Save gate, offline re-login and preferences.
7. Run current-commit Flutter and SQL CI, build Android/iOS/Web against
   explicit staging URL + publishable key. Flags remain off until the
   corresponding test is approved. Never use secret/service_role client keys.
8. Device acceptance and documented restore rehearsal precede production.

No new cloud resources, billing, migrations, data or main changes made.
Current GitHub Actions results still only cover earlier commits; a
Supabase Preview check was skipped. The cause of the missing latest
CI runs is not established. Use the current branch manual preview and
validation workflows when available; do not treat old green runs as
current evidence. No staging endpoint or APK is claimed available.
