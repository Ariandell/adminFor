-- Requires one student with five eligible prompts from completed lessons.
begin;
do $test$
declare q jsonb; n int;
begin
  select jsonb_agg(block->>'id') into q from anglica_private.standalone_quizzes('{"blocks":[
    {"id":"a","type":"quiz"},{"type":"audio"},{"id":"b","type":"quiz"},{"type":"delimiter"},{"id":"c","type":"quiz"},
    {"id":"d","type":"quiz"},{"id":"e","type":"quiz","data":{"practicePack":"include"}},{"type":"header"},
    {"id":"f","type":"quiz"},{"id":"g","type":"quiz","data":{"practicePack":"exclude"}}]}');
  if q is distinct from '["a","e","f"]'::jsonb then raise exception 'unexpected selection %',q; end if;
  if anglica_private.practice_prompt_allowed('Прослухай запис') then raise exception 'audio instruction'; end if;
  perform set_config('request.jwt.claim.sub',(select user_id from public.user_lesson_completions group by user_id order by count(*) desc limit 1)::text,true);
  q:=public.open_practice_pack();
  if q->>'status'<>'ready' then raise exception 'pack status %',q->>'status'; end if;
  if q->'questions' is distinct from public.open_practice_pack()->'questions' then raise exception 'unstable daily set'; end if;
end $test$;
rollback;
