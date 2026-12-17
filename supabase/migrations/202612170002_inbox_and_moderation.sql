begin;
create or replace function anglica_private.has_profanity(input text)
returns boolean language sql immutable set search_path='' as $fn$
  with cleaned as (
    select regexp_replace(lower(coalesce(input,'')),U&'[ьъ\200B-\200F\FEFF]','','g') s
  ), normalized as (
    select translate(raw,
      'абвгґдеєжзиіїйклмнопрстуфхцчшщыэюяё٠0134@$','abvggdeejziieyklmnoprstufhcqwwyeuaeooieaas') value from cleaned cross join lateral (values(s),(regexp_replace(s,'[0-9@$]',' ','g'))) forms(raw)
  ), tokens as (
    select regexp_split_to_table(value,'[^a-z]+') t from normalized
    union all select regexp_replace(value,'[^a-z]+','','g') from normalized
  )
  select exists(select from tokens cross join lateral (values(t),(regexp_replace(t,'([a-z])\1+','\1','g'))) variants(v)
    where v ~ '^(?:(mother|bull|holy|dumb|horse|dip|pieceof)?(fu+ck|fuk|fuc+k|fck|btch|sh+t|phuck|shi+t|shyt|bi+tch|cunt|pussy|dick|cock|asshole|arsehole|bastard|whore|slut|wanker|twat|faggot|nigg(er|a)|douchebag)(s|es|ed|ing|in|er|ers|ery|y|ty|tyer|head|face|off|you|hole|bag|less|ly|up|ass|wit|wad|storm)?|ass|sht|bitching|shitty|fuking|bollocks|goddamn|fucker|dickhead|blowjob|handjob|jackass|dumbass|fak(ing|er|u)?|pohuy|nahuy|(na|po|za|do|vi|vy|ot|vid|pro|ob|raz|roz|pere|o|pri|pid|pod|ne|ni|v|u|s|z|bez|naher|idi(na)?|p(i|o)s(ov|la|li)na)?(s(u|y)(k|c|ch|q)(a|aa|ka|ku|ki|ky|i|u|oyu|ou|in|ina|ar[a-z]*|onok|eno[kc]|ek|iy|k[a-z]*)|s(u|y)ch(k[a-z]*|ar[a-z]*|y)|bl(a|ya|ia)(d[a-z]*|t+[a-z]*)?|hu[iy](lo|la|na|nya|ni|ne|ka|ov[a-z]*|om|com|n[a-z]*)?|(h|kh|x)(u|y)(i|y|j|a|e|o|u)(lo|la|li|na|nya|ni|ne|ka|ov[a-z]*|om|com|n[a-z]*|sos[a-z]*|s|la|na|e[a-z]*|v[a-z]*|t[a-z]*|k[a-z]*|r[a-z]*|va|vo|vi|vat[a-z]*|ev[a-z]*|et|l|la|a|u)?|pisd[a-z]*|p[iy]zd[a-z]*|(y[eio]|e|jo|yo)b(a(t|l|n|s|v|c|q|sh|r|nk|ca)[a-z]*|u(t|c|q|s|n|sh|v)[a-z]*|i(s|t|n|c|s|v)[a-z]*|n[a-z]*|l(an|o|a|i|is|u)[a-z]*|k[a-z]*|e(s|t|m)[a-z]*|at|uc[a-z]*)|mud(a(k|c|ch|q)[a-z]*|il[a-z]*|o[zv][a-z]*)|p[iy]d(o|a|e|i)r(as[a-z]*|i|y|om|a|u|sk[a-z]*|k[a-z]*|ug[a-z]*)?|p[iy]dr(ila|ilo|as|y|i|om|u|ik|uga)?|g(ov|av)n[a-z]*|zalup[a-z]*|dolbo[eiy]b[a-z]*|mand(a|y|u|i)|jop(a|u|i|y|oy)|zhop(a|u|i|y|oy)|kurv(a|i|u|y)|suka|wlu(h|w)[a-z]*|shluha|slyuha|sluxa|gandon[a-z]*|gondon[a-z]*))$');
$fn$;
revoke all on function anglica_private.has_profanity(text) from public,anon,authenticated;

create table if not exists anglica_private.inbox_messages (
  id uuid primary key default gen_random_uuid(),
  recipient uuid references auth.users(id) on delete cascade,
  kind text not null check(kind in ('news','announcement','request','nickname')),
  title text not null check(length(trim(title)) between 1 and 100),
  body text not null check(length(trim(body)) between 1 and 3000),
  sent_at timestamptz not null default now(),
  deadline timestamptz, resolved_at timestamptz,
  check(kind not in ('request','nickname') or recipient is not null),
  check((kind='nickname')=(deadline is not null))
);
create unique index if not exists one_nickname_request on anglica_private.inbox_messages(recipient)
  where kind='nickname' and resolved_at is null;
create index if not exists inbox_recipient_date on anglica_private.inbox_messages(recipient,sent_at desc);
create table if not exists anglica_private.inbox_reads (
  user_id uuid references auth.users(id) on delete cascade,
  message_id uuid references anglica_private.inbox_messages(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key(user_id,message_id)
);
alter table anglica_private.inbox_messages enable row level security;
alter table anglica_private.inbox_reads enable row level security;
revoke all on anglica_private.inbox_messages,anglica_private.inbox_reads from public,anon,authenticated;

create or replace function public.inbox_unread() returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select from anglica_private.inbox_messages m
    where auth.uid() is not null and (m.recipient is null or m.recipient=auth.uid()) and m.resolved_at is null
      and not exists(select from anglica_private.inbox_reads r where r.user_id=auth.uid() and r.message_id=m.id));
$$;
create or replace function public.inbox_list() returns jsonb
language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'kind',m.kind,'title',m.title,'body',m.body,
    'sentAt',m.sent_at,'deadline',m.deadline,'read',r.read_at is not null)
    order by m.deadline nulls last,m.sent_at desc,m.id),'[]')
  from anglica_private.inbox_messages m left join anglica_private.inbox_reads r
    on r.message_id=m.id and r.user_id=auth.uid()
  where auth.uid() is not null and (m.recipient is null or m.recipient=auth.uid()) and m.resolved_at is null;
$$;
create or replace function public.inbox_mark_read(p_id uuid) returns void
language sql security definer set search_path='' as $$
  insert into anglica_private.inbox_reads(user_id,message_id)
    select auth.uid(),m.id from anglica_private.inbox_messages m
    where m.id=p_id and auth.uid() is not null and (m.recipient is null or m.recipient=auth.uid())
      and m.resolved_at is null on conflict do nothing;
$$;
create or replace function public.inbox_admin() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or not coalesce(public.is_anglica_admin(),false) then raise insufficient_privilege; end if;
  return jsonb_build_object('people',(select coalesce(jsonb_agg(jsonb_build_object('id',c.public_id,'alias',c.alias)
    order by c.alias,c.public_id),'[]') from anglica_private.community_cards c join auth.users u on u.id=c.user_id
    where u.email_confirmed_at is not null),
    'history',(select coalesce(jsonb_agg(t order by t.sent desc),'[]') from (
      select m.title,m.body,m.kind,m.sent_at sent,case when m.recipient is null then 'Усі учні' else coalesce(c.alias,'Учень') end target
      from anglica_private.inbox_messages m left join anglica_private.community_cards c on m.recipient=c.user_id
      where m.kind<>'nickname' order by m.sent_at desc limit 30) t));
end;
$$;
create or replace function public.inbox_publish(p_kind text,p_title text,p_body text,p_recipient uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare target uuid; result uuid;
begin
  if auth.uid() is null or not coalesce(public.is_anglica_admin(),false) then raise insufficient_privilege; end if;
  if p_kind not in ('news','announcement','request') or (p_kind='request' and p_recipient is null)
    then raise exception 'Invalid audience or kind'; end if;
  if p_recipient is not null then
    select c.user_id into strict target from anglica_private.community_cards c join auth.users u on u.id=c.user_id
      where c.public_id=p_recipient and u.email_confirmed_at is not null;
  end if;
  insert into anglica_private.inbox_messages(recipient,kind,title,body)
    values(target,p_kind,trim(p_title),trim(p_body)) returning id into result;
  return result;
end;
$$;

revoke all on function public.inbox_list(),public.inbox_unread(),public.inbox_mark_read(uuid),
  public.inbox_admin(),public.inbox_publish(text,text,text,uuid) from public,anon,authenticated;
grant execute on function public.inbox_list(),public.inbox_unread(),public.inbox_mark_read(uuid),
  public.inbox_admin(),public.inbox_publish(text,text,text,uuid) to authenticated;

create or replace function anglica_private.guard_card_text() returns trigger
language plpgsql security definer set search_path='' as $$
declare payload jsonb;
begin
  if tg_table_name='user_word_cards' then
    if new.is_deleted then return new; end if;
    payload:=new.card;
  else payload:=to_jsonb(new); end if;
  if exists(select from jsonb_each_text(payload) f where key in
      ('word','original_word','translation','translations','example','transcription','tags',
       'infinitive','pastSimple','pastParticiple','past_simple','past_participle')
      and anglica_private.has_profanity(value))
    then raise exception 'Прибери лайку з картки, щоб зберегти її.' using errcode='23514'; end if;
  return new;
end;
$$;
drop trigger if exists guard_card_text on public.user_word_cards;
create trigger guard_card_text before insert or update of card,is_deleted on public.user_word_cards
  for each row execute function anglica_private.guard_card_text();
drop trigger if exists guard_card_text on public.cards;
create trigger guard_card_text before insert or update of original_word,translation,example,transcription,infinitive,past_simple,past_participle on public.cards
  for each row execute function anglica_private.guard_card_text();

-- Never let a third-party provider's display name prevent account provisioning.
create or replace function anglica_private.profile_game_alias(metadata jsonb,fallback text)
returns text language sql immutable set search_path='' as $$
  with name as (select trim(regexp_replace(coalesce(nullif(trim(metadata->>'full_name'),''),metadata->>'name',''),'[[:cntrl:]]',' ','g')) value)
  select case when length(value)>=2 and position('@' in value)=0 and not anglica_private.has_profanity(left(value,32))
    then left(value,32) else fallback end from name;
$$;

create or replace function anglica_private.guard_nickname() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_op='UPDATE' and new.alias is not distinct from old.alias then return new; end if;
  if anglica_private.has_profanity(new.alias) then
    raise exception 'Обери ім’я без лайки.' using errcode='23514';
  end if;
  if tg_op='UPDATE' then
    update anglica_private.inbox_messages set resolved_at=now()
      where recipient=new.user_id and kind='nickname' and resolved_at is null;
  end if;
  return new;
end;
$$;
drop trigger if exists guard_nickname on anglica_private.community_cards;
create trigger guard_nickname before insert or update of alias on anglica_private.community_cards
  for each row execute function anglica_private.guard_nickname();

create or replace function anglica_private.warn_nicknames() returns void
language sql security definer set search_path='' as $$
  insert into anglica_private.inbox_messages(recipient,kind,title,body,deadline)
    select c.user_id,'nickname','Зміни нік протягом трьох днів',
      'У твоєму ніку є лайка. Обери інше ім’я у профілі протягом 72 годин. Після цього ми автоматично замінимо нік на згенерований.',
      now()+interval '72 hours' from anglica_private.community_cards c
    where anglica_private.has_profanity(c.alias) on conflict do nothing;
$$;
create or replace function anglica_private.expire_nicknames() returns void
language plpgsql security definer set search_path='' as $$
begin
  update anglica_private.community_cards c
    set alias='Мандрівник '||upper(left(replace(c.public_id::text,'-',''),6)),follows_profile=false
    from anglica_private.inbox_messages m
    where m.kind='nickname' and m.recipient=c.user_id and m.resolved_at is null and m.deadline<=now()
      and anglica_private.has_profanity(c.alias);
  update anglica_private.inbox_messages m set resolved_at=now()
    where m.kind='nickname' and m.resolved_at is null and not exists(
      select from anglica_private.community_cards c where c.user_id=m.recipient and anglica_private.has_profanity(c.alias));
end;
$$;
revoke all on function anglica_private.guard_card_text(),anglica_private.guard_nickname(),
  anglica_private.warn_nicknames(),anglica_private.expire_nicknames(),
  anglica_private.profile_game_alias(jsonb,text) from public,anon,authenticated;
select anglica_private.warn_nicknames();
create extension if not exists pg_cron;
select cron.schedule('anglica-nicknames','* * * * *','select anglica_private.expire_nicknames()');
notify pgrst,'reload schema';
commit;
