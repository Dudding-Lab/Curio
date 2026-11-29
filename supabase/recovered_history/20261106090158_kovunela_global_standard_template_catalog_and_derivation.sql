
create table kovunela.standard_templates (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^[a-z][a-z0-9_]{0,63}$'),
 title text not null check(char_length(btrim(title)) between 1 and 120),
 category_code text not null check(category_code ~ '^[a-z][a-z0-9_]{0,63}$'),
 field_schema jsonb not null check(jsonb_typeof(field_schema)='object' and pg_column_size(field_schema)<=32768),
 version integer not null default 1 check(version>0),
 created_at timestamptz not null default now()
);
alter table kovunela.standard_templates enable row level security;
revoke all on kovunela.standard_templates from public,anon,authenticated;

alter table kovunela.object_templates
 add column source_standard_id uuid references kovunela.standard_templates(id),
 add column source_template_id uuid references kovunela.object_templates(id),
 add column source_version integer check(source_version>0),
 add constraint kv_template_single_origin check
 (source_standard_id is null or source_template_id is null);
create index kv_object_template_std_idx on kovunela.object_templates(source_standard_id);
create index kv_object_template_src_idx on kovunela.object_templates(source_template_id);

create table kovunela.template_shares(
 template_id uuid not null references kovunela.object_templates(id) on delete cascade,
 target_workspace_id uuid not null references kovunela.workspaces(id) on delete cascade,
 granted_by uuid not null references auth.users(id),
 granted_at timestamptz not null default now(),
 primary key(template_id,target_workspace_id)
);
alter table kovunela.template_shares enable row level security;
revoke all on kovunela.template_shares from public,anon,authenticated;

insert into kovunela.standard_templates(code,title,category_code,field_schema) values
('book','Buch','books','{"author":"text","isbn":"text","publisher":"text","publication_year":"number","language":"text","edition":"text"}'),
('movie','Film','media','{"director":"text","release_year":"number","format":"text","edition":"text"}'),
('music','Musik','media','{"artist":"text","album":"text","release_year":"number","format":"text"}'),
('game','Spiel','games','{"platform":"text","publisher":"text","release_year":"number","edition":"text"}'),
('camera','Kamera','technology','{"manufacturer":"text","model":"text","serial_number":"text","purchase_date":"date","working":"boolean"}'),
('plant','Pflanze','plants','{"species":"text","location":"text","acquired_on":"date","watering_notes":"text"}');

create function kovunela.list_standard_templates()
returns table(id uuid,code text,title text,category_code text,version integer,field_schema jsonb)
language sql stable security definer set search_path=''
as $$
 select s.id,s.code,s.title,s.category_code,s.version,s.field_schema
 from kovunela.standard_templates s where auth.uid() is not null
 order by s.title,s.code
$$;

create function kovunela.derive_standard_template(p_standard_id uuid,p_title text,p_added_fields jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_standard kovunela.standard_templates%rowtype;v_ws uuid;v_title text;v_fields jsonb;v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select * into v_standard from kovunela.standard_templates where id=p_standard_id;
 if not found then raise exception 'Unknown standard template' using errcode='22023'; end if;
 v_title:=coalesce(nullif(btrim(p_title),''),v_standard.title);
 if char_length(v_title)>120 then raise exception 'Invalid title' using errcode='22023'; end if;
 if p_added_fields is null or jsonb_typeof(p_added_fields)<>'object'
   or pg_column_size(p_added_fields)>32768
   or exists (select 1 from jsonb_each(p_added_fields) f
              where f.key !~ '^[a-z][a-z0-9_]{0,63}$'
                or jsonb_typeof(f.value)<>'string'
                or (f.value #>> '{}') not in ('text','number','boolean','date'))
 then raise exception 'Invalid extension schema' using errcode='22023'; end if;
 if exists(select 1 from jsonb_object_keys(p_added_fields) k
           where v_standard.field_schema ? k)
 then raise exception 'Cannot override standard fields' using errcode='22023'; end if;
 v_fields:=v_standard.field_schema || p_added_fields;
 if (select count(*) from jsonb_object_keys(v_fields)) > 30
    or pg_column_size(v_fields)>32768
 then raise exception 'Too many fields' using errcode='22023'; end if;
 v_ws:=kovunela.ensure_personal_workspace();
 insert into kovunela.object_templates(workspace_id,title,created_by,source_standard_id,source_version)
 values(v_ws,v_title,auth.uid(),v_standard.id,v_standard.version) returning id into v_id;
 insert into kovunela.template_versions(workspace_id,template_id,version,field_schema)
 values(v_ws,v_id,1,v_fields);
 return v_id;
end;$$;

create function public.kv_list_standard_templates()
returns table(id uuid,code text,title text,category_code text,version integer,field_schema jsonb)
language sql stable security invoker set search_path=''
as $$select * from kovunela.list_standard_templates()$$;
create function public.kv_derive_standard_template(p_standard_id uuid,p_title text default null,p_added_fields jsonb default '{}'::jsonb)
returns uuid language sql security invoker set search_path=''
as $$select kovunela.derive_standard_template(p_standard_id,p_title,p_added_fields)$$;

revoke execute on function kovunela.list_standard_templates(),kovunela.derive_standard_template(uuid,text,jsonb),
 public.kv_list_standard_templates(),public.kv_derive_standard_template(uuid,text,jsonb) from public,anon;
grant execute on function kovunela.list_standard_templates(),kovunela.derive_standard_template(uuid,text,jsonb),
 public.kv_list_standard_templates(),public.kv_derive_standard_template(uuid,text,jsonb) to authenticated;
