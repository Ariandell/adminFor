begin;
insert into auth.users(id,email_confirmed_at) values
 ('a9200000-0000-0000-0000-000000000001',now()),
 ('a9200000-0000-0000-0000-000000000002',now());
insert into public.courses(id,title,level,is_published,access_tier)
 values('a9200000-0000-0000-0000-000000000010','XP course','A1',true,'free');
insert into public.lessons(id,course_id,title,order_index,is_published,is_unlocked,access_tier,content)
select ('a9200000-0000-0000-0000-00000000001'||n)::uuid,
 'a9200000-0000-0000-0000-000000000010','XP lesson '||n,n,true,true,'free',
 jsonb_build_object('blocks',(
   select jsonb_agg(jsonb_build_object('id','quiz'||b,'type','quiz','data',jsonb_build_object('questions',(
     select jsonb_agg(jsonb_build_object('id','q'||q,'type','single_choice',
      'answers','[{"text":"yes"},{"text":"no"}]'::jsonb,'correctAnswerIndex',0) order by q)
     from generate_series(1,case when b=6 then 2 else 3 end) q
   ))) order by b) from generate_series(1,6) b
 ))
from generate_series(1,3) n;
insert into public.daily_quest_templates(id,title,kind,target,reward_points,is_active)
 values('a9200000-0000-0000-0000-000000000020','XP daily','personal_words_added',1,20,true);
insert into anglica_private.daily_assignments(user_id,quest_day,slot,template_id,title,description,kind,target,reward_points,progress,awarded_at)
 values('a9200000-0000-0000-0000-000000000001',(now() at time zone 'Europe/Kyiv')::date,1,
 'a9200000-0000-0000-0000-000000000020','XP daily','','personal_words_added',1,20,1,now());

select set_config('request.jwt.claim.sub','a9200000-0000-0000-0000-000000000001',true);
do $$ begin
 if (public.community_leaderboard()->'me'->>'score')::int<>20 then raise exception 'Existing weekly score repriced'; end if;
 if (select starts_on from anglica_private.weekly_xp_policy where id='learning_bonuses_v1')
 <> date_trunc('week',now() at time zone 'Europe/Kyiv')::date+7 then raise exception 'Rollout is not next Kyiv Monday'; end if;
end $$;
update anglica_private.weekly_xp_policy set starts_on=date_trunc('week',now() at time zone 'Europe/Kyiv')::date;
select set_config('test.xp_revision',(select md5(jsonb_build_object('blocks',content->'blocks','introduction',content->'introduction')::text)
 from public.lessons where id='a9200000-0000-0000-0000-000000000011'),true);
select set_config('test.xp_rank_version',public.community_ranking_version()->>'version',true);
set local role authenticated;
do $$ declare events jsonb; result jsonb; begin
 select jsonb_agg(jsonb_build_object(
    'id',('a9300000-0000-0000-0000-'||lpad((b*10+q)::text,12,'0')),
    'kind','quiz_answer','lessonId','a9200000-0000-0000-0000-000000000011',
    'blockId','quiz'||b,'questionKey','quiz'||b||'/q'||q,
    'contentRevision',current_setting('test.xp_revision'),'answer',case when b=5 and q=3 then 1 else 0 end
 ) order by b,q) into events
 from generate_series(1,6) b cross join lateral generate_series(1,case when b=6 then 2 else 3 end) q;
 result:=public.daily_activity_sync(events);
 if jsonb_array_length(result->'accepted')<>17 then raise exception 'Activities not accepted: %',result; end if;
 perform public.daily_activity_sync(events);
 if (public.community_leaderboard()->'me'->>'score')::int<>41 then raise exception 'Expected three paid perfect quizzes (21 XP)'; end if;
 if public.community_ranking_version()->>'version'=current_setting('test.xp_rank_version') then raise exception 'New bonus did not refresh leaderboard'; end if;
end $$;
reset role;
do $$ begin
 if has_table_privilege('authenticated','anglica_private.perfect_quiz_xp','INSERT') then raise exception 'Client may mint quiz XP'; end if;
 if (select count(*) from anglica_private.perfect_quiz_xp)<>4 then raise exception 'Wrong, tiny or repeated quiz minted a receipt'; end if;
end $$;

insert into public.user_lesson_completions(user_id,lesson_id,first_completed_at)
select 'a9200000-0000-0000-0000-000000000001',('a9200000-0000-0000-0000-00000000001'||n)::uuid,
 (date_trunc('week',now() at time zone 'Europe/Kyiv')+interval '1 hour') at time zone 'Europe/Kyiv'
from generate_series(1,3) n;
do $$ begin
 if (public.community_leaderboard()->'me'->>'score')::int<>71 then raise exception 'Same-day lessons got the three-day bonus'; end if;
end $$;
update public.user_lesson_completions
set first_completed_at=first_completed_at+right(lesson_id::text,1)::integer*interval '1 day'
where user_id='a9200000-0000-0000-0000-000000000001';
do $$ declare page jsonb:=public.community_leaderboard(); begin
 if (page->'me'->>'score')::int<>84 then raise exception 'Three first completions on separate days should contribute 13'; end if;
 if (public.community_public_card((page->'me'->>'id')::uuid)->>'score')::int<>84 then raise exception 'Public card score differs'; end if;
end $$;
select set_config('request.jwt.claim.sub','a9200000-0000-0000-0000-000000000002',true);
do $$ begin
 if public.community_leaderboard()->>'participation'<>'daily_required' then raise exception 'Daily entry requirement changed'; end if;
end $$;
rollback;
