begin;

-- Only packaged artwork can be listed. NULL means off sale, zero means free.
alter table public.reward_library add column shop_price integer,
  drop constraint reward_payload,
  add constraint reward_payload check (
    case kind
      when 'xp' then amount is not null and amount between 1 and 30
      when 'sparks' then amount is not null and amount between 1 and 1000000
      when 'premium' then amount is not null and amount between 1 and 365
      when 'discount' then amount is not null and amount between 1 and 100
      else amount is null
    end and (kind='badge')=(badge_id is not null)
    and (kind='cosmetic')=(asset_key is not null)
    and (asset_key is null or asset_key in ('frame:tide','card:lagoon','profile:lagoon','row:lagoon',
      'frame:solstice','frame:aster','frame:sakura'))
    and (shop_price is null or (kind='cosmetic' and shop_price between 0 and 1000000
      and asset_key in ('frame:solstice','frame:aster','frame:sakura')))
  );
create unique index one_listing_per_asset on public.reward_library(asset_key)
  where not archived and shop_price is not null;
insert into public.reward_library(title,kind,asset_key,shop_price) values
 ('Сонцестояння','cosmetic','frame:solstice',0),
 ('Зорепад','cosmetic','frame:aster',35),
 ('Цвіт сакури','cosmetic','frame:sakura',60);

-- One receipt is both the debit and the permanent entitlement. Archiving,
-- renaming or repricing a listing never changes an existing purchase.
create table anglica_private.spark_purchases (
  user_id uuid not null references auth.users(id) on delete cascade,
  asset_key text not null check(asset_key in ('frame:solstice','frame:aster','frame:sakura')),
  paid integer not null check(paid between 0 and 1000000),
  purchased_at timestamptz not null default now(),
  primary key(user_id,asset_key)
);
alter table anglica_private.spark_purchases enable row level security;
revoke all on anglica_private.spark_purchases from public,anon,authenticated;

create or replace function public.my_sparks() returns jsonb
language sql stable security definer set search_path='' as $$
  with entries as (
    select source,amount,event_day, event_day::timestamp at time zone 'Europe/Kyiv' as at_time
    from anglica_private.spark_ledger where user_id=(select auth.uid())
    union all
    select asset_key,-paid,(purchased_at at time zone 'Europe/Kyiv')::date,purchased_at
    from anglica_private.spark_purchases where user_id=(select auth.uid())
  )
  select jsonb_build_object(
    'balance',coalesce(sum(amount),0),
    'owned',coalesce(jsonb_agg(source order by source) filter(where source like 'frame:%'),'[]'::jsonb),
    'recent',coalesce(jsonb_agg(jsonb_build_object('day',event_day,'amount',amount,'source',source)
      order by n) filter(where n<=20),'[]'::jsonb)
  ) from (select *,row_number() over(order by at_time desc,source) n from entries) t;
$$;

create function public.spark_shop() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object(
    'wallet',public.my_sparks(),
    'frame',(select frame from anglica_private.community_cards where user_id=(select auth.uid())),
    'offers',coalesce(jsonb_object_agg(asset_key,shop_price),'{}'::jsonb))
  from public.reward_library where not archived and shop_price is not null;
$$;

create function public.spark_buy(p_asset text,p_expected_price integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare learner uuid:=auth.uid(); price integer;
begin
  if learner is null or not exists(select 1 from auth.users where id=learner and email_confirmed_at is not null)
    then raise exception 'authentication_required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('spark-balance/'||learner::text,0));
  if exists(select 1 from anglica_private.spark_purchases where user_id=learner and asset_key=p_asset)
    then return public.spark_shop(); end if;
  select shop_price into price from public.reward_library
    where asset_key=p_asset and shop_price is not null and not archived for share;
  if not found or price is distinct from p_expected_price then raise exception 'offer_changed'; end if;
  if (public.my_sparks()->>'balance')::bigint < price then raise exception 'insufficient_sparks'; end if;
  insert into anglica_private.spark_purchases(user_id,asset_key,paid) values(learner,p_asset,price);
  return public.spark_shop();
end $$;

alter table anglica_private.community_cards drop constraint community_cards_frame_check,
  add constraint community_cards_frame_check check(frame in ('none','line','double','tide','solstice','aster','sakura'));
-- All versions of the card editor pass through this base function.
do $migration$
declare
  def text:=pg_get_functiondef('public.community_save_card(text,text,text,text,boolean,boolean,boolean)'::regprocedure);
  original text:=$s$p_frame not in ('none','line','double','tide')$s$;
begin
  if strpos(def,original)=0 then raise exception 'Unexpected card validation'; end if;
  execute replace(def,original,$s$(p_frame not in ('none','line','double','tide') and not exists (
    select 1 from anglica_private.spark_purchases where user_id=learner and asset_key='frame:'||p_frame))$s$);
end $migration$;

create function public.spark_equip(p_frame text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare learner uuid:=auth.uid();
begin
  if learner is null or p_frame is null or (p_frame not in ('none','tide') and not exists (
    select 1 from anglica_private.spark_purchases where user_id=learner and asset_key='frame:'||p_frame))
  then raise exception 'frame_not_owned' using errcode='42501'; end if;
  update anglica_private.community_cards set frame=p_frame,updated_at=now()
    where user_id=learner and frame is distinct from p_frame;
  if found then
    perform anglica_private.bump_community_ranking(learner);
  elsif not exists(select 1 from anglica_private.community_cards where user_id=learner) then
    raise exception 'card_missing';
  end if;
  return public.spark_shop();
end $$;
revoke all on function public.spark_shop(), public.spark_buy(text,integer), public.spark_equip(text) from public,anon;
grant execute on function public.spark_shop(), public.spark_buy(text,integer), public.spark_equip(text) to authenticated;
notify pgrst, 'reload schema';
commit;
