
create or replace function kovunela.create_typed_personal_item(
 p_title text,p_description text,p_category_id uuid,p_template_version_id uuid,p_attributes jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_uid uuid:=auth.uid();
 v_ws uuid;
 v_schema jsonb;
 v_presentation jsonb;
 v_id uuid;
 v_field record;
 v_key text;
 v_settings jsonb;
 v_value jsonb;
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
  select v.field_schema,t.presentation into v_schema,v_presentation
  from kovunela.template_versions v
  join kovunela.object_templates t on t.id=v.template_id and t.workspace_id=v.workspace_id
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

  for v_key,v_settings in select key,value from jsonb_each(v_presentation) loop
    v_value:=p_attributes->v_key;
    if v_settings->>'required'='true' and (
      v_value is null or v_value='null'::jsonb or
      (jsonb_typeof(v_value)='string' and length(btrim(v_value #>> '{}'))=0)
    ) then
      raise exception 'Required field missing: %',v_key using errcode='22023';
    end if;
    if v_settings ? 'choices' and v_value is not null and v_value<>'null'::jsonb
      and not exists(
        select 1 from jsonb_array_elements(v_settings->'choices') allowed
        where allowed=v_value
      )
    then
      raise exception 'Invalid choice: %',v_key using errcode='22023';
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
