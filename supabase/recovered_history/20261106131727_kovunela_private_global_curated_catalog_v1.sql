-- Privacy-safe, admin-curated canonical catalog. No user inventory copied.
create schema if not exists kovunela_catalog;
revoke all on schema kovunela_catalog from public, anon, authenticated;

create table kovunela_catalog.entities (
  id uuid primary key default gen_random_uuid(),
  object_type text not null check (object_type ~ '^[a-z][a-z0-9_]{0,63}$'),
  status text not null default 'draft' check(status in ('draft','approved','withdrawn')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table kovunela_catalog.identifiers (
  id uuid primary key default gen_random_uuid(),
  entity_id uuid not null references kovunela_catalog.entities(id) on delete cascade,
  identifier_type text not null check(identifier_type in ('isbn10','isbn13','ean13','gtin14')),
  identifier_value text not null check(identifier_value ~ '^[0-9X]{10,14}$'),
  unique(identifier_type,identifier_value),
  unique(entity_id,identifier_type,identifier_value)
);
create table kovunela_catalog.sources (
  id uuid primary key default gen_random_uuid(),
  source_code text not null unique check(source_code ~ '^[a-z][a-z0-9_]{0,63}$'),
  source_label text not null check(length(source_label) between 1 and 120),
  license_label text not null check(length(license_label) between 1 and 200),
  reuse_allowed boolean not null default false,
  attribution_text text,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  check (not reuse_allowed or reviewed_at is not null)
);
create table kovunela_catalog.facts (
  id uuid primary key default gen_random_uuid(),
  entity_id uuid not null references kovunela_catalog.entities(id) on delete cascade,
  source_id uuid not null references kovunela_catalog.sources(id),
  field_key text not null check (field_key in (
    'title','author','publisher','publication_year','language',
    'manufacturer','model','brand','description','isbn')),
  field_value jsonb not null,
  field_language text,
  status text not null default 'draft' check(status in ('draft','approved','withdrawn')),
  created_at timestamptz not null default now(),
  check (jsonb_typeof(field_value) in ('string','number','boolean')),
  check (length(field_value::text) <= 1024),
  check (field_language is null or field_language ~ '^[a-z]{2}(-[A-Za-z0-9]{2,8})?$')
);
create index catalog_facts_lookup on kovunela_catalog.facts(entity_id,field_key)
 where status='approved';
alter table kovunela_catalog.entities enable row level security;
alter table kovunela_catalog.identifiers enable row level security;
alter table kovunela_catalog.sources enable row level security;
alter table kovunela_catalog.facts enable row level security;
revoke all on all tables in schema kovunela_catalog from public,anon,authenticated;
-- No policies, no API grants, no client inserts. Controlled curation only.

create function kovunela_catalog.valid_identifier(p_type text, p_value text)
returns boolean language plpgsql immutable set search_path = ''
as $$
declare
  v_len int; v_i int; v_total int := 0; v_digit int;
begin
  if p_type not in ('isbn10','isbn13','ean13','gtin14') then return false; end if;
  v_len := case p_type when 'isbn10' then 10 when 'gtin14' then 14 else 13 end;
  if length(p_value) <> v_len then return false; end if;
  if p_type = 'isbn10' then
    if p_value !~ '^[0-9]{9}[0-9X]$' then return false; end if;
    for v_i in 1..10 loop
      v_digit := case when substr(p_value,v_i,1)='X' then 10
        else substr(p_value,v_i,1)::integer end;
      v_total := v_total + (11-v_i)*v_digit;
    end loop;
    return mod(v_total,11)=0;
  end if;
  if p_value !~ '^[0-9]+$' then return false; end if;
  for v_i in 1..v_len loop
    v_digit := substr(p_value,v_i,1)::integer;
    v_total := v_total + v_digit * (case when mod(v_len-v_i,2)=1 then 3 else 1 end);
  end loop;
  return mod(v_total,10)=0;
end $$;

create function public.kv_catalog_lookup(p_identifier_type text, p_identifier text)
returns jsonb language plpgsql security definer
set search_path = ''
as $$
declare
  v_id text;
  v_entity uuid;
  v_kind text;
  v_result jsonb;
begin
  if (select auth.uid()) is null then
    raise exception 'Authenticated catalog lookup required' using errcode='28000';
  end if;
  if p_identifier is null or length(p_identifier)>40 then
    raise exception 'Invalid identifier' using errcode='22023';
  end if;
  v_id := upper(replace(replace(trim(p_identifier),'-',''),' ',''));
  if not kovunela_catalog.valid_identifier(p_identifier_type,v_id) then
    raise exception 'Invalid identifier/check digit' using errcode='22023';
  end if;
  select e.id,e.object_type into v_entity,v_kind
    from kovunela_catalog.identifiers i
    join kovunela_catalog.entities e on e.id=i.entity_id
    where i.identifier_type=p_identifier_type
      and i.identifier_value=v_id and e.status='approved'
    limit 1;
  if v_entity is null then return null; end if;
  select jsonb_object_agg(field_key,field_value) into v_result from (
    select distinct on (f.field_key) f.field_key,f.field_value
    from kovunela_catalog.facts f
    join kovunela_catalog.sources s on s.id=f.source_id
    where f.entity_id=v_entity and f.status='approved'
      and s.reuse_allowed=true and s.reviewed_at is not null
    order by f.field_key, f.created_at desc, f.id
  ) x;
  if v_result is null or jsonb_typeof(v_result->'title') <> 'string'
     or length(trim(v_result->>'title'))=0 then return null; end if;
  return jsonb_build_object(
    'source','kovunela_catalog',
    'catalog_id',v_entity,
    'object_type',v_kind,
    'identifier_type',p_identifier_type,
    'identifier',v_id,
    'title',v_result->>'title',
    'attributes',v_result - 'title',
    'requires_review',true
  );
end $$;
revoke all on function kovunela_catalog.valid_identifier(text,text) from public,anon,authenticated;
revoke all on function public.kv_catalog_lookup(text,text) from public,anon,authenticated;
grant execute on function public.kv_catalog_lookup(text,text) to authenticated;
