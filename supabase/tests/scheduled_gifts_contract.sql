-- Isolated PostgreSQL fixture only. Uses a mock admin identity and mock accounts.
begin;
set local app.admin='no';
do $$begin
  perform public.plan_gift(gen_random_uuid(),0,'2098-02-02 18:30','Test','','xp',7,null,null,null);
  raise exception 'non-admin bypass';
exception when insufficient_privilege then null;
end$$;
set local app.admin='yes';
do $$
declare
  a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); badge uuid:=gen_random_uuid();
  moment timestamp:='2098-02-02 18:30';
  g uuid:=gen_random_uuid(); cancel_id uuid:=gen_random_uuid();
  reward uuid; failures text;
begin
  if has_function_privilege('authenticated','anglica_private.dispatch_gifts()','execute')
    or has_table_privilege('authenticated','public.scheduled_gifts','insert')
    or has_table_privilege('authenticated','anglica_private.gift_receipts','select')
    then raise exception 'excessive permissions';end if;
  insert into auth.users(id,created_at,email_confirmed_at) values
    (a,now()-interval '5 days',now()-interval '2 days'),(b,now()-interval '3 days',now()-interval '1 day'),
    (gen_random_uuid(),now()-interval '1 day',null),(gen_random_uuid(),now(),now());
  insert into public.achievements(id,title,is_active) values(badge,'Test',true);
  insert into public.user_achievements values(a,badge);
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.plan_gift(g,0,moment,'Hello','','sparks',7,null,null,null);
  if (select deliver_at from public.scheduled_gifts where id=g)<>'2098-02-02 16:30Z'::timestamptz then raise exception 'Kyiv clock'; end if;
  begin
    perform public.cancel_gift(g,5); raise exception 'stale cancellation allowed';
  exception when raise_exception then if sqlerrm<>'schedule_changed' then raise;end if;end;
  begin
    perform public.plan_gift(gen_random_uuid(),0,'2000-01-01 12:00','Past','','xp',5,null,null,null);
    raise exception 'past date allowed';
  exception when raise_exception then if sqlerrm<>'past_gift' then raise;end if;end;
  begin
    perform public.plan_gift(gen_random_uuid(),0,'2024-03-31 03:30','Gap','','xp',5,null,null,null);
    raise exception 'DST gap allowed';
  exception when raise_exception then if sqlerrm<>'invalid_kyiv_time' then raise;end if;end;
  begin
    perform public.plan_gift(gen_random_uuid(),0,'2024-10-27 03:30','Fold','','xp',5,null,null,null);
    raise exception 'DST fold allowed';
  exception when raise_exception then if sqlerrm<>'invalid_kyiv_time' then raise;end if;end;
  perform public.plan_gift(g,1,moment+interval '2 hours','Перенесено','','sparks',8,null,null,null);
  perform public.plan_gift(cancel_id,0,moment,'Cancelled','','sparks',100,null,null,null);
  perform public.cancel_gift(cancel_id,1);
  insert into public.reward_library(title,kind,amount) values('Test reward','sparks',20) returning id into reward;
  perform public.plan_gift(gen_random_uuid(),0,moment,'Bonus','','xp',999,null,reward,1);
  update public.reward_library set amount=99 where id=reward;
  perform public.plan_gift(gen_random_uuid(),0,moment,'XP','','xp',12,null,null,null);
  perform public.plan_gift(gen_random_uuid(),0,moment,'Badge','','badge',null,badge,null,null);
  select id into reward from public.reward_library where asset_key='frame:aster';
  for i in 1..2 loop
    perform public.plan_gift(gen_random_uuid(),0,moment,'Cosmetics','','cosmetic',null,null,reward,1);
  end loop;
  perform anglica_private.dispatch_gifts();
  if exists(select from anglica_private.gift_receipts) then raise exception 'early dispatch';end if;
  update public.scheduled_gifts set deliver_at=now()-interval '1 minute';
  perform anglica_private.dispatch_gifts();
  perform anglica_private.dispatch_gifts();
  select string_agg(failure,',') into failures from public.scheduled_gifts;
  if failures is not null then raise exception 'failed dispatch %',failures;end if;
  if (select count(*) from anglica_private.inbox_messages)<>9
    or (select count(*) from anglica_private.gift_receipts)<>9
    or (select sum(recipient_count) from public.scheduled_gifts)<>9
    or (select count(*) from anglica_private.spark_purchases)<>2
    or (select count(*) from public.user_achievements)<>2
    or (public.my_sparks()->>'balance')::int<>28
    or anglica_private.weekly_learning_bonus(a,now()-interval '1 day',now())<>12
    then raise exception 'wrong credits, inbox or counts'; end if;
  perform public.plan_gift(gen_random_uuid(),0,moment,'Inactive','','badge',null,badge,null,null);
  update public.achievements set is_active=false where id=badge;
  update public.scheduled_gifts set deliver_at=now()-interval '1 minute' where title='Inactive';
  perform anglica_private.dispatch_gifts();
  if not exists(select from public.scheduled_gifts where failure='inactive_badge') or
     (select count(*) from anglica_private.inbox_messages)<>9 then raise exception 'disabled badge';end if;
  begin
    perform public.cancel_gift(g,3);raise exception 'delivered cancellation allowed';
  exception when raise_exception then if sqlerrm<>'schedule_changed' then raise;end if;end;
end $$;
rollback;
