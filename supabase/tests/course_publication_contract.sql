-- Seeded database: one admin and a visible course with two ready lessons.
-- All publication changes roll back.
begin;
do $contract$
declare
  admin_id uuid; course uuid; first_id uuid; other_id uuid;
  snap jsonb; rev text; rev2 text; student uuid:=gen_random_uuid();
begin
  select user_id into strict admin_id from public.anglica_admin_members limit 1;
  select c.id into strict course from public.courses c where not c.is_hidden
    and (select count(*) from public.lessons l where l.course_id=c.id
         and jsonb_typeof(l.content->'blocks')='array' and l.content->'blocks'<>'[]'::jsonb)>=2
    order by c.id limit 1;
  perform set_config('request.jwt.claim.sub',student::text,true);
  begin
    perform public.admin_course_publication(course);
    raise exception 'student read publication settings';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_set_course_publication(course,'',false,'{}');
    raise exception 'student published';
  exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  snap:=public.admin_course_publication(course);
  rev:=snap->>'revision';
  select (item->>'id')::uuid into strict first_id from jsonb_array_elements(snap->'lessons') item where (item->>'ready')::boolean limit 1;
  select id into strict other_id from public.lessons where course_id<>course limit 1;
  begin
    perform public.admin_set_course_publication(course,rev,true,array[first_id,other_id]);
    raise exception 'foreign lesson published';
  exception when raise_exception then if sqlerrm<>'invalid_lesson_selection' then raise; end if; end;
  begin
    perform public.admin_set_course_publication(course,rev,true,'{}');
    raise exception 'empty course published';
  exception when raise_exception then if sqlerrm<>'invalid_lesson_selection' then raise; end if; end;
  perform public.admin_set_course_publication(course,rev,false,'{}');
  rev2:=public.admin_course_publication(course)->>'revision';
  if (select is_published from public.courses where id=course) or
      exists(select from public.lessons where course_id=course and (is_published or is_unlocked)) then
    raise exception 'unpublishing failed';
  end if;
  perform public.admin_set_course_publication(course,rev2,true,array[first_id]);
  if (select count(*) from public.lessons where course_id=course and is_published and is_unlocked)<>1
    or not (select is_published from public.courses where id=course) then raise exception 'incorrect selection'; end if;
  begin
    perform public.admin_set_course_publication(course,rev2,false,'{}');
    raise exception 'stale overwrite';
  exception when raise_exception then if sqlerrm<>'publication_changed' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',student::text,true);
  if (select count(*) from public.lesson_catalog where course_id=course)<>1 then raise exception 'draft leaked'; end if;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  update public.courses set is_hidden=true where id=course;
  perform public.admin_set_course_publication(course,public.admin_course_publication(course)->>'revision',true,array[first_id]);
  perform set_config('request.jwt.claim.sub',student::text,true);
  if exists(select from public.lesson_catalog where course_id=course) then raise exception 'hidden course leaked'; end if;
end $contract$;
rollback;
