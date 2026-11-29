with rel as (
 select c.oid,n.nspname,c.relname,c.relrowsecurity,c.relforcerowsecurity
 from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname in ('kovunela','kovunela_catalog') and c.relkind='r'
), objects as (
 select 'table' as kind,nspname||'.'||relname as object_key,
 jsonb_build_object('rls',relrowsecurity,'force_rls',relforcerowsecurity,
 'columns',(select jsonb_agg(jsonb_build_array(a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull,pg_get_expr(d.adbin,d.adrelid),a.attidentity,a.attgenerated) order by a.attnum) from pg_attribute a left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where a.attrelid=rel.oid and a.attnum>0 and not a.attisdropped),
 'constraints',(select coalesce(jsonb_agg(jsonb_build_array(conname,pg_get_constraintdef(oid)) order by conname),'[]'::jsonb) from pg_constraint where conrelid=rel.oid),
 'indexes',(select coalesce(jsonb_agg(pg_get_indexdef(i.indexrelid) order by ic.relname),'[]'::jsonb) from pg_index i join pg_class ic on ic.oid=i.indexrelid where i.indrelid=rel.oid),
 'triggers',(select coalesce(jsonb_agg(pg_get_triggerdef(oid) order by tgname),'[]'::jsonb) from pg_trigger where tgrelid=rel.oid and not tgisinternal),
 'policies',(select coalesce(jsonb_agg(jsonb_build_array(polname,polcmd,polpermissive,pg_get_expr(polqual,polrelid),pg_get_expr(polwithcheck,polrelid), (select jsonb_agg(case when role_oid=0 then 'PUBLIC' else pg_get_userbyid(role_oid)::text end order by role_oid) from unnest(polroles) as role_oid)) order by polname),'[]'::jsonb) from pg_policy where polrelid=rel.oid)
 ) as definition from rel
 union all
 select 'routine',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
 jsonb_build_object('ddl',pg_get_functiondef(p.oid),'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'))
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where p.prokind='f' and (n.nspname in ('kovunela','kovunela_catalog') or (n.nspname='public' and left(p.proname,3)='kv_'))
)
select kind,object_key,encode(sha256(convert_to(definition::text,'UTF8')),'hex') as sha256 from objects order by kind,object_key;
