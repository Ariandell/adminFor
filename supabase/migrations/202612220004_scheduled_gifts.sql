-- One-off gifts are unrelated to the seven-day login cycle.
begin;
create table public.scheduled_gifts (
  id uuid primary key,
  deliver_at timestamptz not null,
  title text not null check(length(btrim(title)) between 1 and 100),
  message text not null default '' check(length(message)<=600),
  kind text not null check(kind in ('xp','sparks','badge','cosmetic')),
  amount integer,
  badge_id uuid references public.achievements(id),
  asset_key text,
  reward_id uuid references public.reward_library(id),
  reward_revision integer,
  revision integer not null default 1,
  delivered_at timestamptz,
  recipient_count integer check(recipient_count >= 0),
  cancelled_at timestamptz,
  failure text,
  check ((kind='badge')=(badge_id is not null)
    and (kind='cosmetic')=(asset_key is not null)
    and (asset_key is null or asset_key in ('frame:solstice','frame:sakura','frame:aster'))
    and case kind when 'xp' then amount is not null and amount between 1 and 30
      when 'sparks' then amount is not null and amount between 1 and 1000000
      else amount is null end),
  check ((delivered_at is null)=(recipient_count is null))
);
create index scheduled_pending on public.scheduled_gifts(deliver_at)
  where delivered_at is null and cancelled_at is null and failure is null;
alter table public.scheduled_gifts enable row level security;
revoke all on public.scheduled_gifts from public,anon,authenticated;
grant select on public.scheduled_gifts to authenticated;
create policy admin_gift_schedule on public.scheduled_gifts for select to authenticated
  using ((select public.is_anglica_admin()));

create table anglica_private.gift_receipts (
  gift_id uuid not null references public.scheduled_gifts(id),
  user_id uuid not null references auth.users(id) on delete cascade,
  awarded_at timestamptz not null,
  xp integer not null default 0,
  sparks integer not null default 0,
  primary key(gift_id,user_id)
);
create index gift_receipts_history on anglica_private.gift_receipts(user_id,awarded_at);
alter table anglica_private.gift_receipts enable row level security;
revoke all on anglica_private.gift_receipts from public,anon,authenticated;

-- Resolve the admin's wall clock in Kyiv on the server, independent of their browser.
create function public.plan_gift(p_id uuid, p_revision integer, p_kyiv timestamp,
  p_title text, p_message text, p_kind text, p_amount integer, p_badge uuid,
  p_reward uuid, p_reward_revision integer)
returns void language plpgsql security definer set search_path='' as $$
declare
  old_row public.scheduled_gifts;
  item public.reward_library;
  moment timestamptz := p_kyiv at time zone 'Europe/Kyiv';
  asset text;
begin
  if public.is_anglica_admin() is not true then raise insufficient_privilege; end if;
  if p_revision is distinct from 0 then
    select * into old_row from public.scheduled_gifts where id=p_id for update;
    if not found or old_row.revision is distinct from p_revision or old_row.delivered_at is not null
       or old_row.cancelled_at is not null or (old_row.deliver_at<=clock_timestamp() and old_row.failure is null)
    then raise exception 'schedule_changed'; end if;
  end if;
  if p_kyiv is null or not isfinite(p_kyiv) or date_trunc('minute',p_kyiv)<>p_kyiv
     or (moment at time zone 'Europe/Kyiv')<>p_kyiv
     or ((moment-interval '1 hour') at time zone 'Europe/Kyiv')=p_kyiv
     or ((moment+interval '1 hour') at time zone 'Europe/Kyiv')=p_kyiv
  then raise exception 'invalid_kyiv_time'; end if;
  if moment<=clock_timestamp() then raise exception 'past_gift'; end if;

  -- Keep the original snapshot when only the date or note changes.
  if p_reward is not null and old_row.reward_id=p_reward and old_row.reward_revision=p_reward_revision then
    p_kind:=old_row.kind; p_amount:=old_row.amount; p_badge:=old_row.badge_id; asset:=old_row.asset_key;
  elsif p_reward is not null then
    select * into item from public.reward_library where id=p_reward and not archived for share;
    if not found or item.revision is distinct from p_reward_revision then raise exception 'reward_unavailable'; end if;
    p_kind:=item.kind; p_amount:=item.amount; p_badge:=item.badge_id; asset:=item.asset_key;
  else
    p_reward_revision:=null;
  end if;
  if p_badge is not null and not exists(select from public.achievements where id=p_badge and is_active)
    then raise exception 'reward_unavailable'; end if;
  if p_revision=0 then
    insert into public.scheduled_gifts(id,deliver_at,title,message,kind,amount,badge_id,asset_key,reward_id,reward_revision)
    values(p_id,moment,btrim(p_title),btrim(p_message),p_kind,p_amount,p_badge,asset,p_reward,p_reward_revision);
  else
    update public.scheduled_gifts set deliver_at=moment,title=btrim(p_title),message=btrim(p_message),
      kind=p_kind,amount=p_amount,badge_id=p_badge,asset_key=asset,reward_id=p_reward,
      reward_revision=p_reward_revision,revision=revision+1,failure=null where id=p_id;
  end if;
end $$;

create function public.cancel_gift(p_id uuid,p_revision integer)
returns void language plpgsql security definer set search_path='' as $$
begin
  if public.is_anglica_admin() is not true then raise insufficient_privilege; end if;
  update public.scheduled_gifts set cancelled_at=clock_timestamp(),revision=revision+1,failure=null
    where id=p_id and revision=p_revision and delivered_at is null and cancelled_at is null
      and (deliver_at>clock_timestamp() or failure is not null);
  if not found then raise exception 'schedule_changed'; end if;
end $$;
revoke all on function public.plan_gift(uuid,integer,timestamp,text,text,text,integer,uuid,uuid,integer),
  public.cancel_gift(uuid,integer) from public,anon;
grant execute on function public.plan_gift(uuid,integer,timestamp,text,text,text,integer,uuid,uuid,integer),
  public.cancel_gift(uuid,integer) to authenticated;

-- Each receipt is a separate credit, even for two gifts in one minute.
create or replace function public.my_sparks() returns jsonb
language sql stable security definer set search_path='' as $$
  with entries as (
    select source,amount,event_day,event_day::timestamp at time zone 'Europe/Kyiv' as at_time
      from anglica_private.spark_ledger where user_id=(select auth.uid())
    union all
    select asset_key,-paid,(purchased_at at time zone 'Europe/Kyiv')::date,purchased_at
      from anglica_private.spark_purchases where user_id=(select auth.uid())
    union all
    select 'gift',sparks,(awarded_at at time zone 'Europe/Kyiv')::date,awarded_at
      from anglica_private.gift_receipts where user_id=(select auth.uid()) and sparks>0
  )
  select jsonb_build_object(
    'balance',coalesce(sum(amount),0),
    'owned',coalesce(jsonb_agg(source order by source) filter(where source like 'frame:%'),'[]'::jsonb),
    'recent',coalesce(jsonb_agg(jsonb_build_object('day',event_day,'amount',amount,'source',source)
      order by n) filter(where n<=20),'[]'::jsonb)
  ) from (select *,row_number() over(order by at_time desc,source) n from entries) t;
$$;

create or replace function anglica_private.weekly_learning_bonus(p_user uuid,p_start timestamptz,p_end timestamptz)
returns bigint language sql stable set search_path='' as $$
  select anglica_private.weekly_bonus_before_packs(p_user,p_start,p_end)
    + (select count(*)*10 from anglica_private.practice_pack_xp
       where user_id=p_user and awarded_at>=p_start and awarded_at<p_end)
    + (select coalesce(sum(reward_points),0) from anglica_private.login_visits
       where user_id=p_user and visit_day>=(p_start at time zone 'Europe/Kyiv')::date
         and visit_day<(p_end at time zone 'Europe/Kyiv')::date)
    + (select coalesce(sum(xp),0) from anglica_private.gift_receipts
       where user_id=p_user and awarded_at>=p_start and awarded_at<p_end);
$$;

-- A row lock and one transaction cover credit, entitlement, inbox and status.
create function anglica_private.dispatch_gifts()
returns void language plpgsql security definer set search_path='' as $$
declare
  g public.scheduled_gifts;
  summary text;
  issued integer;
  learner uuid;
begin
  for g in select * from public.scheduled_gifts
    where delivered_at is null and cancelled_at is null and failure is null and deliver_at<=now()
    order by deliver_at,id limit 25 for update skip locked
  loop
    begin
      if g.kind='badge' then
        select 'Значок «'||title||'»' into summary from public.achievements
          where id=g.badge_id and is_active for share;
        if not found then raise exception 'inactive_badge'; end if;
      elsif g.kind='cosmetic' then
        summary:='Набір «'||case g.asset_key when 'frame:solstice' then 'Сонцестояння'
          when 'frame:sakura' then 'Цвіт сакури' when 'frame:aster' then 'Зорепад' end||'»';
      else
        summary:='+'||g.amount::text||case g.kind when 'xp' then ' XP' else ' ✦' end;
      end if;
      with audience as materialized (
        select id from auth.users where email_confirmed_at<=g.deliver_at and created_at<=g.deliver_at
          and deleted_at is null and (banned_until is null or banned_until<=g.deliver_at)
      ), badges as (
        insert into public.user_achievements(user_id,achievement_id)
          select id,g.badge_id from audience where g.kind='badge'
          on conflict do nothing returning user_id
      ), sets as (
        insert into anglica_private.spark_purchases(user_id,asset_key,paid)
          select id,g.asset_key,0 from audience where g.kind='cosmetic'
          on conflict do nothing returning user_id
      ), receipts as (
        insert into anglica_private.gift_receipts(gift_id,user_id,awarded_at,xp,sparks)
        select g.id,id,g.deliver_at,case when g.kind='xp' then g.amount else 0 end,
          case when g.kind='sparks' then g.amount else 0 end
        from audience where g.kind in ('xp','sparks')
          or id in (select user_id from badges) or id in (select user_id from sets)
        returning user_id
      )
      insert into anglica_private.inbox_messages(recipient,kind,title,body)
        select user_id,'announcement',g.title,concat_ws(E'\n\n',nullif(g.message,''),'Твій подарунок — '||summary||'.')
          from receipts;
      get diagnostics issued = row_count;
      if g.kind='xp' then
        for learner in select user_id from anglica_private.gift_receipts where gift_id=g.id
        loop
          perform anglica_private.auto_enter_weekly_ranking(learner);
          perform anglica_private.bump_community_ranking(learner);
        end loop;
      end if;
      update public.scheduled_gifts set delivered_at=clock_timestamp(),recipient_count=issued,
        revision=revision+1 where id=g.id;
    exception when others then
      -- A broken campaign cannot hold up later deliveries. No partial credits.
      update public.scheduled_gifts set failure=case when sqlerrm='inactive_badge' then 'inactive_badge'
        else sqlstate end, revision=revision+1 where id=g.id;
    end;
  end loop;
end $$;
revoke all on function anglica_private.dispatch_gifts() from public,anon,authenticated;
select cron.schedule('anglica-gifts','* * * * *','select anglica_private.dispatch_gifts()');
notify pgrst,'reload schema';
commit;
