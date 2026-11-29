
create or replace function kovunela.configure_personal_template(p_template_id uuid,p_presentation jsonb)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_schema jsonb;v_field record;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_presentation is null or jsonb_typeof(p_presentation)<>'object'
 or pg_column_size(p_presentation)>32768 then
   raise exception 'Invalid field presentation' using errcode='22023';
 end if;
 select v.field_schema into v_schema
 from kovunela.object_templates t
 join kovunela.workspaces w on w.id=t.workspace_id
 join kovunela.template_versions v on v.template_id=t.id and v.workspace_id=t.workspace_id
 where t.id=p_template_id and t.created_by=v_uid
 and w.kind='personal' and w.created_by=v_uid
 order by v.version desc limit 1;
 if v_schema is null then raise exception 'Template not owned' using errcode='42501'; end if;

 for v_field in select key,value from jsonb_each(p_presentation) loop
  if not (v_schema ? v_field.key) or jsonb_typeof(v_field.value)<>'object'
    or exists(select 1 from jsonb_object_keys(v_field.value) k
              where k not in ('label','hidden','order','translation_mode','required','choices','labels'))
    or (v_field.value ? 'label' and
       (jsonb_typeof(v_field.value->'label')<>'string' or
       char_length(btrim(v_field.value->>'label')) not between 1 and 120))
    or (v_field.value ? 'hidden' and jsonb_typeof(v_field.value->'hidden')<>'boolean')
    or (v_field.value ? 'required' and jsonb_typeof(v_field.value->'required')<>'boolean')
    or (v_field.value ? 'order' and
       (jsonb_typeof(v_field.value->'order')<>'number' or
        (v_field.value->>'order')::numeric not between 0 and 999 or
        (v_field.value->>'order')::numeric <> trunc((v_field.value->>'order')::numeric)))
    or (v_field.value ? 'translation_mode' and
       (jsonb_typeof(v_field.value->'translation_mode')<>'string'
        or (v_field.value->>'translation_mode') not in ('original','translate')
        or ((v_field.value->>'translation_mode')='translate'
           and v_schema->>v_field.key <> 'text')))
    or (v_field.value ? 'choices' and (
          v_schema->>v_field.key <> 'text'
          or jsonb_typeof(v_field.value->'choices')<>'array'
          or jsonb_array_length(v_field.value->'choices') not between 2 and 30
          or exists(
             select 1 from jsonb_array_elements(v_field.value->'choices') option
             where jsonb_typeof(option)<>'string'
               or char_length(btrim(option #>> '{}')) not between 1 and 120
          )
          or (select count(distinct option #>> '{}')
              from jsonb_array_elements(v_field.value->'choices') option)
              <> jsonb_array_length(v_field.value->'choices')
       ))
    or (v_field.value ? 'labels' and (
          jsonb_typeof(v_field.value->'labels')<>'object'
          or (select count(*) from jsonb_object_keys(v_field.value->'labels'))>20
          or exists(
            select 1 from jsonb_each(v_field.value->'labels') localized
            where localized.key !~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$'
              or jsonb_typeof(localized.value)<>'string'
              or char_length(btrim(localized.value #>> '{}')) not between 1 and 120
          )
       ))
  then raise exception 'Invalid field setting' using errcode='22023'; end if;
 end loop;
 update kovunela.object_templates t set presentation=p_presentation
 where t.id=p_template_id;
 return true;
end;$$;
