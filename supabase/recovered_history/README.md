# Complete recovered migration history — archive only

All 32 original recorded migration bodies are preserved. Thirty are in
this directory as SQL; two contain pg_cron schedule definitions and are
stored under quarantine as .sql.txt. No file is an approved production
migration. Do not move this archive into supabase/migrations or replay
it wholesale. First-pass inspection did not identify apparent secret
values or personal rows; this is not a complete security audit.

The manifest and independent Python verifier check the exact original
UTF-8 bytes against the source SHA-256 inventory. CI is allowlisted
to replay the first 20 versions only in a disposable PostgreSQL 17
fixture. It does not execute the 12 later versions, including legacy
public.items catalog triggers that require an unreconciled base schema,
nor the scheduled jobs. Real Supabase Auth, full schema parity,
legacy dependencies and staging restore remain separate release gates.
