# Phase 31.3 — complete original historical SQL archive

Recovered all remaining 17 recorded SQL bodies from the Supabase history
read-only. Total 32/32 in a separate non-deployment archive. The two
pg_cron migrations are preserved as .sql.txt in quarantine; the other
30 as SQL. No external scheduling, secret values or production rows
were intentionally copied or executed. Initial review is not full audit.
Server-reported SHA-256 matched prior metadata. Independent file-byte
verification remains part of CI, not a confirmed successful test.

The PostgreSQL 17 synthetic history workflow now allowlists the first
20 contiguous versions, ending at 20261106132320, and tests the derived
standard templates, required/choice fields, per-account vision quota,
approved catalog lookup, attribution filtering, draft exclusion, direct
private table access, foreign template access and anon denial.
The original first-nine tests run before the extended prefix. Twelve
later migrations stay excluded because of legacy public.items and
cron dependencies and intermediate unsafe catalog-publication behavior.
Do not replay the full historical chain into staging.

The remaining technical gate is a clean baseline derived from the
reviewed current schema, including legacy public/storage/Auth
dependencies, safe seed data, roles, ACLs, and a tested restore.
Then apply the seven reviewed proposed migrations only on an approved
separate staging environment. No existing migration directory, main,
production schema, billing or feature flags changed. New CI and
actual Supabase Auth tests are not yet confirmed.
