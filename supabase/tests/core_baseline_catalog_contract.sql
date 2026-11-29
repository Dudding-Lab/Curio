-- Synthetic data only, no pg_cron and no publication.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);
select public.kv_create_standard_personal_item('book','Synthetic title','private note','{"isbn":"9780306406157","author":"Synthetic Author"}');
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
select public.kv_create_standard_personal_item('book','Different synthetic title','other private note','{"isbn":"0306406152","author":"Synthetic Author"}');
do $$ begin
  if (select count(*) from public.kv_list_personal_items()) <> 1 then
    raise exception 'Private item isolation failed';
  end if;
  if public.kv_catalog_lookup('isbn13','9780306406157') is not null then
    raise exception 'Unreviewed candidate published';
  end if;
  begin
    perform kovunela_catalog.process_contribution_batch(50);
    raise exception 'Client allowed to process catalog';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
do $$ begin
  if exists (select 1 from pg_extension where extname='pg_cron') then
    raise exception 'Cron must be absent';
  end if;
  if kovunela_catalog.process_contribution_batch(50) <> 2 then
    raise exception 'Expected two queued candidates';
  end if;
  if (select count(*) from kovunela_catalog.review_candidates) <> 2 then
    raise exception 'Expected two eligible ISBN candidates';
  end if;
  if exists (select 1 from kovunela_catalog.review_candidates
    where base_facts ? 'description' or base_facts ? 'owner' or base_facts ? 'user_id') then
    raise exception 'Private fields copied to candidate facts';
  end if;
  if kovunela_catalog.refresh_identifier_review_groups() <> 1 then
    raise exception 'ISBN10/13 deduplication failed';
  end if;
  if not exists (select 1 from kovunela_catalog.identifier_review_groups
    where isbn13='9780306406157' and candidate_count=2 and has_conflicting_facts
      and review_state='conflict') then
    raise exception 'Conflicting metadata not identified';
  end if;
  if exists (select 1 from kovunela_catalog.entities where status='approved') then
    raise exception 'Candidate processing auto-published';
  end if;
end $$;
rollback;
