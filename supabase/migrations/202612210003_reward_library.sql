begin;

-- A template is an admin preset. Schedules keep a snapshot even after edits.
create table public.reward_library (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 1 and 80),
  kind text not null check (kind in ('xp','sparks','badge','cosmetic','premium','discount')),
  amount integer,
  badge_id uuid references public.achievements(id),
  asset_key text,
  archived boolean not null default false,
  revision integer not null default 1,
  constraint reward_payload check (
    case kind
      when 'xp' then amount is not null and amount between 1 and 30
      when 'sparks' then amount is not null and amount between 1 and 1000000
      when 'premium' then amount is not null and amount between 1 and 365
      when 'discount' then amount is not null and amount between 1 and 100
      else amount is null
    end and (kind='badge')=(badge_id is not null)
    and (kind='cosmetic')=(asset_key is not null)
    and (asset_key is null or asset_key in ('frame:tide','card:lagoon','profile:lagoon','row:lagoon'))
  )
);
create unique index reward_names on public.reward_library(lower(btrim(title))) where not archived;
alter table public.reward_library enable row level security;
revoke all on public.reward_library from public,anon,authenticated;
grant select,insert,update on public.reward_library to authenticated;
create policy admin_rewards on public.reward_library for all to authenticated
  using ((select public.is_anglica_admin())) with check ((select public.is_anglica_admin()));

create function anglica_private.validate_reward() returns trigger
language plpgsql set search_path='' as $$
begin
  new.title:=btrim(new.title);
  new.revision:=case when tg_op='UPDATE' then old.revision+1 else 1 end;
  if not new.archived and new.badge_id is not null and not exists (
    select 1 from public.achievements where id=new.badge_id and is_active
  ) then raise exception 'badge_unavailable' using errcode='23514'; end if;
  return new;
end $$;
revoke all on function anglica_private.validate_reward() from public,anon,authenticated;
create trigger reward_validate before insert or update on public.reward_library
  for each row execute function anglica_private.validate_reward();

-- Existing items remain available for everyone. No retroactive paywall.
insert into public.reward_library(title,kind,amount,asset_key) values
 ('Подарунок сьомого дня','xp',14,null),
 ('Приплив · рамка аватара','cosmetic',null,'frame:tide'),
 ('Тиха затока · фон візитки','cosmetic',null,'card:lagoon'),
 ('Тиха затока · фон профілю','cosmetic',null,'profile:lagoon'),
 ('Тиха затока · рядок рейтингу','cosmetic',null,'row:lagoon');

alter table public.login_weekly_gifts
  add column sparks integer not null default 0 check(sparks between 0 and 1000000),
  add column reward_id uuid references public.reward_library(id),
  add column reward_revision integer,
  add column revision integer not null default 1;

create function anglica_private.snapshot_gift() returns trigger
language plpgsql set search_path='' as $$
declare item public.reward_library;
begin
  new.revision:=case when tg_op='UPDATE' then old.revision+1 else 1 end;
  if new.reward_id is null then
    new.reward_revision:=null;
    if new.sparks<>0 then raise exception 'missing_spark_template' using errcode='23514'; end if;
    return new;
  end if;
  select * into item from public.reward_library where id=new.reward_id and not archived for share;
  if not found or item.revision is distinct from new.reward_revision or item.kind not in ('xp','sparks','badge') then
    raise exception 'reward_unavailable' using errcode='23514';
  end if;
  new.sparks:=case when item.kind='sparks' then item.amount else 0 end;
  new.badge_id:=item.badge_id;
  if item.kind='xp' then new.xp:=item.amount; end if;
  return new;
end $$;
revoke all on function anglica_private.snapshot_gift() from public,anon,authenticated;
create trigger login_gift_snapshot before insert or update on public.login_weekly_gifts
  for each row execute function anglica_private.snapshot_gift();

-- Game points only. The payments ledger requires assisted account deletion.
create table anglica_private.spark_ledger (
  user_id uuid not null references auth.users(id) on delete cascade,
  source text not null check(source='login_week'),
  event_day date not null,
  amount integer not null check(amount between 1 and 1000000),
  primary key(user_id,source,event_day)
);
create index spark_history on anglica_private.spark_ledger(user_id,event_day desc);
alter table anglica_private.spark_ledger enable row level security;
revoke all on anglica_private.spark_ledger from public,anon,authenticated;

create function anglica_private.login_sparks() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into anglica_private.spark_ledger(user_id,source,event_day,amount)
    select new.user_id,'login_week',new.visit_day,sparks from public.login_weekly_gifts
    where week_start=date_trunc('week',new.visit_day::timestamp)::date and sparks>0
    on conflict do nothing;
  return new;
end $$;
revoke all on function anglica_private.login_sparks() from public,anon,authenticated;
create trigger award_login_sparks after insert on anglica_private.login_visits
  for each row when (new.streak_days%7=0) execute function anglica_private.login_sparks();

create function public.my_sparks() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object(
    'balance', coalesce(sum(amount),0),
    'recent', coalesce(jsonb_agg(jsonb_build_object('day',event_day,'source',source,'amount',amount)
        order by event_day desc) filter(where n<=20),'[]'::jsonb)
  ) from (
    select event_day,amount,source,row_number() over(order by event_day desc) n
      from anglica_private.spark_ledger where user_id=(select auth.uid())
  ) entries;
$$;
revoke all on function public.my_sparks() from public,anon;
grant execute on function public.my_sparks() to authenticated;

-- The original check-in API stays available for older builds.
create function public.login_rewards_with_sparks() returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare
  result jsonb:=public.login_visit_check_in();
  today date:=(now() at time zone 'Europe/Kyiv')::date;
  gift_day date:=today+(7-(result->>'rewardDay')::integer);
  bonus integer;
begin
  if (result->>'enabled')::boolean then
    if gift_day=today then
      select amount into bonus from anglica_private.spark_ledger
        where user_id=auth.uid() and source='login_week' and event_day=today;
    else
      select sparks into bonus from public.login_weekly_gifts
        where week_start=date_trunc('week',gift_day::timestamp)::date;
    end if;
  end if;
  return result||jsonb_build_object('sparkGift',coalesce(bonus,0),'wallet',public.my_sparks());
end $$;
revoke all on function public.login_rewards_with_sparks() from public,anon;
grant execute on function public.login_rewards_with_sparks() to authenticated;
notify pgrst, 'reload schema';
commit;
