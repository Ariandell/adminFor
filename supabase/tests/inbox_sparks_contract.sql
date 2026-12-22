begin;
do $$
declare
  a uuid:=gen_random_uuid();
  b uuid:=gen_random_uuid();
  gift uuid:=gen_random_uuid();
  letter uuid;
  other_letter uuid;
  result jsonb;
begin
  insert into auth.users(id,created_at,email_confirmed_at)
    values(a,now()-interval '1 day',now()-interval '1 day'),
      (b,now()-interval '1 day',now()-interval '1 day'),
      (gen_random_uuid(),now()-interval '1 day',null);
  insert into public.scheduled_gifts(id,deliver_at,title,message,kind,amount)
    values(gift,now()-interval '1 minute','Gift','note','sparks',35);
  perform anglica_private.dispatch_gifts();
  perform anglica_private.dispatch_gifts();
  if not exists(select from public.scheduled_gifts where id=gift and recipient_count=2 and requires_claim)
    or exists(select from anglica_private.gift_receipts where gift_id=gift)
    then raise exception 'delivery must only create mail'; end if;
  select id into strict letter from anglica_private.inbox_messages where recipient=a and spark_gift_id=gift;
  select id into strict other_letter from anglica_private.inbox_messages where recipient=b and spark_gift_id=gift;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.inbox_mark_read(letter);
  if (public.my_sparks()->>'balance')::integer<>0 or not public.inbox_unread()
    or public.inbox_list()->0->'sparkGift' is distinct from jsonb_build_object('amount',35,'note','note','claimed',false)
    or jsonb_array_length(public.inbox_list())<>1 then raise exception 'opening mail must not claim'; end if;
  begin
    perform public.claim_inbox_sparks(other_letter);
    raise exception 'foreign claim';
  exception when insufficient_privilege then null;
  end;
  result:=public.claim_inbox_sparks(letter);
  if result->>'awarded' is distinct from 'true' or result->'wallet'->>'balance' is distinct from '35'
    or result->'wallet'->>'earned' is distinct from '35' or public.inbox_unread()
    or public.inbox_list()->0->'sparkGift'->>'claimed' is distinct from 'true'
    then raise exception 'claim failed %',result; end if;
  if public.claim_inbox_sparks(letter)->>'awarded' is distinct from 'false'
    or (select count(*) from anglica_private.gift_receipts where gift_id=gift)<>1 then raise exception 'retry'; end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  if public.my_sparks()->>'balance'<>'0' or not public.inbox_unread() then raise exception 'other user'; end if;
  perform public.claim_inbox_sparks(other_letter);
  if public.inbox_unread() then raise exception 'claim should mark read'; end if;
  insert into public.scheduled_gifts(id,deliver_at,title,message,kind,amount)
    values(gen_random_uuid(),now()-interval '1 minute','XP','note','xp',15);
  perform anglica_private.dispatch_gifts();
  if (select count(*) from anglica_private.gift_receipts where xp=15)<>2 then raise exception 'XP regression'; end if;
end $$;
rollback;
