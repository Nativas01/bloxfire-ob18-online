"""Static contract tests only; these do not execute PL/pgSQL against a server."""
from pathlib import Path
import re
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / "supabase/tests/fixtures/synthetic_baseline.sql"
OPS = ROOT / "supabase/migrations/20261202075100_minimal_authoritative_ops.sql"
TEST_SQL = ROOT / "supabase/tests/local_integration.sql"


class MinimalPersistenceScaffoldTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.base = BASE.read_text(encoding="utf-8")
        cls.ops = OPS.read_text(encoding="utf-8")
        cls.test_sql = TEST_SQL.read_text(encoding="utf-8")
        cls.config = tomllib.loads((ROOT / "supabase/config.toml").read_text(encoding="utf-8"))

    def test_isolated_local_config_and_no_secrets(self):
        self.assertEqual(self.config["project_id"], "bloxfire-persistence-local")
        self.assertEqual(self.config["db"]["major_version"], 17)
        self.assertTrue(self.config["db"]["seed"]["enabled"])
        self.assertEqual(self.config["db"]["seed"]["sql_paths"], ["./seed.sql"])
        self.assertTrue(self.config["auth"]["enable_anonymous_sign_ins"])
        self.assertTrue(self.config["auth"]["email"]["enabled"])
        self.assertFalse(self.config["auth"]["email"]["enable_confirmations"])
        self.assertFalse(self.config["auth"]["external"]["google"]["enabled"])
        text = (ROOT / "supabase/config.toml").read_text(encoding="utf-8")
        self.assertNotRegex(text, r"(?i)(service_role|sb_secret_|sb_publishable_|postgresql://|https://[a-z0-9-]+\.supabase\.co)")

    def test_baseline_is_minimal_and_synthetic(self):
        self.assertIn("create table public.blox_game_state", self.base.lower())
        self.assertNotIn("blox_profiles", self.base)
        self.assertNotIn("ID DANTAS", self.base)
        self.assertNotIn("00000001", self.base)
        self.assertNotRegex(self.base, r"(?i)\binsert\s+into\b")
        self.assertIn("LOCAL TEST FIXTURE ONLY", self.base)

    def test_local_only_migrations_bootstrap_synthetic_stack(self):
        local_base = (ROOT / "supabase/migrations/20261202075000_local_synthetic_baseline.sql").read_text(encoding="utf-8")
        profile_rpcs = (ROOT / "supabase/migrations/20261202075050_local_profile_rpcs.sql").read_text(encoding="utf-8")
        self.assertIn("LOCAL-ONLY", local_base)
        self.assertIn("create table public.blox_profiles", local_base)
        self.assertIn("create table public.blox_game_state", local_base)
        self.assertNotRegex(local_base, r"(?i)\binsert\s+into\b")
        for name in ("blox_register_me", "blox_lookup_player", "blox_my_game_state", "blox_set_my_display_name"):
            self.assertIn(f"function public.{name}", profile_rpcs)
        self.assertIn("char_length(v_name)>18", profile_rpcs)
        self.assertNotIn("00000001", profile_rpcs)
        self.assertNotIn("c0196e46-d9c0-4905-ba1a-1ff19644b00e", profile_rpcs)
        self.assertIn("supabase/tests/fixtures/synthetic_baseline.sql", str(BASE))

    def test_local_seed_covers_v9_economy_with_every_paid_spin_disabled(self):
        seed = (ROOT / "supabase/seed.sql").read_text(encoding="utf-8")
        self.assertIn("LOCAL-ONLY", seed)
        for key in ("v2:shop", "v2:pass", "v2:equipment", "v2:roulette:s", "v2:roulette:d", "v2:roulette:c", "v2:roulette:p"):
            self.assertIn(key, seed)
        for key in ("v2:code:fireblox100", "v2:code:firebloxcoin100", "v2:code:firebloxdima100", "v2:code:firebloxdima101", "v2:code:firebloxmulti11000dima5000coin", "v2:code:fireblox20dimaindiv"):
            self.assertIn(key, seed)
        self.assertIn('"free_once":true', seed)
        self.assertIn('"paid_enabled":false', seed)
        self.assertNotIn('"paid_enabled":true', seed)

    def test_operation_history_and_guest_economy_are_server_guarded(self):
        self.assertIn("create function public.blox_my_operation_history_v2(p_limit integer", self.ops)
        self.assertIn("grant execute on function public.blox_my_operation_history_v2(integer) to authenticated", self.ops)
        self.assertIn("require_permanent_account", self.ops)
        for name in ("purchase_v2", "redeem_code_v2", "claim_pass_reward_v2", "spin_roulette_v2"):
            block = self.ops[self.ops.index(f"create function public.blox_{name}"):]
            self.assertIn("perform blox_private.require_permanent_account(v_uid)", block[:2500])

    def test_web_runner_contains_browser_and_real_supabase_flows(self):
        workflow = (ROOT / ".github/workflows/bloxfire-local-e2e.yml").read_text(encoding="utf-8")
        browser = (ROOT / "supabase/tests/web_first_playable.mjs").read_text(encoding="utf-8")
        self.assertIn("workflow_dispatch", workflow)
        self.assertIn("supabase stack start --runtime docker", workflow)
        self.assertIn("supabase db reset", workflow)
        self.assertIn("local-config.runtime.js", workflow)
        self.assertNotIn("dev/index.html", workflow)
        self.assertIn("playwright install --with-deps chromium", workflow)
        self.assertIn("supabase stack stop --no-backup", workflow)
        for marker in ("signup", "signin", "blox_my_pass_state_v2", "blox_spin_roulette_v2", "paid_spins_disabled", "page.reload", "blox_my_operation_history_v2"):
            self.assertIn(marker, browser)
        self.assertNotIn("https://umapksoqhtujbgrtbhmg.supabase.co", workflow + browser)

    def test_first_playable_suite_covers_server_flows_with_synthetic_accounts(self):
        suite = (ROOT / "supabase/tests/first_playable_integration.sql").read_text(encoding="utf-8")
        self.assertIn("first-playable-a@example.test", suite)
        self.assertIn("first-playable-guest@example.test", suite)
        for marker in ("blox_purchase_v2('item_1'", "blox_redeem_code_v2", "blox_claim_pass_reward_v2('p_100'", "blox_save_my_equipment_v2", "blox_spin_roulette_v2('s'", "blox_my_operation_history_v2", "blox_create_room_v2", "blox_start_room_v2"):
            self.assertIn(marker, suite)
        self.assertIn("rollback;", suite.lower())

    def test_room_system_is_scoped_and_does_not_settle_untrusted_matches(self):
        room = (ROOT / "supabase/migrations/20261202075200_local_room_system.sql").read_text(encoding="utf-8")
        for name in ("blox_room_state_v2", "blox_list_rooms_v2", "blox_create_room_v2", "blox_join_room_v2", "blox_room_ready_v2", "blox_room_move_v2", "blox_start_room_v2", "blox_leave_room_v2", "blox_queue_solo_v2", "blox_cancel_queue_solo_v2", "blox_finish_room_v2"):
            self.assertIn(f"function public.{name}", room)
        self.assertIn("does not attest combat outcomes", room)
        self.assertIn("'sp',case when v_room.password_hash is not null and not v_is_member then '{}'::jsonb else v_specs end", room)
        self.assertIn("'go',case when v_room.password_hash is not null and not v_is_member then null else v_room.game_start end", room)
        self.assertNotRegex(room, r"(?i)\b(update\s+public\.blox_game_state|bloxcoin\s*=|rank_points\s*=)")

    def test_only_two_additional_structures_and_one_state_column(self):
        tables = re.findall(r"(?i)create\s+table\s+public\.([a-z0-9_]+)", self.ops)
        self.assertEqual(tables, ["blox_game_config", "blox_game_operations"])
        self.assertRegex(self.ops, r"(?is)alter\s+table\s+public\.blox_game_state\s+add\s+column\s+pass_state")
        self.assertNotRegex(self.ops, r"(?i)\b(create|drop)\s+table\s+public\.blox_game_state\b")
        self.assertEqual(self.ops.lower().count("alter table public.blox_game_state"), 1)

    def test_single_operations_table_has_idempotency_and_status(self):
        self.assertIn("unique (account_uuid, request_id)", self.ops)
        self.assertIn("request_payload jsonb", self.ops)
        self.assertIn("status in ('pending', 'succeeded', 'rejected')", self.ops)
        self.assertIn("for update", self.ops.lower())
        self.assertIn("idempotency_key_reused_with_different_request", self.ops)

    def test_all_write_rpcs_are_server_authoritative_and_authenticated_only(self):
        for signature in (
            "blox_purchase_v2(text,uuid)",
            "blox_redeem_code_v2(text,uuid)",
            "blox_claim_pass_reward_v2(text,uuid)",
            "blox_spin_roulette_v2(text,uuid)",
            "blox_save_my_equipment_v2(jsonb,uuid)",
            "blox_my_pass_state_v2()",
        ):
            name = signature.split("(")[0]
            self.assertRegex(self.ops, rf"(?is)create\s+function\s+public\.{name}\b.*?security\s+definer")
            self.assertIn(f"revoke all on function public.{signature} from public,anon,authenticated", self.ops)
            self.assertIn(f"grant execute on function public.{signature} to authenticated", self.ops)
        self.assertGreaterEqual(self.ops.lower().count("auth.uid()"), 4)

    def test_atomicity_and_server_owned_economy_primitives_exist(self):
        self.assertIn("currency_balance", self.ops)
        self.assertIn("change_currency", self.ops)
        self.assertIn("apply_reward", self.ops)
        self.assertIn("server_product_config", self.ops)
        self.assertIn("gen_random_uuid()", self.ops)
        self.assertIn("rejection sampling avoids modulo bias", self.ops.lower())
        self.assertIn("duplicate_policy_not_configured", self.ops)

    def test_api_roles_cannot_access_raw_game_or_config_tables(self):
        self.assertIn("alter table public.blox_game_config enable row level security", self.ops.lower())
        self.assertIn("alter table public.blox_game_operations enable row level security", self.ops.lower())
        self.assertIn("revoke all on public.blox_game_config from public, anon, authenticated", self.ops.lower())
        self.assertIn("revoke all on public.blox_game_operations from public, anon, authenticated", self.ops.lower())
        self.assertIn("revoke all on public.blox_game_state from public, anon, authenticated", self.base.lower())

    def test_no_live_prices_odds_or_real_game_data_in_fixture(self):
        self.assertIn("example.test", self.test_sql)
        self.assertIn("fixture_item", self.test_sql)
        self.assertIn("987654", self.test_sql)
        self.assertNotIn("ID DANTAS", self.test_sql)
        self.assertNotIn("213000", self.test_sql)
        self.assertNotIn("120000", self.test_sql)
        self.assertIn("rollback;", self.test_sql.lower())

    def test_original_project_is_the_only_playable_html_and_uses_local_config(self):
        original = (ROOT / "index.html").read_text(encoding="utf-8")
        self.assertFalse((ROOT / "dev/index.html").exists())
        self.assertIn('./local-config.runtime.js', original)
        self.assertIn('./local-config.js', original)
        self.assertIn('./local-network-guard.js', original)
        self.assertIn('blox_register_me', original)
        self.assertIn("signInWithPassword", (ROOT / "supabase/tests/fixtures/local-test-auth.js").read_text(encoding="utf-8"))
        self.assertFalse((ROOT / "tools/make_dev_copy.py").exists())
        import gzip
        workspace = (ROOT / "sources/workspace-original.html").read_bytes() if (ROOT / "sources/workspace-original.html").exists() else gzip.decompress((ROOT / "backups/workspace-original.html.gz").read_bytes())
        published = (ROOT / "sources/published-main-original.html").read_bytes() if (ROOT / "sources/published-main-original.html").exists() else gzip.decompress((ROOT / "backups/published-main-original.html.gz").read_bytes())
        self.assertEqual(workspace, gzip.decompress((ROOT / "backups/workspace-original.html.gz").read_bytes()))
        self.assertEqual(published, gzip.decompress((ROOT / "backups/published-main-original.html.gz").read_bytes()))
        self.assertIn("umapksoqhtujbgrtbhmg.supabase.co", published.decode("utf-8"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
