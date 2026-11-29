
create schema if not exists kovunela;
revoke all on schema kovunela from public, anon, authenticated;

create table if not exists kovunela.workspaces (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('personal','household')),
  name text not null check (char_length(btrim(name)) between 1 and 200),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create unique index if not exists kv_one_personal_workspace
  on kovunela.workspaces(created_by) where kind = 'personal';

create table if not exists kovunela.workspace_members (
  workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check(role in ('owner','admin','editor','viewer')),
  joined_at timestamptz not null default now(),
  primary key (workspace_id,user_id)
);
create index if not exists kv_members_user_idx on kovunela.workspace_members(user_id);

create table if not exists kovunela.items (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id),
  title text not null check(char_length(btrim(title)) between 1 and 200),
  description text not null default '' check(char_length(description) <= 5000),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references auth.users(id),
  check((deleted_at is null) = (deleted_by is null))
);
create index if not exists kv_items_active_workspace_idx
  on kovunela.items(workspace_id,created_at desc) where deleted_at is null;

alter table kovunela.workspaces enable row level security;
alter table kovunela.workspace_members enable row level security;
alter table kovunela.items enable row level security;

create function kovunela.ensure_personal_workspace()
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  insert into kovunela.workspaces(kind,name,created_by)
    values('personal','Personal',v_user)
    on conflict (created_by) where kind='personal' do nothing;
  select id into v_id from kovunela.workspaces
    where kind='personal' and created_by=v_user;
  insert into kovunela.workspace_members(workspace_id,user_id,role)
    values(v_id,v_user,'owner')
    on conflict(workspace_id,user_id) do nothing;
  if not exists(select 1 from kovunela.workspace_members
    where workspace_id=v_id and user_id=v_user and role='owner') then
    raise exception 'Workspace membership invalid' using errcode='42501';
  end if;
  return v_id;
end;
$$;

create function public.kv_create_personal_item(p_title text,p_description text default '')
returns uuid
language plpgsql security invoker set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 1 and 200 then
    raise exception 'Invalid item title' using errcode='22023';
  end if;
  if p_description is null or char_length(p_description) > 5000 then
    raise exception 'Invalid description' using errcode='22023';
  end if;
  return kovunela.create_personal_item(p_title,p_description);
end;
$$;

create function kovunela.create_personal_item(p_title text,p_description text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid(); v_workspace uuid; v_item uuid;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 1 and 200 then
    raise exception 'Invalid item title' using errcode='22023';
  end if;
  if p_description is null or char_length(p_description) > 5000 then
    raise exception 'Invalid description' using errcode='22023';
  end if;
  v_workspace := kovunela.ensure_personal_workspace();
  insert into kovunela.items(workspace_id,title,description,created_by)
    values(v_workspace,btrim(p_title),btrim(p_description),v_uid)
    returning id into v_item;
  return v_item;
end;
$$;

revoke all on function kovunela.ensure_personal_workspace() from public;
revoke all on function kovunela.create_personal_item(text,text) from public;
revoke all on function public.kv_create_personal_item(text,text) from public;
grant usage on schema kovunela to authenticated;
grant execute on function kovunela.ensure_personal_workspace() to authenticated;
grant execute on function kovunela.create_personal_item(text,text) to authenticated;
grant execute on function public.kv_create_personal_item(text,text) to authenticated;
