
alter table kovunela.object_templates
 add column presentation jsonb not null default '{}'::jsonb
 check(jsonb_typeof(presentation)='object' and pg_column_size(presentation)<=32768);

create function kovunela.configure_personal_template(p_template_id uuid,p_presentation jsonb)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_schema jsonb;v_field record;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_presentation is null or jsonb_typeof(p_presentation)<>'object'
 or pg_column_size(p_presentation)>32768 then
   raise exception 'Invalid field presentation' using errcode='22023';
 end if;
 select v.field_schema into v_schema
 from kovunela.object_templates t
 join kovunela.workspaces w on w.id=t.workspace_id
 join kovunela.template_versions v on v.template_id=t.id and v.workspace_id=t.workspace_id
 where t.id=p_template_id and t.created_by=v_uid
 and w.kind='personal' and w.created_by=v_uid
 order by v.version desc limit 1;
 if v_schema is null then raise exception 'Template not owned' using errcode='42501'; end if;

 for v_field in select key,value from jsonb_each(p_presentation) loop
  if not (v_schema ? v_field.key) or jsonb_typeof(v_field.value)<>'object'
    or exists(select 1 from jsonb_object_keys(v_field.value) k
              where k not in ('label','hidden','order'))
    or (v_field.value ? 'label' and
       (jsonb_typeof(v_field.value->'label')<>'string' or
       char_length(btrim(v_field.value->>'label')) not between 1 and 120))
    or (v_field.value ? 'hidden' and jsonb_typeof(v_field.value->'hidden')<>'boolean')
    or (v_field.value ? 'order' and
       (jsonb_typeof(v_field.value->'order')<>'number' or
        (v_field.value->>'order')::numeric not between 0 and 999 or
        (v_field.value->>'order')::numeric <> trunc((v_field.value->>'order')::numeric)))
  then raise exception 'Invalid field setting' using errcode='22023'; end if;
 end loop;
 update kovunela.object_templates t set presentation=p_presentation
 where t.id=p_template_id;
 return true;
end;$$;

create function kovunela.get_personal_template_presentation(p_template_id uuid)
returns jsonb language sql stable security definer set search_path=''
as $$
 select t.presentation from kovunela.object_templates t
 join kovunela.workspaces w on w.id=t.workspace_id
 where auth.uid() is not null and t.id=p_template_id and t.created_by=auth.uid()
 and w.kind='personal' and w.created_by=auth.uid()
$$;

create function kovunela.revoke_personal_template_share(p_template_id uuid,p_target_workspace_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_count integer;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists (
   select 1 from kovunela.object_templates t
   join kovunela.workspaces w on w.id=t.workspace_id
   where t.id=p_template_id and t.created_by=v_uid
   and w.kind='personal' and w.created_by=v_uid
 ) then raise exception 'Template not owned' using errcode='42501'; end if;
 delete from kovunela.template_shares
 where template_id=p_template_id and target_workspace_id=p_target_workspace_id;
 get diagnostics v_count = row_count;
 return v_count>0;
end;$$;

create function public.kv_configure_personal_template(p_template_id uuid,p_presentation jsonb)
returns boolean language sql security invoker set search_path=''
as $$select kovunela.configure_personal_template(p_template_id,p_presentation)$$;
create function public.kv_get_personal_template_presentation(p_template_id uuid)
returns jsonb language sql stable security invoker set search_path=''
as $$select kovunela.get_personal_template_presentation(p_template_id)$$;
create function public.kv_revoke_personal_template_share(p_template_id uuid,p_target_workspace_id uuid)
returns boolean language sql security invoker set search_path=''
as $$select kovunela.revoke_personal_template_share(p_template_id,p_target_workspace_id)$$;

revoke execute on function kovunela.configure_personal_template(uuid,jsonb),
 kovunela.get_personal_template_presentation(uuid),
 kovunela.revoke_personal_template_share(uuid,uuid),
 public.kv_configure_personal_template(uuid,jsonb),
 public.kv_get_personal_template_presentation(uuid),
 public.kv_revoke_personal_template_share(uuid,uuid)
 from public,anon;
grant execute on function kovunela.configure_personal_template(uuid,jsonb),
 kovunela.get_personal_template_presentation(uuid),
 kovunela.revoke_personal_template_share(uuid,uuid),
 public.kv_configure_personal_template(uuid,jsonb),
 public.kv_get_personal_template_presentation(uuid),
 public.kv_revoke_personal_template_share(uuid,uuid)
 to authenticated;
