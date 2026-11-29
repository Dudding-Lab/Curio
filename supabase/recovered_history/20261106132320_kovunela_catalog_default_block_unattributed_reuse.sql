alter table kovunela_catalog.sources add column attribution_required boolean not null default true;
CREATE OR REPLACE FUNCTION public.kv_catalog_lookup(p_identifier_type text, p_identifier text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      and s.attribution_required=false
      and f.field_key <> 'description'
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
end $function$
;