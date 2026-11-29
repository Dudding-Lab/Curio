
create function kovunela.share_personal_template(p_template_id uuid,p_target_workspace_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_source uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select t.workspace_id into v_source
 from kovunela.object_templates t join kovunela.workspaces w on w.id=t.workspace_id
 where t.id=p_template_id and t.created_by=v_uid and w.kind='personal' and w.created_by=v_uid;
 if v_source is null then raise exception 'Source template not owned' using errcode='42501'; end if;
 if not exists(
   select 1 from kovunela.workspaces w join kovunela.workspace_members m on m.workspace_id=w.id
   where w.id=p_target_workspace_id and w.kind='household'
     and m.user_id=v_uid and m.role in ('owner','admin')
 ) then raise exception 'Target requires household administrator' using errcode='42501'; end if;
 insert into kovunela.template_shares(template_id,target_workspace_id,granted_by)
 values(p_template_id,p_target_workspace_id,v_uid) on conflict do nothing;
 return true;
end;$$;

create function kovunela.list_shared_templates(p_workspace_id uuid)
returns table(template_id uuid,title text,version_id uuid,field_schema jsonb)
language sql stable security definer set search_path=''
as $$
select t.id,t.title,v.id,v.field_schema
from kovunela.template_shares sh
join kovunela.object_templates t on t.id=sh.template_id
join kovunela.template_versions v on v.template_id=t.id and v.workspace_id=t.workspace_id
where sh.target_workspace_id=p_workspace_id and auth.uid() is not null
and exists(
 select 1 from kovunela.workspace_members m where m.workspace_id=p_workspace_id
 and m.user_id=auth.uid()
)
and v.version=(select max(v2.version) from kovunela.template_versions v2 where v2.template_id=t.id)
order by t.title,t.id limit 100;
$$;

create function kovunela.copy_shared_template(p_template_id uuid,p_target_workspace_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_title text;v_schema jsonb;v_source_version integer;v_new uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists(
  select 1 from kovunela.template_shares sh
  join kovunela.workspace_members m on m.workspace_id=sh.target_workspace_id
  join kovunela.workspaces w on w.id=sh.target_workspace_id
  where sh.template_id=p_template_id and sh.target_workspace_id=p_target_workspace_id
  and w.kind='household' and m.user_id=v_uid and m.role in ('owner','admin','editor')
 ) then raise exception 'No permission to copy shared template' using errcode='42501'; end if;
 select t.title,v.field_schema,v.version
 into v_title,v_schema,v_source_version
 from kovunela.object_templates t
 join kovunela.template_versions v on v.template_id=t.id
 where t.id=p_template_id
 order by v.version desc limit 1;
 if v_schema is null then raise exception 'Missing source template' using errcode='42501'; end if;
 insert into kovunela.object_templates(workspace_id,title,created_by,source_template_id,source_version)
 values(p_target_workspace_id,v_title,v_uid,p_template_id,v_source_version)
 returning id into v_new;
 insert into kovunela.template_versions(workspace_id,template_id,version,field_schema)
 values(p_target_workspace_id,v_new,1,v_schema);
 return v_new;
end;$$;

create function public.kv_share_personal_template(p_template_id uuid,p_target_workspace_id uuid)
returns boolean language sql security invoker set search_path=''
as $$select kovunela.share_personal_template(p_template_id,p_target_workspace_id)$$;
create function public.kv_list_shared_templates(p_workspace_id uuid)
returns table(template_id uuid,title text,version_id uuid,field_schema jsonb)
language sql stable security invoker set search_path=''
as $$select * from kovunela.list_shared_templates(p_workspace_id)$$;
create function public.kv_copy_shared_template(p_template_id uuid,p_target_workspace_id uuid)
returns uuid language sql security invoker set search_path=''
as $$select kovunela.copy_shared_template(p_template_id,p_target_workspace_id)$$;

revoke execute on function kovunela.share_personal_template(uuid,uuid),
 kovunela.list_shared_templates(uuid),kovunela.copy_shared_template(uuid,uuid),
 public.kv_share_personal_template(uuid,uuid),
 public.kv_list_shared_templates(uuid),public.kv_copy_shared_template(uuid,uuid)
 from public,anon;
grant execute on function kovunela.share_personal_template(uuid,uuid),
 kovunela.list_shared_templates(uuid),kovunela.copy_shared_template(uuid,uuid),
 public.kv_share_personal_template(uuid,uuid),
 public.kv_list_shared_templates(uuid),public.kv_copy_shared_template(uuid,uuid)
 to authenticated;
