\set ON_ERROR_STOP on
-- Only a synthetic, isolated PostgreSQL test database is supported.
do $privileges$
begin
  if has_function_privilege(
    'anon',
    'public.kv_sync_apply_verified_item_edit(uuid,uuid,text,text,jsonb,text)',
    'EXECUTE'
  ) then
    raise exception 'FAIL: anon can invoke idempotent edit RPC';
  end if;
  if not has_function_privilege(
    'authenticated',
    'public.kv_sync_apply_verified_item_edit(uuid,uuid,text,text,jsonb,text)',
    'EXECUTE'
  ) then
    raise exception 'FAIL: authenticated edit RPC unavailable';
  end if;
  if has_function_privilege(
    'authenticated',
    'public.kv_update_verified_personal_item(uuid,text,text,jsonb,text)',
    'EXECUTE'
  ) then
    raise exception 'FAIL: edit RPC bypasses idempotency receipts';
  end if;
  if has_table_privilege(
    'authenticated','kovunela.verified_item_edit_receipts','SELECT'
  ) then
    raise exception 'FAIL: edit receipts publicly readable';
  end if;
end;
$privileges$;

set role authenticated;
select set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

do $test$
declare
  v_id uuid := '00000000-0000-4000-8000-000000000013';
  v_event uuid := 'dddddddd-1111-4111-8111-111111111111';
  v_token text;
  v_page jsonb;
  v_first jsonb;
  v_replay jsonb;
  v_after text;
begin
  v_page := public.kv_sync_list_personal_page('item',null,200);
  select value->>'revision_token' into v_token
  from pg_catalog.jsonb_array_elements(v_page->'rows')
  where value->>'id'=v_id::text
  limit 1;
  if v_token is null then
    raise exception 'FAIL: private revision is not available';
  end if;
  v_first := public.kv_sync_apply_verified_item_edit(
    v_event,v_id,'Idempotent verified edit','Private edited description',
    '{}'::jsonb,v_token
  );
  v_replay := public.kv_sync_apply_verified_item_edit(
    v_event,v_id,'Idempotent verified edit','Private edited description',
    '{}'::jsonb,v_token
  );
  v_after := v_first->>'revision_token';
  if v_first->>'replayed'<>'false'
    or v_replay->>'replayed'<>'true'
    or v_replay->>'revision_token'<>v_after
    or v_replay->>'server_id'<>v_id::text
  then
    raise exception 'FAIL: duplicate event does not replay exactly';
  end if;

  begin
    perform public.kv_sync_apply_verified_item_edit(
      v_event,v_id,'Changed payload','Private description',
      '{}'::jsonb,v_token
    );
    raise exception 'FAIL: same edit event ID accepted modified payload'
      using errcode='XX000';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.kv_sync_apply_verified_item_edit(
      'dddddddd-2222-4222-8222-222222222222',
      v_id,'Stale device','Overwrite attempt',
      '{}'::jsonb,v_token
    );
    raise exception 'FAIL: stale revision not rejected'
      using errcode='XX000';
  exception when sqlstate 'P0001' then null;
  end;
end;
$test$;

-- B is not the owner of A's private item.
select set_config('request.jwt.claim.sub',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $foreign$
begin
  begin
    perform public.kv_sync_apply_verified_item_edit(
      'eeeeeeee-1111-4111-8111-111111111111',
      '00000000-0000-4000-8000-000000000013',
      'Foreign edit','Not allowed','{}'::jsonb,
      repeat('a',64)
    );
    raise exception 'FAIL: foreign user wrote to another private workspace'
      using errcode='XX000';
  exception when sqlstate '42501' then null;
  end;
end;
$foreign$;
reset role;

do $verify$
declare
  v_id uuid := '00000000-0000-4000-8000-000000000013';
begin
  if (select count(*) from kovunela.verified_item_edit_receipts
      where item_id=v_id)<>1 then
    raise exception 'FAIL: duplicate/stale/foreign edit added receipts';
  end if;
  if (select count(*) from kovunela.personal_change_events
      where record_id=v_id
        and document->>'title'='Idempotent verified edit')<>1 then
    raise exception 'FAIL: duplicate edit generated multiple change events';
  end if;
  if (select count(*) from kovunela_catalog.contribution_queue
      where item_id=v_id
        and confirmed_item_updated_at=(
          select updated_at from kovunela.items where id=v_id
        ))<>1 then
    raise exception 'FAIL: queue not confirmed for the accepted edit';
  end if;
  if exists(
    select 1 from kovunela.items
    where id=v_id and title<>'Idempotent verified edit'
  ) then
    raise exception 'FAIL: stale edit changed the saved object';
  end if;
end;
$verify$;

\echo 'PASS: idempotent verified edit replay, ownership, conflict and queue atomicity'
