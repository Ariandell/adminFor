begin;

-- Roll out on a clean Kyiv week. Reapplying the migration preserves the date.
create table if not exists anglica_private.weekly_xp_policy (
  id text primary key,
  starts_on date not null
);
alter table anglica_private.weekly_xp_policy enable row level security;
revoke all on anglica_private.weekly_xp_policy from public,anon,authenticated;
insert into anglica_private.weekly_xp_policy(id,starts_on)
values ('learning_bonuses_v1', date_trunc('week',now() at time zone 'Europe/Kyiv')::date + 7)
on conflict (id) do nothing;

-- A lifetime receipt per learner and quiz. Content edits cannot re-award it.
create table if not exists anglica_private.perfect_quiz_xp (
  user_id uuid not null references auth.users(id) on delete cascade,
  lesson_id uuid not null,
  block_id text not null,
  awarded_at timestamptz not null,
  primary key (user_id,lesson_id,block_id)
);
alter table anglica_private.perfect_quiz_xp enable row level security;
revoke all on anglica_private.perfect_quiz_xp from public,anon,authenticated;
create index if not exists perfect_quiz_xp_week on anglica_private.perfect_quiz_xp(user_id,awarded_at);

create or replace function anglica_private.capture_perfect_quiz_xp()
returns trigger language plpgsql security definer set search_path='' as $$
declare learner uuid;
begin
  -- Activity sync already serializes each learner and validates answers against
  -- the lesson. Only consider quiz blocks touched by this accepted batch.
  for learner in
    with touched as (
      select distinct n.user_id,n.lesson_id,n.block_id,n.activity_day,n.content_revision
      from xp_question_rows n
      join anglica_private.weekly_xp_policy p on p.id='learning_bonuses_v1'
      where n.activity_day>=p.starts_on and n.result='correct'
    ), earned as (
      insert into anglica_private.perfect_quiz_xp(user_id,lesson_id,block_id,awarded_at)
      select t.user_id,t.lesson_id,t.block_id,max(a.received_at)
      from touched t join public.lessons l on l.id=t.lesson_id
      join anglica_private.daily_question_attempts a
        on a.user_id=t.user_id and a.lesson_id=t.lesson_id and a.block_id=t.block_id
       and a.activity_day=t.activity_day and a.content_revision=t.content_revision
      where t.content_revision=md5(jsonb_build_object('blocks',l.content->'blocks','introduction',l.content->'introduction')::text)
        and not exists (
          select 1 from anglica_private.perfect_quiz_xp q
          where q.user_id=t.user_id and q.lesson_id=t.lesson_id and q.block_id=t.block_id
        )
      group by t.user_id,t.lesson_id,t.block_id,t.activity_day,l.content
      having count(*)>=3 and bool_and(a.result='correct')
        and count(*)=(select count(*) from anglica_private.daily_block_questions(l.content,t.block_id))
      order by t.activity_day
      on conflict do nothing
      returning user_id
    )
    select distinct user_id from earned
  loop
    if exists (select 1 from anglica_private.community_cards where user_id=learner and published) then
      perform anglica_private.bump_community_ranking(learner);
    end if;
  end loop;
  return null;
end;
$$;
revoke all on function anglica_private.capture_perfect_quiz_xp() from public,anon,authenticated;
create or replace trigger capture_perfect_quiz_xp after insert on anglica_private.daily_question_attempts
  referencing new table as xp_question_rows for each statement
  execute function anglica_private.capture_perfect_quiz_xp();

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
  else 0 end;
$$;
revoke all on function anglica_private.weekly_learning_bonus(uuid,timestamptz,timestamptz) from public,anon,authenticated;

create or replace function anglica_private.community_ranking()
returns table(user_id uuid,card jsonb,score bigint,lessons bigint,place bigint,ordinal bigint)
language sql stable security definer set search_path='' as $$
  with boundary as (
    select date_trunc('week',now() at time zone 'Europe/Kyiv') at time zone 'Europe/Kyiv' as starts,
      (date_trunc('week',now() at time zone 'Europe/Kyiv')+interval '7 days') at time zone 'Europe/Kyiv' as ends
  ), published as materialized (
    select c.* from anglica_private.community_cards c join auth.users u on u.id=c.user_id
    where c.published and u.email_confirmed_at is not null and exists (
      select 1 from anglica_private.daily_assignments a cross join boundary b
      where a.user_id=c.user_id and a.awarded_at>=b.starts and a.awarded_at<b.ends
        and a.quest_day>=(b.starts at time zone 'Europe/Kyiv')::date
        and a.quest_day<(b.ends at time zone 'Europe/Kyiv')::date
        and a.target>0 and a.progress>=a.target
    )
  ), completion_totals as (
    select x.user_id,count(*) as lessons,
      count(*) filter(where x.first_completed_at>=b.starts and x.first_completed_at<b.ends)*10 as points
    from public.user_lesson_completions x join published c using(user_id) cross join boundary b group by x.user_id
  ), reward_totals as (
    select a.user_id,sum(a.reward_points) as points from anglica_private.daily_assignments a
    join published c using(user_id) cross join boundary b
    where a.awarded_at>=b.starts and a.awarded_at<b.ends group by a.user_id
  ), totals as (
    select c.user_id,anglica_private.community_card_json(c::anglica_private.community_cards) as card,c.public_id,c.alias,
      coalesce(x.points,0)+coalesce(a.points,0)+anglica_private.weekly_learning_bonus(c.user_id,b.starts,b.ends) as score,
      case when c.show_lessons then coalesce(x.lessons,0) end as lessons
    from published c left join completion_totals x using(user_id) left join reward_totals a using(user_id) cross join boundary b
  )
  select user_id,card,score,lessons,dense_rank() over(order by score desc),
    row_number() over(order by score desc,lower(alias),public_id) from totals;
$$;
revoke all on function anglica_private.community_ranking() from public,anon,authenticated;

create or replace function public.community_public_card(p_public_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; starts timestamptz; ends timestamptz; learner uuid:=(select auth.uid());
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  starts:=date_trunc('week',now() at time zone 'Europe/Kyiv') at time zone 'Europe/Kyiv';
  ends:=(date_trunc('week',now() at time zone 'Europe/Kyiv')+interval '7 days') at time zone 'Europe/Kyiv';
  select anglica_private.community_card_json(c)||jsonb_build_object(
    'score',(select count(*)*10 from public.user_lesson_completions x where x.user_id=c.user_id and x.first_completed_at>=starts and x.first_completed_at<ends)
      +coalesce((select sum(a.reward_points) from anglica_private.daily_assignments a where a.user_id=c.user_id and a.awarded_at>=starts and a.awarded_at<ends),0) + anglica_private.weekly_learning_bonus(c.user_id,starts,ends),
    'lessons',case when c.show_lessons then (select count(*) from public.user_lesson_completions x where x.user_id=c.user_id) end,
    'place',(select r.place from anglica_private.community_ranking() r where r.user_id=c.user_id),
    'isMe',c.user_id=learner) into result
  from anglica_private.community_cards c join auth.users u on u.id=c.user_id
  where c.public_id=p_public_id and c.published and u.email_confirmed_at is not null;
  if result is null then raise exception 'card_unavailable' using errcode='42501'; end if;
  return result;
end;
$$;

commit;
