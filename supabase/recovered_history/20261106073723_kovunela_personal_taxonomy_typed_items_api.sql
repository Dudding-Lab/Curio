
create function kovunela.create_personal_category(p_code text,p_label text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_ws uuid;v_id uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_code is null or p_code !~ '^[a-z][a-z0-9_]{0,63}$'
   or p_label is null or char_length(btrim(p_label)) not between 1 and 120 then
   raise exception 'Invalid category' using errcode='22023';
 end if;
 v_ws:=kovunela.ensure_personal_workspace();
 insert into kovunela.categories(workspace_id,code,label)
 values(v_ws,p_code,btrim(p_label)) returning id into v_id;
 return v_id;
end; $$;

create function kovunela.list_personal_categories()
returns table(id uuid,code text,label text)
language sql stable security definer set search_path=''
as $$
 select c.id,c.code,c.label from kovunela.categories c
 join kovunela.workspaces w on w.id=c.workspace_id
 where auth.uid() is not null and w.kind='personal' and w.created_by=auth.uid()
 order by c.label,c.id limit 100
$$;

create function kovunela.create_personal_object_type(p_title text,p_fields jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_ws uuid;v_type uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_title is null or char_length(btrim(p_title)) not between 1 and 120
 or p_fields is null or jsonb_typeof(p_fields) <> 'object'
 or jsonb_object_length(p_fields)>30
 or pg_column_size(p_fields)>32768
 or exists(
   select 1 from jsonb_each(p_fields) f
   where f.key !~ '^[a-z][a-z0-9_]{0,63}$'
      or jsonb_typeof(f.value)<>'string'
      or trim(both '"' from f.value::text) not in ('text','number','boolean','date')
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

create function kovunela.list_personal_object_types()
returns table(id uuid,title text,template_version_id uuid,field_schema jsonb)
language sql stable security definer set search_path=''
as $$
 select t.id,t.title,v.id,v.field_schema
 from kovunela.object_templates t
 join kovunela.workspaces w on w.id=t.workspace_id
 join kovunela.template_versions v on v.template_id=t.id and v.workspace_id=t.workspace_id
 where auth.uid() is not null and w.kind='personal' and w.created_by=auth.uid()
 and v.version=(select max(v2.version) from kovunela.template_versions v2 where v2.template_id=t.id)
 order by t.title,t.id limit 100
$$;

create function kovunela.create_typed_personal_item(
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
            or v_field.value #>> '{}' !~ '^\d{4}-\d{2}-\d{2}$')) then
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

create function public.kv_create_personal_category(p_code text,p_label text)
returns uuid language sql security invoker set search_path=''
as $$ select kovunela.create_personal_category(p_code,p_label) $$;
create function public.kv_list_personal_categories()
returns table(id uuid,code text,label text)
language sql stable security invoker set search_path=''
as $$ select * from kovunela.list_personal_categories() $$;
create function public.kv_create_personal_object_type(p_title text,p_fields jsonb)
returns uuid language sql security invoker set search_path=''
as $$ select kovunela.create_personal_object_type(p_title,p_fields) $$;
create function public.kv_list_personal_object_types()
returns table(id uuid,title text,template_version_id uuid,field_schema jsonb)
language sql stable security invoker set search_path=''
as $$ select * from kovunela.list_personal_object_types() $$;
create function public.kv_create_typed_personal_item(
 p_title text,p_description text,p_category_id uuid,p_template_version_id uuid,p_attributes jsonb)
returns uuid language sql security invoker set search_path=''
as $$ select kovunela.create_typed_personal_item(
 p_title,p_description,p_category_id,p_template_version_id,p_attributes) $$;
revoke execute on function kovunela.create_personal_category(text,text),
 kovunela.list_personal_categories(),kovunela.create_personal_object_type(text,jsonb),
 kovunela.list_personal_object_types(),
 kovunela.create_typed_personal_item(text,text,uuid,uuid,jsonb),
 public.kv_create_personal_category(text,text),
 public.kv_list_personal_categories(),
 public.kv_create_personal_object_type(text,jsonb),
 public.kv_list_personal_object_types(),
 public.kv_create_typed_personal_item(text,text,uuid,uuid,jsonb)
 from public,anon;
grant execute on function kovunela.create_personal_category(text,text),
 kovunela.list_personal_categories(),kovunela.create_personal_object_type(text,jsonb),
 kovunela.list_personal_object_types(),
 kovunela.create_typed_personal_item(text,text,uuid,uuid,jsonb),
 public.kv_create_personal_category(text,text),
 public.kv_list_personal_categories(),
 public.kv_create_personal_object_type(text,jsonb),
 public.kv_list_personal_object_types(),
 public.kv_create_typed_personal_item(text,text,uuid,uuid,jsonb)
 to authenticated;