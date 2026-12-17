begin;

-- Load only the fields used by the publication dialog. Normal lesson edits
-- should not invalidate a selection unless they change eligibility or order.
create or replace function public.admin_course_publication(p_course uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare snapshot jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_anglica_admin(),false) then
    raise insufficient_privilege;
  end if;
  select jsonb_build_object(
    'id', c.id, 'title', c.title, 'published', c.is_published, 'hidden', c.is_hidden,
    'tier', c.access_tier, 'lessons', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', l.id, 'title', l.title, 'published', l.is_published, 'unlocked', l.is_unlocked,
        'tier', l.access_tier, 'ready', coalesce(jsonb_typeof(l.content->'blocks')='array'
          and l.content->'blocks'<>'[]'::jsonb and btrim(l.title)<>'',false)
      ) order by l.order_index,l.id)
      from public.lessons l where l.course_id=c.id
    ),'[]'::jsonb)
  ) into strict snapshot from public.courses c where c.id=p_course;
  return snapshot || jsonb_build_object('revision',md5(snapshot::text));
end;
$$;

create or replace function public.admin_set_course_publication(
  p_course uuid, p_revision text, p_publish boolean, p_lessons uuid[]
) returns void language plpgsql security definer set search_path='' as $$
declare current_state jsonb; selected_count integer;
begin
  if auth.uid() is null or not coalesce(public.is_anglica_admin(),false) then
    raise insufficient_privilege;
  end if;
  perform 1 from public.courses where id=p_course for update;
  perform 1 from public.lessons where course_id=p_course order by id for update;
  current_state:=public.admin_course_publication(p_course);
  if p_revision is distinct from (current_state->>'revision') then
    raise exception 'publication_changed';
  end if;
  if p_publish is null or p_lessons is null or p_publish is distinct from (cardinality(p_lessons)>0) then
    raise exception 'invalid_lesson_selection';
  end if;
  select count(*) into selected_count from jsonb_array_elements(current_state->'lessons') lesson
    where (lesson->>'ready')::boolean and (lesson->>'id')::uuid=any(p_lessons);
  if selected_count<>cardinality(p_lessons) then
    raise exception 'invalid_lesson_selection';
  end if;

  -- Visibility, access tiers, preview grants, content and progress are independent.
  update public.lessons set is_published=(id=any(p_lessons)), is_unlocked=(id=any(p_lessons))
    where course_id=p_course and (is_published is distinct from (id=any(p_lessons))
      or is_unlocked is distinct from (id=any(p_lessons)));
  update public.courses set is_published=p_publish where id=p_course and is_published is distinct from p_publish;
end;
$$;
revoke all on function public.admin_course_publication(uuid),
  public.admin_set_course_publication(uuid,text,boolean,uuid[]) from public,anon,authenticated;
grant execute on function public.admin_course_publication(uuid),
  public.admin_set_course_publication(uuid,text,boolean,uuid[]) to authenticated;
notify pgrst,'reload schema';
commit;
