
drop trigger if exists item_catalog_sync on public.items;
drop trigger if exists item_catalog_before_delete on public.items;
drop function if exists public.sync_item_to_catalog();
drop function if exists public.remove_item_catalog_contribution();
drop table if exists public.catalog_contributions;
drop table if exists public.catalog_entries;

create table if not exists kovunela_catalog.contribution_queue (
 item_id uuid primary key references kovunela.items(id) on delete cascade,
 workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
 state text not null default 'pending' check(state in ('pending','processing','review','processed','skipped','error')),
 attempt_count integer not null default 0,
 last_error text,
 queued_at timestamptz not null default now(),
 processed_at timestamptz
);
alter table kovunela_catalog.contribution_queue enable row level security;
revoke all on kovunela_catalog.contribution_queue from anon,authenticated;
create index if not exists contribution_queue_state_idx
 on kovunela_catalog.contribution_queue(state,queued_at);

create or replace function kovunela_catalog.enqueue_item_contribution()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 if new.deleted_at is not null then
   delete from kovunela_catalog.contribution_queue where item_id = new.id;
 else
   insert into kovunela_catalog.contribution_queue(item_id,workspace_id,state,queued_at,processed_at,last_error)
   values(new.id,new.workspace_id,'pending',now(),null,null)
   on conflict(item_id) do update set
    workspace_id=excluded.workspace_id,
    state='pending',
    queued_at=now(),
    processed_at=null,
    last_error=null;
 end if;
 return new;
end;
$$;
revoke all on function kovunela_catalog.enqueue_item_contribution() from public,anon,authenticated;
drop trigger if exists enqueue_catalog_contribution on kovunela.items;
create trigger enqueue_catalog_contribution after insert or update of title,attributes,category_id,template_version_id,deleted_at
on kovunela.items for each row
execute function kovunela_catalog.enqueue_item_contribution();
