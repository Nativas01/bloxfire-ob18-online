-- Candidate rollback for BLOX FIRE V2. NOT EXECUTED.
-- Safe rollback: stop access/operations while preserving all player data and receipts.
-- This intentionally does NOT DROP blox_game_state.pass_state, config, receipts, schema,
-- or functions. Dropping them after real operations would destroy player state/history.
begin;
-- V2 owns only the v2: namespace. Never deactivate pre-existing project settings.
update public.blox_game_config set is_active=false, updated_at=now()
 where config_key like 'v2:%';
revoke all on function public.blox_purchase_v2(text,uuid) from public, anon, authenticated;
revoke all on function public.blox_redeem_code_v2(text,uuid) from public, anon, authenticated;
revoke all on function public.blox_claim_pass_reward_v2(text,uuid) from public, anon, authenticated;
revoke all on function public.blox_spin_roulette_v2(text,uuid) from public, anon, authenticated;
revoke all on function public.blox_save_my_equipment_v2(jsonb,uuid) from public, anon, authenticated;
revoke all on function public.blox_my_pass_state_v2() from public, anon, authenticated;
commit;
