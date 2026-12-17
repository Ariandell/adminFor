-- Run in a seeded test project only. All synthetic fixtures and function replacements roll back.
begin;
do $test$
declare
  student uuid:=gen_random_uuid(); pub uuid; adminid uuid; mid uuid;
begin
  select user_id into strict adminid from public.anglica_admin_members order by user_id limit 1;
  insert into auth.users(id,email_confirmed_at) values(student,now());
  select public_id into strict pub from anglica_private.community_cards where user_id=student;
  perform set_config('request.jwt.claim.sub',adminid::text,true);
  perform public.inbox_admin();
  mid:=public.inbox_publish('request','Test','Only for test',pub);
  if public.inbox_list() @> jsonb_build_array(jsonb_build_object('id',mid)) then raise exception 'private letter leaked'; end if;
  perform public.inbox_mark_read(mid);
  if exists(select from anglica_private.inbox_reads where message_id=mid) then raise exception 'other account marked as read'; end if;
  perform set_config('request.jwt.claim.sub',student::text,true);
  if not public.inbox_unread() or not (public.inbox_list() @> jsonb_build_array(jsonb_build_object('id',mid,'read',false))) then raise exception 'missing unread'; end if;
  perform public.inbox_mark_read(mid); perform public.inbox_mark_read(mid);
  if not (public.inbox_list() @> jsonb_build_array(jsonb_build_object('id',mid,'read',true))) then raise exception 'not read'; end if;
  begin perform public.inbox_publish('news','Test','test',null); raise exception 'expected denied'; exception when insufficient_privilege then null; end;
  begin perform public.inbox_admin(); raise exception 'expected denied'; exception when insufficient_privilege then null; end;
  begin update anglica_private.community_cards set alias='shit123' where user_id=student; raise exception 'accepted nickname'; exception when check_violation then null; end;
  begin insert into public.user_word_cards(user_id,word_key,card,is_deleted) values(student,'hello','{"word":"hello","translation":"сука"}',false);
    raise exception 'accepted card'; exception when check_violation then if sqlerrm not like 'Прибери%' then raise; end if; end;
  -- Emulate a legacy name without bypassing the trigger for any existing user.
  update anglica_private.community_cards set alias='TestLegacy' where user_id=student;
  create or replace function anglica_private.has_profanity(input text) returns boolean language sql immutable set search_path='' as $f$ select input='TestLegacy' $f$;
  perform anglica_private.warn_nicknames(); perform anglica_private.warn_nicknames(); perform anglica_private.expire_nicknames();
  if (select count(*) from anglica_private.inbox_messages where recipient=student and deadline=now()+interval '72 hours' and resolved_at is null)<>1 then raise exception 'deadline or dedup'; end if;
  update anglica_private.community_cards set alias='Normal' where user_id=student;
  if exists(select from anglica_private.inbox_messages where recipient=student and kind='nickname' and resolved_at is null) then raise exception 'unresolved'; end if;
  -- Simulate a further newly prohibited term.
  create or replace function anglica_private.has_profanity(input text) returns boolean language sql immutable set search_path='' as $f$ select input='Normal' $f$;
  perform anglica_private.warn_nicknames();
  update anglica_private.inbox_messages set deadline=now()-interval '1 second' where recipient=student and kind='nickname' and resolved_at is null;
  perform anglica_private.expire_nicknames();
  if not exists(select from anglica_private.community_cards where user_id=student and alias like 'Мандрівник %') then raise exception 'rename failed'; end if;
end $test$;
rollback;
