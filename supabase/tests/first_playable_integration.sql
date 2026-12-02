-- End-to-end V2 RPC scenario for isolated local Supabase only; transaction is rolled back.
-- User IDs, balances, rooms, codes and all writes are synthetic test fixtures.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,is_anonymous,created_at,updated_at)
values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','authenticated','authenticated','first-playable-a@example.test','',now(),'{}','{"display_name":"JOGADOR UM"}',false,now(),now()),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','authenticated','authenticated','first-playable-b@example.test','',now(),'{}','{"display_name":"JOGADOR DOIS"}',false,now(),now()),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','authenticated','authenticated','first-playable-guest@example.test','',now(),'{}','{"display_name":"CONVIDADO"}',true,now(),now());

do $$
declare
  v_a uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_b uuid:='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_profile jsonb; v_state jsonb; v_result jsonb; v_again jsonb; v_room jsonb; v_match jsonb;
  v_history jsonb; v_room_id text; v_before bigint; v_key text;
begin
  perform set_config('request.jwt.claim.sub',v_a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_a::text,'role','authenticated')::text,true);
  v_profile:=public.blox_register_me();
  v_state:=public.blox_my_game_state();
  if v_profile->>'account_uuid'<>v_a::text or length(v_profile->>'blox_id')<>8
     or v_state->>'account_uuid'<>v_a::text or v_state->>'bloxcoin'<>'0' or v_state->>'bloxdima'<>'0' then
    raise exception 'new synthetic account did not load an isolated default profile/state: % / %',v_profile,v_state;
  end if;

  -- Synthetic test wallet is credited directly inside this rolled-back test only.
  -- Anonymous Auth can enter and persist a guest profile, but cannot claim tradable/economic rewards until linked.
  perform set_config('request.jwt.claim.sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc',true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc','role','authenticated','is_anonymous',true)::text,true);
  v_profile:=public.blox_register_me();
  v_state:=public.blox_my_game_state();
  if v_profile->>'account_uuid'<>'cccccccc-cccc-4ccc-8ccc-cccccccccccc' or v_state->>'bloxdima'<>'0' then
    raise exception 'anonymous guest did not receive a scoped profile/state';
  end if;
  begin
    perform public.blox_purchase_v2('pass_premium','10000000-0000-4000-8000-000000000199');
    raise exception 'guest was allowed to purchase before account linking';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.blox_spin_roulette_v2('s','30000000-0000-4000-8000-000000000199');
    raise exception 'guest was allowed to claim free roulette rewards before account linking';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',v_a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_a::text,'role','authenticated')::text,true);

  update public.blox_game_state set bloxcoin=1000,bloxdima=2000 where account_uuid=v_a;
  v_result:=public.blox_purchase_v2('item_1','10000000-0000-4000-8000-000000000101');
  if v_result->>'ok'<>'true' or v_result->'charged'->>'amount'<>'400' then raise exception 'shop purchase failed: %',v_result; end if;
  v_result:=public.blox_redeem_code_v2('FIREBLOX100','50000000-0000-4000-8000-000000000101');
  if v_result->>'ok'<>'true' then raise exception 'server code redemption failed: %',v_result; end if;

  -- Sakura: premium purchase, two level lots, one individually idempotent top-tier claim.
  v_result:=public.blox_purchase_v2('pass_premium','10000000-0000-4000-8000-000000000102');
  if v_result->>'ok'<>'true' then raise exception 'Sakura Premium purchase failed: %',v_result; end if;
  v_result:=public.blox_purchase_v2('pass_levels_50','10000000-0000-4000-8000-000000000103');
  if v_result->>'ok'<>'true' then raise exception 'first Sakura level purchase failed: %',v_result; end if;
  v_result:=public.blox_purchase_v2('pass_levels_50','10000000-0000-4000-8000-000000000104');
  if v_result->>'ok'<>'true' then raise exception 'second Sakura level purchase failed: %',v_result; end if;
  v_result:=public.blox_claim_pass_reward_v2('p_100','20000000-0000-4000-8000-000000000101');
  if v_result->>'ok'<>'true' then raise exception 'Sakura top-tier reward claim failed: %',v_result; end if;
  v_again:=public.blox_claim_pass_reward_v2('p_100','20000000-0000-4000-8000-000000000102');
  if v_again->>'reason'<>'already_claimed' then raise exception 'Sakura reward could be claimed twice: %',v_again; end if;
  v_result:=public.blox_save_my_equipment_v2('{"2":112,"4":113,"5":114}'::jsonb,'40000000-0000-4000-8000-000000000101');
  if v_result->>'ok'<>'true' then raise exception 'Sakura outfit equip persistence failed: %',v_result; end if;

  -- Server-side free Angel Royale: retrying same request is idempotent; a second request
  -- cannot debit or grant because all paid random spins are explicitly disabled in seed.
  v_state:=public.blox_my_game_state();
  v_before:=(v_state->>'bloxdima')::bigint;
  v_result:=public.blox_spin_roulette_v2('s','30000000-0000-4000-8000-000000000101');
  if v_result->>'ok'<>'true' or v_result->>'free'<>'true' or v_result->'charged'->>'amount'<>'0'
     or v_result->>'roulette_key'<>'s' then raise exception 'free Angel Royale spin failed: %',v_result; end if;
  v_key:=v_result->>'reward_key';
  if v_key not in ('s101','s107','s108','s115','s116','d50','d20','d10') then raise exception 'server returned unknown Angel Royale result %',v_key; end if;
  v_again:=public.blox_spin_roulette_v2('s','30000000-0000-4000-8000-000000000101');
  if v_again is distinct from v_result then raise exception 'Angel Royale request retry was not idempotent'; end if;
  v_result:=public.blox_spin_roulette_v2('s','30000000-0000-4000-8000-000000000102');
  if v_result->>'reason'<>'paid_spins_disabled' then raise exception 'paid Angel Royale spin was not denied: %',v_result; end if;
  v_state:=public.blox_my_game_state();
  if (v_state->>'bloxdima')::bigint<v_before-20 then raise exception 'unexpected Angel Royale balance reduction'; end if;
  v_history:=public.blox_my_operation_history_v2(50);
  if jsonb_array_length(v_history)<6 then raise exception 'server operation history is incomplete: %',v_history; end if;

  -- Persistent lobby/room APIs: authenticated profiles, join/readiness/host start.
  v_room:=public.blox_create_room_v2('duo',5,'TEST ROOM','secret',true);
  v_room_id:=v_room->>'id';
  if v_room_id !~ '^[0-9]{9}$' then raise exception 'synthetic room was not created: %',v_room; end if;
  perform set_config('request.jwt.claim.sub',v_b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_b::text,'role','authenticated')::text,true);
  perform public.blox_register_me();
  v_room:=public.blox_join_room_v2(v_room_id,'secret',false);
  if v_room->>'id'<>v_room_id then raise exception 'second synthetic account could not join room: %',v_room; end if;
  v_room:=public.blox_room_ready_v2(v_room_id,true);
  perform set_config('request.jwt.claim.sub',v_a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_a::text,'role','authenticated')::text,true);
  v_room:=public.blox_start_room_v2(v_room_id);
  if v_room->>'status'<>'playing' or v_room->'go'->>'mid' is null then raise exception 'host could not start synthetic room: %',v_room; end if;
  perform set_config('request.jwt.claim.sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc',true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc','role','authenticated','is_anonymous',true)::text,true);
  v_result:=public.blox_room_state_v2(v_room_id);
  if v_result->'s'<>'[]'::jsonb or v_result->'sp'<>'{}'::jsonb or v_result->'go'<>'null'::jsonb
     or v_result->>'membersOnly'<>'false' then raise exception 'non-member read private room membership/game state: %',v_result; end if;
  perform set_config('request.jwt.claim.sub',v_a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_a::text,'role','authenticated')::text,true);
  if public.blox_finish_room_v2(v_room_id) is not true then raise exception 'room member could not close match room'; end if;

  -- Solo queue is server-coordinated, but its room record is not a trusted match result.
  v_result:=public.blox_queue_solo_v2();
  if v_result is not null then raise exception 'first solo queue request should wait: %',v_result; end if;
  perform set_config('request.jwt.claim.sub',v_b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_b::text,'role','authenticated')::text,true);
  v_match:=public.blox_queue_solo_v2();
  if v_match->>'status'<>'playing' or v_match->>'m'<>'solo' then raise exception 'solo queue failed to pair synthetic users: %',v_match; end if;
  v_again:=public.blox_queue_solo_v2();
  if v_again->>'id' is distinct from v_match->>'id' then raise exception 'matched solo queue retry created another room'; end if;
  if public.blox_finish_room_v2(v_match->>'id') is not true then raise exception 'solo queue participant could not close room'; end if;
end;
$$;

rollback;
