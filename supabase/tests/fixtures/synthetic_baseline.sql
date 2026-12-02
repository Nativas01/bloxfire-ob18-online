-- LOCAL TEST FIXTURE ONLY. This is a minimal synthetic stand-in for the existing
-- production public.blox_game_state table. Never apply this baseline to production.
begin;

create table public.blox_game_state (
  account_uuid uuid primary key references auth.users(id) on delete cascade,
  bloxcoin bigint not null default 0 check (bloxcoin >= 0),
  bloxdima bigint not null default 0 check (bloxdima >= 0),
  fichas bigint not null default 0 check (fichas >= 0),
  cubefrag integer not null default 0 check (cubefrag >= 0),
  magiccube integer not null default 0 check (magiccube >= 0),
  rank_points integer not null default 0 check (rank_points >= 0),
  rank_season integer not null default 3 check (rank_season >= 0),
  level integer not null default 1 check (level >= 0),
  xp integer not null default 0 check (xp >= 0),
  inventory integer[] not null default '{}'::integer[],
  equipped jsonb not null default '{}'::jsonb check (jsonb_typeof(equipped) = 'object'),
  emote_inventory text[] not null default '{}'::text[],
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.blox_game_state enable row level security;
revoke all on public.blox_game_state from public, anon, authenticated;

commit;
