"""Source-derived candidate configuration checks. No database connection or writes."""
from pathlib import Path
import hashlib
import gzip
import json
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]

class PublishedConfigCandidateTests(unittest.TestCase):
    def setUp(self):
        self.source_bytes=(ROOT/'sources/published-main-original.html').read_bytes() if (ROOT/'sources/published-main-original.html').exists() else gzip.decompress((ROOT/'backups/published-main-original.html.gz').read_bytes())
        self.data=json.loads((ROOT/'supabase/config/published_v9_inactive_candidate.json').read_text(encoding='utf-8'))
        self.configs=self.data['server_configs']

    def test_source_hash_is_pinned_and_everything_is_inactive(self):
        digest=hashlib.sha256(self.source_bytes).hexdigest()
        self.assertEqual(digest,self.data['source']['html_sha256'])
        self.assertTrue(all(row['is_active'] is False for row in self.configs.values()))
        self.assertEqual(self.configs['v2:pass']['config']['season_key'],'2026-11-30')
        self.assertTrue(any('derived directly' in x for x in self.data['activation_blockers']))

    def test_known_shop_prices_rewards_and_emotes_match_published_source(self):
        p=self.configs['v2:shop']['config']['products']
        self.assertEqual({k:v['price'] for k,v in p.items() if k in ('item_1','item_2','item_3','item_4','item_117','bundle_129','bundle_123','exchange_magic_cube','emote_flag','emote_dab')}, {
          'item_1':{'currency':'BLOXDIMA','amount':400},'item_2':{'currency':'BLOXDIMA','amount':400},'item_3':{'currency':'BLOXDIMA','amount':400},'item_4':{'currency':'BLOXDIMA','amount':400},
          'item_117':{'currency':'BLOXDIMA','amount':600},'bundle_129':{'currency':'BLOXDIMA','amount':100},'bundle_123':{'currency':'MAGICCUBE','amount':1},
          'exchange_magic_cube':{'currency':'CUBEFRAG','amount':100},'emote_flag':{'currency':'BLOXDIMA','amount':2000},'emote_dab':{'currency':'BLOXDIMA','amount':600}})
        self.assertEqual(p['bundle_129']['reward'],{'items':[130,131]})
        self.assertEqual(p['bundle_123']['reward'],{'items':[124,125,126,127]})

    def test_pass_has_200_claim_keys_and_source_rewards(self):
        cfg=self.configs['v2:pass']['config'];r=cfg['rewards']
        self.assertEqual(len(r),200)
        self.assertEqual((r[0]['key'],r[0]['required_xp'],r[0]['reward']),('f_1',100,{'currencies':{'CUBEFRAG':1}}))
        self.assertEqual((r[-1]['key'],r[-1]['required_xp'],r[-1]['reward']),('p_100',10000,{'items':[112,113,114]}))
        self.assertEqual(r[1]['reward'],{'currencies':{'BLOXDIMA':10}})

    def test_roulette_costs_weights_free_spin_and_duplicates(self):
        for key in ('v2:roulette:s','v2:roulette:d','v2:roulette:c','v2:roulette:p'):
            cfg=self.configs[key]['config']
            self.assertEqual(cfg['cost_currency'],'BLOXDIMA')
            self.assertEqual(cfg['cost_amount'],50)
            self.assertEqual(sum(x['weight'] for x in cfg['rewards']),100)
        self.assertTrue(self.configs['v2:roulette:s']['config']['free_once'])
        self.assertTrue(self.configs['v2:roulette:d']['config']['free_once'])
        self.assertFalse(any(x['config'].get('paid_enabled') is True for k,x in self.configs.items() if k.startswith('v2:roulette:')))
        bundle=next(x for x in self.configs['v2:roulette:p']['config']['rewards'] if x['key']=='saitama')
        self.assertEqual(bundle['reward'],{'items':[118,119,120]})
        self.assertEqual(bundle['duplicate_reward'],{'currencies':{'BLOXDIMA':20}})

    def test_codes_are_source_mapped_but_not_activated_and_no_offline_test_code(self):
        codes={k:v['config']['reward'] for k,v in self.configs.items() if k.startswith('v2:code:')}
        self.assertEqual(len(codes),6)
        self.assertEqual(codes['v2:code:firebloxmulti11000dima5000coin'],{'currencies':{'BLOXDIMA':11000,'BLOXCOIN':5000}})
        self.assertNotIn('v2:code:fireblox2026',codes)
        self.assertIn('dynamic firebase codes are not included', ' '.join(self.data['activation_blockers']).lower())

    def test_inactive_seed_sql_is_idempotent_and_never_overwrites_existing_rows(self):
        sql=(ROOT/'supabase/config/seed_source_derived_candidate.sql').read_text(encoding='utf-8').lower()
        self.assertIn('false)',sql)
        self.assertIn('on conflict(config_key) do nothing',sql)
        self.assertNotIn('do update',sql)
        self.assertIn("'v2:roulette:s'",sql)
        self.assertIn("'v2:code:fireblox100'",sql)
        self.assertNotIn("'shop'",sql)

    def test_builder_outputs_only_inactive_candidate_files(self):
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)/'candidate.json';sql=Path(d)/'candidate.sql'
            source=Path(d)/'published-main-original.html';source.write_bytes(self.source_bytes)
            subprocess.run(['python3',str(ROOT/'tools/build_server_config_candidate.py'),'--source',str(source),'--out',str(out),'--sql-out',str(sql)],check=True,capture_output=True,text=True)
            self.assertEqual(json.loads(out.read_text())['server_configs'],self.configs)
            self.assertEqual(sql.read_text(),(ROOT/'supabase/config/seed_source_derived_candidate.sql').read_text())

if __name__=='__main__': unittest.main(verbosity=2)
