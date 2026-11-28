-- PROPOSED ONLY: never apply to production without restored backup,
-- staging authentication/ownership tests and migration reconciliation.
--
-- Depends on 20261128200000 and the private kovunela schema. Each user
-- deliberately saved edit gets a stable event UUID. Retrying an edit after
-- a lost server response MUST return the same result, not a false conflict
-- and not a second catalog confirmation.
create table kovunela.verified_item_edit_receipts (
  user_id uuid not null references auth.users(id) on delete cascade,
  event_id uuid not null,
  item_id uuid not null,
  payload_sha256 text not null check(payload_sha256 ~ '^[0-9a-f]{64}$'),
  revision_token text not null check(revision_token ~ '^[0-9a-f]{64}$'),
  committed_at timestamptz not null default now(),
  primary key(user_id,event_id)
);
alter table kovunela.verified_item_edit_receipts enable row level security;
revoke all on kovunela.verified_item_edit_receipts
  from public,anon,authenticated;
comment on table kovunela.verified_item_edit_receipts is
  'Private idempotency ledger for accepted personal item edits; do not prune while clients may retry.';

create or replace function public.kv_sync_apply_verified_item_edit(
  p_event_id uuid,
  p_item_id uuid,
  p_title text,
  p_description text,
  p_attributes jsonb,
  p_expected_revision_token text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_hash text;
  v_prior kovunela.verified_item_edit_receipts%rowtype;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_event_id is null or p_item_id is null then
    raise exception 'Edit event and item IDs are required' using errcode='22023';
  end if;
  if p_title is null or p_description is null or p_attributes is null
    or p_expected_revision_token is null
    or pg_catalog.pg_column_size(p_attributes)>32768 then
    raise exception 'Invalid edit payload' using errcode='22023';
  end if;

  v_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'item_id',p_item_id,'title',p_title,
      'description',p_description,'attributes',p_attributes,
      'expected_revision_token',p_expected_revision_token
    )::text,'UTF8'
  )),'hex');

  -- Concurrent retries wait for the same (user,event) transaction. The
  -- receipt and updated item commit or roll back together.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      v_uid::text || '/verified_item_edit/' || p_event_id::text,0
    )
  );
  select * into v_prior from kovunela.verified_item_edit_receipts
  where user_id=v_uid and event_id=p_event_id for update;
  if found then
    if v_prior.item_id<>p_item_id or v_prior.payload_sha256<>v_hash then
      raise exception 'Edit event ID reused with altered payload'
        using errcode='22023';
    end if;
    return pg_catalog.jsonb_build_object(
      'server_id',v_prior.item_id,'revision_token',v_prior.revision_token,
      'replayed',true
    );
  end if;

  -- Use the existing owner-checked optimistic edit function. This routine
  -- also verifies the metadata in the private catalog queue atomically.
  v_result := public.kv_update_verified_personal_item(
    p_item_id,p_title,p_description,p_attributes,p_expected_revision_token
  );

  insert into kovunela.verified_item_edit_receipts(
    user_id,event_id,item_id,payload_sha256,revision_token
  ) values (
    v_uid,p_event_id,p_item_id,v_hash,v_result->>'revision_token'
  );
  return pg_catalog.jsonb_build_object(
    'server_id',p_item_id,
    'revision_token',v_result->>'revision_token',
    'replayed',false
  );
end;
$$;

revoke all on function public.kv_sync_apply_verified_item_edit(
  uuid,uuid,text,text,jsonb,text
) from public,anon,authenticated;
grant execute on function public.kv_sync_apply_verified_item_edit(
  uuid,uuid,text,text,jsonb,text
) to authenticated;

-- A single guarded public entrypoint prevents unreceipted edits by clients.
-- Still callable internally from the SECURITY DEFINER wrapper.
revoke all on function public.kv_update_verified_personal_item(
  uuid,text,text,jsonb,text
) from public,anon,authenticated;

-- No direct client access to the old confirmation RPC either.
revoke all on function public.kv_confirm_item_catalog_contribution(uuid)
  from public,anon,authenticated;

-- Mandatory isolated tests: same edit twice yields one journal event; a
-- lost acknowledgement can be replayed; changed payload with same ID is
-- rejected; two users cannot reuse each other's receipts; stale version
-- conflicts never insert receipts; concurrent same-event calls deduplicate.
