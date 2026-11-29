-- Disposable database only. Verify the extended prefix after version 20261106132320.
begin;
-- Synthetic catalog rows; never reuse production data.
insert into kovunela_catalog.sources(id,source_code,source_label,license_label,
    reuse_allowed,reviewed_at,attribution_required) values
  ('11111111-1111-4111-8111-111111111111','fixture_allowed','Synthetic source','Test only',true,now(),false),
  ('22222222-2222-4222-8222-222222222222','fixture_blocked','Synthetic source','Test only',true,now(),true);
insert into kovunela_catalog.entities(id,object_type,status) values
  ('33333333-3333-4333-8333-333333333333','book','approved'),
  ('44444444-4444-4444-8444-444444444444','book','draft');
insert into kovunela_catalog.identifiers(entity_id,identifier_type,identifier_value) values
  ('33333333-3333-4333-8333-333333333333','isbn13','9780306406157'),
  ('44444444-4444-4444-8444-444444444444','isbn13','9780140328721');
insert into kovunela_catalog.facts(entity_id,source_id,field_key,field_value,status) values
  ('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','title','"Synthetic title"','approved'),
  ('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','description','"Excluded description"','approved'),
  ('33333333-3333-4333-8333-333333333333','22222222-2222-4222-8222-222222222222','author','"Attribution-required author"','approved'),
  ('44444444-4444-4444-8444-444444444444','11111111-1111-4111-8111-111111111111','title','"Draft title"','approved');
set local role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);
do $$
declare
  v_standard uuid;
  v_template uuid;
  v_version uuid;
  v_result jsonb;
begin
  select id into v_standard from public.kv_list_standard_templates() where code='book';
  if v_standard is null then raise exception 'Standard book template missing'; end if;
  v_template := public.kv_derive_standard_template(v_standard,'Synthetic book','{"shelf":"text"}');
  select template_version_id into v_version from public.kv_list_personal_object_types() where id=v_template;
  if v_version is null then raise exception 'Missing derived version'; end if;
  if not public.kv_configure_personal_template(v_template,'{"isbn":{"required":true},"language":{"choices":["de","en"]}}') then
    raise exception 'Presentation setup failed';
  end if;
  begin
    perform public.kv_create_typed_personal_item('Missing ISBN','',null,v_version,'{"language":"de"}');
    raise exception 'Required field accepted missing value';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.kv_create_typed_personal_item('Bad choice','',null,v_version,'{"isbn":"9780306406157","language":"xx"}');
    raise exception 'Invalid choice accepted';
  exception when invalid_parameter_value then null;
  end;
  perform public.kv_create_typed_personal_item('Synthetic book','',null,v_version,'{"isbn":"9780306406157","language":"de","shelf":"A"}');
  for i in 1..5 loop
    if not public.kv_reserve_vision_quota() then raise exception 'Quota rejected too early'; end if;
  end loop;
  if public.kv_reserve_vision_quota() then raise exception 'Sixth quota accepted'; end if;
  v_result := public.kv_catalog_lookup('isbn13','9780306406157');
  if v_result is null or v_result->>'title' <> 'Synthetic title'
     or v_result->'attributes' ? 'description' or v_result->'attributes' ? 'author' then
    raise exception 'Catalog visibility/attribution filter failure';
  end if;
  if public.kv_catalog_lookup('isbn13','9780140328721') is not null then
    raise exception 'Draft catalog entry leaked';
  end if;
  begin
    perform count(*) from kovunela_catalog.facts;
    raise exception 'Direct private catalog table accessible';
  exception when insufficient_privilege then null;
  end;
  perform set_config('test.kv_template',v_template::text,true);
end $$;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
do $$
begin
  if not public.kv_reserve_vision_quota() then raise exception 'Quota not account-specific'; end if;
  if public.kv_get_personal_template_presentation(current_setting('test.kv_template')::uuid) is not null then
    raise exception 'Foreign template presentation leaked';
  end if;
  if public.kv_catalog_lookup('isbn13','9780306406157')->>'title' <> 'Synthetic title' then
    raise exception 'Approved shared catalog not available to second account';
  end if;
end $$;
set local role anon;
do $$
begin
  begin
    perform public.kv_catalog_lookup('isbn13','9780306406157');
    raise exception 'Anonymous catalog RPC accepted';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
