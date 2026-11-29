-- Ephemeral PostgreSQL fixture only. Never run against production.
begin;
grant usage on schema auth to authenticated, anon;
grant execute on function auth.uid() to authenticated, anon;

set local role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);
do $$
declare
 a constant uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
 b constant uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
 e1 constant uuid := '10000000-0000-4000-8000-000000000001';
 e2 constant uuid := '10000000-0000-4000-8000-000000000002';
 e3 constant uuid := '10000000-0000-4000-8000-000000000003';
 v jsonb;
begin
 if public.kv_read_appearance(a) <> '{"color_theme":"petrol","appearance_mode":"system"}'::jsonb then
   raise exception 'Missing default';
 end if;
 v := public.kv_apply_appearance(a,e1,'blue',null);
 if v->>'color_theme' <> 'blue' or v->>'appearance_mode' <> 'system' then
   raise exception 'Palette patch failed';
 end if;
 v := public.kv_apply_appearance(a,e2,null,'dark');
 if v->>'color_theme' <> 'blue' or v->>'appearance_mode' <> 'dark' then
   raise exception 'Independent mode patch failed';
 end if;
 v := public.kv_apply_appearance(a,e3,'violet',null);
 v := public.kv_apply_appearance(a,e1,'blue',null);
 if v->>'color_theme' <> 'violet' or v->>'appearance_mode' <> 'dark'
   or v->>'replayed' <> 'true' then
   raise exception 'Lost-response replay reverted later update';
 end if;
 if (select count(*) from kovunela_preferences.appearance_receipts) <> 3 then
   raise exception 'Duplicate receipt';
 end if;
 begin
   perform public.kv_apply_appearance(a,e1,'petrol',null);
   raise exception 'Reused ID with mutated payload was accepted';
 exception when invalid_parameter_value then null;
 end;
 begin
   perform public.kv_apply_appearance(a,gen_random_uuid(),'invalid',null);
   raise exception 'Invalid palette was accepted';
 exception when invalid_parameter_value then null;
 end;
 begin
   perform public.kv_apply_appearance(a,gen_random_uuid(),null,null);
   raise exception 'Empty patch accepted';
 exception when invalid_parameter_value then null;
 end;
 begin
   perform public.kv_read_appearance(b);
   raise exception 'Cross-account read accepted';
 exception when insufficient_privilege then null;
 end;
 begin
   perform public.kv_apply_appearance(b,gen_random_uuid(),'blue',null);
   raise exception 'Cross-account write accepted';
 exception when insufficient_privilege then null;
 end;
 begin
   insert into kovunela_preferences.appearance(user_id) values(b);
   raise exception 'Direct cross-account insert accepted';
 exception when insufficient_privilege then null;
 end;
end $$;

select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
do $$
declare b constant uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
begin
 if (select count(*) from kovunela_preferences.appearance) <> 0
    or (select count(*) from kovunela_preferences.appearance_receipts) <> 0 then
   raise exception 'RLS leaked other account';
 end if;
 if public.kv_read_appearance(b)->>'color_theme' <> 'petrol' then
   raise exception 'Account default leaked';
 end if;
 perform public.kv_apply_appearance(b,'10000000-0000-4000-8000-000000000001','petrol','light');
 if (select count(*) from kovunela_preferences.appearance_receipts) <> 1 then
   raise exception 'Per-account event namespace failed';
 end if;
end $$;

set local role anon;
do $$
begin
 begin
   perform public.kv_read_appearance('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
   raise exception 'Anonymous RPC accepted';
 exception when insufficient_privilege then null;
 end;
end $$;
rollback;
