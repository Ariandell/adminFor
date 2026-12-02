begin;
insert into auth.users(id,email_confirmed_at) values
 ('ab900000-0000-0000-0000-000000000001',now()),
 ('ab900000-0000-0000-0000-000000000002',now());
insert into public.achievements(id,code,title,is_active) values
 ('ab900000-0000-0000-0000-000000000020','login_contract_badge','Contract badge',true);
insert into public.login_weekly_gifts(week_start,xp,badge_id)
 values(date_trunc('week',(now() at time zone 'Europe/Kyiv') + interval '6 days')::date,19,
 'ab900000-0000-0000-0000-000000000020');
select set_config('request.jwt.claim.sub','ab900000-0000-0000-0000-000000000001',true);
set local role authenticated;
do $$ begin
 if public.login_visit_check_in()->>'enabled'<>'false' then raise exception 'Login rewards launched early'; end if;
end $$;
reset role;
update anglica_private.weekly_xp_policy set starts_on=date_trunc('week',now() at time zone 'Europe/Kyiv')::date;
set local role authenticated;
do $$ declare first jsonb:=public.login_visit_check_in(); repeat jsonb:=public.login_visit_check_in(); begin
 if first->>'rewardDay'<>'1' or first->>'xpToday'<>'1' or first<>repeat then
  raise exception 'Same-day opens must yield the same first reward'; end if;
 if exists(select 1 from public.login_weekly_gifts) then raise exception 'Learner can read protected gift schedule'; end if;
 if public.community_leaderboard()->>'participation'<>'daily_required' then raise exception 'Login alone entered the rating'; end if;
end $$;
reset role;
insert into public.daily_quest_templates(id,title,kind,target,reward_points,is_active)
 values('ab900000-0000-0000-0000-000000000010','Login contract daily','personal_words_added',1,20,true);
insert into anglica_private.daily_assignments(user_id,quest_day,slot,template_id,title,description,kind,target,reward_points,progress,awarded_at)
 values(auth.uid(),(now() at time zone 'Europe/Kyiv')::date,1,'ab900000-0000-0000-0000-000000000010','Login contract daily','','personal_words_added',1,20,1,now());
do $$ declare learner uuid:=auth.uid(); day date:=(now() at time zone 'Europe/Kyiv')::date;
 visit anglica_private.login_visits; begin
 if (public.community_leaderboard()->'me'->>'score')::int<>21 then raise exception 'Rating did not count the visit after the first daily'; end if;
 for n in 1..6 loop
   visit:=anglica_private.record_login_visit(learner,day+n);
 end loop;
 if visit.reward_points<>19 or visit.streak_days<>7 or visit.gift_title<>'Contract badge' then raise exception 'Seventh-day reward missing'; end if;
 perform anglica_private.record_login_visit(learner,day+6);
 if (select count(*) from public.user_achievements u join public.achievements a on a.id=u.achievement_id where u.user_id=learner and a.code='login_contract_badge')<>1 then raise exception 'Badge missing or duplicated'; end if;
 visit:=anglica_private.record_login_visit(learner,day+7);
 if visit.streak_days<>8 or visit.reward_points<>1 then raise exception 'Reward cycle did not restart at day eight'; end if;
 visit:=anglica_private.record_login_visit(learner,day+9);
 if visit.streak_days<>1 or visit.reward_points<>1 then raise exception 'Missing a day did not restart the streak'; end if;
 if has_function_privilege('authenticated','anglica_private.record_login_visit(uuid,date)','EXECUTE') or
    has_function_privilege('anon','public.login_visit_check_in()','EXECUTE') then raise exception 'Client can act outside own check-in'; end if;
end $$;
select set_config('request.jwt.claim.sub','ab900000-0000-0000-0000-000000000002',true);
set local role authenticated;
do $$ declare other jsonb:=public.login_visit_check_in(); begin
 if other->>'rewardDay'<>'1' or other->>'streak'<>'1' then raise exception 'A different account inherited a streak'; end if;
end $$;
rollback;
