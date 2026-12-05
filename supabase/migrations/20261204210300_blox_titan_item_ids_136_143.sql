-- Move Titan set/part rewards from temporary 9000-range IDs to the next sequential catalog IDs.
-- This only changes the server reward definition; it does not grant inventory or modify balances.
update public.blox_game_config
set config = jsonb_set(
              jsonb_set(config, '{rewards,0,reward,items}', '[137,138,139]'::jsonb, true),
              '{rewards,1,reward,items}', '[141,142,143]'::jsonb, true),
    version = version + 1
where config_key = 'v2:roulette:t'
  and config->'rewards'->0->>'key' = 'titan_attack'
  and config->'rewards'->1->>'key' = 'titan_armored';
