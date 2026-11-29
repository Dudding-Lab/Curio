-- Test the final state after the first nine ORIGINAL recorded migrations.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);
do $$
declare
  item uuid;
  collection uuid;
  template uuid;
  version uuid;
  category uuid;
begin
  collection := public.kv_create_personal_collection('A collection','');
  category := public.kv_create_personal_category('book','Book');
  template := public.kv_create_personal_object_type('Book','{"isbn":"text"}');
  select t.template_version_id into version
    from public.kv_list_personal_object_types() t where t.id=template;
  if version is null then raise exception 'Missing type'; end if;
  item := public.kv_create_typed_personal_item(
    'A book','',category,version,'{"isbn":"9780000000000"}');
  if not public.kv_add_personal_item_to_collection(item,collection) then
    raise exception 'Collection association failed';
  end if;
  if (select count(*) from public.kv_list_personal_items()) <> 1 then
    raise exception 'Unexpected personal item list';
  end if;
  begin
    perform public.kv_create_typed_personal_item(
      'Invalid','',category,version,'{"isbn":123}');
    raise exception 'Invalid type accepted';
  exception when invalid_parameter_value then null;
  end;
  perform set_config('test.kv_item',item::text,true);
  perform set_config('test.kv_collection',collection::text,true);
end $$;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
do $$
begin
  if exists (select 1 from public.kv_list_personal_items())
     or exists (select 1 from public.kv_list_personal_collections())
     or exists (select 1 from public.kv_list_personal_object_types()) then
    raise exception 'Foreign account list leaked';
  end if;
  begin
    perform public.kv_add_personal_item_to_collection(
      current_setting('test.kv_item')::uuid,current_setting('test.kv_collection')::uuid);
    raise exception 'Foreign association accepted';
  exception when insufficient_privilege then null;
  end;
end $$;
set local role anon;
do $$
begin
  begin
    perform public.kv_list_personal_items();
    raise exception 'Anonymous list accepted';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
