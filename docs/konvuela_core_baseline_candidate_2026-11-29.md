# Phase 31.4 — current core schema baseline candidate

Read-only snapshot of current production catalog metadata: 20 tables in
kovunela/kovunela_catalog, 51 associated routines (including public kv_
RPCs), 71 SHA-256 fingerprints. No row data, raw definition secrets,
connection strings or credentials stored in the snapshot. Hashes cover
columns/defaults, constraints, indexes, triggers, policies, RLS flags,
routine definitions and effective anon/authenticated EXECUTE. They do not
cover all ACLs, schema grants, owners, Auth/storage or the 16 legacy public
tables and view. Search_path and PostgreSQL minor-version differences can
cause strict deparser drift, which must be investigated rather than waived.

The baseline generator independently verifies all 32 original bodies
before assembling 28 fragments. Excludes obsolete public catalog creation,
schedule-only migration, superseded definer wrapper and legacy household
trigger migration. Removes only the exact legacy cleanup prefix from
20261106161054 and the reviewed cron suffix from 20261107072620. All
original archive files remain unchanged. Output is outside Git and
guarded to a disposable synthetic database; not a production migration.
No pg_cron, no external credentials, no production records. It preserves
the currently deployed core behavior for parity, including the historical
catalog enqueue trigger; that behavior is not the final verified Save
contract. Seven proposed migrations remain separate and inactive.

A new isolated PostgreSQL 17 workflow builds the candidate, compares
selected metadata fingerprints against the captured source, and runs
existing core contracts plus a two-account synthetic ISBN10/13 dedup,
conflict, private-field projection and non-publication test. No complete
parity or executed CI evidence yet. Any mismatch is a blocker. This is
not a complete clean schema dump or real Supabase Auth test. Legacy
households, lending, storage, exposed-schema grants, security review,
reference data parity, actual backup/restore and separate staging remain
required. Production, GitHub main, billing and feature flags unchanged.
