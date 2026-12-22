begin;
alter table public.scheduled_gifts add column requires_claim boolean not null default false;
alter table anglica_private.inbox_messages add column spark_gift_id uuid references public.scheduled_gifts(id),
  add constraint private_spark_gift check(spark_gift_id is null or recipient is not null);
create unique index one_spark_letter on anglica_private.inbox_messages(recipient,spark_gift_id)
  where spark_gift_id is not null;

-- Only label old mail with an unambiguous match to an existing receipt.
with matches as (
  select m.id,g.id as gift_id,
    count(*) over(partition by m.id) as letters,
    count(*) over(partition by g.id,m.recipient) as gifts
  from public.scheduled_gifts g
  join anglica_private.gift_receipts r on g.id=r.gift_id and r.sparks=g.amount
  join anglica_private.inbox_messages m on m.recipient=r.user_id and m.kind='announcement'
    and m.title=g.title and m.sent_at between g.deliver_at and g.delivered_at
    and m.body=concat_ws(E'\n\n',nullif(g.message,''),'Твій подарунок — +'||r.sparks::text||' ✦.')
  where g.kind='sparks'
)
update anglica_private.inbox_messages m set spark_gift_id=s.gift_id from matches s
where m.id=s.id and s.letters=1 and s.gifts=1;

create or replace function anglica_private.dispatch_gifts()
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
      if g.kind='sparks' then
        -- The letter is the entitlement. Only the recipient can create a credit.
        insert into anglica_private.inbox_messages(recipient,kind,title,body,spark_gift_id)
          select id,'announcement',g.title,concat_ws(E'\n\n',nullif(g.message,''),
            'Подарунок — +'||g.amount::text||' ✦. Натисни «Забрати». Якщо кнопки немає, онови Anglica.'),g.id
          from auth.users where email_confirmed_at<=g.deliver_at and created_at<=g.deliver_at
          and deleted_at is null and (banned_until is null or banned_until<=g.deliver_at);
        get diagnostics issued=row_count;
        update public.scheduled_gifts set delivered_at=clock_timestamp(),recipient_count=issued,
          revision=revision+1,requires_claim=true where id=g.id;
        continue;
      end if;
      if g.kind='badge' then
        select 'Значок «'||title||'»' into summary from public.achievements
          where id=g.badge_id and is_active for share;
        if not found then raise exception 'inactive_badge'; end if;
      elsif g.kind='cosmetic' then
        summary:='Набір «'||case g.asset_key when 'frame:solstice' then 'Сонцестояння'
          when 'frame:sakura' then 'Цвіт сакури' when 'frame:aster' then 'Зорепад' end||'»';
      else
        summary:='+'||g.amount::text||' XP';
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
          0
        from audience where g.kind='xp'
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

create or replace function public.inbox_list() returns jsonb
language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'kind',m.kind,'title',m.title,'body',m.body,
    'sentAt',m.sent_at,'deadline',m.deadline,'read',r.read_at is not null,
    'sparkGift',case when g.id is not null then jsonb_build_object(
      'amount',g.amount,'note',g.message,'claimed',not g.requires_claim or c.user_id is not null) end)
    order by m.deadline nulls last,m.sent_at desc,m.id),'[]')
  from anglica_private.inbox_messages m
    left join anglica_private.inbox_reads r on r.message_id=m.id and r.user_id=auth.uid()
    left join public.scheduled_gifts g on g.id=m.spark_gift_id and g.kind='sparks'
    left join anglica_private.gift_receipts c on c.gift_id=g.id and c.user_id=m.recipient
  where auth.uid() is not null and (m.recipient is null or m.recipient=auth.uid()) and m.resolved_at is null;
$$;

create or replace function public.inbox_unread() returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select from anglica_private.inbox_messages m
    where auth.uid() is not null and (m.recipient is null or m.recipient=auth.uid()) and m.resolved_at is null
      and (not exists(select from anglica_private.inbox_reads r where r.user_id=auth.uid() and r.message_id=m.id)
        or (m.spark_gift_id is not null and exists(select from public.scheduled_gifts g
          where g.id=m.spark_gift_id and g.requires_claim)
          and not exists(select from anglica_private.gift_receipts c
            where c.gift_id=m.spark_gift_id and c.user_id=m.recipient))));
$$;

create function public.claim_inbox_sparks(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  learner uuid:=auth.uid();
  gift public.scheduled_gifts;
  awarded boolean:=false;
begin
  if learner is null then raise insufficient_privilege; end if;
  select g.* into gift from anglica_private.inbox_messages m
    join public.scheduled_gifts g on g.id=m.spark_gift_id
    where m.id=p_id and m.recipient=learner and m.resolved_at is null
      and g.kind='sparks' and g.delivered_at is not null and g.cancelled_at is null
    for update of m;
  if not found then raise exception 'gift_unavailable' using errcode='42501'; end if;
  if gift.requires_claim then
    insert into anglica_private.gift_receipts(gift_id,user_id,awarded_at,sparks)
      values(gift.id,learner,now(),gift.amount)
      on conflict (gift_id,user_id) do nothing;
    awarded:=found;
  end if;
  insert into anglica_private.inbox_reads(user_id,message_id)
    values(learner,p_id) on conflict do nothing;
  return jsonb_build_object('awarded',awarded,'wallet',public.my_sparks());
end $$;
revoke all on function public.claim_inbox_sparks(uuid) from public,anon;
grant execute on function public.claim_inbox_sparks(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
