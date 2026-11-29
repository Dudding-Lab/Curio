\set ON_ERROR_STOP on
-- Executed on an EPHEMERAL CI database only, never on a real Supabase project.
-- The test asserts the proposed functions' SQL behavior against synthetic
-- auth + workspaces + create functions, not against production migrations.
do $assert$
begin
  if has_function_privilege(
    'anon','public.kv_sync_apply_create(uuid,text,jsonb)','EXECUTE'
  ) or has_function_privilege(
    'anon','public.kv_sync_list_personal_page(text,uuid,integer)','EXECUTE'
  ) or has_function_privilege(
    'anon','public.kv_sync_read_personal_changes(text,text,integer)','EXECUTE'
  ) then
    raise exception 'FAIL: anon must not execute private RPCs';
  end if;
  if has_table_privilege('authenticated','kovunela.sync_receipts','SELECT')
    or has_table_privilege('authenticated','kovunela.personal_change_events','SELECT')
    or has_table_privilege('authenticated','kovunela.personal_change_counters','SELECT')
  then
    raise exception 'FAIL: authenticated clients must not SELECT private sync tables';
  end if;
  if not has_function_privilege(
    'authenticated','public.kv_sync_apply_create(uuid,text,jsonb)','EXECUTE'
  ) or not has_function_privilege(
    'authenticated','public.kv_sync_list_personal_page(text,uuid,integer)','EXECUTE'
  ) or not has_function_privilege(
    'authenticated','public.kv_sync_read_personal_changes(text,text,integer)','EXECUTE'
  ) then
    raise exception 'FAIL: authenticated RPC grants missing';
  end if;
end;
$assert$;

-- Simulate a valid JWT role and subject in this purely synthetic database.
set role authenticated;
select set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

do $test$
declare
  v_event uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  v_payload jsonb;
  v_first jsonb;
  v_replay jsonb;
begin
  v_payload := jsonb_build_object(
    'id',v_event,'title','Sammlung A','description','Nur privat'
  );
  v_first := public.kv_sync_apply_create(
    v_event,'personal_collection_create',v_payload
  );
  v_replay := public.kv_sync_apply_create(
    v_event,'personal_collection_create',v_payload
  );
  if v_first->>'server_id' is distinct from v_replay->>'server_id'
    or v_first->>'replayed' <> 'false'
    or v_replay->>'replayed' <> 'true'
  then
    raise exception 'FAIL: same event did not replay the same receipt';
  end if;

  begin
    perform public.kv_sync_apply_create(
      v_event,'personal_collection_create',
      jsonb_set(v_payload,'{title}','"Changed data"')
    );
    raise exception 'FAIL: changed event payload was accepted';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.kv_sync_apply_create(
      v_event,'verified_item_create',v_payload
    );
    raise exception 'FAIL: changed event kind was accepted';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.kv_sync_apply_create(
      v_event,'verified_item_create',
      jsonb_build_object(
        'id',v_event,'title','Book','description','Private note',
        'standard_code','book','attributes',jsonb_build_object('pages',5)
      )
    );
    raise exception 'FAIL: unverified item was accepted';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.kv_sync_apply_create(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      'verified_item_create',
      jsonb_build_object(
        'id','dddddddd-dddd-4ddd-8ddd-dddddddddddd',
        'title','Generic','description','Private note',
        'standard_code','local_generic',
        'verified_at','2026-11-28T00:00:00Z',
        'attributes',jsonb_build_object('pages',5)
      )
    );
    raise exception 'FAIL: typed attributes for generic item were accepted';
  exception when sqlstate '22023' then null;
  end;
end;
$test$;

do $test$
declare
  v_event uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_payload jsonb;
  v_first jsonb;
  v_replay jsonb;
begin
  v_payload := jsonb_build_object(
    'id',v_event,'title','Buch A','description','Private note',
    'standard_code','book','verified_at','2026-11-28T00:00:00Z',
    'attributes',jsonb_build_object('isbn','9783161484100')
  );
  v_first := public.kv_sync_apply_create(
    v_event,'verified_item_create',v_payload
  );
  v_replay := public.kv_sync_apply_create(
    v_event,'verified_item_create',v_payload
  );
  if v_first->>'server_id' is distinct from v_replay->>'server_id'
    or v_replay->>'replayed'<>'true'
  then
    raise exception 'FAIL: verified typed item duplicate';
  end if;
end;
$test$;

-- A different user can use the SAME client-generated event UUID but gets
-- a different private server UUID. Neither receipt nor item is reused.
select set_config('request.jwt.claim.sub',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $test$
declare
  v_receipt jsonb;
begin
  v_receipt := public.kv_sync_apply_create(
    'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
    'personal_collection_create',
    jsonb_build_object(
      'id','cccccccc-cccc-4ccc-8ccc-cccccccccccc',
      'title','Sammlung A','description','Nur privat'
    )
  );
  if v_receipt->>'replayed'<>'false' then
    raise exception 'FAIL: client event dedupe crosses user boundaries';
  end if;
  if jsonb_array_length(
    public.kv_sync_list_personal_page('item',null,100)->'rows'
  ) <> 0 then
    raise exception 'FAIL: user B can see user A personal item';
  end if;
end;
$test$;

-- Switch back to A and verify typed-item visibility.
select set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $test$
declare
  v_page jsonb;
begin
  v_page := public.kv_sync_list_personal_page('item',null,100);
  if jsonb_array_length(v_page->'rows')<>1 then
    raise exception 'FAIL: user A personal item not visible';
  end if;
  if v_page->'rows'->0->'attributes'->>'isbn'<>'9783161484100' then
    raise exception 'FAIL: typed item attributes missing from page';
  end if;

  begin
    perform public.kv_sync_list_personal_page('item',null,201);
    raise exception 'FAIL: oversized page accepted';
  exception when sqlstate '22023' then null;
  end;
end;
$test$;

reset role;

-- Generate 205 synthetic user-A items; their triggers also exercise the
-- change journal, alongside the two wrapper-created personal records.
insert into kovunela.items(
  id, workspace_id, title, description, created_by, attributes
)
select
  ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
  'aaaaaaaa-0000-4000-8000-000000000001'::uuid,
  'Synthetic A '||i, 'Synthetic personal description',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid,
  jsonb_build_object('pages',i)
from generate_series(1,205) i;

set role authenticated;
select set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $test$
declare
  v_cursor uuid := null;
  v_response jsonb;
  v_total integer := 0;
  v_pages integer := 0;
  v_until text;
  v_after text := '0';
  v_next text;
  v_seen integer := 0;
  v_feed jsonb;
begin
  loop
    v_response := public.kv_sync_list_personal_page(
      'item',v_cursor,100
    );
    v_total := v_total +
      jsonb_array_length(v_response->'rows');
    v_pages := v_pages+1;
    exit when v_response->>'has_more'='false';
    v_cursor := (v_response->>'next_cursor')::uuid;
    if v_pages>10 then raise exception 'FAIL: paging never terminates'; end if;
  end loop;
  if v_total<>206 or v_pages<>3 then
    raise exception 'FAIL: item pagination count %, pages %',v_total,v_pages;
  end if;

  -- The first server reply fixes a high-water mark for all next pages.
  loop
    v_feed := public.kv_sync_read_personal_changes(v_after,v_until,100);
    if v_until is null then v_until := v_feed->>'until_seq'; end if;
    v_seen := v_seen+jsonb_array_length(v_feed->'events');
    v_next := v_feed->>'next_seq';
    if v_next::bigint < v_after::bigint then
      raise exception 'FAIL: change cursor went backwards';
    end if;
    v_after := v_next;
    exit when v_feed->>'has_more'='false';
  end loop;
  if v_seen<>207 or v_after<>v_until then
    raise exception 'FAIL: feed 207 events expected, saw % through %',
      v_seen,v_after;
  end if;
end;
$test$;
reset role;

-- Product requirement: the user's Save verifies accepted facts.
-- Subsequent background changes must NOT silently re-verify a catalog item.
-- The staged trigger migration (19000) still performs deletion cleanup.
do $verification_guard$
declare
  v_id uuid := '00000000-0000-4000-8000-000000000003';
  v_confirmed timestamptz;
  v_confirmed_version timestamptz;
  v_later timestamptz := clock_timestamp()+interval '2 seconds';
begin
  select confirmed_at,confirmed_item_updated_at
    into v_confirmed,v_confirmed_version
  from kovunela_catalog.contribution_queue where item_id=v_id;
  if v_confirmed is null then
    raise exception 'FAIL: synthetic initial Save did not enqueue';
  end if;

  update kovunela.items set
    title = 'Unverified background mutation',
    updated_at = v_later
  where id=v_id;

  if not exists (
    select 1 from kovunela_catalog.contribution_queue q
    where q.item_id=v_id
      and q.confirmed_at=v_confirmed
      and q.confirmed_item_updated_at=v_confirmed_version
      and q.confirmed_item_updated_at is distinct from v_later
  ) then
    raise exception 'FAIL: background update silently reverified candidate';
  end if;

  -- A soft deletion followed by a background restore must stay unconfirmed.
  update kovunela.items set deleted_at=now()
    where id='00000000-0000-4000-8000-000000000005';
  if exists (select 1 from kovunela_catalog.contribution_queue
    where item_id='00000000-0000-4000-8000-000000000005') then
    raise exception 'FAIL: soft-deleted candidate remains queued';
  end if;

  update kovunela.items set deleted_at=null
    where id='00000000-0000-4000-8000-000000000005';
  if exists (select 1 from kovunela_catalog.contribution_queue
    where item_id='00000000-0000-4000-8000-000000000005') then
    raise exception 'FAIL: background restore silently reverified item';
  end if;
end;
$verification_guard$;

-- Explicit soft-delete and hard-delete operations both appear in the feed.
update kovunela.items set deleted_at=now()
where id='00000000-0000-4000-8000-000000000001';
delete from kovunela.items
where id='00000000-0000-4000-8000-000000000002';

do $test$
declare
  v_ws uuid := 'aaaaaaaa-0000-4000-8000-000000000001';
  v_event jsonb;
  v_before bigint;
  v_after bigint;
begin
  select document into v_event
  from kovunela.personal_change_events
  where workspace_id=v_ws
  order by seq desc limit 1;
  if v_event->>'deleted_at' is null or v_event ? 'attributes'
    or v_event ? 'description' or v_event->>'entity'<>'item'
  then
    raise exception 'FAIL: hard delete did not emit minimal tombstone';
  end if;

  -- A failed transaction must not advance the per-workspace counter.
  select last_seq into v_before
  from kovunela.personal_change_counters where workspace_id=v_ws;
  begin
    insert into kovunela.collections(workspace_id,title,description,created_by)
    values(v_ws,'Will rollback','private',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
    raise exception 'Intentional test rollback';
  exception when others then null;
  end;
  select last_seq into v_after
  from kovunela.personal_change_counters where workspace_id=v_ws;
  if v_before<>v_after then
    raise exception 'FAIL: aborted transaction leaked sequence';
  end if;
  if exists(
    select 1 from kovunela.collections where title='Will rollback'
  ) then
    raise exception 'FAIL: aborted transaction persisted changes';
  end if;
end;
$test$;

-- Real production catalog queue trigger is included in the fixture.
-- Saving a verified typed item enqueues an ID-only candidate; a soft delete
-- or a FK-cascaded hard delete removes the candidate. This DOES NOT prove
-- that downstream catalog processors never publish personal attributes.
do $catalog_test$
declare
  v_id uuid := '00000000-0000-4000-8000-000000000001';
  v_soft_count integer;
  v_hard_count integer;
begin
  if not exists(
    select 1 from kovunela_catalog.contribution_queue q
    where q.item_id = (
      select server_id from kovunela.sync_receipts
      where user_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
        and event_id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
    ) and q.confirmed_at is not null
  ) then
    raise exception 'FAIL: explicit verified item Save did not enqueue';
  end if;
  if exists(
    select 1 from kovunela_catalog.contribution_queue where item_id=v_id
  ) then
    raise exception 'FAIL: soft deleted item still staged for catalog';
  end if;
  if exists(
    select 1 from kovunela_catalog.contribution_queue
    where item_id='00000000-0000-4000-8000-000000000002'
  ) then
    raise exception 'FAIL: hard deleted item still staged for catalog';
  end if;
  if has_table_privilege(
    'authenticated','kovunela_catalog.contribution_queue','SELECT'
  ) then
    raise exception 'FAIL: catalog queue SELECT visible to authenticated';
  end if;
end;
$catalog_test$;

-- Assert the idempotent ledger belongs to TWO private users but carries no
-- item descriptions or unfiltered global catalogue payload.
do $test$
declare
  v_first uuid;
  v_second uuid;
begin
  if (select count(*) from kovunela.sync_receipts
      where event_id='cccccccc-cccc-4ccc-8ccc-cccccccccccc')<>2 then
    raise exception 'FAIL: per-user idempotent receipts not isolated';
  end if;
  select server_id into v_first from kovunela.sync_receipts
    where user_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and
    event_id='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  select server_id into v_second from kovunela.sync_receipts
    where user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and
    event_id='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if v_first=v_second then
    raise exception 'FAIL: users share a private server record';
  end if;
end;
$test$;
\echo 'PASS: synthetic sync SQL contracts, two-user scope, paging, tombstones, rollback'
