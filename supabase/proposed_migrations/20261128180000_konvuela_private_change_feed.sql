-- PROPOSED ONLY — NOT DEPLOYED. Must be rehearsed on a restored staging DB.
-- Depends on the existing kovunela.workspaces/items/collections schemas.
-- Needs the previously proposed paginated snapshot RPC for initial bootstrap.
--
-- Design: per-workspace counter is updated in the SAME transaction as each
-- change. Its row-level lock serializes writers until COMMIT/ROLLBACK.
-- A plain BIGSERIAL is NOT sufficient for commit-ordered cursor delivery:
-- out-of-order transactions could permanently hide earlier events.
--
-- PRIVATE PERSONAL DATA. This ledger is NOT the shared Konvuela catalog.
-- No direct anon/authenticated table privileges; clients only use an
-- auth-scoped public RPC. Keep full event history until retention+reset exists.

create table kovunela.personal_change_counters (
  workspace_id uuid primary key
    references kovunela.workspaces(id) on delete cascade,
  last_seq bigint not null default 0 check(last_seq >= 0)
);

create table kovunela.personal_change_events (
  workspace_id uuid not null
    references kovunela.workspaces(id) on delete cascade,
  seq bigint not null check(seq > 0),
  entity text not null check(entity in ('item','collection')),
  record_id uuid not null,
  operation text not null check(operation in ('upsert','delete')),
  document jsonb not null check(jsonb_typeof(document)='object'),
  committed_event_at timestamptz not null default now(),
  primary key(workspace_id,seq)
);
create index personal_change_events_lookup
  on kovunela.personal_change_events(workspace_id,seq);

alter table kovunela.personal_change_counters enable row level security;
alter table kovunela.personal_change_events enable row level security;
revoke all on kovunela.personal_change_counters
  from public, anon, authenticated;
revoke all on kovunela.personal_change_events
  from public, anon, authenticated;

comment on table kovunela.personal_change_events is
  'Private per-workspace transaction-ordered journal. Contains private snapshots; do not expose or use as global catalog.';

create or replace function kovunela.capture_personal_change()
returns trigger
language plpgsql security definer set search_path=''
as $$
declare
  v_row record;
  v_kind text;
  v_entity text := case when TG_TABLE_NAME='items' then 'item' else 'collection' end;
  v_seq bigint;
  v_document jsonb;
  v_operation text := 'upsert';
begin
  if TG_OP='DELETE' then
    v_row := OLD;
  else
    v_row := NEW;
  end if;
  select kind into v_kind
    from kovunela.workspaces where id=v_row.workspace_id;
  if v_kind is distinct from 'personal' then
    return case when TG_OP='DELETE' then OLD else NEW end;
  end if;

  -- The update below waits on the same counter row until prior changes in
  -- this personal workspace have committed. Rollback also rolls back seq.
  insert into kovunela.personal_change_counters(workspace_id,last_seq)
  values(v_row.workspace_id,1)
  on conflict(workspace_id) do update
    set last_seq=kovunela.personal_change_counters.last_seq+1
  returning last_seq into v_seq;

  if TG_OP='DELETE' then
    -- Hard delete: minimal private tombstone, never retain old notes/photos
    -- or other full item fields in this journal event.
    v_operation := 'delete';
    v_document := pg_catalog.jsonb_build_object(
      'id',v_row.id,
      'entity',v_entity,
      'deleted_at',pg_catalog.statement_timestamp()
    );
  elsif v_entity='item' then
    v_document := pg_catalog.jsonb_build_object(
      'id',NEW.id,'entity','item',
      'title',NEW.title,'description',NEW.description,
      'created_at',NEW.created_at,'updated_at',NEW.updated_at,
      'deleted_at',NEW.deleted_at,
      'category_id',NEW.category_id,
      'template_version_id',NEW.template_version_id,
      'source_language',NEW.source_language,
      'attributes',NEW.attributes
    );
  else
    v_document := pg_catalog.jsonb_build_object(
      'id',NEW.id,'entity','collection',
      'title',NEW.title,'description',NEW.description,
      'created_at',NEW.created_at,'deleted_at',NEW.deleted_at
    );
  end if;

  v_document := v_document || pg_catalog.jsonb_build_object(
    'revision_token',pg_catalog.encode(
      pg_catalog.sha256(
        pg_catalog.convert_to(v_document::text,'UTF8')
      ),'hex'
    )
  );

  insert into kovunela.personal_change_events(
    workspace_id,seq,entity,record_id,operation,document
  ) values (
    v_row.workspace_id,v_seq,v_entity,v_row.id,v_operation,v_document
  );

  return case when TG_OP='DELETE' then OLD else NEW end;
end;
$$;
revoke execute on function kovunela.capture_personal_change()
  from public, anon, authenticated;

create trigger capture_personal_item_change
after insert or update or delete on kovunela.items
for each row execute function kovunela.capture_personal_change();

create trigger capture_personal_collection_change
after insert or update or delete on kovunela.collections
for each row execute function kovunela.capture_personal_change();

-- IMPORTANT BOOTSTRAP CONTRACT
-- The journal captures only transactions AFTER this migration commits.
-- Clients first complete an authenticated paginated full scan, then replay
-- the journal FROM ZERO. This catches writes during the full scan, without
-- assuming every HTTP page shared a database snapshot.
-- No pruning of events is permitted until reset/retention protocol is designed.

create or replace function public.kv_sync_read_personal_changes(
  p_after_seq text default '0',
  p_until_seq text default null,
  p_limit integer default 100
)
returns jsonb
language plpgsql stable security definer set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_ws uuid;
  v_after bigint;
  v_until bigint;
  v_current bigint := 0;
  v_found integer := 0;
  v_events jsonb := '[]'::jsonb;
  v_next bigint;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Invalid change-feed page size' using errcode='22023';
  end if;
  if p_after_seq is null or p_after_seq !~ '^(0|[1-9][0-9]{0,18})$' then
    raise exception 'Invalid after sequence' using errcode='22023';
  end if;
  v_after := p_after_seq::bigint;
  if p_until_seq is not null then
    if p_until_seq !~ '^(0|[1-9][0-9]{0,18})$' then
      raise exception 'Invalid upper sequence' using errcode='22023';
    end if;
    v_until := p_until_seq::bigint;
  end if;
  select id into v_ws from kovunela.workspaces
    where kind='personal' and created_by=v_uid;
  if v_ws is not null then
    select last_seq into v_current
    from kovunela.personal_change_counters
    where workspace_id=v_ws;
    v_current := coalesce(v_current,0);
  end if;
  v_until := coalesce(v_until,v_current);
  if v_after < 0 or v_after > v_until or v_until > v_current then
    raise exception 'Invalid change-feed cursor range'
      using errcode='22023';
  end if;
  v_next := v_after;

  with page as (
    select e.seq,e.entity,e.record_id,e.operation,e.document
    from kovunela.personal_change_events e
    where e.workspace_id=v_ws and e.seq>v_after and e.seq<=v_until
    order by e.seq
    limit p_limit+1
  ), numbered as (
    select seq,entity,record_id,operation,document,
      pg_catalog.row_number() over(order by seq) rn
    from page
  )
  select
    coalesce(pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'seq',seq::text,'entity',entity,'record_id',record_id,
        'operation',operation,'row',document
      ) order by seq
    ) filter(where rn<=p_limit),'[]'::jsonb),
    pg_catalog.count(*)::integer,
    coalesce(pg_catalog.max(seq) filter(where rn<=p_limit),v_after)
  into v_events,v_found,v_next
  from numbered;

  -- Complete fixed window: the token can be advanced up to its high-water.
  if v_found<=p_limit then
    v_next := v_until;
  end if;
  return pg_catalog.jsonb_build_object(
    'schema_version',1,
    'events',v_events,
    'until_seq',v_until::text,
    'next_seq',v_next::text,
    'has_more',v_found>p_limit
  );
end;
$$;
revoke all on function public.kv_sync_read_personal_changes(text,text,integer)
  from public, anon, authenticated;
grant execute on function public.kv_sync_read_personal_changes(text,text,integer)
  to authenticated;
comment on function public.kv_sync_read_personal_changes(text,text,integer)
  is 'Authenticated, transaction-ordered private personal change feed. Do not conflate with shared catalog.';

-- Staging-only acceptance tests (REQUIRED before release):
-- 1. Two concurrently writing transactions, first holds its counter lock;
--    second must not commit a higher sequence before the first.
-- 2. A rollback must leave neither journal event nor sequence gap.
-- 3. Authenticated users A and B have separate sequence spaces; anon gets 42501.
-- 4. 205+ events paginate 100/100/5; fixed until_seq prevents next-page drift.
-- 5. A client bootstraps from full scan, THEN replays from seq=0, and sees
--    changes created/deleted during that scan without deleting pending edits.
-- 6. A hard delete emits a minimal tombstone. A soft delete has deleted_at.
-- 7. Direct private journal SELECT/INSERT/UPDATE by authenticated is denied.
-- 8. Confirm journal size and long-term private data retention/deletion policy.
