-- Execute only as a transaction. Fixtures and calendar entries never persist.
begin;
insert into auth.users(id,email_confirmed_at) values
 ('dffb0000-0000-0000-0000-000000000001',now()),
 ('dffb0000-0000-0000-0000-000000000002',now());
select set_config('request.jwt.claim.sub',(select user_id::text from public.anglica_admin_members limit 1),true);
set local role authenticated;
do $$
declare item public.reward_library; gift public.login_weekly_gifts;
  monday date:=date_trunc('week',now() at time zone 'Europe/Kyiv')::date;
begin
  insert into public.reward_library(title,kind,amount) values ('contract-test-spark','sparks',25) returning * into item;
  insert into public.login_weekly_gifts(week_start,xp,reward_id,reward_revision)
    values(monday+14,15,item.id,item.revision) returning * into gift;
  if gift.sparks<>25 or gift.xp<>15 then raise exception 'gift mismatch'; end if;
  update public.reward_library set amount=80 where id=item.id;
  if (select sparks from public.login_weekly_gifts where week_start=monday+14)<>25 then raise exception 'mutable gift'; end if;
  begin
    insert into public.login_weekly_gifts(week_start,xp,reward_id,reward_revision) values(monday+21,14,item.id,1);
    raise exception 'stale template accepted';
  exception when check_violation then null; end;
  begin
    insert into public.login_weekly_gifts(week_start,xp,reward_id,reward_revision)
      select monday+21,14,id,revision from public.reward_library where kind='cosmetic' limit 1;
    raise exception 'draft scheduled';
  exception when check_violation then null; end;
  begin
    insert into public.reward_library(title,kind,amount) values ('invalid','sparks',-1);
    raise exception 'negative grant accepted';
  exception when check_violation then null; end;
end $$;
reset role;
insert into public.login_weekly_gifts(week_start,xp,reward_id,reward_revision)
  select date_trunc('week',now() at time zone 'Europe/Kyiv')::date,17,id,revision
    from public.reward_library where title='contract-test-spark';
select set_config('request.jwt.claim.sub','dffb0000-0000-0000-0000-000000000001',true);
do $$ begin
  for i in 1..6 loop
    perform anglica_private.record_login_visit(auth.uid(),(now() at time zone 'Europe/Kyiv')::date-7+i);
  end loop;
  if (public.my_sparks()->>'balance')::int<>0 then raise exception 'premature credit'; end if;
end $$;
set local role authenticated;
do $$ declare r jsonb; begin
  if exists(select 1 from public.reward_library) then raise exception 'library visible'; end if;
  begin
    insert into public.reward_library(title,kind,amount) values('unauthorized','xp',10);
    raise exception 'learner can write';
  exception when insufficient_privilege then null; end;
  if has_schema_privilege('authenticated','anglica_private','USAGE') or
     has_function_privilege('anon','public.my_sparks()','EXECUTE') then raise exception 'wallet exposed'; end if;
  r:=public.login_rewards_with_sparks();
  if (r->>'xpToday')::int<>17 or r->>'sparkGift' is distinct from '80' or r#>>'{wallet,balance}' is distinct from '80'
    then raise exception 'grant missing %',r; end if;
  perform public.login_visit_check_in();
  r:=public.login_rewards_with_sparks();
  if r#>>'{wallet,balance}' is distinct from '80' or jsonb_array_length(r#>'{wallet,recent}')<>1
    then raise exception 'duplicate credit'; end if;
end $$;
select set_config('request.jwt.claim.sub','dffb0000-0000-0000-0000-000000000002',true);
do $$ begin
 if not (public.my_sparks() @> '{"balance":0,"recent":[]}'::jsonb) then raise exception 'wallet leak'; end if;
end $$;
reset role;
select 'OK: RLS, snapshots, draft guard, two accounts, seventh day, retries' as checks;
rollback;
