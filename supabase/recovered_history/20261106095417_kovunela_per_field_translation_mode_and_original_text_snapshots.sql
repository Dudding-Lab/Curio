
alter table kovunela.items add column source_language text
check (source_language is null or source_language ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$');

create table kovunela.item_text_translations (
 item_id uuid not null references kovunela.items(id) on delete cascade,
 field_key text not null check (field_key='description' or field_key ~ '^[a-z][a-z0-9_]{0,63}$'),
 target_language text not null check (target_language ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$'),
 translated_text text not null check (length(translated_text) between 1 and 30000),
 source_text text not null check (length(source_text) between 1 and 30000),
 source_language text not null check (source_language ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$'),
 provider text not null default 'manual' check (provider in ('manual','ai')),
 updated_at timestamptz not null default now(),
 primary key (item_id,field_key,target_language),
 check (lower(target_language) <> lower(source_language))
);
alter table kovunela.item_text_translations enable row level security;
revoke all on table kovunela.item_text_translations from public,anon,authenticated;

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
              where k not in ('label','hidden','order','translation_mode'))
    or (v_field.value ? 'label' and
       (jsonb_typeof(v_field.value->'label')<>'string' or
       char_length(btrim(v_field.value->>'label')) not between 1 and 120))
    or (v_field.value ? 'hidden' and jsonb_typeof(v_field.value->'hidden')<>'boolean')
    or (v_field.value ? 'order' and
       (jsonb_typeof(v_field.value->'order')<>'number' or
        (v_field.value->>'order')::numeric not between 0 and 999 or
        (v_field.value->>'order')::numeric <> trunc((v_field.value->>'order')::numeric)))
    or (v_field.value ? 'translation_mode' and
       (jsonb_typeof(v_field.value->'translation_mode')<>'string'
        or (v_field.value->>'translation_mode') not in ('original','translate')
        or (v_field.value->>'translation_mode')='translate'
           and v_schema->>v_field.key <> 'text'))
  then raise exception 'Invalid field setting' using errcode='22023'; end if;
 end loop;
 update kovunela.object_templates t set presentation=p_presentation where t.id=p_template_id;
 return true;
end;$$;
