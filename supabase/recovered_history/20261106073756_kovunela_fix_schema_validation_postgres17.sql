create or replace function kovunela.create_personal_object_type(p_title text,p_fields jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_ws uuid;v_type uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_title is null or char_length(btrim(p_title)) not between 1 and 120
 or p_fields is null or jsonb_typeof(p_fields) <> 'object'
 or (select count(*) from jsonb_object_keys(p_fields))>30
 or pg_column_size(p_fields)>32768
 or exists(
   select 1 from jsonb_each(p_fields) f
   where f.key !~ '^[a-z][a-z0-9_]{0,63}$'
      or jsonb_typeof(f.value)<>'string'
      or (f.value #>> '{}') not in ('text','number','boolean','date')
 ) then
   raise exception 'Invalid field schema' using errcode='22023';
 end if;
 v_ws:=kovunela.ensure_personal_workspace();
 insert into kovunela.object_templates(workspace_id,title,created_by)
 values(v_ws,btrim(p_title),v_uid) returning id into v_type;
 insert into kovunela.template_versions(workspace_id,template_id,version,field_schema)
 values(v_ws,v_type,1,p_fields);
 return v_type;
end;$$;

create or replace function kovunela.create_typed_personal_item(
 p_title text,p_description text,p_category_id uuid,p_template_version_id uuid,p_attributes jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_ws uuid;v_schema jsonb;v_id uuid;v_field record;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_attributes is null or jsonb_typeof(p_attributes)<>'object'
 or pg_column_size(p_attributes)>32768
 then raise exception 'Invalid attributes' using errcode='22023'; end if;
 v_ws:=kovunela.ensure_personal_workspace();
 if p_category_id is not null and not exists(
  select 1 from kovunela.categories c where c.id=p_category_id and c.workspace_id=v_ws
 ) then raise exception 'Unknown category' using errcode='42501'; end if;
 if p_template_version_id is not null then
  select v.field_schema into v_schema from kovunela.template_versions v
   where v.id=p_template_version_id and v.workspace_id=v_ws;
  if v_schema is null then raise exception 'Unknown object type' using errcode='42501'; end if;
  for v_field in select key,value from jsonb_each(p_attributes) loop
    if not (v_schema ? v_field.key) then
      raise exception 'Unknown attribute' using errcode='22023';
    end if;
    if (v_schema->>v_field.key='text' and jsonb_typeof(v_field.value)<>'string')
       or (v_schema->>v_field.key='number' and jsonb_typeof(v_field.value)<>'number')
       or (v_schema->>v_field.key='boolean' and jsonb_typeof(v_field.value)<>'boolean')
       or (v_schema->>v_field.key='date' and
           (jsonb_typeof(v_field.value)<>'string'
            or v_field.value #>> '{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')) then
       raise exception 'Attribute type mismatch' using errcode='22023';
    end if;
  end loop;
 elsif p_attributes <> '{}'::jsonb then
   raise exception 'Attributes require an object type' using errcode='22023';
 end if;
 v_id:=kovunela.create_personal_item(p_title,p_description);
 update kovunela.items set category_id=p_category_id,
 template_version_id=p_template_version_id,attributes=p_attributes
 where id=v_id and workspace_id=v_ws;
 return v_id;
end;$$;