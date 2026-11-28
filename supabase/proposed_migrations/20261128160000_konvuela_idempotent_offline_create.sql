-- PROPOSED ONLY. NOT DEPLOYED TO PRODUCTION.
-- Before applying: verify a restorable backup and reconcile the existing
-- remote migration history. Test with two users and concurrent retry calls.
-- The file is intentionally outside supabase/migrations, so db push will
-- NOT attempt to run it accidentally.
--
-- Create-only v1 protocol: each event UUID may be committed once per owner.
-- A retry with the identical JSONB payload returns the original server UUID.
-- Reusing an event UUID with modified content is rejected.
--
-- Receipts MUST be retained for as long as any client can retry an event.
-- Do not time-expire or purge them without a formal synchronization protocol.
create table if not exists kovunela.sync_receipts (
  user_id uuid not null references auth.users(id) on delete cascade,
  event_id uuid not null,
  kind text not null
    check (kind in ('personal_collection_create', 'verified_item_create')),
  payload_sha256 text not null
    check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  server_id uuid not null,
  committed_at timestamptz not null default now(),
  primary key (user_id, event_id)
);

alter table kovunela.sync_receipts enable row level security;
revoke all on table kovunela.sync_receipts from public, anon, authenticated;

comment on table kovunela.sync_receipts is
  'Private per-user idempotency ledger for offline create RPC. '
  'No personal item payload is stored; rows remain to prevent old retries.';

create or replace function public.kv_sync_apply_create(
  p_event_id uuid,
  p_kind text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_digest text;
  v_prior kovunela.sync_receipts%rowtype;
  v_server_id uuid;
  v_code text;
  v_attributes jsonb;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_event_id is null or p_kind is null or
     p_kind not in ('personal_collection_create', 'verified_item_create') then
    raise exception 'Unsupported synchronization event' using errcode = '22023';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object'
     or pg_catalog.pg_column_size(p_payload) > 49152 then
    raise exception 'Invalid synchronization payload' using errcode = '22023';
  end if;
  if p_payload->>'id' is distinct from p_event_id::text then
    raise exception 'Event ID does not match local record ID' using errcode = '22023';
  end if;

  -- JSONB normalizes key order; digest detects accidental event ID reuse
  -- with changed content without retaining private fields in the ledger.
  v_digest := pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(p_kind || ':' || p_payload::text, 'UTF8')
    ),
    'hex'
  );

  -- Serializes concurrent retries for the same user and event. This advisory
  -- lock is transaction-scoped, including the inner object creation.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_uid::text || '/' || p_event_id::text, 0)
  );

  select * into v_prior
  from kovunela.sync_receipts r
  where r.user_id = v_uid and r.event_id = p_event_id
  for update;

  if found then
    if v_prior.kind <> p_kind or v_prior.payload_sha256 <> v_digest then
      raise exception 'Event ID already used with different content'
        using errcode = '22023';
    end if;
    return pg_catalog.jsonb_build_object(
      'server_id', v_prior.server_id,
      'replayed', true
    );
  end if;

  if p_kind = 'personal_collection_create' then
    v_server_id := kovunela.create_personal_collection(
      p_payload->>'title',
      p_payload->>'description'
    );
  else
    v_code := p_payload->>'standard_code';
    v_attributes := p_payload->'attributes';

    if v_attributes is null or jsonb_typeof(v_attributes) <> 'object' then
      raise exception 'Attributes must be an object' using errcode = '22023';
    end if;
    if p_payload->>'verified_at' is null then
      raise exception 'Item Save confirmation missing' using errcode = '22023';
    end if;

    if v_code = 'local_generic' then
      -- Offline fallback template is intentionally NOT a remote standard
      -- template; generic items cannot contain arbitrary unvalidated fields.
      if v_attributes <> '{}'::jsonb then
        raise exception 'Generic items cannot contain typed fields'
          using errcode = '22023';
      end if;
      v_server_id := kovunela.create_personal_item(
        p_payload->>'title', p_payload->>'description'
      );
    else
      v_server_id := kovunela.create_standard_personal_item(
        v_code,
        p_payload->>'title',
        p_payload->>'description',
        v_attributes
      );
    end if;
  end if;

  insert into kovunela.sync_receipts (
    user_id, event_id, kind, payload_sha256, server_id
  ) values (v_uid, p_event_id, p_kind, v_digest, v_server_id);

  return pg_catalog.jsonb_build_object(
    'server_id', v_server_id,
    'replayed', false
  );
end;
$$;

-- SECURITY DEFINER routines receive PUBLIC execute privileges by default.
-- Explicitly restrict the entrypoint to authenticated clients.
revoke all on function public.kv_sync_apply_create(uuid,text,jsonb)
  from public, anon, authenticated;
grant execute on function public.kv_sync_apply_create(uuid,text,jsonb)
  to authenticated;

comment on function public.kv_sync_apply_create(uuid,text,jsonb) is
  'Idempotent, auth-scoped offline create operation; NOT safe to expose to anon.';
