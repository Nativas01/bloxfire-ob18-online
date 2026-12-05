-- BLOX FIRE: align Royale UI prize cards with server-owned reward weights.
-- Currency payouts per card: at most 30 BLOXDIMA or 100 BLOXCOIN.
-- Existing spin costs and free_once policies are preserved; no player balances or inventories are touched.
insert into public.blox_game_config(config_key, config, version, is_active) values
('v2:roulette:s', '{"free_once":true,"cost_amount":50,"cost_currency":"BLOXDIMA","paid_enabled":true,"rewards":[
 {"key":"s101","reward":{"items":[101]},"weight":11,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"s107","reward":{"items":[107]},"weight":11,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"s108","reward":{"items":[108]},"weight":11,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"s115","reward":{"items":[115]},"weight":11,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"s116","reward":{"items":[116]},"weight":11,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"d50","reward":{"currencies":{"BLOXDIMA":30}},"weight":3},
 {"key":"d20","reward":{"currencies":{"BLOXDIMA":20}},"weight":15},
 {"key":"coin100","reward":{"currencies":{"BLOXCOIN":100}},"weight":15},
 {"key":"coin50","reward":{"currencies":{"BLOXCOIN":50}},"weight":12}
]}'::jsonb, 2, true),
('v2:roulette:d', '{"free_once":true,"cost_amount":50,"cost_currency":"BLOXDIMA","paid_enabled":true,"rewards":[
 {"key":"x100","reward":{"currencies":{"BLOXDIMA":30}},"weight":4},
 {"key":"x50","reward":{"currencies":{"BLOXDIMA":20}},"weight":12},
 {"key":"coin100","reward":{"currencies":{"BLOXCOIN":100}},"weight":27},
 {"key":"coin50","reward":{"currencies":{"BLOXCOIN":50}},"weight":30},
 {"key":"coin20","reward":{"currencies":{"BLOXCOIN":20}},"weight":23},
 {"key":"e1","reward":{"emotes":["shootdance"]},"weight":2,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"e2","reward":{"emotes":["dangerous"]},"weight":2,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}}
]}'::jsonb, 2, true),
('v2:roulette:p', '{"cost_amount":50,"cost_currency":"BLOXDIMA","paid_enabled":true,"rewards":[
 {"key":"saitama","reward":{"items":[118,119,120]},"weight":7,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"saitama121","reward":{"items":[121]},"weight":7,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"p50","reward":{"currencies":{"BLOXDIMA":30}},"weight":12},
 {"key":"p20","reward":{"currencies":{"BLOXDIMA":20}},"weight":23},
 {"key":"coin100","reward":{"currencies":{"BLOXCOIN":100}},"weight":29},
 {"key":"coin50","reward":{"currencies":{"BLOXCOIN":50}},"weight":22}
]}'::jsonb, 2, true),
('v2:roulette:c', '{"cost_amount":50,"cost_currency":"BLOXDIMA","paid_enabled":true,"rewards":[
 {"key":"c0","reward":{"items":[0]},"weight":10,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c21","reward":{"items":[21]},"weight":10,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c22","reward":{"items":[22]},"weight":10,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c23","reward":{"items":[23]},"weight":10,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c24","reward":{"items":[24]},"weight":10,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c117","reward":{"items":[117]},"weight":8,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"c30","reward":{"currencies":{"BLOXDIMA":30}},"weight":10},
 {"key":"c10","reward":{"currencies":{"BLOXDIMA":10}},"weight":10},
 {"key":"cc100","reward":{"currencies":{"BLOXCOIN":100}},"weight":11},
 {"key":"cc50","reward":{"currencies":{"BLOXCOIN":50}},"weight":11}
]}'::jsonb, 2, true),
('v2:roulette:t', '{"cost_amount":50,"cost_currency":"BLOXDIMA","paid_enabled":true,"rewards":[
 {"key":"titan_attack","reward":{"items":[9002,9003,9004]},"weight":8,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"titan_armored","reward":{"items":[9012,9013,9014]},"weight":8,"duplicate_reward":{"currencies":{"BLOXDIMA":20}}},
 {"key":"td30","reward":{"currencies":{"BLOXDIMA":30}},"weight":8},
 {"key":"td10","reward":{"currencies":{"BLOXDIMA":10}},"weight":8},
 {"key":"tc100","reward":{"currencies":{"BLOXCOIN":100}},"weight":34},
 {"key":"tc50","reward":{"currencies":{"BLOXCOIN":50}},"weight":34}
]}'::jsonb, 1, true)
on conflict(config_key) do update
set config=excluded.config,
    version=public.blox_game_config.version+1,
    is_active=true;
