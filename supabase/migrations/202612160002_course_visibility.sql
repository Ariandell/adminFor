-- Preserve publication and preview grants when toggling student visibility.
begin;
alter table public.courses add column if not exists is_hidden boolean not null default false;
alter policy anglica_published_courses on public.courses using (is_published and not is_hidden);

CREATE OR REPLACE FUNCTION public.learning_has_course_preview(p_course_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (select auth.uid()) is not null and exists (
    select 1 from anglica_private.course_preview_grants g
    join public.courses c on c.id=g.course_id and not c.is_hidden
    where g.user_id=(select auth.uid()) and g.course_id=p_course_id
      and (g.expires_at is null or g.expires_at>now())
  );
$function$
;

create or replace view public.lesson_catalog as
  select l.id,l.course_id,l.title,l.description,l.order_index,l.is_unlocked,l.access_tier,l.is_published
  from public.lessons l join public.courses c on c.id=l.course_id
  where public.is_anglica_admin() or (not c.is_hidden and
    ((l.is_published and c.is_published) or public.learning_has_course_preview(c.id)));

CREATE OR REPLACE FUNCTION public.learning_can_open(p_lesson_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target record;
  predecessor uuid;
  completed_at timestamptz;
  learner uuid := (select auth.uid());
begin
  if learner is null then return false; end if;
  select l.id, l.course_id, l.order_index, l.is_published,
         l.is_unlocked, l.access_tier, c.is_published as course_published,
         c.access_tier as course_tier
    into target
    from public.lessons l join public.courses c on c.id = l.course_id
    where l.id = p_lesson_id and (not c.is_hidden or public.is_anglica_admin());
  if not found then return false; end if;
  if public.is_anglica_admin() or public.learning_has_course_preview(target.course_id) then
    return true;
  end if;
  if not target.is_published or not target.is_unlocked
     or not target.course_published or target.access_tier <> 'free'
     or target.course_tier <> 'free' then
    return false;
  end if;
  if exists (select 1 from public.user_lesson_completions x
             where x.user_id = learner and x.lesson_id = p_lesson_id) then
    return true;
  end if;
  select l.id into predecessor from public.lessons l
    where l.course_id = target.course_id and l.is_published and l.is_unlocked
      and (l.order_index, l.id) < (target.order_index, target.id)
    order by l.order_index desc, l.id desc limit 1;
  if predecessor is null then return true; end if;
  select x.first_completed_at into completed_at
    from public.user_lesson_completions x
    where x.user_id = learner and x.lesson_id = predecessor;
  return completed_at is not null and completed_at + interval '8 hours' <= now();
end;
$function$
;

CREATE OR REPLACE FUNCTION public.learning_card_visible(p_card_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.cards k
    join public.lessons l on l.id = k.lesson_id
    join public.courses c on c.id = l.course_id
    where k.id = p_card_id and not c.is_hidden and (public.learning_has_course_preview(c.id) or
      (l.is_published and l.is_unlocked and c.is_published
       and l.access_tier = 'free' and c.access_tier = 'free'))
  );
$function$
;

CREATE OR REPLACE FUNCTION anglica_private.daily_course_lessons(p_user uuid, p_course uuid)
 RETURNS TABLE(lesson_id uuid, course_id uuid, first_completed_at timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select l.id,l.course_id,x.first_completed_at from public.lessons l
  join public.courses c on c.id=l.course_id
  left join public.user_lesson_completions x on x.lesson_id=l.id and x.user_id=p_user
  where not c.is_hidden and (p_course is null or l.course_id=p_course)
    and ((c.is_published and l.is_published and l.is_unlocked
      and c.access_tier='free' and l.access_tier='free')
      or public.learning_has_course_preview(c.id) or public.is_anglica_admin());
$function$
;

CREATE OR REPLACE FUNCTION anglica_private.daily_quest_capacity_v2_core(p_user uuid, p_kind text, p_course uuid, p_starts timestamp with time zone, p_ends timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  total integer;
begin
  case p_kind
    when 'lessons_completed' then
      select count(*) into total from public.lessons l join public.courses c on c.id=l.course_id
      where not c.is_hidden and ((l.is_published and l.is_unlocked and c.is_published)
          or public.learning_has_course_preview(c.id) or public.is_anglica_admin())
        and (p_course is null or l.course_id=p_course)
        and not exists (select 1 from public.user_lesson_completions x
          where x.user_id=p_user and x.lesson_id=l.id and x.first_completed_at<p_starts)
        and exists (select 1 from public.lessons access_lesson
          where access_lesson.course_id=l.course_id and public.learning_can_open(access_lesson.id));
    when 'courses_practiced' then
      select count(distinct l.course_id) into total from anglica_private.daily_course_lessons(p_user,null) l
      where (l.first_completed_at is null or l.first_completed_at>=p_starts)
        and public.learning_can_open(l.lesson_id);
    when 'quiz_lessons_checked' then
      select count(*) into total from anglica_private.daily_course_lessons(p_user,p_course) l
      where (l.first_completed_at>=p_starts and l.first_completed_at<p_ends and exists (
        select 1 from anglica_private.daily_quiz_completions q where q.user_id=p_user and q.lesson_id=l.lesson_id))
        or (l.first_completed_at is null and public.learning_can_open(l.lesson_id) and exists (
          select 1 from public.lessons lesson
          cross join lateral anglica_private.daily_quiz_questions(lesson.content) q
          where lesson.id=l.lesson_id
          group by lesson.id having count(*)=count(distinct q.answer_key)
            and bool_and(coalesce(q.question->>'type','') in ('single_choice','multiple_choice','text_input','matching','ordering'))));
    when 'personal_words_added' then
      total:=30;
    when 'personal_cards_reviewed' then
      select count(*) into total from anglica_private.daily_personal_word_keys(p_user);
    else
      select count(*) into total from anglica_private.daily_word_keys(p_user,p_course) k
      where p_kind not in ('weak_words','weak_words_known') or exists (
        select 1 from public.user_word_practice_events old
        where old.user_id=p_user and old.word_key=k.word_key and old.kind='incorrect' and old.received_at<p_starts);
  end case;
  return total;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.learning_state_snapshot(p_expected_account_id uuid, p_course_id uuid, p_known_version bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  learner uuid := (select auth.uid());
  version_now bigint;
  body jsonb;
  study_day date := (now() at time zone 'Europe/Kyiv')::date;
  streak integer := 0;
begin
  if learner is null or learner is distinct from p_expected_account_id then
    raise exception 'account_mismatch' using errcode = '42501';
  end if;
  select coalesce(s.state_version, 0) into version_now
    from public.user_learning_state s where s.user_id = learner;
  version_now := coalesce(version_now, 0);
  if p_known_version = version_now then
    return jsonb_build_object('stateVersion', version_now, 'serverNow', now(),
      'unchanged', true);
  end if;
  if not exists (select 1 from public.user_learning_days d
                 where d.user_id = learner and d.learning_day = study_day) then
    study_day := study_day - 1;
  end if;
  while exists (select 1 from public.user_learning_days d
                where d.user_id = learner and d.learning_day = study_day) loop
    streak := streak + 1;
    study_day := study_day - 1;
  end loop;
  select jsonb_build_object(
    'stateVersion', version_now, 'serverNow', now(), 'unchanged', false,
    'streakDays', streak,
    'activeCourseId', (select active_course_id from public.user_learning_state where user_id = learner),
    'access', coalesce((select jsonb_object_agg(l.id::text, public.learning_can_open(l.id))
      from public.lessons l join public.courses c on c.id = l.course_id
      where not c.is_hidden and l.course_id = p_course_id
        and ((l.is_published and c.is_published) or public.is_anglica_admin()
          or public.learning_has_course_preview(c.id))), '{}'::jsonb),
    'completions', coalesce((select jsonb_object_agg(x.lesson_id::text, x.first_completed_at)
      from public.user_lesson_completions x join public.lessons l on l.id = x.lesson_id
      where x.user_id = learner and l.course_id = p_course_id), '{}'::jsonb),
    'drafts', coalesce((select jsonb_object_agg(d.lesson_id::text,
      jsonb_build_object('anchorId', d.anchor_id, 'alignment', d.alignment,
      'contentRevision', d.content_revision, 'draftVersion', d.draft_version,
      'readingProgress', d.reading_progress, 'updatedAt', d.updated_at))
      from public.user_lesson_drafts d join public.lessons l on l.id = d.lesson_id
      where d.user_id = learner and l.course_id = p_course_id), '{}'::jsonb)
  ) into body;
  return body;
end;
$function$
;

CREATE OR REPLACE FUNCTION anglica_private.profile_statistics_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare learner uuid := (select auth.uid()); result jsonb;
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  with
  words as materialized (select word_key,kind,(occurred_at at time zone 'Europe/Kyiv')::date as day,occurred_at
    from public.user_word_practice_events where user_id=learner),
  last_miss as (select word_key,max(occurred_at) as stamp from words where kind='incorrect' group by word_key),
  mastered as (select w.word_key from words w left join last_miss m using(word_key)
    where w.kind='correct' and (m.stamp is null or w.occurred_at>m.stamp)
    group by w.word_key having count(distinct w.day)>=3),
  word_days as (select day,count(*) filter(where kind<>'shown') as answers,
    count(*) filter(where kind='correct') as known from words group by day),
  completion_days as (select (first_completed_at at time zone 'Europe/Kyiv')::date as day,count(*) as lessons
    from public.user_lesson_completions where user_id=learner group by 1),
  activity_days as (select activity_day as day,least(sum(seconds),86400) as seconds,
    count(*) filter(where kind='exercise') as exercises,
    count(*) filter(where kind='exercise' and score=1) as correct,
    count(*) filter(where kind in ('speaking','pronunciation_read','pronunciation_free')) as voice,
    coalesce(jsonb_agg(score order by received_at) filter(where kind='pronunciation_read' and score is not null),'[]') as scores,
    coalesce(jsonb_agg(score order by received_at) filter(where kind='pronunciation_free' and score is not null),'[]') as free_scores
    from public.user_profile_activity where user_id=learner group by activity_day),
  days as (select day from word_days union select day from completion_days union select day from activity_days
    union select learning_day from public.user_learning_days where user_id=learner),
  course_stats as (select c.id,c.title,c.level,
    count(l.id) as total,count(x.lesson_id) as completed,
    exists(select 1 from public.user_lesson_drafts d join public.lessons dl on dl.id=d.lesson_id
      where d.user_id=learner and dl.course_id=c.id) as started
    from public.courses c join public.lessons l on l.course_id=c.id and (l.is_published or public.is_anglica_admin() or public.learning_has_course_preview(c.id))
    left join public.user_lesson_completions x on x.lesson_id=l.id and x.user_id=learner
    where not c.is_hidden and (c.is_published or public.is_anglica_admin() or public.learning_has_course_preview(c.id)) group by c.id,c.title,c.level),
  tough as (select word_key as word,count(*) filter(where kind='correct') as correct,
    count(*) filter(where kind='incorrect') as incorrect from words group by word_key
    having count(*) filter(where kind='incorrect')>0
    order by count(*) filter(where kind='incorrect')::numeric / greatest(count(*) filter(where kind<>'shown'),1) desc,
      count(*) filter(where kind='incorrect') desc,word_key limit 5)
  select jsonb_build_object(
    'today',(now() at time zone 'Europe/Kyiv')::date,
    'avatar',coalesce((select avatar from public.user_profile_details where user_id=learner),'iris'),
    'lessons',(select count(*) from public.user_lesson_completions where user_id=learner),
    'words',(select count(distinct word_key) from words where kind<>'shown'),
    'mastered',(select count(*) from mastered),
    'toughWords',coalesce((select jsonb_agg(to_jsonb(t)) from tough t),'[]'),
    'courses',coalesce((select jsonb_agg(to_jsonb(c) order by completed desc,title) from course_stats c),'[]'),
    'days',coalesce((select jsonb_agg(jsonb_build_object('day',d.day,
      'studied',exists(select 1 from public.user_learning_days ld where ld.user_id=learner and ld.learning_day=d.day),
      'lessons',coalesce(c.lessons,0),
      'answers',coalesce(w.answers,0),'known',coalesce(w.known,0),'seconds',coalesce(a.seconds,0),
      'exercises',coalesce(a.exercises,0),'correct',coalesce(a.correct,0),'voice',coalesce(a.voice,0),
      'scores',coalesce(a.scores,'[]'),'freeScores',coalesce(a.free_scores,'[]')) order by d.day)
      from days d left join word_days w using(day) left join completion_days c using(day)
      left join activity_days a using(day) where d.day<=(now() at time zone 'Europe/Kyiv')::date),'[]')
  ) into result;
  return result;
end;
$function$
;

notify pgrst, 'reload schema';
commit;
