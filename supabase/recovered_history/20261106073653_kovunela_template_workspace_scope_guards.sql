alter table kovunela.template_versions
 add column workspace_id uuid not null references kovunela.workspaces(id);
alter table kovunela.template_versions
 add constraint kv_template_versions_workspace_unique unique(workspace_id,id),
 add constraint kv_template_versions_template_workspace_fk
 foreign key(workspace_id,template_id) references kovunela.object_templates(workspace_id,id);
alter table kovunela.items drop constraint kv_items_template_version_fk;
alter table kovunela.items
 add constraint kv_items_template_scope_fk
 foreign key(workspace_id,template_version_id)
 references kovunela.template_versions(workspace_id,id);
