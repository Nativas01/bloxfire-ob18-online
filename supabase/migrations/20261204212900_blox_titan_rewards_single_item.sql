-- Titan outfits are each one complete cosmetic item with one canonical item ID.
-- Change only the Royale's future prize payloads; leave ownership, balances and history untouched.
update public.blox_game_config
set config = jsonb_set(
              jsonb_set(config, '{rewards,0,reward,items}', '[136]'::jsonb, true),
              '{rewards,1,reward,items}', '[140]'::jsonb, true),
    version = version + 1
where config_key = 'v2:roulette:t'
  and config->'rewards'->0->>'key' = 'titan_attack'
  and config->'rewards'->1->>'key' = 'titan_armored'
  and config->'rewards'->0->'reward'->'items' = '[137,138,139]'::jsonb
  and config->'rewards'->1->'reward'->'items' = '[141,142,143]'::jsonb;
