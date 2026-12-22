-- PGlite fixtures. No real students, mail, balances or scheduled jobs.
begin;
do $$
declare
  mon date:=anglica_private.kyiv_monday();
  prev date:=mon-7;
  u uuid;
  leader uuid;
  r jsonb;
  letter uuid;
begin
  perform set_config('app.admin','no',true);
  begin
    perform public.save_ranking_prizes(mon,array[5,4,3,2],0);
    raise exception 'unauthorized';
  exception when insufficient_privilege then null; end;
  perform set_config('app.admin','yes',true);
  begin
    perform public.save_ranking_prizes(mon,array[5,4,-3,2],0);
    raise exception 'negative amount';
  exception when check_violation then null; end;
  perform public.save_ranking_prizes(mon,array[10,5,3,0],0);
  r:=public.save_ranking_prizes(mon,array[25,20,10,5],1);
  if r->'weeks'->0->'amounts' is distinct from '[25,20,10,5]'::jsonb then raise exception 'revision %',r; end if;
  begin
    perform public.save_ranking_prizes(mon,array[9,8,7,6],1);
    raise exception 'overwrote admin edit';
  exception when others then if sqlerrm<>'schedule_changed' then raise; end if; end;
  begin
    perform public.save_ranking_prizes(prev,array[9,8,7,6],0);
    raise exception 'past';
  exception when others then if sqlerrm<>'week_closed' then raise; end if; end;
  perform public.save_ranking_prizes(mon+7,array[1,1,1,1],0);
  insert into anglica_private.ranking_prizes(week_start,amounts) values(prev,array[50,35,25,5]);
  for i in 1..13 loop
    u:=gen_random_uuid();
    insert into auth.users(id,created_at,email_confirmed_at) values(u,now()-interval '14 days',now()-interval '14 days');
    insert into anglica_private.community_cards(user_id,published) values(u,true);
    if i=1 then leader:=u; end if;
    if i<13 then
      insert into anglica_private.daily_assignments(user_id,reward_points,awarded_at)
        values(u,case when i<=2 then 100 else 102-i end,prev::timestamp at time zone 'Europe/Kyiv');
    end if;
  end loop;
  perform set_config('request.jwt.claim.sub',leader::text,true);
  insert into public.user_lesson_completions(user_id,first_completed_at) values(leader,mon::timestamp at time zone 'Europe/Kyiv');
  insert into anglica_private.practice_pack_xp(user_id,awarded_at) values(leader,mon::timestamp at time zone 'Europe/Kyiv');
  r:=public.community_leaderboard();
  if r->'prizes' is distinct from '[25,20,10,5]'::jsonb or r->'me'->>'score' is distinct from '20' then raise exception 'new week %',r; end if;
  if (select count(*) from anglica_private.week_places(prev) where place=1)<>2 then raise exception 'tie'; end if;
  perform anglica_private.settle_ranking_prizes();
  perform anglica_private.dispatch_gifts();
  if (select letters from anglica_private.ranking_prizes where week_start=prev) is distinct from 11
    or (select count(*) from anglica_private.inbox_messages)<>11
    or (select count(distinct recipient) from anglica_private.inbox_messages)<>11
    or exists(select from public.scheduled_gifts where ranking_week<>prev)
    or (select sum(amount*recipient_count) from public.scheduled_gifts)<>195
    or (select count(*) from public.scheduled_gifts where amount=5)<>7
    or (select count(*) from anglica_private.gift_receipts)<>0 then raise exception 'distribution'; end if;
  select id into strict letter from anglica_private.inbox_messages where recipient=leader;
  r:=public.claim_inbox_sparks(letter);
  if r->'wallet'->>'balance' is distinct from '50' or public.claim_inbox_sparks(letter)->>'awarded'<>'false'
    or anglica_private.weekly_points(leader)<>20 then raise exception 'credit'; end if;
end $$;
rollback;
