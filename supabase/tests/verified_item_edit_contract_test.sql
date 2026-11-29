\set ON_ERROR_STOP on
-- Runs after the existing synthetic SQL contract suite. The real production
-- functions are NOT invoked. These assertions validate the STAGED RPC.
do $permissions$
begin
  if has_function_privilege(
      'anon',
      'public.kv_update_verified_personal_item(uuid,text,text,jsonb,text)',
      'EXECUTE'
    ) then
    raise exception 'FAIL: anon can edit a private item';
  end if;
  if not has_function_privilege(
      'authenticated',
      'public.kv_update_verified_personal_item(uuid,text,text,jsonb,text)',
      'EXECUTE'
    ) then
    raise exception 'FAIL: authenticated edit RPC grant missing';
  end if;
  if has_function_privilege(
      'authenticated',
      'public.kv_confirm_item_catalog_contribution(uuid)',
      'EXECUTE'
    ) then
    raise exception 'FAIL: unguarded catalog confirmation callable by users';
  end if;
end;
$permissions$;

set role authenticated;
select set_config('request.jwt.claim.sub',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

do $verified_edit$
declare
  v_cursor uuid := null;
  v_page jsonb;
  v_row jsonb;
  v_id uuid;
  v_before text;
  v_saved jsonb;
  v_after text;
  v_recent jsonb;
  v_found boolean := false;
begin
  -- Find the same server revision_token provided by the paginated private
  -- reader to authenticated clients, without querying private tables.
  loop
    v_page := public.kv_sync_list_personal_page('item',v_cursor,100);
    select value into v_row from
      pg_catalog.jsonb_array_elements(v_page->'rows')
    where value->'attributes'->>'isbn'='9783161484100'
    limit 1;
    if v_row is not null then
      v_found := true;
      exit;
    end if;
    exit when v_page->>'has_more'='false';
    v_cursor := (v_page->>'next_cursor')::uuid;
  end loop;
  if not v_found then
    raise exception 'FAIL: verified book not found in personal pages';
  end if;
  v_id := (v_row->>'id')::uuid;
  v_before := v_row->>'revision_token';

  v_saved := public.kv_update_verified_personal_item(
    v_id, '  Korrigiertes Buch  ', 'Private Bearbeitungsnotiz',
    '{"isbn":"9783161484100","pages":351,"language":"de"}'::jsonb,
    v_before
  );
  v_after := v_saved->>'revision_token';
  if v_saved->>'server_id' is distinct from v_id::text
    or v_after is null or v_after=v_before
  then
    raise exception 'FAIL: verified edit did not change server revision';
  end if;
  -- The changed record is still personal and visible via the same reader.
  -- Large synthetic data require a paginated search again.
  v_cursor := null;
  v_recent := null;
  loop
    v_page := public.kv_sync_list_personal_page('item',v_cursor,100);
    select value into v_recent
    from pg_catalog.jsonb_array_elements(v_page->'rows')
    where value->>'id'=v_id::text
    limit 1;
    exit when v_recent is not null or v_page->>'has_more'='false';
    v_cursor := (v_page->>'next_cursor')::uuid;
  end loop;
  if v_recent->>'title'<>'Korrigiertes Buch'
    or v_recent->'attributes'->>'language'<>'de'
    or v_recent->'attributes'->>'pages'<>'351'
    or v_recent->>'description'<>'Private Bearbeitungsnotiz'
    or v_recent->>'revision_token'<>v_after
  then
    raise exception 'FAIL: saved fields/revision differ from the private reader';
  end if;

  -- A second device with the old revision may not overwrite this Save.
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'Overwritten by stale device','Stale',
      '{"isbn":"9783161484100"}'::jsonb,
      v_before
    );
    raise exception 'FAIL: stale revision accepted' using errcode='XX000';
  exception when sqlstate 'P0001' then null;
  end;

  -- Required ISBN, type, choice and allowlisted field constraints from the
  -- existing typed-template creation workflow are mirrored for editing.
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'No ISBN','Would be invalid',
      '{"pages":17}'::jsonb, v_after
    );
    raise exception 'FAIL: missing required ISBN accepted'
      using errcode='XX000';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'Wrong type','Would be invalid',
      '{"isbn":"9783161484100","pages":"seventeen"}'::jsonb, v_after
    );
    raise exception 'FAIL: wrong number type accepted'
      using errcode='XX000';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'Unknown field','Would be invalid',
      '{"isbn":"9783161484100","secret_notes":"Do not catalog"}'::jsonb,
      v_after
    );
    raise exception 'FAIL: unknown attribute accepted' using errcode='XX000';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'Invalid choice','Would be invalid',
      '{"isbn":"9783161484100","language":"fr"}'::jsonb, v_after
    );
    raise exception 'FAIL: invalid language choice accepted'
      using errcode='XX000';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.kv_update_verified_personal_item(
      v_id,'Oversized title','Would be invalid',
      '{"isbn":"9783161484100"}'::jsonb,
      repeat('f',64)
    );
    raise exception 'FAIL: stale precondition accepted'
      using errcode='XX000';
  exception when sqlstate 'P0001' then null;
  end;

  -- Every rejected save must leave the previously verified revision intact.
  -- A fresh read is needed to confirm; the earlier returned revision is still
  -- the content fingerprint of the actual authenticated server object.
  v_cursor := null;
  loop
    v_page := public.kv_sync_list_personal_page('item',v_cursor,100);
    select value into v_recent
      from pg_catalog.jsonb_array_elements(v_page->'rows')
    where value->>'id'=v_id::text limit 1;
    exit when v_recent is not null or v_page->>'has_more'='false';
    v_cursor := (v_page->>'next_cursor')::uuid;
  end loop;
  if v_recent->>'revision_token'<>v_after then
    raise exception 'FAIL: invalid edit altered the item';
  end if;
end;
$verified_edit$;

-- B is authenticated, but may not edit A's personal object, even if the
-- client guesses its ID and supplies a syntactically valid revision digest.
select set_config('request.jwt.claim.sub',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $not_owner$
begin
  begin
    perform public.kv_update_verified_personal_item(
      '00000000-0000-4000-8000-000000000003',
      'Foreign title','Private intrusion','{}'::jsonb,
      repeat('a',64)
    );
    raise exception 'FAIL: cross-user edit allowed' using errcode='XX000';
  exception when sqlstate '42501' then null;
  end;
end;
$not_owner$;

-- An unauthenticated request must not edit any user's private record.
select set_config('request.jwt.claim.sub','',false);
do $no_auth$
begin
  begin
    perform public.kv_update_verified_personal_item(
      '00000000-0000-4000-8000-000000000003',
      'Anonymous title','Intrusion','{}'::jsonb,repeat('a',64)
    );
    raise exception 'FAIL: unauthenticated edit allowed'
      using errcode='XX000';
  exception when sqlstate '28000' then null;
  end;
end;
$no_auth$;
reset role;

-- Confirm the complete server-side revision and confirmation timestamp are
-- synchronized. No personal item description is stored in the private queue.
do $confirmation$
declare
  v_item record;
  v_queue record;
begin
  select i.id,i.updated_at,i.title into v_item
  from kovunela.items i
  where i.title='Korrigiertes Buch';
  if v_item.id is null then
    raise exception 'FAIL: verified edit vanished';
  end if;
  select q.confirmed_item_updated_at,q.confirmed_at,q.state into v_queue
  from kovunela_catalog.contribution_queue q
  where q.item_id=v_item.id;
  if v_queue.confirmed_at is null or
     v_queue.confirmed_item_updated_at is distinct from v_item.updated_at or
     v_queue.state <> 'pending'
  then
    raise exception 'FAIL: atomic private catalog confirmation not committed';
  end if;
  if (select count(*) from kovunela.personal_change_events
      where record_id=v_item.id
        and document->>'title'='Korrigiertes Buch')<>1
  then
    raise exception 'FAIL: verified edit did not generate one private change';
  end if;
end;
$confirmation$;

\echo 'PASS: personal-only verified edit, stale revision, typed schema and atomic catalog confirmation'
