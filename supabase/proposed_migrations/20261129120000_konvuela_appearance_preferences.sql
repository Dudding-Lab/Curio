-- PROPOSED ONLY: do not apply to production before staging/restore gates.
-- Account preferences, independent of workspace and catalog.
begin;
create schema kovunela_preferences;
revoke all on schema kovunela_preferences from public, anon, authenticated;
grant usage on schema kovunela_preferences to authenticated;

create table kovunela_preferences.appearance (
  user_id uuid primary key references auth.users(id) on delete cascade,
  color_theme text not null default 'petrol'
    check (color_theme in ('petrol','blue','violet')),
  appearance_mode text not null default 'system'
    check (appearance_mode in ('system','light','dark'))
);

-- Immutable receipt for a logical field-patch event. A repeated event must
-- not overwrite a newer accepted change from another device.
create table kovunela_preferences.appearance_receipts (
  user_id uuid not null references auth.users(id) on delete cascade,
  event_id uuid not null,
  patch jsonb not null,
  primary key (user_id,event_id)
);
alter table kovunela_preferences.appearance enable row level security;
alter table kovunela_preferences.appearance_receipts enable row level security;
revoke all on all tables in schema kovunela_preferences from public, anon, authenticated;
grant select, insert on kovunela_preferences.appearance to authenticated;
grant update (color_theme,appearance_mode)
  on kovunela_preferences.appearance to authenticated;
grant select, insert on kovunela_preferences.appearance_receipts to authenticated;

create policy appearance_read on kovunela_preferences.appearance
  for select to authenticated using ((select auth.uid()) = user_id);
create policy appearance_insert on kovunela_preferences.appearance
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy appearance_update on kovunela_preferences.appearance
  for update to authenticated using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy receipt_read on kovunela_preferences.appearance_receipts
  for select to authenticated using ((select auth.uid()) = user_id);
create policy receipt_insert on kovunela_preferences.appearance_receipts
  for insert to authenticated with check ((select auth.uid()) = user_id);

create function public.kv_read_appearance(p_expected_user_id uuid)
returns jsonb language plpgsql stable security invoker set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_value jsonb;
begin
  if v_uid is null or p_expected_user_id is distinct from v_uid then
    raise exception 'Account mismatch' using errcode='42501';
  end if;
  select jsonb_build_object('color_theme',a.color_theme,
    'appearance_mode',a.appearance_mode) into v_value
    from kovunela_preferences.appearance a where a.user_id=v_uid;
  return coalesce(v_value,'{"color_theme":"petrol","appearance_mode":"system"}'::jsonb);
end;
$$;

create function public.kv_apply_appearance(
  p_expected_user_id uuid, p_event_id uuid,
  p_color_theme text default null, p_appearance_mode text default null
)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_patch jsonb;
  v_previous jsonb;
  v_replayed boolean := false;
begin
  if v_uid is null or p_expected_user_id is distinct from v_uid then
    raise exception 'Account mismatch' using errcode='42501';
  end if;
  if p_event_id is null or (p_color_theme is null and p_appearance_mode is null)
    or (p_color_theme is not null and p_color_theme not in ('petrol','blue','violet'))
    or (p_appearance_mode is not null and p_appearance_mode not in ('system','light','dark')) then
    raise exception 'Invalid appearance patch' using errcode='22023';
  end if;
  v_patch := jsonb_build_object('color_theme',p_color_theme,'appearance_mode',p_appearance_mode);
  insert into kovunela_preferences.appearance(user_id) values(v_uid)
    on conflict(user_id) do nothing;
  -- Serialize all accepted changes for one account before testing receipts.
  perform 1 from kovunela_preferences.appearance
    where user_id=v_uid for update;
  select patch into v_previous
    from kovunela_preferences.appearance_receipts
    where user_id=v_uid and event_id=p_event_id;
  if found then
    if v_previous is distinct from v_patch then
      raise exception 'Event payload mismatch' using errcode='22023';
    end if;
    v_replayed := true;
  else
    update kovunela_preferences.appearance
      set color_theme=coalesce(p_color_theme,color_theme),
          appearance_mode=coalesce(p_appearance_mode,appearance_mode)
      where user_id=v_uid;
    insert into kovunela_preferences.appearance_receipts(user_id,event_id,patch)
      values(v_uid,p_event_id,v_patch);
  end if;
  -- Return the current authoritative values (not an obsolete replay snapshot).
  return public.kv_read_appearance(v_uid) ||
    jsonb_build_object('event_id',p_event_id,'replayed',v_replayed);
end;
$$;
revoke all on function public.kv_read_appearance(uuid) from public,anon,authenticated;
revoke all on function public.kv_apply_appearance(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.kv_read_appearance(uuid) to authenticated;
grant execute on function public.kv_apply_appearance(uuid,uuid,text,text) to authenticated;
commit;
