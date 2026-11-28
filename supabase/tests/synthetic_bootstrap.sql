-- Synthetic PostgreSQL test schema only. NOT production schema/backups.
-- Run only in an empty CI PostgreSQL service database.
-- Contains no real users, keys, or personal records.
create role anon nologin;
create role authenticated nologin;
create schema auth;
create schema kovunela;
create schema kovunela_catalog;

create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create table kovunela.workspaces (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  name text not null,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique(kind, created_by)
);
create table kovunela.collections (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id),
  title text not null,
  description text not null default '',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
create table kovunela.items (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id),
  title text not null,
  description text not null default '',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid,
  category_id uuid,
  template_version_id uuid,
  attributes jsonb not null default '{}'::jsonb,
  source_language text
);

-- Synthetic stand-ins solely for smoke-testing the new wrapper RPC.
-- They are NOT the real production creation/validation/catalog functions.
create function kovunela.create_personal_collection(
  p_title text, p_description text default ''
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  v_id uuid;
begin
  if auth.uid() is null or nullif(trim(p_title),'') is null then
    raise exception 'Missing auth/title' using errcode='22023';
  end if;
  insert into kovunela.collections(workspace_id,title,description,created_by)
  select id,p_title,coalesce(p_description,''),auth.uid()
  from kovunela.workspaces
  where kind='personal' and created_by=auth.uid()
  returning id into v_id;
  if v_id is null then raise exception 'No personal workspace'; end if;
  return v_id;
end;
$$;

create function kovunela.create_personal_item(
  p_title text, p_description text default ''
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  v_id uuid;
begin
  if auth.uid() is null or nullif(trim(p_title),'') is null then
    raise exception 'Missing auth/title' using errcode='22023';
  end if;
  insert into kovunela.items(workspace_id,title,description,created_by)
  select id,p_title,coalesce(p_description,''),auth.uid()
  from kovunela.workspaces
  where kind='personal' and created_by=auth.uid()
  returning id into v_id;
  if v_id is null then raise exception 'No personal workspace'; end if;
  return v_id;
end;
$$;

create function kovunela.create_standard_personal_item(
  p_code text,p_title text,p_description text,p_attributes jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  v_id uuid;
begin
  if p_code <> 'book' or jsonb_typeof(p_attributes)<>'object' then
    raise exception 'Invalid test template' using errcode='22023';
  end if;
  if auth.uid() is null or nullif(trim(p_title),'') is null then
    raise exception 'Missing auth/title' using errcode='22023';
  end if;
  insert into kovunela.items(
    workspace_id,title,description,created_by,attributes)
  select id,p_title,coalesce(p_description,''),auth.uid(),p_attributes
  from kovunela.workspaces
  where kind='personal' and created_by=auth.uid()
  returning id into v_id;
  if v_id is null then raise exception 'No personal workspace'; end if;
  return v_id;
end;
$$;

insert into auth.users(id) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into kovunela.workspaces(id,kind,name,created_by) values
  ('aaaaaaaa-0000-4000-8000-000000000001','personal','A sandbox',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-0000-4000-8000-000000000001','personal','B sandbox',
   'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');

-- Functions in public are the only intended authenticated API.
grant usage on schema public to anon, authenticated;
