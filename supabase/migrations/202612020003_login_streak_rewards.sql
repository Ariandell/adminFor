begin;

create table if not exists anglica_private.login_visits (
  user_id uuid not null references auth.users(id) on delete cascade,
  visit_day date not null,
  streak_days integer not null check (streak_days>0),
  reward_points integer not null check (reward_points between 1 and 30),
  gift_title text,
  primary key(user_id,visit_day)
);
alter table anglica_private.login_visits enable row level security;
revoke all on anglica_private.login_visits from public,anon,authenticated;

-- Published schedules are fixed once their Kyiv week starts.
create table if not exists public.login_weekly_gifts (
  week_start date primary key check (extract(isodow from week_start)=1),
  xp integer not null check (xp between 1 and 30),
  badge_id uuid references public.achievements(id)
);
alter table public.login_weekly_gifts enable row level security;
revoke all on public.login_weekly_gifts from public,anon,authenticated;
grant select, insert, update, delete on public.login_weekly_gifts to authenticated;
do $$ begin
if not exists(select 1 from pg_policies where schemaname='public' and tablename='login_weekly_gifts' and policyname='login_gifts_admin_read') then
create policy login_gifts_admin_read on public.login_weekly_gifts
  for select to authenticated using ((select public.is_anglica_admin()));
end if;
if not exists(select 1 from pg_policies where schemaname='public' and tablename='login_weekly_gifts' and policyname='login_gifts_admin_plan') then
create policy login_gifts_admin_plan on public.login_weekly_gifts for all to authenticated
  using ((select public.is_anglica_admin()) and week_start>date_trunc('week',now() at time zone 'Europe/Kyiv')::date)
  with check ((select public.is_anglica_admin()) and week_start>date_trunc('week',now() at time zone 'Europe/Kyiv')::date
    and (badge_id is null or exists(select 1 from public.achievements where id=badge_id and is_active)));
end if;
end $$;

create or replace function anglica_private.login_week_gift(day date)
returns table(xp integer,badge_id uuid,title text)
language sql stable set search_path='' as $$
  select coalesce(g.xp,14), a.id,a.title
  from (select date_trunc('week',day::timestamp)::date as week_start) w
  left join public.login_weekly_gifts g using(week_start)
  left join public.achievements a on a.id=g.badge_id and a.is_active;
$$;
revoke all on function anglica_private.login_week_gift(date) from public,anon,authenticated;

create or replace function anglica_private.login_cycle_rewards()
returns integer[] language sql immutable set search_path='' as $$
  select array[1,2,3,4,5,6,14];
$$;

create or replace function anglica_private.record_login_visit(learner uuid, day date)
returns anglica_private.login_visits language plpgsql security definer set search_path='' as $$
declare latest anglica_private.login_visits; streak integer; cycle_day integer; gift record;
begin
  perform pg_advisory_xact_lock(hashtextextended('login-visit/'||learner::text,0));
  select * into latest from anglica_private.login_visits
    where user_id=learner order by visit_day desc limit 1;
  if latest.visit_day>=day then return latest; end if;

  streak:=case when latest.visit_day=day-1 then latest.streak_days+1 else 1 end;
  cycle_day:=(streak-1)%7+1;
  if cycle_day=7 then
    select * into strict gift from anglica_private.login_week_gift(day);
    insert into anglica_private.login_visits(user_id,visit_day,streak_days,reward_points,gift_title)
      values(learner,day,streak,gift.xp,gift.title) returning * into latest;
    if gift.badge_id is not null then
      insert into public.user_achievements(user_id,achievement_id)
        values(learner,gift.badge_id) on conflict do nothing;
    end if;
  else
    insert into anglica_private.login_visits(user_id,visit_day,streak_days,reward_points)
      values(learner,day,streak,(anglica_private.login_cycle_rewards())[cycle_day])
      returning * into latest;
  end if;
  if exists(select 1 from anglica_private.community_cards where user_id=learner and published) then
    perform anglica_private.bump_community_ranking(learner);
  end if;
  return latest;
end;
$$;
revoke all on function anglica_private.record_login_visit(uuid,date) from public,anon,authenticated;

create or replace function public.login_visit_check_in()
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
  learner uuid:=(select auth.uid());
  today date:=(now() at time zone 'Europe/Kyiv')::date;
  launch date;
  row anglica_private.login_visits;
  enabled boolean;
  gift record;
  gift_day date;
  cycle_day integer;
begin
  if learner is null or not exists(select 1 from auth.users where id=learner and email_confirmed_at is not null) then
    raise exception 'authentication_required' using errcode='42501';
  end if;
  select starts_on into strict launch from anglica_private.weekly_xp_policy where id='learning_bonuses_v1';
  enabled:=today>=launch;
  if enabled then row:=anglica_private.record_login_visit(learner,today); end if;
  cycle_day:=coalesce((row.streak_days-1)%7+1,0);
  gift_day:=case when enabled then today+(7-cycle_day) else launch+6 end;
  select * into strict gift from anglica_private.login_week_gift(gift_day);
  return jsonb_build_object(
    'enabled',enabled,'streak',coalesce(row.streak_days,0),'rewardDay',coalesce((row.streak_days-1)%7+1,0),
    'xpToday',coalesce(row.reward_points,0),
    'rewards',(anglica_private.login_cycle_rewards())[1:6]||array[case when cycle_day=7 then row.reward_points else gift.xp end],
    'giftTitle',case when cycle_day=7 then row.gift_title else gift.title end,
    'serverNow',now(),'nextAt',(case when enabled then today+1 else launch end)::timestamp at time zone 'Europe/Kyiv');
end;
$$;
revoke all on function public.login_visit_check_in() from public,anon;
grant execute on function public.login_visit_check_in() to authenticated;

create or replace function anglica_private.weekly_learning_bonus(p_user uuid,p_start timestamptz,p_end timestamptz)
returns bigint language sql stable set search_path='' as $$
  select case when exists (
    select 1 from anglica_private.weekly_xp_policy
    where id='learning_bonuses_v1' and starts_on<=(p_start at time zone 'Europe/Kyiv')::date
  ) then
    (select least(count(*),3)*7 from anglica_private.perfect_quiz_xp
      where user_id=p_user and awarded_at>=p_start and awarded_at<p_end)
    + case when (
      select count(distinct (first_completed_at at time zone 'Europe/Kyiv')::date)
      from public.user_lesson_completions
      where user_id=p_user and first_completed_at>=p_start and first_completed_at<p_end
    )>=3 then 13 else 0 end
  else 0 end
    + (select coalesce(sum(reward_points),0) from anglica_private.login_visits
       where user_id=p_user and visit_day>=(p_start at time zone 'Europe/Kyiv')::date
         and visit_day<(p_end at time zone 'Europe/Kyiv')::date);
$$;
revoke all on function anglica_private.weekly_learning_bonus(uuid,timestamptz,timestamptz) from public,anon,authenticated;

commit;
