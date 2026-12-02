"""Safety checks for the root HTML local-V2 candidate; independent of source artifacts."""
from pathlib import Path
import re
import unittest
from html.parser import HTMLParser

ROOT = Path(__file__).resolve().parents[1]

class RootSafetyParser(HTMLParser):
    pass

class RootCandidateSafetyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.html = (ROOT / 'index.html').read_text(encoding='utf-8')
        cls.config = (ROOT / 'local-config.js').read_text(encoding='utf-8')
        cls.guard = (ROOT / 'local-network-guard.js').read_text(encoding='utf-8')
        cls.sql = (ROOT / 'supabase/migrations/20261202075100_minimal_authoritative_ops.sql').read_text(encoding='utf-8')
        cls.e2e = (ROOT / 'supabase/tests/web_first_playable.mjs').read_text(encoding='utf-8')
        cls.local_auth = (ROOT / 'supabase/tests/fixtures/local-test-auth.js').read_text(encoding='utf-8')

    def test_root_html_parses_and_local_network_guard_precedes_game_runtime(self):
        parser = RootSafetyParser(); parser.feed(self.html); parser.close()
        self.assertLess(self.html.index('./local-config.runtime.js'), self.html.index('./local-config.js'))
        self.assertLess(self.html.index('./local-config.js'), self.html.index('./local-network-guard.js'))
        self.assertLess(self.html.index('./local-network-guard.js'), self.html.index('bloxOnlineRuntime'))
        self.assertFalse((ROOT / 'dev/index.html').exists())
        self.assertIn('loopback-plus-explicit-private-lan-endpoints-and-static-cdn-get', self.guard)
        self.assertIn('function isPrivateIPv4(host)', self.guard)
        self.assertIn('BLOX FIRE local network guard blocked non-local request', self.guard)

    def test_no_hosted_backend_or_server_secret_in_root_config(self):
        self.assertNotRegex(self.html, r'(?i)https://[a-z0-9-]+\.supabase\.co')
        self.assertNotRegex(self.html, r"var U='https://[^']+\.supabase\.co',K='sb_publishable_[^']+'")
        self.assertNotIn('.supabase.co', self.config)
        self.assertNotRegex(self.config, r"(?i)(?:service[_-]?role|secret)[^\n]*=\s*['\"][^'\"]+['\"]")
        self.assertIn("'http://' + host + ':54321'", self.config)
        self.assertIn('w.location.origin', self.config)
        self.assertIn('Boolean(w.__BLOXFIRE_LOCAL_ANON_KEY)', self.config)
        self.assertIn('window.__BLOX_SUPABASE_LOCAL__=c;window.__BLOX_SUPABASE__=c;', self.html)

    def test_existing_game_ui_routes_to_authoritative_v2(self):
        for marker in ('function vBuy()', 'function bpBuyConfirm()', 'function bpClaim(', 'function srSpin()', 'data-a="bp:confirm"', 'data-a="srg"'):
            self.assertIn(marker, self.html)
        for rpc in ('blox_purchase_v2', 'blox_redeem_code_v2', 'blox_claim_pass_reward_v2', 'blox_spin_roulette_v2', 'blox_save_my_equipment_v2', 'blox_my_pass_state_v2'):
            self.assertIn(rpc, self.html)
        self.assertIn("paid_spins_disabled", self.sql)
        self.assertIn("function newRequestId()", self.html)
        self.assertIn("c.getRandomValues(b)", self.html)
        self.assertIn("PHONE_API_PORT = 54322", (ROOT / 'tools/start_phone_test.py').read_text(encoding='utf-8'))
        self.assertNotIn("supabase', 'db', 'reset", (ROOT / 'tools/start_phone_test.py').read_text(encoding='utf-8'))
        self.assertNotIn("supabase', 'link", (ROOT / 'tools/start_phone_test.py').read_text(encoding='utf-8'))
        self.assertNotIn("'paid_enabled',true", self.sql.lower())

    def test_login_fails_closed_and_e2e_tests_root_not_dev(self):
        finish = self.html[self.html.index('async function finish(s)'):self.html.index('function explain(e)')]
        self.assertIn('profileResult.ok!==true', finish)
        self.assertIn('stateResult.ok!==true', finish)
        self.assertLess(finish.index('stateResult.ok!==true'), finish.index('window.__gateOpen'))
        self.assertIn("page.goto('http://127.0.0.1:3000/'", self.e2e)
        self.assertIn("#bloxOnlineRuntime", self.e2e)
        self.assertIn('houve requisição a backend remoto', self.e2e)
        self.assertIn("'http://127.0.0.1:3000/supabase/tests/fixtures/local-test-auth.js'", self.e2e)
        self.assertIn("permits(w.__BLOXFIRE_LOCAL_SUPABASE_URL || 'http://127.0.0.1:54321', 'GET')", self.local_auth)

if __name__ == '__main__':
    unittest.main(verbosity=2)
