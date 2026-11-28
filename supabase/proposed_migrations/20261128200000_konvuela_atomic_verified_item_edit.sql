-- PROPOSED ONLY. NOT DEPLOYED. REQUIRES prior proposed 19:00 Save gate,
-- real restored backup, isolated Supabase staging tests and release review.
--
-- Explicit user Save: atomically validate the accepted factual fields,
-- enforce personal ownership, reject lost updates via the EXACT content
-- fingerprint returned by kv_sync_list_personal_page, modify the item,
-- then re-confirm the new private catalog candidate in the same transaction.
-- This RPC does NOT publish directly to the global Konvuela catalog.
--
-- For now the category and template version cannot change during editing:
-- doing so would require a separately validated template migration pathway.
create or replace function public.kv_update_verified_personal_item(
  p_item_id uuid,
  p_title text,
  p_description text,
  p_attributes jsonb,
  p_expected_revision_token text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_item kovunela.items%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_before_token text;
  v_after_token text;
  v_schema jsonb;
  v_presentation jsonb;
  v_field record;
  v_key text;
  v_settings jsonb;
  v_value jsonb;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_item_id is null or p_expected_revision_token is null
    or p_expected_revision_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Missing or invalid revision precondition'
      using errcode='22023';
  end if;
  if p_title is null or pg_catalog.char_length(pg_catalog.btrim(p_title))
    not between 1 and 200
    or p_description is null or pg_catalog.char_length(p_description)>5000
  then
    raise exception 'Invalid item title or description' using errcode='22023';
  end if;
  if p_attributes is null
    or pg_catalog.jsonb_typeof(p_attributes)<>'object'
    or pg_catalog.pg_column_size(p_attributes)>32768
  then
    raise exception 'Invalid typed item attributes' using errcode='22023';
  end if;

  -- Lock the actual item before comparing its revision or editing. The user
  -- must be its original creator AND owner of its personal workspace;
  -- household membership alone does not qualify for this personal API.
  select i.* into v_item
  from kovunela.items i
  join kovunela.workspaces w on w.id=i.workspace_id
  where i.id=p_item_id and i.created_by=v_uid
    and w.kind='personal' and w.created_by=v_uid
    and i.deleted_at is null
  for update of i;
  if not found then
    raise exception 'Item unavailable in personal workspace'
      using errcode='42501';
  end if;

  -- Must match JSONB structure of proposed 17:00 paginated personal reader.
  -- A content hash is a comparison token, not a monotonic revision counter.
  v_before := pg_catalog.jsonb_build_object(
    'id',v_item.id, 'entity','item',
    'title',v_item.title, 'description',v_item.description,
    'created_at',v_item.created_at, 'updated_at',v_item.updated_at,
    'deleted_at',v_item.deleted_at,
    'category_id',v_item.category_id,
    'template_version_id',v_item.template_version_id,
    'source_language',v_item.source_language,
    'attributes',v_item.attributes
  );
  v_before_token := pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(v_before::text,'UTF8')
    ),'hex'
  );
  if v_before_token is distinct from p_expected_revision_token then
    raise exception 'Edit conflict: retrieve the current item before saving'
      using errcode='P0001';
  end if;

  -- Validate exactly the same field types, required settings and choices
  -- enforced by the existing create_typed_personal_item function.
  if v_item.template_version_id is not null then
    select tv.field_schema,ot.presentation into v_schema,v_presentation
    from kovunela.template_versions tv
    join kovunela.object_templates ot
      on ot.id=tv.template_id and ot.workspace_id=tv.workspace_id
    where tv.id=v_item.template_version_id
      and tv.workspace_id=v_item.workspace_id;
    if v_schema is null or pg_catalog.jsonb_typeof(v_schema)<>'object' then
      raise exception 'Item template unavailable' using errcode='42501';
    end if;

    for v_field in select key,value from pg_catalog.jsonb_each(p_attributes) loop
      if not (v_schema ? v_field.key) then
        raise exception 'Unknown attribute: %', v_field.key
          using errcode='22023';
      end if;
      if (v_schema->>v_field.key='text'
          and pg_catalog.jsonb_typeof(v_field.value)<>'string')
        or (v_schema->>v_field.key='number'
          and pg_catalog.jsonb_typeof(v_field.value)<>'number')
        or (v_schema->>v_field.key='boolean'
          and pg_catalog.jsonb_typeof(v_field.value)<>'boolean')
        or (v_schema->>v_field.key='date' and
          (pg_catalog.jsonb_typeof(v_field.value)<>'string'
            or v_field.value #>> '{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'))
        or (v_schema->>v_field.key
            not in ('text','number','boolean','date'))
      then
        raise exception 'Attribute type mismatch: %', v_field.key
          using errcode='22023';
      end if;
    end loop;

    for v_key,v_settings in
      select key,value from pg_catalog.jsonb_each(
        coalesce(v_presentation,'{}'::jsonb)
      )
    loop
      v_value := p_attributes->v_key;
      if v_settings->>'required'='true' and (
        v_value is null or v_value='null'::jsonb or
        (pg_catalog.jsonb_typeof(v_value)='string'
          and pg_catalog.length(pg_catalog.btrim(v_value #>> '{}'))=0)
      ) then
        raise exception 'Required field missing: %', v_key
          using errcode='22023';
      end if;
      if v_settings ? 'choices' and v_value is not null
        and v_value<>'null'::jsonb
        and not exists (
          select 1 from pg_catalog.jsonb_array_elements(
            v_settings->'choices'
          ) allowed where allowed=v_value
        )
      then
        raise exception 'Invalid choice: %',v_key using errcode='22023';
      end if;
    end loop;
  elsif p_attributes <> '{}'::jsonb then
    raise exception 'Generic items cannot contain typed attributes'
      using errcode='22023';
  end if;

  -- This UPDATE does NOT auto-confirm through the proposed 19:00 trigger;
  -- only the following explicit call stages the newly verified revision.
  update kovunela.items
  set title=pg_catalog.btrim(p_title),
      description=p_description,
      attributes=p_attributes,
      updated_at=greatest(
        pg_catalog.clock_timestamp(), v_item.updated_at+interval '1 microsecond'
      )
  where id=v_item.id
  returning * into v_item;

  -- Existing internal confirmation RPC checks auth.uid() and created_by
  -- again. Its direct authenticated EXECUTE grant remains REVOKED.
  perform public.kv_confirm_item_catalog_contribution(v_item.id);

  v_after := pg_catalog.jsonb_build_object(
    'id',v_item.id, 'entity','item',
    'title',v_item.title, 'description',v_item.description,
    'created_at',v_item.created_at, 'updated_at',v_item.updated_at,
    'deleted_at',v_item.deleted_at,
    'category_id',v_item.category_id,
    'template_version_id',v_item.template_version_id,
    'source_language',v_item.source_language,
    'attributes',v_item.attributes
  );
  v_after_token := pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(v_after::text,'UTF8')
    ),'hex'
  );

  return pg_catalog.jsonb_build_object(
    'server_id',v_item.id,
    'revision_token',v_after_token,
    'verified_at',pg_catalog.clock_timestamp()
  );
end;
$$;

-- Protect the new SECURITY DEFINER function from default PUBLIC grants.
revoke all on function public.kv_update_verified_personal_item(
  uuid,text,text,jsonb,text
) from public,anon,authenticated;
grant execute on function public.kv_update_verified_personal_item(
  uuid,text,text,jsonb,text
) to authenticated;

-- Do NOT grant direct authenticated access to this older confirmation RPC:
-- the new update-and-verify RPC is the intended client entrypoint.
revoke all on function public.kv_confirm_item_catalog_contribution(uuid)
  from public,anon,authenticated;

comment on function public.kv_update_verified_personal_item(
  uuid,text,text,jsonb,text
) is 'Owner-scoped personal item Save with optimistic content token and atomic private catalog re-confirmation. Requires latest private cloud revision_token.';
