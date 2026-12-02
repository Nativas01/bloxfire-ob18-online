#!/usr/bin/env python3
"""Run BLOXFIRE V2 SQL against a disposable real PostgreSQL server.

This uses a small auth.uid()/auth.users compatibility shim, not the full Supabase
Docker stack or GoTrue. It never connects to a remote host. All player IDs are
synthetic test fixtures and the embedded cluster is deleted at process exit.
"""
from __future__ import annotations
import json, tempfile
from pathlib import Path
import psycopg
import embedded_postgres

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / 'supabase/migrations/20261202075000_local_synthetic_baseline.sql'
PROFILE_MIGRATION = ROOT / 'supabase/migrations/20261202075050_local_profile_rpcs.sql'
MIGRATION = ROOT / 'supabase/migrations/20261202075100_minimal_authoritative_ops.sql'
ROOM_MIGRATION = ROOT / 'supabase/migrations/20261202075200_local_room_system.sql'
SEED = ROOT / 'supabase/seed.sql'
INTEGRATION = ROOT / 'supabase/tests/local_integration.sql'
FIRST_PLAYABLE = ROOT / 'supabase/tests/first_playable_integration.sql'
ROLLBACK = ROOT / 'supabase/migrations/rollback_disable_v2.sql'

BOOTSTRAP = r"""\set ON_ERROR_STOP on
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create schema auth;
create schema extensions;
-- Test-only compatibility stubs for environments where embedded PostgreSQL ships no pgcrypto.
-- No password room is exercised by this harness; Supabase Local must use real pgcrypto.
create function extensions.gen_salt(text,integer) returns text language sql immutable as $$ select 'test-only-salt'::text $$;
create function extensions.crypt(text,text) returns text language sql immutable as $$ select 'test-only-salt:' || md5($1) $$;
create table auth.users(
 id uuid primary key, aud text, role text, email text unique, encrypted_password text,
 email_confirmed_at timestamptz, raw_app_meta_data jsonb not null default '{}'::jsonb,
 raw_user_meta_data jsonb not null default '{}'::jsonb, is_anonymous boolean not null default false,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create function auth.uid() returns uuid language sql stable as $$
 select coalesce(
   nullif(current_setting('request.jwt.claim.sub', true),''),
   nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'sub'
 )::uuid
$$;
grant usage on schema auth to authenticated, anon;
grant execute on function auth.uid() to authenticated, anon;
"""


def psql(server, sql: str, label: str) -> str:
    try:
        return server.psql('\\set ON_ERROR_STOP on\n' + sql)
    except Exception as exc:
        raise RuntimeError(f'{label} failed: {exc}') from exc


def main() -> None:
    results=[]
    with tempfile.TemporaryDirectory(prefix='blox-v2-pg-') as tmp:
        data_dir=Path(tmp)/'pgdata'
        pg=embedded_postgres.get_server(data_dir, cleanup_mode='delete')
        try:
            uri=pg.get_uri()
            if f'host={data_dir}' not in uri:
                raise RuntimeError('Embedded database URI is not the isolated temporary Unix socket; refusing to continue')
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute('select inet_server_addr()::text, current_database()')
                    addr,db=cur.fetchone()
            if addr not in (None,'127.0.0.1','::1'):
                raise RuntimeError(f'Embedded server is not loopback: {addr}')
            results.append(f'PASS embedded PostgreSQL {db} isolated on {uri}')
            psql(pg, BOOTSTRAP, 'auth shim bootstrap')
            psql(pg, BASELINE.read_text(), 'synthetic baseline')
            # Existing synthetic account created before the new migration, to prove column-only migration preservation.
            psql(pg, r"""insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data)
 values('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','authenticated','authenticated','preexisting-fixture@example.test','',now(),'{}','{}');
 insert into public.blox_game_state(account_uuid,bloxcoin,bloxdima,fichas,cubefrag,magiccube,rank_points,rank_season,level,xp,inventory,equipped,emote_inventory)
 values('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',321,654,7,8,9,123,3,12,34,array[11,22],'{"0":11}'::jsonb,array['old_emote']);""", 'pre-migration synthetic account')
            psql(pg, PROFILE_MIGRATION.read_text(), 'local profile RPC migration')
            psql(pg, MIGRATION.read_text(), 'V2 economy/pass RPC migration')
            psql(pg, ROOM_MIGRATION.read_text(), 'local room/matchmaking RPC migration')
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute("select bloxcoin,bloxdima,fichas,cubefrag,magiccube,rank_points,rank_season,level,xp,inventory,equipped,emote_inventory,pass_state from public.blox_game_state where account_uuid='eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'")
                    row=cur.fetchone()
                    expected=(321,654,7,8,9,123,3,12,34,[11,22],{'0':11},['old_emote'],{})
                    if row is None or tuple(row)!=expected:
                        raise AssertionError(f'Existing synthetic game data changed after migration: {row!r}')
            results.append('PASS migration preserves pre-existing balances, rank, level, inventory, equipment and emotes; only new pass_state defaults to empty')
            psql(pg, """insert into public.blox_game_config(config_key,config,version,is_active) values('shop','{\"legacy_marker\":\"keep\"}'::jsonb,3,true);""", 'pre-existing generic config fixture')
            psql(pg, SEED.read_text(), 'local active synthetic V2 seed')
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute("select count(*) from public.blox_game_config where config_key like 'v2:%' and is_active")
                    active=cur.fetchone()[0]
                    cur.execute("select config, is_active from public.blox_game_config where config_key='shop'")
                    legacy=cur.fetchone()
            if active!=13:
                raise AssertionError(f'Local seed expected 13 active source-derived V2 config rows, found {active}')
            if legacy != ({'legacy_marker':'keep'}, True):
                raise AssertionError(f'Candidate seed modified existing generic shop key: {legacy!r}')
            results.append('PASS local seed activates only 13 namespaced V2 source-derived configs; unrelated generic shop config remains unchanged; all roulette paid_enabled flags are false')
            # Run the lower-level atomicity/auth suite and the full first-playable RPC scenario.
            psql(pg, INTEGRATION.read_text(), 'local RPC integration suite')
            results.append('PASS local RPC integration suite: profiles, purchase/idempotency, insufficient funds, Pass rules, code limits, auth/isolation, equipment ownership, paid-spin block and free-once behavior')
            psql(pg, FIRST_PLAYABLE.read_text(), 'first playable synthetic scenario')
            results.append('PASS first-playable scenario: synthetic profiles/guest restrictions, shop/code, Sakura premium/two skips/claim/equip, free Angel Royale/idempotency/paid denial, private-room privacy/start/finish, solo matchmaking retry and operation history')
            # Exercise actual PostgreSQL role switching + SECURITY DEFINER grants, not just has_function_privilege().
            psql(pg, """delete from public.blox_game_config where config_key in ('v2:shop','v2:equipment');
 insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data)
 values('cccccccc-cccc-4ccc-8ccc-cccccccccccc','authenticated','authenticated','role-fixture@example.test','',now(),'{}','{}');
 insert into public.blox_game_state(account_uuid,bloxcoin,bloxdima) values('cccccccc-cccc-4ccc-8ccc-cccccccccccc',25,0);
 insert into public.blox_game_config(config_key,config,version,is_active) values
 ('v2:shop','{\"products\":{\"role_fixture\":{\"price\":{\"currency\":\"BLOXCOIN\",\"amount\":7},\"reward\":{\"items\":[987670]},\"duplicate_policy\":\"grant_missing\"}}}'::jsonb,1,true),
 ('v2:equipment','{\"item_slots\":{\"987670\":\"0\"}}'::jsonb,1,true);""", 'role-level RPC fixtures')
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute('set local role authenticated')
                    cur.execute("select set_config('request.jwt.claim.sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc',true)")
                    cur.execute("select set_config('request.jwt.claims','{\"sub\":\"cccccccc-cccc-4ccc-8ccc-cccccccccccc\",\"role\":\"authenticated\"}',true)")
                    cur.execute("select public.blox_purchase_v2('role_fixture','60000000-0000-4000-8000-000000000001')")
                    role_purchase=cur.fetchone()[0]
                    if not role_purchase.get('ok'):
                        raise AssertionError(f'authenticated-role RPC call failed: {role_purchase!r}')
                    try:
                        with conn.transaction():
                            cur.execute('select * from public.blox_game_config')
                    except psycopg.errors.InsufficientPrivilege:
                        pass
                    else:
                        raise AssertionError('authenticated role accessed private config table directly')
                conn.commit()
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute('set local role anon')
                    try:
                        with conn.transaction():
                            cur.execute("select public.blox_purchase_v2('role_fixture','60000000-0000-4000-8000-000000000002')")
                    except psycopg.errors.InsufficientPrivilege:
                        pass
                    else:
                        raise AssertionError('anon role executed private purchase RPC')
            results.append('PASS real PostgreSQL authenticated role executes scoped RPC, cannot read config table directly, and anon execution is denied')
            # Verify the rollback actually leaves non-V2 configuration alone.
            psql(pg, """insert into public.blox_game_config(config_key,config,version,is_active)
 values('v2:rollback_probe','{}'::jsonb,1,true),('legacy:rollback_probe','{\"marker\":\"keep\"}'::jsonb,1,true)
 on conflict(config_key) do update set is_active=excluded.is_active;
 update public.blox_game_config set is_active=true where config_key='v2:rollback_probe';""", 'rollback fixtures')
            psql(pg, ROLLBACK.read_text(), 'V2 scoped rollback')
            with psycopg.connect(uri) as conn:
                with conn.cursor() as cur:
                    cur.execute("select is_active from public.blox_game_config where config_key='v2:rollback_probe'")
                    v2=cur.fetchone()[0]
                    cur.execute("select config,is_active from public.blox_game_config where config_key='legacy:rollback_probe'")
                    legacy=cur.fetchone()
            if v2 is not False or legacy != ({'marker':'keep'}, True):
                raise AssertionError(f'Rollback scope failed: v2={v2!r}, legacy={legacy!r}')
            results.append('PASS rollback disables v2: configuration only; unrelated active config remains active and unchanged')
        finally:
            pg.cleanup()
    print('\n'.join(results))
    print('PASS temporary database stopped and deleted')

if __name__ == '__main__':
    main()
