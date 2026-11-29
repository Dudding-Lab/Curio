create table kovunela.categories (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
  code text not null check (code ~ '^[a-z][a-z0-9_]{0,63}$'),
  label text not null check (char_length(btrim(label)) between 1 and 120),
  created_at timestamptz not null default now(),
  unique (workspace_id, id),
  unique (workspace_id, code)
);
create table kovunela.object_templates (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
  title text not null check(char_length(btrim(title)) between 1 and 120),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique(workspace_id,id)
);
create table kovunela.template_versions (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references kovunela.object_templates(id) on delete cascade,
  version integer not null check(version > 0),
  field_schema jsonb not null check(jsonb_typeof(field_schema)='object' and pg_column_size(field_schema) <= 32768),
  published_at timestamptz not null default now(),
  unique(template_id,version)
);
alter table kovunela.items
  add column category_id uuid,
  add column template_version_id uuid,
  add column attributes jsonb not null default '{}'::jsonb
    check(jsonb_typeof(attributes)='object' and pg_column_size(attributes)<=32768);
alter table kovunela.items
  add constraint kv_items_category_fk foreign key(workspace_id,category_id)
    references kovunela.categories(workspace_id,id),
  add constraint kv_items_template_version_fk foreign key(template_version_id)
    references kovunela.template_versions(id);
create index kv_items_category_idx on kovunela.items(category_id) where deleted_at is null;
create index kv_items_template_idx on kovunela.items(template_version_id) where deleted_at is null;
alter table kovunela.categories enable row level security;
alter table kovunela.object_templates enable row level security;
alter table kovunela.template_versions enable row level security;
revoke all on table kovunela.categories,kovunela.object_templates,kovunela.template_versions from public,anon,authenticated;