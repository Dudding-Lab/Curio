-- PROPOSAL ONLY: DO NOT APPLY TO PRODUCTION BEFORE BACKUP/REHEARSAL.
-- Deliberately outside supabase/migrations until remote migration history is
-- reconciled and staging replay, ownership and deletion tests pass.
--
-- Authenticated, personal-workspace-only paginated snapshot read. No write,
-- grants on private tables, or global Konvuela catalog access is introduced.
-- UUID keyset pagination is stable for enumeration but does NOT give a single
-- transaction snapshot across multiple HTTP requests. Never infer that an
-- absent row means deletion. Future sync requires a consistent change feed.
create or replace function public.kv_sync_list_personal_page(
  p_entity text,
  p_after_id uuid default null,
  p_limit integer default 100
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_rows jsonb := '[]'::jsonb;
  v_found integer := 0;
  v_next uuid;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_entity is null or p_entity not in ('item', 'collection') then
    raise exception 'Invalid personal entity kind' using errcode = '22023';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Page size must be 1 through 200' using errcode = '22023';
  end if;

  if p_entity = 'item' then
    with page as (
      select i.id, pg_catalog.jsonb_build_object(
        'id', i.id,
        'entity', 'item',
        'title', i.title,
        'description', i.description,
        'created_at', i.created_at,
        'updated_at', i.updated_at,
        'deleted_at', i.deleted_at,
        'category_id', i.category_id,
        'template_version_id', i.template_version_id,
        'source_language', i.source_language,
        'attributes', i.attributes
      ) as document
      from kovunela.items i
      join kovunela.workspaces w on w.id = i.workspace_id
      where w.kind = 'personal' and w.created_by = v_uid
        and (p_after_id is null or i.id > p_after_id)
      order by i.id
      limit p_limit + 1
    ),
    numbered as (
      select id, document,
        pg_catalog.row_number() over (order by id) as rn
      from page
    )
    select
      coalesce(
        pg_catalog.jsonb_agg(
          document || pg_catalog.jsonb_build_object(
            'revision_token',
            pg_catalog.encode(pg_catalog.sha256(
              pg_catalog.convert_to(document::text,'UTF8')
            ),'hex')
          ) order by id
        ) filter (where rn <= p_limit),
        '[]'::jsonb
      ),
      pg_catalog.count(*)::integer,
      (pg_catalog.max(id::text) filter (where rn <= p_limit))::uuid
    into v_rows, v_found, v_next
    from numbered;
  else
    with page as (
      select c.id, pg_catalog.jsonb_build_object(
        'id', c.id,
        'entity', 'collection',
        'title', c.title,
        'description', c.description,
        'created_at', c.created_at,
        'deleted_at', c.deleted_at
      ) as document
      from kovunela.collections c
      join kovunela.workspaces w on w.id = c.workspace_id
      where w.kind = 'personal' and w.created_by = v_uid
        and (p_after_id is null or c.id > p_after_id)
      order by c.id
      limit p_limit + 1
    ),
    numbered as (
      select id, document,
        pg_catalog.row_number() over (order by id) as rn
      from page
    )
    select
      coalesce(
        pg_catalog.jsonb_agg(
          document || pg_catalog.jsonb_build_object(
            'revision_token',
            pg_catalog.encode(pg_catalog.sha256(
              pg_catalog.convert_to(document::text,'UTF8')
            ),'hex')
          ) order by id
        ) filter (where rn <= p_limit),
        '[]'::jsonb
      ),
      pg_catalog.count(*)::integer,
      (pg_catalog.max(id::text) filter (where rn <= p_limit))::uuid
    into v_rows, v_found, v_next
    from numbered;
  end if;

  return pg_catalog.jsonb_build_object(
    'schema_version', 1,
    'entity', p_entity,
    'rows', v_rows,
    'next_cursor', v_next,
    'has_more', v_found > p_limit
  );
end;
$$;

revoke all on function public.kv_sync_list_personal_page(text,uuid,integer)
  from public, anon, authenticated;
grant execute on function public.kv_sync_list_personal_page(text,uuid,integer)
  to authenticated;

comment on function public.kv_sync_list_personal_page(text,uuid,integer)
  is 'Read-only, per-auth.uid personal workspace pages. Includes soft-deleted rows and content revision hashes; never implies deletion from absence.';

-- Staging verification before production:
-- (1) anon must not execute; authenticated A sees only A; B only B.
-- (2) fetch 205 items with p_limit=100 -> 100,100,5; no duplicates.
-- (3) soft-deleted rows have deleted_at and are still returned.
-- (4) attributes/description cannot cross to the public catalog.
-- (5) concurrent updates mid-pagination are not a consistent snapshot;
--     clients must periodically start a new scan or use a later change feed.
