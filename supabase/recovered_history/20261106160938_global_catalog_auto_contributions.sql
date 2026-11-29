
create table if not exists public.catalog_entries (
 id uuid primary key default gen_random_uuid(),
 match_key text not null unique,
 category text not null,
 title text not null,
 creators text,
 isbn text,
 barcode text,
 publisher text,
 publication_year integer,
 status text not null default 'pending' check (status in ('pending','published','rejected')),
 source_count integer not null default 0 check (source_count >= 0),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists catalog_entries_search_idx on public.catalog_entries(category, title);
create index if not exists catalog_entries_isbn_idx on public.catalog_entries(isbn) where isbn is not null;
alter table public.catalog_entries enable row level security;
grant select on public.catalog_entries to authenticated;
create policy catalog_entries_read_published on public.catalog_entries for select to authenticated using (status='published');

create table if not exists public.catalog_contributions (
 item_id uuid primary key references public.items(id) on delete cascade,
 catalog_entry_id uuid not null references public.catalog_entries(id) on delete restrict,
 contributed_at timestamptz not null default now()
);
create index if not exists catalog_contributions_entry_idx on public.catalog_contributions(catalog_entry_id);
alter table public.catalog_contributions enable row level security;
revoke all on public.catalog_contributions from anon, authenticated;

create or replace function public.sync_item_to_catalog()
returns trigger language plpgsql security definer
set search_path = ''
as $$
declare
 v_isbn text;
 v_barcode text;
 v_category text;
 v_key text;
 v_catalog_id uuid;
 v_old_entry uuid;
begin
 -- Only non-private bibliographic/product identity fields may be projected.
 v_isbn := nullif(upper(regexp_replace(coalesce(new.isbn,''),'[^0-9Xx]','','g')),'');
 v_barcode := nullif(regexp_replace(coalesce(new.metadata->>'barcode',''),'[^0-9]','','g'),'');
 v_category := lower(coalesce(nullif(btrim(new.metadata->>'category'),''),'book'));
 if v_category !~ '^[a-z0-9_-]{1,40}$' then v_category := 'other'; end if;
 if nullif(btrim(new.title),'') is null then return new; end if;
 if v_isbn is not null and v_isbn ~ '^(?:[0-9]{13}|[0-9]{9}[0-9X])$' then
    v_key := 'isbn:' || v_isbn;
 elsif v_barcode is not null and length(v_barcode) between 8 and 14 then
    v_key := 'barcode:' || v_category || ':' || v_barcode;
 else
    -- Unverified descriptions are not made globally visible.
    v_key := 'item:' || new.id::text;
 end if;
 insert into public.catalog_entries(match_key,category,title,creators,isbn,barcode,publisher,publication_year,status)
 values(v_key,v_category,btrim(new.title),nullif(btrim(new.authors),''),v_isbn,v_barcode,
        nullif(btrim(new.publisher),''),new.publication_year,
        case when v_key like 'item:%' then 'pending' else 'published' end)
 on conflict(match_key) do nothing;
 select id into v_catalog_id from public.catalog_entries where match_key=v_key;
 select catalog_entry_id into v_old_entry from public.catalog_contributions where item_id=new.id;
 if v_old_entry is distinct from v_catalog_id then
    if v_old_entry is not null then
      update public.catalog_entries set source_count=greatest(0,source_count-1),updated_at=now() where id=v_old_entry;
    end if;
    insert into public.catalog_contributions(item_id,catalog_entry_id)
    values(new.id,v_catalog_id)
    on conflict(item_id) do update set catalog_entry_id=excluded.catalog_entry_id, contributed_at=now();
    update public.catalog_entries set source_count=source_count+1,updated_at=now() where id=v_catalog_id;
 end if;
 return new;
end;
$$;
revoke all on function public.sync_item_to_catalog() from public, anon, authenticated;
drop trigger if exists item_catalog_sync on public.items;
create trigger item_catalog_sync
after insert or update of title,isbn,authors,publisher,publication_year,metadata on public.items
for each row execute function public.sync_item_to_catalog();

create or replace function public.remove_item_catalog_contribution()
returns trigger language plpgsql security definer
set search_path = ''
as $$
declare v_entry uuid;
begin
 select catalog_entry_id into v_entry from public.catalog_contributions where item_id=old.id;
 if v_entry is not null then
   update public.catalog_entries set source_count=greatest(0,source_count-1),updated_at=now() where id=v_entry;
 end if;
 return old;
end;
$$;
revoke all on function public.remove_item_catalog_contribution() from public, anon, authenticated;
drop trigger if exists item_catalog_before_delete on public.items;
create trigger item_catalog_before_delete before delete on public.items
for each row execute function public.remove_item_catalog_contribution();
