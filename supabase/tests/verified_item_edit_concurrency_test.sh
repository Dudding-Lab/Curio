#!/usr/bin/env bash
# Synthetic CI PostgreSQL only. Never connect this to production Supabase.
set -euo pipefail
signal=/tmp/konvuela_verified_edit_locked
trap 'rm -f "$signal"' EXIT
rm -f "$signal"

revision_query() {
  local record_id="$1"
  psql -X -Atqc "
    select encode(sha256(convert_to(jsonb_build_object(
      'id',i.id,'entity','item','title',i.title,
      'description',i.description,'created_at',i.created_at,
      'updated_at',i.updated_at,'deleted_at',i.deleted_at,
      'category_id',i.category_id,
      'template_version_id',i.template_version_id,
      'source_language',i.source_language,'attributes',i.attributes
    )::text,'UTF8')),'hex')
    from kovunela.items i where i.id='$record_id'::uuid
  "
}

item_id=00000000-0000-4000-8000-000000000010
token="$(revision_query "$item_id")"
if [ "$(printf '%s' "$token" | wc -c)" -ne 64 ]; then
  echo 'Synthetic revision token missing' >&2
  exit 1
fi

# Device A commits a reviewed edit but holds the item row lock for 3 seconds.
psql -X -v ON_ERROR_STOP=1 > /tmp/konvuela_editor_a.log 2>&1 <<SQL &
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
SELECT public.kv_update_verified_personal_item(
  '$item_id'::uuid,'Verified device A','Private note A',
  '{}'::jsonb,'$token'
);
\\! touch /tmp/konvuela_verified_edit_locked
SELECT pg_sleep(3);
COMMIT;
SQL
first_pid=$!
for i in $(seq 1 60); do
  if [ -f "$signal" ]; then break; fi
  sleep 0.1
done
if [ ! -f "$signal" ]; then
  cat /tmp/konvuela_editor_a.log
  echo 'First editor never acquired the row lock' >&2
  exit 1
fi

start_ms=$(date +%s%3N)
psql -X -v ON_ERROR_STOP=1 <<SQL
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
DO \$conflict\$
BEGIN
  BEGIN
    PERFORM public.kv_update_verified_personal_item(
      '$item_id'::uuid,'Stale device B','Private note B',
      '{}'::jsonb,'$token'
    );
    RAISE EXCEPTION 'FAIL: a stale editor overwrote newer data'
      USING ERRCODE='XX000';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN NULL;
  END;
END;
\$conflict\$;
COMMIT;
SQL
elapsed_ms=$(( $(date +%s%3N) - start_ms ))
wait "$first_pid"
if [ "$elapsed_ms" -lt 1500 ]; then
  echo 'Second editor did not wait for the first transaction' >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $check$
BEGIN
  IF (SELECT title FROM kovunela.items
      WHERE id='00000000-0000-4000-8000-000000000010')
    <> 'Verified device A' THEN
    RAISE EXCEPTION 'FAIL: stale editor overwrote the winning edit';
  END IF;
  IF (SELECT count(*) FROM kovunela.personal_change_events
      WHERE record_id='00000000-0000-4000-8000-000000000010'
        AND document->>'title'='Verified device A') <> 1 THEN
    RAISE EXCEPTION 'FAIL: winning edit not recorded once';
  END IF;
  IF EXISTS (SELECT 1 FROM kovunela.personal_change_events
      WHERE document->>'title'='Stale device B') THEN
    RAISE EXCEPTION 'FAIL: stale edit leaked into private journal';
  END IF;
END;
$check$;
SQL

# A catalog confirmation failure must roll back the earlier object edit AND
# the row written by the private change-feed trigger in that transaction.
psql -X -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION kovunela_catalog.reject_test_confirmation()
RETURNS trigger LANGUAGE plpgsql AS $reject$
BEGIN
  IF NEW.item_id='00000000-0000-4000-8000-000000000011'::uuid THEN
    RAISE EXCEPTION 'Synthetic catalog queue outage'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$reject$;
CREATE TRIGGER reject_test_confirmation
BEFORE INSERT OR UPDATE ON kovunela_catalog.contribution_queue
FOR EACH ROW EXECUTE FUNCTION kovunela_catalog.reject_test_confirmation();
SQL

rollback_id=00000000-0000-4000-8000-000000000011
rollback_token="$(revision_query "$rollback_id")"
psql -X -v ON_ERROR_STOP=1 <<SQL
BEGIN;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
DO \$rollback\$
BEGIN
  BEGIN
    PERFORM public.kv_update_verified_personal_item(
      '$rollback_id'::uuid,'Should roll back completely',
      'Private rollback note','{}'::jsonb,'$rollback_token'
    );
    RAISE EXCEPTION 'FAIL: broken queue confirmation was accepted'
      USING ERRCODE='XX000';
  EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
  END;
END;
\$rollback\$;
COMMIT;
SQL

psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $check$
BEGIN
  IF (SELECT title FROM kovunela.items
      WHERE id='00000000-0000-4000-8000-000000000011')
      <> 'Synthetic A 11' THEN
    RAISE EXCEPTION 'FAIL: verified item edit survived queue rollback';
  END IF;
  IF EXISTS (
    SELECT 1 FROM kovunela.personal_change_events
    WHERE record_id='00000000-0000-4000-8000-000000000011'
      AND document->>'title'='Should roll back completely'
  ) THEN
    RAISE EXCEPTION 'FAIL: failed edit leaked into private journal';
  END IF;
END;
$check$;
DROP TRIGGER reject_test_confirmation
  ON kovunela_catalog.contribution_queue;
DROP FUNCTION kovunela_catalog.reject_test_confirmation();
SQL

echo 'PASS: concurrent stale edit rejected, queue failure rolls back item and journal'
