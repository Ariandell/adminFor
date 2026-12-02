begin;
create or replace function public.learning_my_rules(p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare learner uuid := (select auth.uid()); result jsonb;
begin
  if learner is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_offset is null or p_offset<0 or p_offset>100000 then raise exception 'invalid_page' using errcode='22023'; end if;
  select coalesce(jsonb_agg(r.body order by r.completed desc,r.lesson_id,r.ordinal),'[]'::jsonb) into result from (
    select jsonb_build_object('id',l.id::text||'/'||coalesce(nullif(b.block->>'id',''),b.ordinal::text),
      'title',b.block->'data'->>'title','text',b.block->'data'->>'text',
      'accents', case when jsonb_typeof(b.block->'data'->'accents')='array' then
        case when jsonb_array_length(b.block->'data'->'accents')<=200 then b.block->'data'->'accents' else '[]'::jsonb end
        else '[]'::jsonb end,
      'courseId',c.id,'courseTitle',c.title,'lessonId',l.id,'lessonTitle',l.title) as body,
      x.first_completed_at as completed,l.id as lesson_id,b.ordinal
    from public.user_lesson_completions x join public.lessons l on l.id=x.lesson_id
    join public.courses c on c.id=l.course_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(l.content->'blocks')='array' then l.content->'blocks' else '[]'::jsonb end) with ordinality b(block,ordinal)
    where x.user_id=learner and public.learning_can_open(l.id) and b.block->>'type'='learningRule'
      and length(trim(b.block->'data'->>'title')) between 1 and 120
      and length(trim(b.block->'data'->>'text')) between 1 and 6000
    order by x.first_completed_at desc,l.id,b.ordinal offset p_offset limit 50
  ) r;
  return result;
end;
$$;
revoke all on function public.learning_my_rules(integer) from public,anon;
grant execute on function public.learning_my_rules(integer) to authenticated;
commit;
