begin;
insert into auth.users(id,email_confirmed_at) values
 ('dcab0000-0000-0000-0000-000000000001',now()),('dcab0000-0000-0000-0000-000000000002',now());
select set_config('request.jwt.claim.sub','dcab0000-0000-0000-0000-000000000001',true);
insert into anglica_private.spark_ledger(user_id,source,event_day,amount)
  values(auth.uid(),'login_week',current_date,70);
set local role authenticated;
do $$ declare r jsonb;
begin
  if has_function_privilege('anon','public.spark_buy(text,integer)','EXECUTE') then raise exception 'guest buy'; end if;
  begin perform public.spark_buy('frame:aster',0); raise exception 'price spoof';
    exception when raise_exception then if sqlerrm<>'offer_changed' then raise; end if; end;
  begin perform public.spark_equip('aster'); raise exception 'unauthorized frame';
    exception when insufficient_privilege then null; end;
  begin perform public.community_save_card('Tester','','iris','aster',false,false,false); raise exception 'editor bypass';
    exception when invalid_parameter_value then null; end;
  perform public.community_save_card('Tester','','iris','tide',false,false,false);
  r:=public.spark_buy('frame:solstice',0);
  if r#>>'{wallet,balance}' is distinct from '70' then raise exception 'free failed'; end if;
  r:=public.spark_buy('frame:aster',35);
  if r#>>'{wallet,balance}' is distinct from '35' then raise exception 'purchase failed'; end if;
  r:=public.spark_buy('frame:aster',35);
  if r#>>'{wallet,balance}' is distinct from '35' or jsonb_array_length(r#>'{wallet,owned}')<>2 then raise exception 'duplicate debit'; end if;
  begin perform public.spark_buy('frame:sakura',60); raise exception 'overspent';
    exception when raise_exception then if sqlerrm<>'insufficient_sparks' then raise; end if; end;
  r:=public.spark_equip('aster');
  if r->>'frame' is distinct from 'aster' then raise exception 'equip failed'; end if;
  perform public.community_save_card('Tester','','iris','aster',false,false,false);
end $$;
reset role;
update public.reward_library set archived=true where asset_key='frame:aster';
set local role authenticated;
do $$ declare r jsonb:=public.spark_shop(); begin
  if (r->'offers')?'frame:aster' or not ((r#>'{wallet,owned}')?'frame:aster') then raise exception 'archive regression'; end if;
  perform public.spark_equip('none'); perform public.spark_equip('aster');
end $$;
select set_config('request.jwt.claim.sub','dcab0000-0000-0000-0000-000000000002',true);
do $$ declare r jsonb:=public.spark_shop(); begin
  if r#>>'{wallet,balance}' is distinct from '0' or jsonb_array_length(r#>'{wallet,owned}')<>0 then raise exception 'leak'; end if;
  begin perform public.spark_buy('frame:aster',35); raise exception 'archived purchase';
    exception when raise_exception then if sqlerrm<>'offer_changed' then raise; end if; end;
end $$;
reset role;
select 'OK: free, purchase, retry, price, funds, equip, card validation, isolation, archive' checks;
rollback;
