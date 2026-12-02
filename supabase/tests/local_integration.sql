-- Local-only integration suite. Requires local Supabase stack and runs entirely
-- inside a transaction that is rolled back. All IDs, accounts, prices, rewards,
-- and weights below are fictional test fixtures; none are game/production config.
\set ON_ERROR_STOP on
begin;

-- Discard only the previous candidate namespace inside this rollback-only fixture transaction.
delete from public.blox_game_config where config_key like 'v2:%';

-- Synthetic accounts used only in this local test database.
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','authenticated','authenticated','fixture-a@example.test','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','authenticated','authenticated','fixture-b@example.test','',now(),'{}'::jsonb,'{}'::jsonb,now(),now());

insert into public.blox_game_state(account_uuid,bloxcoin,bloxdima,fichas,inventory,emote_inventory,pass_state)
values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',20,10,20,'{}','{}','{"season_key":"2099-01-01","xp":10,"claimed":[]}'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',1,0,0,'{}','{}','{"season_key":"2099-01-01","xp":0,"claimed":[]}');

-- Deliberately fictional config. It exists only inside this rollback-only test.
insert into public.blox_game_config(config_key,config,version,is_active) values
('legacy:shop', '{"name":"PREEXISTING CONFIG","marker":"preserve"}'::jsonb,1,true),
('v2:shop', '{"products":{"fixture_item":{"price":{"currency":"BLOXCOIN","amount":7},"reward":{"items":[987654]},"duplicate_policy":"grant_missing"},"fixture_emote":{"price":{"currency":"BLOXDIMA","amount":3},"reward":{"emotes":["fixture_emote"]},"duplicate_policy":"grant_missing"},"fixture_expensive":{"price":{"currency":"BLOXCOIN","amount":999},"reward":{"items":[987657]},"duplicate_policy":"grant_missing"},"fixture_pass_premium":{"price":{"currency":"BLOXDIMA","amount":2},"reward":{"pass":{"paid":true,"season_key":"2099-01-01"}},"duplicate_policy":"grant_missing"},"fixture_pass_xp":{"price":{"currency":"BLOXCOIN","amount":1},"reward":{"pass":{"xp_add":5}},"duplicate_policy":"grant_missing"}}}',1,true),
('v2:pass', '{"season_key":"2099-01-01","rewards":[{"key":"fixture_reward","level":1,"required_xp":10,"track":"free","reward":{"items":[987655]}},{"key":"fixture_duplicate","level":1,"required_xp":10,"track":"free","reward":{"items":[987655]}},{"key":"fixture_premium_reward","level":1,"required_xp":10,"track":"premium","reward":{"items":[987658]}}]}',1,true),
('v2:roulette:fixture', '{"cost_currency":"BLOXCOIN","cost_amount":5,"rewards":[{"key":"fixture_prize","weight":1,"reward":{"items":[987656]},"duplicate_reward":{"currencies":{"FICHAS":2}}}]}',1,true),
('v2:roulette:fixture_free', '{"cost_currency":"BLOXDIMA","cost_amount":1,"free_once":true,"rewards":[{"key":"fixture_free_prize","weight":1,"reward":{"currencies":{"FICHAS":1}}}]}',1,true),
('v2:roulette:fixture_bundle', '{"cost_currency":"BLOXCOIN","cost_amount":5,"rewards":[{"key":"fixture_bundle_prize","weight":1,"reward":{"items":[987660,987661]},"duplicate_reward":{"currencies":{"BLOXDIMA":20}}}]}',1,true),
('v2:code:fixtureone', '{"reward":{"currencies":{"BLOXDIMA":5}},"max_uses":1,"uses":0}',1,true),
('v2:equipment', '{"item_slots":{"987654":"0","987655":"1","987656":"2","987660":"0","987661":"1"}}'::jsonb,1,true),
('legacy:equipment', '{"item_slots":{"1":"legacy"}}'::jsonb,1,true);

DO $$
declare
  v_uid uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_result jsonb; v_again jsonb; v_state public.blox_game_state%rowtype;
  v_profile jsonb; v_state_json jsonb;
  v_before bigint; v_count integer;
begin
  perform set_config('request.jwt.claim.sub',v_uid::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_uid::text,'role','authenticated')::text,true);

  -- New local-only profile implementation matches the client RPC contract and is idempotent.
  v_profile:=public.blox_register_me();
  v_again:=public.blox_register_me();
  if v_profile->>'account_uuid'<>v_uid::text or v_profile->>'blox_id' !~ '^[0-9]{8}$'
     or v_again->>'blox_id' is distinct from v_profile->>'blox_id' then
    raise exception 'synthetic profile registration/ID contract failed: %',v_profile;
  end if;
  if public.blox_set_my_display_name('TESTE 123456789012')<>'TESTE 123456789012' then
    raise exception '18-character initial display name not accepted';
  end if;
  v_result:=public.blox_lookup_player(v_profile->>'blox_id');
  if v_result->>'display_name'<>'TESTE 123456789012' then raise exception 'profile lookup did not return current display name'; end if;
  perform public.blox_set_my_display_name('JOGADOR');
  v_state_json:=public.blox_my_game_state();
  if v_state_json->>'account_uuid'<>v_uid::text or v_state_json->>'blox_id'<>v_profile->>'blox_id'
     or v_state_json->>'bloxcoin'<>'20' or v_state_json->>'bloxdima'<>'10' then
    raise exception 'profile/game-state/saldo contract failed: %',v_state_json;
  end if;

  -- Purchase atomicity + retry idempotency.
  v_result:=public.blox_purchase_v2('fixture_item','10000000-0000-4000-8000-000000000001');
  if v_result->>'ok'<>'true' then raise exception 'purchase should succeed: %',v_result; end if;
  v_again:=public.blox_purchase_v2('fixture_item','10000000-0000-4000-8000-000000000001');
  if v_again is distinct from v_result then raise exception 'purchase retry was not idempotent'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_state.bloxcoin<>13 or not (987654=any(v_state.inventory)) then raise exception 'purchase debit/grant not atomic'; end if;

  -- Same idempotency key cannot be replayed with a different payload.
  begin
    perform public.blox_purchase_v2('fixture_emote','10000000-0000-4000-8000-000000000001');
    raise exception 'expected idempotency mismatch to fail';
  exception when sqlstate '22023' then null;
  end;

  -- Insufficient funds rejection leaves currency and inventory unchanged.
  v_before:=v_state.bloxcoin;
  v_result:=public.blox_purchase_v2('fixture_expensive','10000000-0000-4000-8000-000000000002');
  if v_result->>'reason'<>'insufficient_funds' then raise exception 'expected insufficient funds: %',v_result; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_state.bloxcoin<>v_before or 987657=any(v_state.inventory) then raise exception 'failed purchase changed state'; end if;

  -- Emote IDs remain textual and server-granted.
  v_result:=public.blox_purchase_v2('fixture_emote','10000000-0000-4000-8000-000000000003');
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_result->>'ok'<>'true' or not ('fixture_emote'=any(v_state.emote_inventory)) or v_state.bloxdima<>7 then raise exception 'emote purchase failed'; end if;

  -- Pass claim reads server config and account pass_state; retry does not grant twice.
  v_result:=public.blox_claim_pass_reward_v2('fixture_reward','20000000-0000-4000-8000-000000000001');
  v_again:=public.blox_claim_pass_reward_v2('fixture_reward','20000000-0000-4000-8000-000000000001');
  if v_result->>'ok'<>'true' or v_again is distinct from v_result then raise exception 'Pass claim/idempotency failed'; end if;
  v_result:=public.blox_claim_pass_reward_v2('fixture_reward','20000000-0000-4000-8000-000000000002');
  if v_result->>'reason'<>'already_claimed' then raise exception 'Pass reward was not protected from duplicate claim'; end if;
  v_result:=public.blox_claim_pass_reward_v2('fixture_duplicate','20000000-0000-4000-8000-000000000003');
  if v_result->>'reason'<>'duplicate_policy_not_configured' then raise exception 'Pass duplicate policy did not fail closed'; end if;

  -- Server-configured Pass products update only pass_state; client cannot submit XP.
  v_result:=public.blox_purchase_v2('fixture_pass_xp','10000000-0000-4000-8000-000000000010');
  if v_result->>'reason'<>'pass_premium_required' then raise exception 'Pass skip must require premium'; end if;
  v_result:=public.blox_purchase_v2('fixture_pass_premium','10000000-0000-4000-8000-000000000011');
  if v_result->>'ok'<>'true' then raise exception 'Pass premium purchase failed: %',v_result; end if;
  v_result:=public.blox_purchase_v2('fixture_pass_xp','10000000-0000-4000-8000-000000000012');
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_result->>'ok'<>'true' or v_state.pass_state->>'paid'<>'true' or (v_state.pass_state->>'xp')::integer<>15
     or v_state.pass_state->>'season_key'<>'2099-01-01' then raise exception 'server Pass purchase/progress failed'; end if;
  v_again:=public.blox_my_pass_state_v2();
  if v_again->>'season_key'<>'2099-01-01' or v_again->>'paid'<>'true' or (v_again->>'xp')::integer<>15 then raise exception 'Pass state reader returned wrong account state'; end if;
  v_result:=public.blox_claim_pass_reward_v2('fixture_premium_reward','20000000-0000-4000-8000-000000000010');
  if v_result->>'ok'<>'true' then raise exception 'premium Pass reward not claimable after server purchase: %',v_result; end if;

  -- Codes are server-configured, one use globally in this fixture, and idempotent per request.
  v_result:=public.blox_redeem_code_v2('FIXTURE-ONE','50000000-0000-4000-8000-000000000001');
  v_again:=public.blox_redeem_code_v2('FIXTURE-ONE','50000000-0000-4000-8000-000000000001');
  if v_result->>'ok'<>'true' or v_again is distinct from v_result then raise exception 'code redeem/idempotency failed'; end if;
  v_result:=public.blox_redeem_code_v2('fixtureone','50000000-0000-4000-8000-000000000002');
  if v_result->>'reason'<>'already_redeemed' then raise exception 'same account redeemed same code twice'; end if;
  perform set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','role','authenticated')::text,true);
  v_result:=public.blox_redeem_code_v2('FIXTUREONE','50000000-0000-4000-8000-000000000003');
  if v_result->>'reason'<>'code_used' then raise exception 'globally exhausted code was accepted: %',v_result; end if;
  v_again:=public.blox_my_pass_state_v2();
  if v_again->>'xp'<>'0' then raise exception 'account B read account A Pass state'; end if;
  v_result:=public.blox_purchase_v2('fixture_item','10000000-0000-4000-8000-000000000020');
  if v_result->>'reason'<>'insufficient_funds' then raise exception 'account B purchase did not use own balance'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.blox_redeem_code_v2('FIXTUREONE','50000000-0000-4000-8000-000000000004');
    raise exception 'unauthenticated code redemption unexpectedly ran';
  exception when sqlstate '28000' then null;
  end;
  perform set_config('request.jwt.claim.sub',v_uid::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_uid::text,'role','authenticated')::text,true);

  -- Paid roulette is hard-disabled unless a separately reviewed V2 config explicitly enables it.
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  v_before:=v_state.bloxcoin;
  v_result:=public.blox_spin_roulette_v2('fixture','30000000-0000-4000-8000-000000000001');
  v_again:=public.blox_spin_roulette_v2('fixture','30000000-0000-4000-8000-000000000001');
  if v_result->>'reason'<>'paid_spins_disabled' or v_again is distinct from v_result then raise exception 'paid spin should stay disabled/idempotent: %',v_result; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_state.bloxcoin<>v_before or 987656=any(v_state.inventory) then raise exception 'disabled paid spin changed player data'; end if;

  -- A free-once fixture works once and refuses the paid repeat without charging.
  v_before:=v_state.bloxdima;
  v_result:=public.blox_spin_roulette_v2('fixture_free','30000000-0000-4000-8000-000000000010');
  v_again:=public.blox_spin_roulette_v2('fixture_free','30000000-0000-4000-8000-000000000010');
  if v_result->>'ok'<>'true' or v_result->>'free'<>'true' or v_result->'charged'->>'amount'<>'0' or v_again is distinct from v_result then raise exception 'free roulette/idempotency failed: %',v_result; end if;
  v_result:=public.blox_spin_roulette_v2('fixture_free','30000000-0000-4000-8000-000000000011');
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  if v_result->>'reason'<>'paid_spins_disabled' or v_state.bloxdima<>v_before then raise exception 'paid follow-up to free spin was not blocked'; end if;

  -- Equipment accepts owned ID in matching catalog slot plus known fallback; rejects unknown/unowned.
  v_result:=public.blox_save_my_equipment_v2('{"0":987654,"1":1999,"ems":["fixture_emote"]}'::jsonb,'40000000-0000-4000-8000-000000000001');
  if v_result->>'ok'<>'true' then raise exception 'valid equipment save failed: %',v_result; end if;
  begin
    perform public.blox_save_my_equipment_v2('{"0":987659}'::jsonb,'40000000-0000-4000-8000-000000000002');
    raise exception 'expected unowned item rejection';
  exception when sqlstate '42501' then null;
  end;
  begin
    perform public.blox_save_my_equipment_v2('{"1":987654}'::jsonb,'40000000-0000-4000-8000-000000000003');
    raise exception 'expected wrong-slot rejection';
  exception when sqlstate '22023' then null;
  end;

  -- API access: data tables stay private; profile/state RPCs are auth-only; no privileged RPC is exposed to anon.
  if has_table_privilege('authenticated','public.blox_profiles','SELECT,INSERT,UPDATE,DELETE') then raise exception 'authenticated has direct profile table access'; end if;
  if has_table_privilege('authenticated','public.blox_game_state','SELECT,INSERT,UPDATE,DELETE') then raise exception 'authenticated has direct game-state table access'; end if;
  if not has_function_privilege('authenticated','public.blox_register_me()','EXECUTE') then raise exception 'authenticated register RPC missing'; end if;
  if has_function_privilege('anon','public.blox_register_me()','EXECUTE') then raise exception 'anon can execute register RPC'; end if;
  if not has_function_privilege('authenticated','public.blox_my_game_state()','EXECUTE') then raise exception 'authenticated game-state RPC missing'; end if;
  if has_function_privilege('anon','public.blox_my_game_state()','EXECUTE') then raise exception 'anon can execute game-state RPC'; end if;
  if has_table_privilege('anon','public.blox_game_config','SELECT,INSERT,UPDATE,DELETE') then raise exception 'anon has config table access'; end if;
  if not has_function_privilege('authenticated','public.blox_purchase_v2(text,uuid)','EXECUTE') then raise exception 'authenticated purchase RPC missing'; end if;
  if not has_function_privilege('authenticated','public.blox_redeem_code_v2(text,uuid)','EXECUTE') then raise exception 'authenticated code RPC missing'; end if;
  if has_function_privilege('anon','public.blox_purchase_v2(text,uuid)','EXECUTE') then raise exception 'anon can execute purchase RPC'; end if;
  if has_function_privilege('anon','public.blox_redeem_code_v2(text,uuid)','EXECUTE') then raise exception 'anon can execute code RPC'; end if;
  if has_function_privilege('anon','public.blox_claim_pass_reward_v2(text,uuid)','EXECUTE') then raise exception 'anon can execute pass RPC'; end if;
  if has_function_privilege('anon','public.blox_spin_roulette_v2(text,uuid)','EXECUTE') then raise exception 'anon can execute roulette RPC'; end if;
  if has_function_privilege('anon','public.blox_save_my_equipment_v2(jsonb,uuid)','EXECUTE') then raise exception 'anon can execute equipment RPC'; end if;
  if not has_function_privilege('authenticated','public.blox_my_pass_state_v2()','EXECUTE') then raise exception 'authenticated Pass state RPC missing'; end if;
  if not has_function_privilege('authenticated','public.blox_my_operation_history_v2(integer)','EXECUTE') then raise exception 'authenticated operation history RPC missing'; end if;
  if has_function_privilege('anon','public.blox_my_operation_history_v2(integer)','EXECUTE') then raise exception 'anon can read operation history'; end if;
  if has_function_privilege('anon','public.blox_my_pass_state_v2()','EXECUTE') then raise exception 'anon can read Pass state RPC'; end if;

  -- Operation receipts are unique and complete (no committed pending operations).
  if exists(select 1 from public.blox_game_operations where account_uuid=v_uid and status='pending') then raise exception 'pending operation leaked'; end if;
  select count(*) into v_count from public.blox_game_operations where account_uuid=v_uid and request_id='10000000-0000-4000-8000-000000000001';
  if v_count<>1 then raise exception 'request id uniqueness failed'; end if;
end;
$$;

rollback;
