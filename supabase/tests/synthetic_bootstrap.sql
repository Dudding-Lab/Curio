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
  constraint workspaces_kind_check check(kind in ('personal','household'))
);
create unique index kv_one_personal_workspace
  on kovunela.workspaces(created_by) where kind='personal';

create table kovunela.workspace_members (
  workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','admin','editor','viewer')),
  joined_at timestamptz not null default now(),
  primary key (workspace_id,user_id)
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

-- Synthetic typed-template schema, with presentation rules following the
-- structure used by real personal object templates in Supabase.
create table kovunela.object_templates (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id),
  title text not null,
  presentation jsonb not null default '{}'::jsonb
);
create table kovunela.template_versions (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id),
  template_id uuid not null references kovunela.object_templates(id),
  field_schema jsonb not null
);

-- Compatibility fixture. These personal workspace + create routines
-- intentionally mirror the live Supabase definitions inspected 2026-11-28,
-- including the per-user workspace owner membership check.
-- The typed standard-template helper below is still a synthetic stand-in.
create function kovunela.ensure_personal_workspace()
returns uuid language plpgsql security definer set search_path='' as $$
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

create function kovunela.create_personal_collection(
  p_title text, p_description text
) returns uuid language plpgsql security definer set search_path='' as $$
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
end;
$$;

create function kovunela.create_personal_item(
  p_title text, p_description text
) returns uuid language plpgsql security definer set search_path='' as $$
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

-- Remaining stand-in: live typed creation relies on template version tables,
-- template derivation, field validation and is NOT yet simulated here.
create function kovunela.create_standard_personal_item(
  p_code text,p_title text,p_description text,p_attributes jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  v_id uuid;
  v_ws uuid;
  v_template_version uuid;
begin
  if p_code <> 'book' or jsonb_typeof(p_attributes)<>'object' then
    raise exception 'Invalid test template' using errcode='22023';
  end if;
  if auth.uid() is null or nullif(trim(p_title),'') is null
      or length(trim(p_title))>200 or p_description is null
      or length(p_description)>5000 then
    raise exception 'Invalid auth or item fields' using errcode='22023';
  end if;
  v_ws := kovunela.ensure_personal_workspace();
  select id into v_template_version from kovunela.template_versions
    where workspace_id=v_ws order by id limit 1;
  if v_template_version is null then
    raise exception 'Synthetic book template unavailable' using errcode='22023';
  end if;
  insert into kovunela.items(
    workspace_id,title,description,created_by,attributes,template_version_id)
  values(v_ws,btrim(p_title),p_description,auth.uid(),p_attributes,
    v_template_version)
  returning id into v_id;
  return v_id;
end;
$$;

-- The following queue trigger mirrors the live enqueue behavior,
-- including the current limitation: updates can re-confirm an item without
-- distinguishing user-initiated Save from a background mutation.
create table kovunela_catalog.contribution_queue (
  item_id uuid primary key references kovunela.items(id) on delete cascade,
  workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
  state text not null check(state in ('pending','processing','review','processed','skipped','error')),
  attempt_count integer not null,
  last_error text,
  queued_at timestamptz not null,
  processed_at timestamptz,
  confirmed_at timestamptz,
  confirmed_item_updated_at timestamptz
);
alter table kovunela_catalog.contribution_queue enable row level security;
revoke all on table kovunela_catalog.contribution_queue
  from public, anon, authenticated;

create function kovunela_catalog.enqueue_item_contribution()
returns trigger language plpgsql security definer set search_path='' as $catalog$
begin
 if new.deleted_at is not null then
   delete from kovunela_catalog.contribution_queue where item_id = new.id;
 else
   insert into kovunela_catalog.contribution_queue
     (item_id, workspace_id, state, attempt_count, last_error, queued_at,
      processed_at, confirmed_at, confirmed_item_updated_at)
   values (new.id, new.workspace_id, 'pending', 0, null, now(), null,
           now(), new.updated_at)
   on conflict (item_id) do update set
     workspace_id = excluded.workspace_id,
     state = 'pending',
     attempt_count = 0,
     last_error = null,
     queued_at = now(),
     processed_at = null,
     confirmed_at = now(),
     confirmed_item_updated_at = excluded.confirmed_item_updated_at;
 end if;
 return new;
end;
$catalog$;

create trigger enqueue_catalog_contribution
after insert or update of title,attributes,category_id,template_version_id,deleted_at
on kovunela.items for each row
execute function kovunela_catalog.enqueue_item_contribution();

-- Based on the existing private, not-client-executable production RPC.
-- In real Supabase this function already exists; the proposed verified edit
-- invokes it INSIDE the edit's own transaction after the data update.
create function public.kv_confirm_item_catalog_contribution(
  p_item_id uuid
) returns boolean language plpgsql security definer set search_path='' as $confirm$
declare
  v_item record;
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  select i.id,i.workspace_id,i.updated_at,i.title into v_item
  from kovunela.items i
  where i.id=p_item_id and i.created_by=v_user and i.deleted_at is null
  for update;
  if not found then
    raise exception 'Item unavailable for confirmation' using errcode='42501';
  end if;
  if nullif(btrim(v_item.title),'') is null then
    raise exception 'Item title is required' using errcode='22023';
  end if;
  insert into kovunela_catalog.contribution_queue(
    item_id,workspace_id,state,attempt_count,last_error,queued_at,
    processed_at,confirmed_at,confirmed_item_updated_at
  ) values(
    v_item.id,v_item.workspace_id,'pending',0,null,now(),null,now(),
    v_item.updated_at
  )
  on conflict(item_id) do update set
    workspace_id=excluded.workspace_id,
    state='pending',
    attempt_count=0,
    last_error=null,
    queued_at=now(),
    processed_at=null,
    confirmed_at=excluded.confirmed_at,
    confirmed_item_updated_at=excluded.confirmed_item_updated_at;
  return true;
end;
$confirm$;
revoke all on function public.kv_confirm_item_catalog_contribution(uuid)
  from public,anon,authenticated;

insert into auth.users(id) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into kovunela.workspaces(id,kind,name,created_by) values
  ('aaaaaaaa-0000-4000-8000-000000000001','personal','A sandbox',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-0000-4000-8000-000000000001','personal','B sandbox',
   'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into kovunela.object_templates(
  id,workspace_id,title,presentation
) values
 ('aaaaaaaa-2222-4222-8222-222222222222',
  'aaaaaaaa-0000-4000-8000-000000000001',
  'Book A',
  '{"isbn":{"required":true},"language":{"choices":["de","en"]}}'),
 ('bbbbbbbb-2222-4222-8222-222222222222',
  'bbbbbbbb-0000-4000-8000-000000000001',
  'Book B',
  '{"isbn":{"required":true},"language":{"choices":["de","en"]}}');
insert into kovunela.template_versions(
  id,workspace_id,template_id,field_schema
) values
 ('aaaaaaaa-3333-4333-8333-333333333333',
  'aaaaaaaa-0000-4000-8000-000000000001',
  'aaaaaaaa-2222-4222-8222-222222222222',
  '{"isbn":"text","author":"text","pages":"number","language":"text"}'),
 ('bbbbbbbb-3333-4333-8333-333333333333',
  'bbbbbbbb-0000-4000-8000-000000000001',
  'bbbbbbbb-2222-4222-8222-222222222222',
  '{"isbn":"text","author":"text","pages":"number","language":"text"}');

-- Functions in public are the only intended authenticated API.
grant usage on schema public to anon, authenticated;
