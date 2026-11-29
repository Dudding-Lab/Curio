create function kovunela.list_personal_items()
returns table(id uuid, title text, description text, created_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
 select i.id, i.title, i.description, i.created_at
 from kovunela.items i
 join kovunela.workspaces w on w.id=i.workspace_id
 where w.kind='personal'
 and w.created_by=auth.uid()
 and auth.uid() is not null
 and i.deleted_at is null
 order by i.created_at desc
 limit 100;
$$;
revoke execute on function kovunela.list_personal_items() from public, anon;
grant execute on function kovunela.list_personal_items() to authenticated;
create or replace function public.kv_list_personal_items()
returns table(id uuid, title text, description text, created_at timestamptz)
language sql stable security invoker
set search_path = ''
as $$
 select * from kovunela.list_personal_items();
$$;