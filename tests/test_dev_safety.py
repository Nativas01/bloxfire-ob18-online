from pathlib import Path
import gzip
import hashlib
import importlib.util
import re
import subprocess
import tempfile
import unittest
from html.parser import HTMLParser

ROOT = Path(__file__).resolve().parents[1]

def original_bytes(name):
    source = ROOT / 'sources' / name
    if source.exists():
        return source.read_bytes()
    return gzip.decompress((ROOT / 'backups' / (name + '.gz')).read_bytes())

def materialize_original(name, directory):
    path = Path(directory) / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(original_bytes(name))
    return path


class TagParser(HTMLParser):
    pass


class DevelopmentSafetyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.html = (ROOT / 'dev/index.html').read_text(encoding='utf-8')
        cls.original_candidate = (ROOT / 'index.html').read_text(encoding='utf-8')
        cls.root_local_config = (ROOT / 'local-config.js').read_text(encoding='utf-8')
        cls.adapter = (ROOT / 'dev/persistence-v2.js').read_text(encoding='utf-8')
        cls.guard = (ROOT / 'dev/dev-network-guard.js').read_text(encoding='utf-8')
        cls.config = (ROOT / 'dev/local-config.js').read_text(encoding='utf-8')
        cls.local_auth = (ROOT / 'dev/local-test-auth.js').read_text(encoding='utf-8')

    def test_builder_recreates_copy_and_leaves_source_untouched(self):
        raw = original_bytes('published-main-original.html')
        before = hashlib.sha256(raw).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            source = materialize_original('published-main-original.html', Path(tmp) / 'source')
            out = Path(tmp) / 'built'
            subprocess.run(['python3', str(ROOT / 'tools/make_dev_copy.py'), str(source), '--out', str(out)], check=True, capture_output=True, text=True)
            self.assertEqual((ROOT / 'dev/index.html').read_bytes(), (out / 'index.html').read_bytes())
            for name in ('dev-network-guard.js', 'local-config.js', 'persistence-v2.js', 'local-test-auth.js'):
                self.assertEqual((ROOT / 'dev' / name).read_bytes(), (out / name).read_bytes())
        self.assertEqual(hashlib.sha256(original_bytes('published-main-original.html')).hexdigest(), before)

    def test_original_project_patch_is_generated_without_rewriting_html(self):
        raw = original_bytes('published-main-original.html')
        before = hashlib.sha256(raw).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            source = materialize_original('published-main-original.html', Path(tmp) / 'source')
            patch = Path(tmp) / 'original.patch'
            subprocess.run(['python3', str(ROOT / 'tools/build_original_patch.py'), str(source), '--out', str(patch)], check=True, capture_output=True, text=True)
            text = patch.read_text(encoding='utf-8')
            for marker in ('blox_purchase_v2', 'blox_redeem_code_v2', 'blox_claim_pass_reward_v2', 'blox_spin_roulette_v2', 'blox_save_my_equipment_v2', 'blox_my_operation_history_v2', 'RECOMPENSAS DE PARTIDA AGUARDAM VALIDAÇÃO DO SERVIDOR', 'PROGRESSO DO PASSE AGUARDA VALIDAÇÃO PELO SERVIDOR', 'serverPending:true', 'bpState().p.includes(100)', 'window.__BLOX_PASS_READY!==true', 'PROGRESSO LOCAL DO PASSE PRESERVADO', 'window.__BLOX_PASS_SYNCED_LOCAL', 'NÃO FOI SOBRESCRITO', 'blox_my_pass_state_v2'):
                self.assertIn(marker, text)
        self.assertEqual(hashlib.sha256(original_bytes('published-main-original.html')).hexdigest(), before)

    def test_preserved_baseline_sha256(self):
        expected = {
            'workspace-original.html': '02e46e4d4dd455f2f4a7b4ff6aa44eeb364f4abd4a281cb96f24aa21d53863a3',
            'published-main-original.html': '3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477',
        }
        for name, digest in expected.items():
            original = original_bytes(name)
            self.assertEqual(hashlib.sha256(original).hexdigest(), digest)
            self.assertEqual(original, gzip.decompress((ROOT / 'backups' / (name + '.gz')).read_bytes()))

    def test_development_html_has_loopback_endpoint_and_no_published_project(self):
        self.assertIn("http://127.0.0.1:54321", self.html)
        self.assertNotRegex(self.html, r"(?i)https://[a-z0-9-]+\.supabase\.co")
        self.assertIn("LOCAL_ANON_KEY_NOT_CONFIGURED", self.html)
        self.assertIn("window.__BLOX_SUPABASE_LOCAL__=c", self.html)

    def test_network_guard_blocks_nonlocal_service_calls(self):
        self.assertIn("loopback-plus-explicit-private-lan-endpoints-and-static-cdn-get", self.guard)
        self.assertIn("function isPrivateIPv4(host)", self.guard)
        self.assertIn("matchesEndpoint(u, api)", self.guard)
        self.assertIn("matchesEndpoint(u, app)", self.guard)
        self.assertIn("assetHosts.has(u.hostname)", self.guard)
        self.assertIn("Dev network guard blocked non-local request", self.guard)
        self.assertIn("Dev network guard blocked remote WebSocket", self.guard)
        self.assertIn("navigator.sendBeacon", self.guard)

    def test_synthetic_auth_ui_is_dev_only_and_never_persists_password(self):
        self.assertIn("signUp({ email: e, password: p", self.local_auth)
        self.assertIn("signInWithPassword({ email: e, password: p", self.local_auth)
        self.assertIn("__BLOXFIRE_DEV_NETWORK_GUARD__", self.local_auth)
        self.assertIn("password.value = ''", self.local_auth)
        self.assertNotIn("localStorage.setItem", self.local_auth)
        self.assertIn("./local-test-auth.js", self.html)
        self.assertIn("LOCAL_ANON_KEY_NOT_CONFIGURED", self.html)

    def test_adapter_is_disabled_and_uses_loopback_client_only(self):
        self.assertIn("__BLOXFIRE_PERSISTENCE_V2_ENABLED = false", self.config)
        self.assertIn("__BLOX_SUPABASE_LOCAL__", self.adapter)
        self.assertNotIn("__BLOX_SUPABASE__", self.adapter)
        self.assertIn("['localhost', '127.0.0.1', '[::1]', '::1']", self.adapter)
        self.assertIn("user.is_anonymous", self.adapter)
        self.assertIn("blox_my_operation_history_v2", self.adapter)

    def test_rpc_contracts_do_not_accept_identity_prices_or_prizes(self):
        for rpc in ('blox_purchase_v2', 'blox_claim_pass_reward_v2', 'blox_spin_roulette_v2', 'blox_save_my_equipment_v2'):
            self.assertIn(rpc, self.adapter)
        for forbidden in ('p_account_uuid', 'p_balance', 'p_price', 'p_prize', 'p_xp'):
            self.assertNotIn(forbidden, self.adapter)

    def test_oauth_login_contract_is_preserved(self):
        source = original_bytes('published-main-original.html').decode('utf-8')
        spec = importlib.util.spec_from_file_location('original_patch_builder', ROOT / 'tools/build_original_patch.py')
        builder = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(builder)
        patched = builder.transform(source)
        for contract in ("flowType:'pkce'", "c.auth.signInWithOAuth({provider:'google'", "c.auth.linkIdentity({provider:'google'", 'exchangeCodeForSession(code)', "bloxfireonline://auth/callback", 'c.auth.onAuthStateChange'):
            self.assertIn(contract, source)
            self.assertIn(contract, patched)
        self.assertIn("await window.__bloxLoadPassStateV2()", patched)
        self.assertIn("window.__BLOX_PASS_SYNCED_LOCAL", patched)
        finish = patched[patched.index('async function finish(s)'):patched.index('function explain(e)')]
        self.assertIn("profileResult.ok!==true", finish)
        self.assertIn("stateResult.ok!==true", finish)
        self.assertLess(finish.index("stateResult.ok!==true"), finish.index("window.__gateOpen"))
        self.assertLess(finish.index("stateResult.ok!==true"), finish.index("window.__BLOX_ACCOUNT_READY=true"))
        self.assertIn('NÃO FOI POSSÍVEL CARREGAR O PERFIL DO SERVIDOR', finish)
        self.assertIn('NÃO FOI POSSÍVEL CARREGAR OS DADOS DO SERVIDOR', finish)

    def test_migration_adds_pass_state_and_server_only_pass_rewards(self):
        sql = (ROOT / 'supabase/migrations/20261202075100_minimal_authoritative_ops.sql').read_text(encoding='utf-8')
        self.assertIn("'pass'", sql)
        self.assertIn("v_reward->>'track'='premium'", sql)
        self.assertIn("v_pass_patch->>'xp_add'", sql)
        self.assertIn("v_pass_xp:=least(10000", sql)
        self.assertNotIn('p_xp', sql)
        self.assertNotIn('00000001', sql)
        self.assertNotIn('c0196e46-d9c0-4905-ba1a-1ff19644b00e', sql)

    def test_migration_supports_one_free_server_spin_and_operation_history(self):
        sql = (ROOT / 'supabase/migrations/20261202075100_minimal_authoritative_ops.sql').read_text(encoding='utf-8')
        self.assertIn("v_free_once:=coalesce((v_cfg->>'free_once')::boolean,false)", sql)
        self.assertIn("create function public.blox_redeem_code_v2(p_code text, p_request_id uuid)", sql)
        self.assertIn("'already_redeemed'", sql)
        self.assertIn("config_key='v2:code:'||lower(v_code)", sql)
        self.assertIn("for update", sql.lower())
        self.assertIn("pass_season_not_configured", sql)
        self.assertIn("pass_xp_at_max", sql)
        self.assertIn("create function public.blox_my_pass_state_v2()", sql)
        self.assertIn("grant execute on function public.blox_my_pass_state_v2() to authenticated", sql)
        self.assertIn("season_key", sql)
        self.assertIn("op.result->'charged'->>'amount'='0'", sql)
        self.assertIn('paid_spins_disabled', sql)
        self.assertIn("config_key='v2:roulette:'||p_roulette_key", sql)
        self.assertNotIn("config_key='roulette:'||p_roulette_key", sql)
        self.assertIn('public.blox_game_operations', sql)
        self.assertIn("'free',v_free", sql)

    def test_candidate_rollback_disables_rpcs_without_dropping_player_data(self):
        rollback = (ROOT / 'supabase/migrations/rollback_disable_v2.sql').read_text(encoding='utf-8').lower()
        self.assertIn('set is_active=false', rollback)
        self.assertIn("where config_key like 'v2:%'", rollback)
        self.assertIn('revoke all on function public.blox_purchase_v2', rollback)
        self.assertNotIn('drop table', rollback)
        self.assertNotIn('drop schema', rollback)
        self.assertNotIn('drop column', rollback)

    def test_feature_adapter_does_not_replace_existing_ui_handlers(self):
        for legacy in ('function vBuy()', 'function bpBuyConfirm()', 'function bpClaim(', 'function srSpin()'):
            self.assertIn(legacy, self.html)
        self.assertIn('data-a="bp:confirm"', self.html)
        self.assertIn('data-a="srg"', self.html)
        # The adapter is a separately linked dev artifact, not injected into the source backups.
        for name in ('workspace-original.html', 'published-main-original.html'):
            source = original_bytes(name).decode('utf-8')
            self.assertNotIn('persistence-v2.js', source)

    def test_html_parses_and_safety_guard_loads_before_game_scripts(self):
        TagParser().feed(self.html)
        self.assertLess(self.html.index('./dev-network-guard.js'), self.html.index('bloxSupabaseGoogleAuth'))
        self.assertIn('./local-config.js', self.html)
        self.assertIn('./persistence-v2.js', self.html)

    def test_root_original_html_matches_canonical_integration_plus_local_safety(self):
        source = original_bytes('published-main-original.html').decode('utf-8')
        spec = importlib.util.spec_from_file_location('original_patch_builder_root_candidate', ROOT / 'tools/build_original_patch.py')
        builder = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(builder)
        expected = builder.transform(source)
        expected, n = re.subn(r"var U='https://[a-z0-9]+\.supabase\.co',K='[^']+'",
            "var U=window.__BLOXFIRE_LOCAL_SUPABASE_URL||'http://127.0.0.1:54321',K=window.__BLOXFIRE_LOCAL_ANON_KEY||'LOCAL_ANON_KEY_NOT_CONFIGURED'", expected, count=1)
        self.assertEqual(n, 1)
        expected = expected.replace('window.__BLOX_SUPABASE__=c;', 'window.__BLOX_SUPABASE_LOCAL__=c;window.__BLOX_SUPABASE__=c;', 1)
        head = re.search(r'<head(?:\s[^>]*)?>', expected, re.I)
        self.assertIsNotNone(head)
        expected = expected[:head.end()] + '\n<script src="./local-config.js"></script>\n<script src="./dev/dev-network-guard.js"></script>\n' + expected[head.end():]
        self.assertEqual(self.original_candidate, expected, 'root candidate must be the exact original + reviewed V2/local-safety transforms')

    def test_root_candidate_uses_only_local_supabase_and_keeps_existing_ui(self):
        self.assertNotRegex(self.original_candidate, r"(?i)https://[a-z0-9-]+\.supabase\.co")
        self.assertNotRegex(self.original_candidate, r"var U='https://[^']+\.supabase\.co',K='sb_publishable_[^']+'")
        self.assertIn('window.__BLOXFIRE_LOCAL_SUPABASE_URL', self.original_candidate)
        self.assertIn('window.__BLOXFIRE_LOCAL_ANON_KEY', self.original_candidate)
        self.assertIn('window.__BLOX_SUPABASE_LOCAL__=c;window.__BLOX_SUPABASE__=c;', self.original_candidate)
        self.assertLess(self.original_candidate.index('./local-config.js'), self.original_candidate.index('./dev/dev-network-guard.js'))
        self.assertLess(self.original_candidate.index('./dev/dev-network-guard.js'), self.original_candidate.index('bloxOnlineRuntime'))
        self.assertIn('blox_purchase_v2', self.original_candidate)
        self.assertIn('blox_redeem_code_v2', self.original_candidate)
        self.assertIn('blox_claim_pass_reward_v2', self.original_candidate)
        self.assertIn('blox_spin_roulette_v2', self.original_candidate)
        self.assertIn('blox_save_my_equipment_v2', self.original_candidate)
        finish = self.original_candidate[self.original_candidate.index('async function finish(s)'):self.original_candidate.index('function explain(e)')]
        self.assertIn('profileResult.ok!==true', finish)
        self.assertIn('stateResult.ok!==true', finish)
        self.assertLess(finish.index('stateResult.ok!==true'), finish.index('window.__gateOpen'))
        self.assertIn('blox_my_operation_history_v2', self.original_candidate)
        self.assertIn("window.__BLOXFIRE_LOCAL_SUPABASE_URL = 'http://127.0.0.1:54321'", self.root_local_config)
        self.assertIn("window.__BLOXFIRE_LOCAL_ANON_KEY = ''", self.root_local_config)
        self.assertNotIn('.supabase.co', self.root_local_config)


if __name__ == '__main__':
    unittest.main(verbosity=2)
