#!/usr/bin/env bash
# Synthetic CI database ONLY. Check duplicate saved edit under parallel retry.
set -euo pipefail
signal=/tmp/konvuela_immutable_edit_receipt_locked
trap 'rm -f "$signal"' EXIT
rm -f "$signal"

record_id=00000000-0000-4000-8000-000000000014
event_id=eeeeeeee-2222-4222-8222-222222222222

token=$(psql -X -Atqc "
  select encode(sha256(convert_to(jsonb_build_object(
    'id',i.id,'entity','item','title',i.title,
    'description',i.description,'created_at',i.created_at,
    'updated_at',i.updated_at,'deleted_at',i.deleted_at,
    'category_id',i.category_id,
    'template_version_id',i.template_version_id,
    'source_language',i.source_language,'attributes',i.attributes
  )::text,'UTF8')),'hex')
  from kovunela.items i where i.id='$record_id'::uuid
")
if [ "$(printf '%s' "$token" | wc -c)" -ne 64 ]; then
  echo 'No synthetic revision token found for concurrency test' >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 > /tmp/konvuela_receipt_edit_a.log 2>&1 <<SQL &
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
SELECT public.kv_sync_apply_verified_item_edit(
  '$event_id'::uuid,'$record_id'::uuid,
  'Verified edit once','Private payload',
  '{}'::jsonb,'$token'
);
\\! touch /tmp/konvuela_immutable_edit_receipt_locked
SELECT pg_sleep(3);
COMMIT;
SQL
first_pid=$!

for i in $(seq 1 60); do
  if [ -f "$signal" ]; then break; fi
  sleep 0.1
done
if [ ! -f "$signal" ]; then
  cat /tmp/konvuela_receipt_edit_a.log
  echo 'First verified edit never reached lock' >&2
  exit 1
fi

start_ms=$(date +%s%3N)
psql -X -v ON_ERROR_STOP=1 <<SQL
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
DO \$duplicate\$
DECLARE
  receipt jsonb;
BEGIN
  receipt := public.kv_sync_apply_verified_item_edit(
    '$event_id'::uuid,'$record_id'::uuid,
    'Verified edit once','Private payload',
    '{}'::jsonb,'$token'
  );
  IF receipt->>'replayed'<>'true' THEN
    RAISE EXCEPTION 'FAIL: concurrent edit replayed as a new edit';
  END IF;
END;
\$duplicate\$;
COMMIT;
SQL
elapsed_ms=$(( $(date +%s%3N) - start_ms ))
wait "$first_pid"
if [ "$elapsed_ms" -lt 1500 ]; then
  echo 'Concurrent edit retry did not wait for original commit' >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $verify$
BEGIN
  IF (SELECT count(*) FROM kovunela.verified_item_edit_receipts
    WHERE item_id='00000000-0000-4000-8000-000000000014')<>1 THEN
    RAISE EXCEPTION 'FAIL: duplicate edit receipt created';
  END IF;
  IF (SELECT count(*) FROM kovunela.personal_change_events
    WHERE record_id='00000000-0000-4000-8000-000000000014'
      AND document->>'title'='Verified edit once')<>1 THEN
    RAISE EXCEPTION 'FAIL: concurrent retry double-updated private item';
  END IF;
END;
$verify$;
SQL
echo 'PASS: concurrent identical offline edits reuse exactly one receipt'
