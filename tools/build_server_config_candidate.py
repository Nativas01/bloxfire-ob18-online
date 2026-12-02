#!/usr/bin/env python3
"""Build inactive, source-derived config rows for the published V9 game.
Never sends data to Supabase and never edits game HTML.
"""
from __future__ import annotations
import argparse, hashlib, json, re
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
EXPECTED='3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477'


def props(obj: str) -> dict:
    out={}
    patterns={
      'id':r'\bid\s*:\s*(\d+)', 'name':r"\bn\s*:\s*'([^']*)'", 'price':r'\bp\s*:\s*(\d+)',
      'rank':r'\br\s*:\s*(\d+)', 'slot':r'\bk\s*:\s*(\d+)', 'bundle':r'\bbundle\s*:\s*\[([^\]]*)\]',
      'cubeCost':r'\bcubeCost\s*:\s*(\d+)', 'exchange':r'\bexchange\s*:\s*(\d+)', 'nos':r'\bnos\s*:\s*1'
    }
    for k,p in patterns.items():
        m=re.search(p,obj)
        if m: out[k]= (True if k=='nos' else ([int(x.strip()) for x in m.group(1).split(',') if x.strip()] if k=='bundle' else (m.group(1) if k=='name' else int(m.group(1)))))
    return out


def catalog_items(src: str) -> dict[int,dict]:
    first=src.index('const CAT=')
    src.index('const ITEM=id=>',first)
    items={}
    # The six initial top-level categories are explicit; map the initial entries by their source array.
    initial_categories=[
      [(0,'Palhaço do Caos',0,3),(1,'Skin Vermelha',400,5),(2,'Skin Roxa',400,5),(3,'Skin Azul Neon',400,5),(4,'Skin Amarela',400,5),(99,'Skin Padrão',0,0)],
      [],[],[],[],[(98,'Calça do Traje',0,1,5),(101,'Calça Angelical Azul',0,3,5)],[]]
    for slot,rows in enumerate(initial_categories):
        for row in rows:
            it={'id':row[0],'name':row[1],'price':row[2],'rank':row[3],'catalog_slot':slot}
            if len(row)>4: it['equip_slot']=row[4]
            items[it['id']]=it
    for m in re.finditer(r'CAT\[(\d+)\]\.push\(([^;]+)\);',src,re.S):
        cat_slot=int(m.group(1))
        for obj in re.findall(r'\{([^{}]*)\}',m.group(2)):
            x=props(obj)
            if 'id' not in x: continue
            item={'id':x['id'],'catalog_slot':cat_slot}
            if 'name' in x: item['name']=x['name']
            if 'price' in x: item['price']=x['price']
            if 'rank' in x: item['rank']=x['rank']
            if 'slot' in x: item['equip_slot']=x['slot']
            for k in ('bundle','cubeCost','exchange','nos'):
                if k in x:item[k]=x[k]
            items[x['id']]=item
    return items


def reward_items(ids): return {'items':ids}
def currency_reward(currency,amount): return {'currencies':{currency:amount}}


def make(src: str) -> dict:
    digest=hashlib.sha256(src.encode()).hexdigest()
    if digest!=EXPECTED: raise SystemExit(f'Published source changed: {digest}; no config generated')
    if "BP_KEY='blox_pass_sakura_cb1_v9_reset'" not in src or "passReset:'2026-11-30'" not in src:
        raise SystemExit('Published Sakura reset key/date not found; refusing to infer season namespace')
    cats=catalog_items(src)
    products={}
    # Published shop prices (all priced as BLOXDIMA except the explicit cube exchange).
    for i in (1,2,3,4):
        products[f'item_{i}']={'price':{'currency':'BLOXDIMA','amount':400},'reward':reward_items([i]),'duplicate_policy':'reject_if_owned'}
    products['item_117']={'price':{'currency':'BLOXDIMA','amount':600},'reward':reward_items([117]),'duplicate_policy':'reject_if_owned'}
    products['bundle_129']={'price':{'currency':'BLOXDIMA','amount':100},'reward':reward_items([130,131]),'duplicate_policy':'grant_missing'}
    products['bundle_123']={'price':{'currency':'MAGICCUBE','amount':1},'reward':reward_items([124,125,126,127]),'duplicate_policy':'grant_missing'}
    products['exchange_magic_cube']={'price':{'currency':'CUBEFRAG','amount':100},'reward':currency_reward('MAGICCUBE',1),'duplicate_policy':'grant_missing'}
    products['emote_flag']={'price':{'currency':'BLOXDIMA','amount':2000},'reward':{'emotes':['flag']},'duplicate_policy':'reject_if_owned'}
    products['emote_dab']={'price':{'currency':'BLOXDIMA','amount':600},'reward':{'emotes':['dab']},'duplicate_policy':'reject_if_owned'}
    # The displayed 250-DIMA premium unlock and 400-DIMA/5000-XP skip are lifted from the published UI.
    # Insert the confirmed current pass season_id before activation; that ID is not present in the source.
    products['pass_premium']={'price':{'currency':'BLOXDIMA','amount':250},'reward':{'pass':{'paid':True}},'duplicate_policy':'grant_missing'}
    products['pass_levels_50']={'price':{'currency':'BLOXDIMA','amount':400},'reward':{'pass':{'xp_add':5000}},'duplicate_policy':'grant_missing'}
    # V9 pass: 100 free fragments and 99 ten-diamond premium rewards, then Sakura set at tier 100.
    pass_rewards=[]
    for n in range(1,101):
        pass_rewards.append({'key':f'f_{n}','level':n,'required_xp':n*100,'track':'free','reward':currency_reward('CUBEFRAG',1)})
        paid=reward_items([112,113,114]) if n==100 else currency_reward('BLOXDIMA',10)
        pass_rewards.append({'key':f'p_{n}','level':n,'required_xp':n*100,'track':'premium','reward':paid,'duplicate_policy':'grant_missing'})
    # Published weights are percentages; all pools total 100.
    one_piece_comp={'currencies':{'BLOXDIMA':20}}
    def spin(key, rewards, free=False):
        row={'cost_currency':'BLOXDIMA','cost_amount':50,'rewards':rewards}
        if free: row['free_once']=True
        return row
    s_pool=[
      *[{'key':f's{i}','weight':11,'reward':reward_items([i]),'duplicate_reward':one_piece_comp} for i in (101,107,108,115,116)],
      *[{'key':f'd{amt}','weight':w,'reward':currency_reward('BLOXDIMA',amt)} for amt,w in ((50,3),(20,15),(10,27))]
    ]
    d_pool=[
      *[{'key':f'x{amt}','weight':w,'reward':currency_reward('BLOXDIMA',amt)} for amt,w in ((100,4),(50,12),(20,27),(10,30),(5,23))],
      *[{'key':f'e_{em}','weight':2,'reward':{'emotes':[em]},'duplicate_reward':one_piece_comp} for em in ('shootdance','dangerous')]
    ]
    clown_pool=[
      *[{'key':f'c{i}','weight':10,'reward':reward_items([i]),'duplicate_reward':one_piece_comp} for i in (0,21,22,23,24)],
      {'key':'c117','weight':8,'reward':reward_items([117]),'duplicate_reward':one_piece_comp},
      {'key':'c5','weight':42,'reward':currency_reward('BLOXDIMA',5)}
    ]
    saitama_pool=[
      {'key':'saitama','weight':7,'reward':reward_items([118,119,120]),'duplicate_reward':one_piece_comp},
      {'key':'saitama121','weight':7,'reward':reward_items([121]),'duplicate_reward':one_piece_comp},
      *[{'key':f'p{amt}','weight':w,'reward':currency_reward('BLOXDIMA',amt)} for amt,w in ((50,12),(20,23),(10,29),(5,22))]
    ]
    assert all(sum(x['weight'] for x in pool)==100 for pool in (s_pool,d_pool,clown_pool,saitama_pool))
    slots={}
    for iid,it in cats.items():
        if iid==122 or it.get('catalog_slot')==6: continue  # magic cube is an exchange token, not an equip slot.
        slot=it.get('equip_slot',it.get('catalog_slot'))
        if slot in range(0,7): slots[str(iid)]=str(slot)
    promo_codes={
      'FIREBLOX100':currency_reward('BLOXDIMA',100),
      'FIREBLOXCOIN100':currency_reward('BLOXCOIN',100),
      'FIREBLOXDIMA100':currency_reward('BLOXDIMA',100),
      'FIREBLOXDIMA101':currency_reward('BLOXDIMA',100),
      'FIREBLOXMULTI11000DIMA5000COIN':{'currencies':{'BLOXDIMA':11000,'BLOXCOIN':5000}},
      'FIREBLOX20DIMAINDIV':currency_reward('BLOXDIMA',20),
    }
    # All V2-owned rows are namespaced so they cannot collide with or be disabled alongside
    # pre-existing project config. RPCs read only this namespace.
    rows={
      'v2:shop':{'products':products},
      'v2:pass':{'season_key':'2026-11-30','rewards':pass_rewards},
      'v2:roulette:s':spin('s',s_pool,True),
      'v2:roulette:d':spin('d',d_pool,True),
      'v2:roulette:c':spin('c',clown_pool),
      'v2:roulette:p':spin('p',saitama_pool),
      'v2:equipment':{'item_slots':slots},
    }
    # Paid spins require separate reviewed server config. Candidate roulette rows intentionally omit paid_enabled.
    # The six inline promo codes are source facts; dynamic Firebase single-use codes are intentionally not guessed.
    for code,reward in promo_codes.items(): rows['v2:code:'+code.lower()]={'reward':reward,'uses':0}
    return {
      'status':'CANDIDATE_ONLY_NOT_UPSERTABLE_WITHOUT_REVIEW',
      'source':{'commit':'b35994ea87a2097f1118fbc10f4dcedbc008f7f0','html_sha256':digest},
      'derived':{'published_item_catalog':cats,'published_shop_emote_prices':{'flag':2000,'dab':600},'rank_rules':{
        'season_id':3,'win_points':40,'loss_points':-20,'floor_at_current_rank':True,'win_bloxcoin':30,'pass_xp_per_completed_match':150,
        'promotion_diamonds':[100,100,100,100,150,150,150,200,200,200,250,250,250,300,300,350,350,500],
        'rank_thresholds':[0,100,200,300,400,525,650,775,900,1050,1200,1350,1500,1680,1860,2040,2220,2400,5000],
        'master_item_id':109,'challenger_emote_id':'slam'},
        'code_source':'six static public client codes only; dynamic codes currently reside in Firebase and are not enumerated here.',
        'roulette_bonus':'Firebase bonus chance multiplier is not represented by the V2 RPC; must remain disabled online until migrated server-side.'},
      'server_configs':{k:{'config':v,'is_active':False,'version':1} for k,v in rows.items()},
      'activation_blockers':[
        'pass season_key 2026-11-30 is derived directly from BP_KEY=blox_pass_sakura_cb1_v9_reset and passReset in published source; requires approval that this reset-key string is the server season namespace.',
        'Dynamic Firebase codes are not included; transfer/authorization list is needed before replacing that code source.',
        'Match results have no trusted server authority in the static game/peer-broadcast flow; cannot safely credit wins, rank points, rank promotion rewards or Pass XP from browser claims.',
        'Roulette bonus chance currently comes from Firebase and must be migrated/disabled online so displayed odds match server odds.'
      ]
    }


def main():
    ap=argparse.ArgumentParser();ap.add_argument('--source',type=Path,default=ROOT/'sources/published-main-original.html');ap.add_argument('--out',type=Path,default=ROOT/'supabase/config/published_v9_inactive_candidate.json');ap.add_argument('--sql-out',type=Path,default=ROOT/'supabase/config/seed_source_derived_candidate.sql');a=ap.parse_args()
    obj=make(a.source.read_text(encoding='utf-8'));a.out.parent.mkdir(parents=True,exist_ok=True);a.out.write_text(json.dumps(obj,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    sql=['-- CANDIDATE ONLY. Not applied. All rows are inserted inactive; existing config rows are never overwritten.',f"-- Source: commit {obj['source']['commit']}; HTML SHA-256 {obj['source']['html_sha256']}",'begin;','insert into public.blox_game_config(config_key,config,version,is_active) values']
    rows=[]
    for key,row in obj['server_configs'].items():
        config=json.dumps(row['config'],ensure_ascii=False,separators=(',',':')).replace("'","''")
        rows.append(f"  ('{key}', '{config}'::jsonb, {row['version']}, false)")
    sql.append(',\n'.join(rows))
    sql.append('on conflict(config_key) do nothing;')
    sql.append('commit;')
    a.sql_out.parent.mkdir(parents=True,exist_ok=True);a.sql_out.write_text('\n'.join(sql)+'\n',encoding='utf-8')
    print(f"Wrote inactive candidate config: {a.out}; seed SQL: {a.sql_out}; items={len(obj['derived']['published_item_catalog'])}, shop_products={len(obj['server_configs']['v2:shop']['config']['products'])}, pass_rewards={len(obj['server_configs']['v2:pass']['config']['rewards'])}, code_rows={sum(k.startswith('v2:code:') for k in obj['server_configs'])}")

if __name__=='__main__': main()
