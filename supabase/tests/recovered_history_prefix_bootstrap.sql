-- Disposable empty PostgreSQL CI database ONLY, not real Supabase Auth.
\set ON_ERROR_STOP on
do $$ begin
  if current_database() <> 'konvuela_history_ci' then
    raise exception 'Wrong disposable database';
  end if;
  if to_regnamespace('kovunela') is not null then
    raise exception 'Unexpected application schema';
  end if;
end $$;
-- Roles are cluster-wide; existing synthetic roles are reused in the
-- dedicated CI service. They must not be provisioned in production.
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then
    create role authenticated nologin;
  end if;
end $$;
create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth, public to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;
insert into auth.users(id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
