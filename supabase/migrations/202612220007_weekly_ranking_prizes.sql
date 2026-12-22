begin;
-- An absent week (or four zeros) has no prize budget. Only admins can publish amounts.
create table anglica_private.ranking_prizes(
  week_start date primary key check(extract(isodow from week_start)=1),
  amounts integer[] not null check(array_ndims(amounts)=1 and array_lower(amounts,1)=1
    and cardinality(amounts)=4 and array_position(amounts,null) is null
    and 0<=all(amounts) and 1000000>=all(amounts)),
  revision integer not null default 1,
  settled_at timestamptz,
  letters integer
);
alter table anglica_private.ranking_prizes enable row level security;
revoke all on anglica_private.ranking_prizes from public,anon,authenticated;
alter table public.scheduled_gifts add column ranking_week date references anglica_private.ranking_prizes(week_start),
  add column ranking_place integer,
  add constraint ranking_gift_is_mail check (
    (ranking_week is null and ranking_place is null) or
    (ranking_week is not null and ranking_place is not null and ranking_place between 1 and 10
      and delivered_at is not null and requires_claim and kind='sparks')),
  add unique(ranking_week,ranking_place);

create function anglica_private.kyiv_monday() returns date
language sql stable set search_path='' as $$
  select date_trunc('week',now() at time zone 'Europe/Kyiv')::date;
$$;

create function public.ranking_prize_admin() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if public.is_anglica_admin() is not true then raise insufficient_privilege; end if;
  return jsonb_build_object('monday',anglica_private.kyiv_monday(),'weeks',
    (select coalesce(jsonb_agg(to_jsonb(w) order by week_start desc),'[]')
      from anglica_private.ranking_prizes w where week_start>=anglica_private.kyiv_monday()-56));
end $$;

create function public.save_ranking_prizes(p_week date,p_amounts integer[],p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if public.is_anglica_admin() is not true then raise insufficient_privilege; end if;
  if p_week is null or extract(isodow from p_week)<>1 or p_week<anglica_private.kyiv_monday()
    then raise exception 'week_closed'; end if;
  if p_revision=0 then
    insert into anglica_private.ranking_prizes(week_start,amounts) values(p_week,p_amounts)
      on conflict do nothing;
  else
    update anglica_private.ranking_prizes set amounts=p_amounts,revision=revision+1
      where week_start=p_week and revision=p_revision and settled_at is null;
  end if;
  if not found then raise exception 'schedule_changed'; end if;
  if clock_timestamp()>=((p_week+7)::timestamp at time zone 'Europe/Kyiv') then raise exception 'week_closed'; end if;
  if p_week=anglica_private.kyiv_monday() then
    perform anglica_private.bump_community_ranking(auth.uid());
  end if;
  return public.ranking_prize_admin();
end $$;
revoke all on function public.ranking_prize_admin(),public.save_ranking_prizes(date,integer[],integer) from public,anon;
grant execute on function public.ranking_prize_admin(),public.save_ranking_prizes(date,integer[],integer) to authenticated;

-- Both the in-app table and payouts use these exact windows and tie rules.
create function anglica_private.points_for_week(learner uuid,monday date)
returns bigint language sql stable set search_path='' as $$
  with boundary as (
    select monday::timestamp at time zone 'Europe/Kyiv' as starts,
      (monday+7)::timestamp at time zone 'Europe/Kyiv' as ends
  )
  select (select count(*)*10 from public.user_lesson_completions x
    where x.user_id=learner and x.first_completed_at>=b.starts and x.first_completed_at<b.ends)
    + coalesce((select sum(a.reward_points) from anglica_private.daily_assignments a
      where a.user_id=learner and a.awarded_at>=b.starts and a.awarded_at<b.ends),0)
    + anglica_private.weekly_learning_bonus(learner,b.starts,b.ends)
  from boundary b;
$$;
create or replace function anglica_private.weekly_points(learner uuid)
returns bigint language sql stable set search_path='' as $$
  select anglica_private.points_for_week(learner,anglica_private.kyiv_monday());
$$;
create function anglica_private.week_places(monday date)
returns table(user_id uuid,score bigint,place bigint)
language sql stable set search_path='' as $$
  with scores as materialized (
    select c.user_id,anglica_private.points_for_week(c.user_id,monday) as score
    from anglica_private.community_cards c join auth.users u on u.id=c.user_id
    where c.published and u.email_confirmed_at is not null
  )
  select s.user_id,s.score,dense_rank() over(order by s.score desc) from scores s where s.score>0;
$$;
create or replace function anglica_private.community_ranking()
 returns table(user_id uuid,card jsonb,score bigint,lessons bigint,place bigint,ordinal bigint)
 language sql stable security definer set search_path='' as $$
  select c.user_id,anglica_private.community_card_json(c),s.score,
    case when c.show_lessons then (select count(*) from public.user_lesson_completions x where x.user_id=c.user_id) end,
    s.place,row_number() over(order by s.score desc,lower(c.alias),c.public_id)
  from anglica_private.week_places(anglica_private.kyiv_monday()) s
    join anglica_private.community_cards c using(user_id);
$$;
revoke all on function anglica_private.kyiv_monday(),anglica_private.points_for_week(uuid,date),
  anglica_private.week_places(date) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.community_leaderboard(p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare learner uuid := (select auth.uid()); starts timestamptz; result jsonb;
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_offset is null or p_offset<0 or p_offset>100000 then raise exception 'invalid_page' using errcode='22023'; end if;
  starts := date_trunc('week',now() at time zone 'Europe/Kyiv') at time zone 'Europe/Kyiv';
  with ranked as materialized (select * from anglica_private.community_ranking()),
  rows as (select card||jsonb_build_object('score',score,'lessons',lessons,'place',place,'isMe',user_id=learner) as entry,ordinal
    from ranked order by ordinal offset p_offset limit 30)
  select jsonb_build_object('weekStart',starts,'weekEnd',
      (date_trunc('week',now() at time zone 'Europe/Kyiv')+interval '7 days') at time zone 'Europe/Kyiv',
    'prizes',(select amounts from anglica_private.ranking_prizes
      where week_start=anglica_private.kyiv_monday()),'serverNow',now(),'participation',case
      when exists(select 1 from ranked where user_id=learner) then 'active'
      else 'xp_required' end,'total',(select count(*) from ranked),'offset',p_offset,
    'entries',coalesce((select jsonb_agg(entry order by ordinal) from rows),'[]'),
    'me',(select card||jsonb_build_object('score',score,'lessons',lessons,'place',place,'isMe',true) from ranked where user_id=learner)) into result;
  return result;
end;
$function$
;


-- Run after timed gifts, including any XP due just before midnight. The existing
-- minute job retries after outages. Never create another job or re-send a week.
alter function anglica_private.dispatch_gifts() rename to dispatch_timed_gifts;
create function anglica_private.settle_ranking_prizes()
returns void language plpgsql security definer set search_path='' as $$
declare
  w anglica_private.ranking_prizes;
  sent integer;
begin
  for w in select * from anglica_private.ranking_prizes
    where settled_at is null and week_start<anglica_private.kyiv_monday()
      and now()>=((week_start+7)::timestamp at time zone 'Europe/Kyiv')+interval '2 minutes'
    order by week_start for update skip locked
  loop
    if exists(select from public.scheduled_gifts g where g.kind='xp' and g.cancelled_at is null
      and g.delivered_at is null and g.failure is null
      and g.deliver_at>=w.week_start::timestamp at time zone 'Europe/Kyiv'
      and g.deliver_at<(w.week_start+7)::timestamp at time zone 'Europe/Kyiv') then continue; end if;
    with winners as materialized (
      select s.user_id,s.place::integer as place,w.amounts[least(s.place,4)::int] as amount
      from anglica_private.week_places(w.week_start) s
      where s.place<=10 and w.amounts[least(s.place,4)::int]>0
    ), batches as (
      insert into public.scheduled_gifts(id,deliver_at,title,message,kind,amount,delivered_at,
        recipient_count,requires_claim,ranking_week,ranking_place)
      select gen_random_uuid(),now(),'Місце в рейтингу · №'||place,
        'Тиждень '||to_char(w.week_start,'DD.MM')||'–'||to_char(w.week_start+6,'DD.MM.YYYY')||
        '. Дякуємо, що вчишся з нами!', 'sparks',amount,clock_timestamp(),count(*)::int,true,w.week_start,place
      from winners group by place,amount
      returning id,ranking_place,title,message,amount
    )
    insert into anglica_private.inbox_messages(recipient,kind,title,body,spark_gift_id)
      select v.user_id,'announcement',b.title,b.message||E'\n\n+'||b.amount||
        ' ✦. Натисни «Забрати». Якщо кнопки немає, онови Anglica.',b.id
      from winners v join batches b on b.ranking_place=v.place;
    get diagnostics sent=row_count;
    update anglica_private.ranking_prizes set settled_at=clock_timestamp(),letters=sent
      where week_start=w.week_start;
  end loop;
end $$;
create function anglica_private.dispatch_gifts() returns void
language plpgsql security definer set search_path='' as $$
begin
  perform anglica_private.dispatch_timed_gifts();
  begin
    perform anglica_private.settle_ranking_prizes();
  exception when others then
    raise warning 'ranking settlement will retry (%)',sqlstate;
  end;
end $$;
revoke all on function anglica_private.dispatch_timed_gifts(),anglica_private.dispatch_gifts(),
 anglica_private.settle_ranking_prizes() from public,anon,authenticated;
notify pgrst,'reload schema';
commit;
