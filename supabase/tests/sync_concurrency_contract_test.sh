#!/usr/bin/env bash
# SYNTHETIC CI DATABASE ONLY; never run against production Supabase.
# Exercise real PostgreSQL concurrent transactions, not just sequential DO tests.
set -euo pipefail

writer_signal=/tmp/konvuela_writer_has_counter_lock
receipt_signal=/tmp/konvuela_receipt_is_uncommitted
trap 'rm -f "$writer_signal" "$receipt_signal"' EXIT
rm -f "$writer_signal" "$receipt_signal"

# Writer 1 changes an item and holds the personal-workspace counter lock
# across the sleep. Writer 2 edits a DIFFERENT item in the SAME workspace.
# The second transaction must be blocked until the first commits.
psql -X -v ON_ERROR_STOP=1 > /tmp/konvuela_writer1.log 2>&1 <<'SQL' &
BEGIN;
UPDATE kovunela.items SET title='CI serialized writer 1'
  WHERE id='00000000-0000-4000-8000-000000000003';
\! touch /tmp/konvuela_writer_has_counter_lock
SELECT pg_sleep(3);
COMMIT;
SQL
first_pid=$!

for i in $(seq 1 60); do
  if [ -f "$writer_signal" ]; then break; fi
  sleep 0.1
done
if [ ! -f "$writer_signal" ]; then
  cat /tmp/konvuela_writer1.log
  echo 'First writer did not reach the transaction lock' >&2
  exit 1
fi

start_ms=$(date +%s%3N)
psql -X -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
UPDATE kovunela.items SET title='CI serialized writer 2'
  WHERE id='00000000-0000-4000-8000-000000000004';
COMMIT;
SQL
elapsed_ms=$(( $(date +%s%3N) - start_ms ))
wait "$first_pid"
if [ "$elapsed_ms" -lt 1500 ]; then
  echo "Second writer did not block on workspace counter: $elapsed_ms ms" >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $$
DECLARE
  first_seq bigint;
  second_seq bigint;
BEGIN
  SELECT max(seq) INTO first_seq
  FROM kovunela.personal_change_events
  WHERE document->>'title'='CI serialized writer 1';
  SELECT max(seq) INTO second_seq
  FROM kovunela.personal_change_events
  WHERE document->>'title'='CI serialized writer 2';
  IF first_seq IS NULL OR second_seq IS NULL OR second_seq<=first_seq THEN
    RAISE EXCEPTION 'FAIL: changes did not commit in workspace sequence order';
  END IF;
END;
$$;
SQL

# Hold a successful idempotent insert uncommitted while an identical RPC
# arrives on a separate connection. The replay must wait, then reuse its ID.
psql -X -v ON_ERROR_STOP=1 > /tmp/konvuela_receipt1.log 2>&1 <<'SQL' &
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
SELECT public.kv_sync_apply_create(
  'ffffffff-ffff-4fff-8fff-ffffffffffff',
  'personal_collection_create',
  jsonb_build_object(
    'id','ffffffff-ffff-4fff-8fff-ffffffffffff',
    'title','Concurrent replay','description','Private'
  )
);
\! touch /tmp/konvuela_receipt_is_uncommitted
SELECT pg_sleep(3);
COMMIT;
SQL
receipt_pid=$!

for i in $(seq 1 60); do
  if [ -f "$receipt_signal" ]; then break; fi
  sleep 0.1
done
if [ ! -f "$receipt_signal" ]; then
  cat /tmp/konvuela_receipt1.log
  echo 'First receipt did not reach the transaction lock' >&2
  exit 1
fi

start_ms=$(date +%s%3N)
psql -X -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
DO $$
DECLARE
  replay jsonb;
BEGIN
  replay := public.kv_sync_apply_create(
    'ffffffff-ffff-4fff-8fff-ffffffffffff',
    'personal_collection_create',
    jsonb_build_object(
      'id','ffffffff-ffff-4fff-8fff-ffffffffffff',
      'title','Concurrent replay','description','Private'
    )
  );
  IF replay->>'replayed'<>'true' THEN
    RAISE EXCEPTION 'FAIL: concurrent retry did not reuse first receipt';
  END IF;
END;
$$;
COMMIT;
SQL
elapsed_ms=$(( $(date +%s%3N) - start_ms ))
wait "$receipt_pid"
if [ "$elapsed_ms" -lt 1500 ]; then
  echo "Concurrent retry did not wait for first commit: $elapsed_ms ms" >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $$
BEGIN
  IF (SELECT count(*) FROM kovunela.sync_receipts
      WHERE user_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
        AND event_id='ffffffff-ffff-4fff-8fff-ffffffffffff')<>1 THEN
    RAISE EXCEPTION 'FAIL: concurrent retry inserted duplicate receipt';
  END IF;
  IF (SELECT count(*) FROM kovunela.collections
      WHERE title='Concurrent replay'
        AND created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>1 THEN
    RAISE EXCEPTION 'FAIL: concurrent retry created duplicate collection';
  END IF;
END;
$$;
SQL
echo "PASS: transaction-serialized journal and concurrent idempotent retry"
