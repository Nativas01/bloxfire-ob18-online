-- LOCAL-ONLY synthetic schema baseline for the isolated BLOXFIRE test stack.
-- This migration is intentionally not a production migration: it creates empty tables,
-- inserts no accounts/items/currency, and must never be applied to the hosted project.
begin;

create table public.blox_profiles (
  account_uuid uuid primary key references auth.users(id) on delete cascade,
  blox_id text not null unique check (blox_id ~ '^[0-9]{8}$'),
  display_name text not null default 'JOGADOR' check (char_length(display_name) between 3 and 18),
  verified boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.blox_profiles enable row level security;
revoke all on public.blox_profiles from public, anon, authenticated;

create table public.blox_game_state (
  account_uuid uuid primary key references auth.users(id) on delete cascade,
  bloxcoin bigint not null default 0 check (bloxcoin >= 0),
  bloxdima bigint not null default 0 check (bloxdima >= 0),
  fichas bigint not null default 0 check (fichas >= 0),
  cubefrag integer not null default 0 check (cubefrag >= 0),
  magiccube integer not null default 0 check (magiccube >= 0),
  rank_points integer not null default 0 check (rank_points >= 0),
  rank_season integer not null default 3 check (rank_season >= 0),
  level integer not null default 1 check (level >= 1),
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
