begin;
insert into auth.users(id,email_confirmed_at) values
 ('ae000000-0000-0000-0000-000000000001',now()),
 ('ae000000-0000-0000-0000-000000000002',now());
insert into public.courses(id,title) values ('ae000000-0000-0000-0000-000000000010','A1');
insert into public.lessons(id,course_id,title,content)
select ('ae000000-0000-0000-0000-00000000001'||n)::uuid,
 'ae000000-0000-0000-0000-000000000010', 'Lesson '||n,
 jsonb_build_object('blocks',jsonb_build_array(
   jsonb_build_object('type','learningRule','id','first','data',
     jsonb_build_object('title','Rule '||n,'text','He works.',
       'accents',case when n=1 then '[{"start":7,"end":8,"tone":"mint"}]'::jsonb
                      when n=2 then '{"invalid":true}'::jsonb else null end)),
   '{"type":"paragraph","data":{"text":"This is not a rule."}}'::jsonb,
   '{"type":"learningRule","id":"empty","data":{"title":"Empty","text":""}}'::jsonb
 ))
from generate_series(1,4) n;
insert into public.user_lesson_completions(user_id,lesson_id,first_completed_at)
select 'ae000000-0000-0000-0000-000000000001',
 ('ae000000-0000-0000-0000-00000000001'||n)::uuid,now()-n*interval '1 hour'
from generate_series(1,3) n;
select set_config('request.jwt.claim.sub','ae000000-0000-0000-0000-000000000001',true);
set local role authenticated;
do $$ declare rules jsonb := public.learning_my_rules(); begin
  if jsonb_array_length(rules) <> 3 or rules->0->>'title' <> 'Rule 1'
     or rules->1->>'title' <> 'Rule 2' or rules->2->>'title' <> 'Rule 3' then
    raise exception 'Expected only authored rules from the three completed lessons: %',rules;
  end if;
  if rules->0->'accents' <> '[{"start":7,"end":8,"tone":"mint"}]'::jsonb
     or rules->1->'accents' <> '[]'::jsonb or rules->2->'accents' <> '[]'::jsonb then
    raise exception 'Incorrect accent payload: %',rules;
  end if;
  if public.learning_my_rules(2)->0->>'title' <> 'Rule 3' then
    raise exception 'Incorrect page order';
  end if;
end $$;
select set_config('request.jwt.claim.sub','ae000000-0000-0000-0000-000000000002',true);
do $$ begin
  if public.learning_my_rules() <> '[]'::jsonb then raise exception 'Another learner rules leaked'; end if;
end $$;
reset role;
do $$ begin
  if has_function_privilege('anon', 'public.learning_my_rules(integer)', 'EXECUTE') then
    raise exception 'Anonymous can read rules';
  end if;
end $$;
rollback;
