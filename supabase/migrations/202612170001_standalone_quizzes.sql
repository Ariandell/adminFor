begin;
-- Keep quiz clusters attached to their listening track through separators.
-- Authors can explicitly opt a self-contained quiz in, or exclude any context-dependent one.
create or replace function anglica_private.standalone_quizzes(content jsonb)
returns table(block jsonb) language sql immutable set search_path='' as $$
  with blocks as (
    select b, i, b->>'type' kind
    from jsonb_array_elements(case when jsonb_typeof(content->'blocks')='array'
      then content->'blocks' else '[]'::jsonb end) with ordinality t(b,i)
  ), context as (
    select *,max(i) filter(where kind='audio') over w as audio,
      max(i) filter(where kind not in ('quiz','delimiter','pageBreak','audio')) over w as other
    from blocks window w as (order by i)
  )
  select b from context where kind='quiz' and case b#>>'{data,practicePack}'
    when 'exclude' then false when 'include' then true
    else (audio is null or (other>audio and i-audio>3))
      and coalesce(b#>>'{data,title}','') !~* '(аудіюван|аудіо|прослухай|послухай|listening|listen to (the|this) (audio|recording|dialogue))'
    end;
$$;
revoke all on function anglica_private.standalone_quizzes(jsonb) from public,anon,authenticated;

create or replace function anglica_private.practice_prompt_allowed(prompt text)
returns boolean language sql immutable set search_path='' as $$
  select coalesce(prompt,'') !~* '(аудіюван|аудіозапис|прослухай|послухай аудіо|this audio|according to the (audio|recording)|listen to the (audio|recording|dialogue))';
$$;
revoke all on function anglica_private.practice_prompt_allowed(text) from public,anon,authenticated;

create or replace function anglica_private.pack_item_current(item jsonb)
returns boolean language sql stable set search_path='' as $$
  select public.learning_can_open((item->>'lessonId')::uuid)
    and anglica_private.practice_prompt_allowed(item->>'text') and exists (
    select from public.lessons l cross join lateral anglica_private.standalone_quizzes(l.content) b
    cross join lateral jsonb_array_elements(case when jsonb_typeof(b.block#>'{data,questions}')='array'
      then b.block#>'{data,questions}' else '[]'::jsonb end) candidate
    where l.id=(item->>'lessonId')::uuid and trim(candidate->>'text')=item->>'text'
      and candidate->>'type'='single_choice'
  );
$$;
revoke all on function anglica_private.pack_item_current(jsonb) from public,anon,authenticated;

create or replace function anglica_private.build_practice_pack(p_user uuid)
returns jsonb language sql volatile set search_path='' as $$
  with lessons as materialized (
    select l.id,l.title,l.content
    from public.user_lesson_completions c join public.lessons l on l.id=c.lesson_id
    where c.user_id=p_user and public.learning_can_open(l.id)
    order by c.first_completed_at desc limit 40
  ), candidates as (
    select l.id,l.title,trim(q->>'text') prompt,q->'correctAnswerIndex' answer,a.options
    from lessons l cross join lateral anglica_private.standalone_quizzes(l.content) b
    cross join lateral jsonb_array_elements(case when jsonb_typeof(b.block#>'{data,questions}')='array'
      then b.block#>'{data,questions}' else '[]' end) q
    cross join lateral (
      select jsonb_agg(trim(x->>'text') order by ordinality) options
      from jsonb_array_elements(case when jsonb_typeof(q->'answers')='array' then q->'answers' else '[]' end)
        with ordinality t(x,ordinality)
      having count(*) between 2 and 6 and count(distinct lower(trim(x->>'text')))=count(*)
        and bool_and(jsonb_typeof(x->'text')='string' and length(trim(x->>'text')) between 1 and 300)
    ) a
    where anglica_private.practice_prompt_allowed(q->>'text') and q->>'type'='single_choice'
      and jsonb_typeof(q->'text')='string' and length(trim(q->>'text')) between 1 and 600
      and jsonb_typeof(q->'correctAnswerIndex')='number' and q->>'correctAnswerIndex' ~ '^[0-5]$'
      and q->'correctAnswerIndex' < to_jsonb(jsonb_array_length(a.options))
  ), unique_prompts as (
    select distinct on (lower(prompt)) * from candidates order by lower(prompt),random()
  ), mixed as (
    select * from unique_prompts order by row_number() over(partition by id order by random()),random() limit 5
  )
  select jsonb_agg(jsonb_build_object('lessonId',id,'lesson',title,'text',prompt,'options',options,'answer',answer))
  from mixed having count(*)=5;
$$;
revoke all on function anglica_private.build_practice_pack(uuid) from public,anon,authenticated;

create or replace function public.open_practice_pack() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  learner uuid := auth.uid();
  today date := (now() at time zone 'Europe/Kyiv')::date;
  pack anglica_private.practice_packs;
  items jsonb;
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('practice:'||learner::text,0));
  select * into pack from anglica_private.practice_packs where user_id=learner and practice_day=today;
  if not found or exists (select from jsonb_array_elements(pack.questions) q
    where anglica_private.pack_item_current(q) is not true) then
    items := anglica_private.build_practice_pack(learner);
    if items is null then return '{"status":"insufficient"}'; end if;
    insert into anglica_private.practice_packs(user_id,practice_day,questions) values(learner,today,items)
      on conflict(user_id) do update set pack_id=excluded.pack_id,practice_day=today,questions=items
      returning * into pack;
  end if;
  return jsonb_build_object('status','ready','id',pack.pack_id,
    'earned',exists(select from anglica_private.practice_pack_xp where user_id=learner and practice_day=today),
    'questions',(select jsonb_agg(q-'answer'-'lessonId' order by ordinality)
      from jsonb_array_elements(pack.questions) with ordinality t(q,ordinality)));
end;
$$;

create or replace function public.check_practice_pack(p_id uuid,p_choices integer[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  learner uuid := auth.uid();
  today date := (now() at time zone 'Europe/Kyiv')::date;
  items jsonb;
  solutions integer[];
  earned boolean;
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select questions into items from anglica_private.practice_packs
    where user_id=learner and pack_id=p_id and practice_day=today for update;
  if not found or exists(select from jsonb_array_elements(items) q
    where anglica_private.pack_item_current(q) is not true)
    then return '{"status":"expired"}'; end if;
  if array_ndims(p_choices) is distinct from 1 or array_lower(p_choices,1)<>1 or cardinality(p_choices)<>5
    or exists(select from generate_series(1,5) i where p_choices[i] is null or p_choices[i]<0
      or p_choices[i]>=jsonb_array_length(items->(i-1)->'options'))
    then raise exception 'invalid_pack_answers' using errcode='22023'; end if;
  select array_agg((q->>'answer')::int order by ordinality) into solutions
    from jsonb_array_elements(items) with ordinality t(q,ordinality);
  if solutions=p_choices then
    insert into anglica_private.practice_pack_xp(user_id,practice_day,pack_id)
      values(learner,today,p_id) on conflict do nothing;
    if found and exists(select from anglica_private.community_cards where user_id=learner and published) then
      perform anglica_private.bump_community_ranking(learner);
    end if;
  end if;
  select exists(select from anglica_private.practice_pack_xp where user_id=learner and practice_day=today)
    into earned;
  return jsonb_build_object('status','checked','answers',solutions,'earned',earned);
end;
$$;
revoke all on function public.open_practice_pack(),public.check_practice_pack(uuid,integer[]) from public,anon;
grant execute on function public.open_practice_pack(),public.check_practice_pack(uuid,integer[]) to authenticated;

commit;
