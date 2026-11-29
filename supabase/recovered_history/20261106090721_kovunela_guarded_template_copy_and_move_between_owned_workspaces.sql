
create function kovunela.transfer_owned_template(
 p_template_id uuid,p_target_workspace_id uuid,p_move boolean)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_uid uuid:=auth.uid();
 v_source kovunela.object_templates%rowtype;
 v_title text;
 v_schema jsonb;
 v_version integer;
 v_new uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_move is null then raise exception 'Transfer mode required' using errcode='22023'; end if;
 select t.* into v_source from kovunela.object_templates t
 where t.id=p_template_id for update;
 if not found or v_source.created_by<>v_uid then
  raise exception 'Source template not owned' using errcode='42501';
 end if;
 if v_source.workspace_id=p_target_workspace_id then
  raise exception 'Choose another workspace' using errcode='22023';
 end if;
 if not exists(
   select 1 from kovunela.workspaces w
   where w.id=v_source.workspace_id and (
     (w.kind='personal' and w.created_by=v_uid)
     or (w.kind='household' and exists(
       select 1 from kovunela.workspace_members m where m.workspace_id=w.id
        and m.user_id=v_uid and m.role in ('owner','admin')
     ))
   )
 ) then raise exception 'No permission in source workspace' using errcode='42501'; end if;
 if not exists(
   select 1 from kovunela.workspaces w
   where w.id=p_target_workspace_id and (
     (w.kind='personal' and w.created_by=v_uid)
     or (w.kind='household' and exists(
       select 1 from kovunela.workspace_members m where m.workspace_id=w.id
        and m.user_id=v_uid and m.role in ('owner','admin')
     ))
   )
 ) then raise exception 'No permission in target workspace' using errcode='42501'; end if;

 if p_move and (
  exists(select 1 from kovunela.items i
   join kovunela.template_versions v on v.id=i.template_version_id
   where v.template_id=p_template_id)
  or exists(select 1 from kovunela.template_shares sh
   where sh.template_id=p_template_id)
  or exists(select 1 from kovunela.object_templates t
   where t.source_template_id=p_template_id)
 ) then
  raise exception 'Move blocked: template has items, shares or derived versions' using errcode='23503';
 end if;

 select v.version,v.field_schema into v_version,v_schema
 from kovunela.template_versions v
 where v.template_id=p_template_id order by v.version desc limit 1;
 if v_schema is null then raise exception 'Missing template version' using errcode='22023'; end if;

 if p_move then
  insert into kovunela.object_templates(
   workspace_id,title,created_by,source_standard_id,source_template_id,source_version)
  values(p_target_workspace_id,v_source.title,v_uid,v_source.source_standard_id,
         v_source.source_template_id,v_source.source_version)
  returning id into v_new;
 else
  insert into kovunela.object_templates(
    workspace_id,title,created_by,source_template_id,source_version)
  values(p_target_workspace_id,v_source.title,v_uid,p_template_id,v_version)
  returning id into v_new;
 end if;
 insert into kovunela.template_versions(workspace_id,template_id,version,field_schema)
 values(p_target_workspace_id,v_new,1,v_schema);

 if p_move then
  delete from kovunela.template_versions where template_id=p_template_id;
  delete from kovunela.object_templates where id=p_template_id;
 end if;
 return v_new;
end;$$;

create function public.kv_copy_owned_template(p_template_id uuid,p_target_workspace_id uuid)
returns uuid language sql security invoker set search_path=''
as $$select kovunela.transfer_owned_template(p_template_id,p_target_workspace_id,false)$$;
create function public.kv_move_owned_template(p_template_id uuid,p_target_workspace_id uuid)
returns uuid language sql security invoker set search_path=''
as $$select kovunela.transfer_owned_template(p_template_id,p_target_workspace_id,true)$$;

revoke execute on function kovunela.transfer_owned_template(uuid,uuid,boolean),
 public.kv_copy_owned_template(uuid,uuid),public.kv_move_owned_template(uuid,uuid) from public,anon;
grant execute on function kovunela.transfer_owned_template(uuid,uuid,boolean),
 public.kv_copy_owned_template(uuid,uuid),public.kv_move_owned_template(uuid,uuid) to authenticated;
