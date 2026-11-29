
create table kovunela.collections (
 id uuid primary key default gen_random_uuid(),
 workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
 title text not null check (char_length(btrim(title)) between 1 and 200),
 description text not null default '' check (char_length(description) <= 5000),
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 deleted_at timestamptz,
 unique(workspace_id,id)
);
create index kv_collections_active_idx on kovunela.collections(workspace_id,created_at desc) where deleted_at is null;

create table kovunela.collection_items (
 collection_id uuid not null references kovunela.collections(id) on delete cascade,
 item_id uuid not null references kovunela.items(id) on delete cascade,
 added_by uuid not null references auth.users(id),
 added_at timestamptz not null default now(),
 primary key(collection_id,item_id)
);
create index kv_collection_items_item_idx on kovunela.collection_items(item_id);
alter table kovunela.collections enable row level security;
alter table kovunela.collection_items enable row level security;

create function kovunela.create_personal_collection(p_title text,p_description text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := auth.uid(); v_ws uuid; v_id uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_title is null or char_length(btrim(p_title)) not between 1 and 200 then
   raise exception 'Invalid collection title' using errcode='22023';
 end if;
 if p_description is null or char_length(p_description)>5000 then
   raise exception 'Invalid collection description' using errcode='22023';
 end if;
 v_ws := kovunela.ensure_personal_workspace();
 insert into kovunela.collections(workspace_id,title,description,created_by)
 values(v_ws,btrim(p_title),btrim(p_description),v_uid) returning id into v_id;
 return v_id;
end;$$;

create function kovunela.list_personal_collections()
returns table(id uuid,title text,description text,created_at timestamptz)
language sql stable security definer set search_path=''
as $$
 select c.id,c.title,c.description,c.created_at
 from kovunela.collections c
 join kovunela.workspaces w on w.id=c.workspace_id
 where auth.uid() is not null and w.kind='personal' and w.created_by=auth.uid()
 and c.deleted_at is null
 order by c.created_at desc,c.id desc limit 100
$$;

create function kovunela.add_personal_item_to_collection(p_item_id uuid,p_collection_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_ws uuid;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select w.id into v_ws from kovunela.workspaces w
 where w.kind='personal' and w.created_by=v_uid;
 if v_ws is null or not exists (
   select 1 from kovunela.items i where i.id=p_item_id
    and i.workspace_id=v_ws and i.deleted_at is null
 ) or not exists (
   select 1 from kovunela.collections c where c.id=p_collection_id
    and c.workspace_id=v_ws and c.deleted_at is null
 ) then
   raise exception 'Item or collection not found' using errcode='42501';
 end if;
 insert into kovunela.collection_items(collection_id,item_id,added_by)
 values(p_collection_id,p_item_id,v_uid) on conflict do nothing;
 return true;
end;$$;

create function public.kv_create_personal_collection(p_title text,p_description text default '')
returns uuid language sql security invoker set search_path=''
as $$ select kovunela.create_personal_collection(p_title,p_description) $$;
create function public.kv_list_personal_collections()
returns table(id uuid,title text,description text,created_at timestamptz)
language sql stable security invoker set search_path=''
as $$ select * from kovunela.list_personal_collections() $$;
create function public.kv_add_personal_item_to_collection(p_item_id uuid,p_collection_id uuid)
returns boolean language sql security invoker set search_path=''
as $$ select kovunela.add_personal_item_to_collection(p_item_id,p_collection_id) $$;

revoke all on table kovunela.collections,kovunela.collection_items from public,anon,authenticated;
revoke execute on function kovunela.create_personal_collection(text,text),
kovunela.list_personal_collections(),
kovunela.add_personal_item_to_collection(uuid,uuid),
public.kv_create_personal_collection(text,text),
public.kv_list_personal_collections(),
public.kv_add_personal_item_to_collection(uuid,uuid)
from public,anon;
grant execute on function kovunela.create_personal_collection(text,text),
kovunela.list_personal_collections(),
kovunela.add_personal_item_to_collection(uuid,uuid),
public.kv_create_personal_collection(text,text),
public.kv_list_personal_collections(),
public.kv_add_personal_item_to_collection(uuid,uuid) to authenticated;
