create table kovunela.vision_daily_usage (
 user_id uuid not null references auth.users(id) on delete cascade,
 usage_date date not null,
 used integer not null default 0 check(used>=0 and used<=5),
 primary key(user_id,usage_date)
);
alter table kovunela.vision_daily_usage enable row level security;
revoke all on kovunela.vision_daily_usage from public,anon,authenticated;

create function kovunela.reserve_vision_quota()
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=auth.uid();v_date date:=(now() at time zone 'UTC')::date;v_used integer;
begin
 if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 insert into kovunela.vision_daily_usage(user_id,usage_date,used)
 values(v_uid,v_date,1)
 on conflict(user_id,usage_date) do update
 set used=kovunela.vision_daily_usage.used+1
 where kovunela.vision_daily_usage.used<5
 returning used into v_used;
 return v_used is not null;
end;$$;
create function public.kv_reserve_vision_quota()
returns boolean language sql security invoker set search_path=''
as $$select kovunela.reserve_vision_quota()$$;
revoke execute on function kovunela.reserve_vision_quota(), public.kv_reserve_vision_quota() from public,anon;
grant execute on function kovunela.reserve_vision_quota(), public.kv_reserve_vision_quota() to authenticated;
