
create table kovunela.standard_template_versions (
 standard_id uuid not null references kovunela.standard_templates(id) on delete restrict,
 version integer not null check(version>0),
 field_schema jsonb not null check(jsonb_typeof(field_schema)='object' and pg_column_size(field_schema)<=32768),
 published_at timestamptz not null default now(),
 primary key(standard_id,version)
);
insert into kovunela.standard_template_versions(standard_id,version,field_schema)
select s.id,s.version,s.field_schema from kovunela.standard_templates s;
alter table kovunela.standard_template_versions enable row level security;
revoke all on kovunela.standard_template_versions from public,anon,authenticated;

alter table kovunela.object_templates
 add constraint kv_standard_source_requires_version check(
  source_standard_id is null or source_version is not null
 ),
 add constraint kv_origin_standard_version_fk
 foreign key (source_standard_id,source_version)
 references kovunela.standard_template_versions(standard_id,version);
