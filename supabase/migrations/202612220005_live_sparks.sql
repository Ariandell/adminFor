begin;
-- Realtime exposes only the current account's revision, never the ledger.
create table public.spark_wallet_versions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  revision bigint not null default 1
);
alter table public.spark_wallet_versions enable row level security;
revoke all on public.spark_wallet_versions from public,anon,authenticated;
grant select on public.spark_wallet_versions to authenticated;
create policy own_wallet_version on public.spark_wallet_versions for select
  to authenticated using ((select auth.uid())=user_id);

create function anglica_private.spark_changed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into public.spark_wallet_versions(user_id) values(new.user_id)
    on conflict(user_id) do update set revision=spark_wallet_versions.revision+1;
  return new;
end $$;
revoke all on function anglica_private.spark_changed() from public,anon,authenticated;

create trigger spark_credits_changed after insert or update of amount on anglica_private.spark_ledger
  for each row execute function anglica_private.spark_changed();
create trigger spark_items_changed after insert or update of paid on anglica_private.spark_purchases
  for each row execute function anglica_private.spark_changed();
create trigger spark_gifts_changed after insert or update of sparks on anglica_private.gift_receipts
  for each row when(new.sparks>0) execute function anglica_private.spark_changed();

-- Lifetime credits separate new rewards from purchases between two syncs.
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
    'earned',coalesce(sum(amount) filter(where amount>0),0),
    'revision',coalesce((select revision from public.spark_wallet_versions where user_id=(select auth.uid())),0),
    'owned',coalesce(jsonb_agg(source order by source) filter(where source like 'frame:%'),'[]'::jsonb),
    'recent',coalesce(jsonb_agg(jsonb_build_object('day',event_day,'amount',amount,'source',source)
      order by n) filter(where n<=20),'[]'::jsonb)
  ) from (select *,row_number() over(order by at_time desc,source) n from entries) t;
$$;

alter publication supabase_realtime add table public.spark_wallet_versions;
notify pgrst,'reload schema';
commit;
