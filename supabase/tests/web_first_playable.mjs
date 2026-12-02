import { chromium } from 'playwright';
import pg from 'pg';
import assert from 'node:assert/strict';

const email = process.env.BLOXFIRE_E2E_EMAIL;
const password = process.env.BLOXFIRE_E2E_PASSWORD;
const dbUrl = process.env.BLOXFIRE_LOCAL_DB_URL;
const report = [];
const remoteBackendRequests = new Set();
function safeOrigin(raw) { try { return new URL(raw).origin; } catch (_) { return '[invalid-url]'; } }
function isRemoteBackend(raw) { try { const host = new URL(raw).hostname.toLowerCase(); return host.endsWith('.supabase.co') || host.endsWith('.firebaseio.com') || host.endsWith('.firebasedatabase.app') || host.endsWith('.firebaseapp.com'); } catch (_) { return false; } }
const browser = await chromium.launch({ headless: true, args: ['--no-sandbox'] });
const context = await browser.newContext({ viewport: { width: 412, height: 915 }, deviceScaleFactor: 1 });
let page = await context.newPage();
function observePage(target) {
  target.on('pageerror', error => report.push(`PAGE_ERROR ${error.message}`));
  target.on('console', message => { if (message.type() === 'error') report.push(`CONSOLE_ERROR ${message.text()}`); });
  target.on('request', request => { if (isRemoteBackend(request.url())) remoteBackendRequests.add(safeOrigin(request.url())); });
  target.on('response', response => {
    if (response.status() >= 400) report.push(`HTTP_${response.status()} ${safeOrigin(response.url())}`);
  });
  target.on('requestfailed', request => report.push(`REQUEST_FAILED ${safeOrigin(request.url())} ${request.failure()?.errorText || ''}`));
}
observePage(page);

async function waitForAccount(label) {
  try {
    await page.waitForFunction(() => {
      const p = window.__BLOX_PROFILE;
      const s = window.__BLOX_GAME_STATE;
      return window.__BLOX_ACCOUNT_READY === true && p && p.blox_id && s && s.account_uuid;
    }, null, { timeout: 60000 });
  } catch (error) {
    const panel = page.locator('#bloxLocalTestAuth');
    const text = await panel.locator('output').textContent().catch(() => 'output ausente');
    const visible = await panel.isVisible().catch(() => false);
    const fields = await panel.evaluate(el => ({ hidden: el.hidden, email: el.querySelector('input[type=email]')?.value || '', buttons: [...el.querySelectorAll('button')].map(b => ({ text: b.textContent, disabled: b.disabled })) })).catch(() => null);
    const errors = report.filter(x => /HTTP_|REQUEST_FAILED|CONSOLE_ERROR|PAGE_ERROR/.test(x)).slice(-12).join(' | ');
    throw new Error(`${label}: Auth/estado não ficou pronto (painel visível=${visible}; output=${text}; estado=${JSON.stringify(fields)}; rede=${errors}); ${error.message}`);
  }
}

async function login(action) {
  const panel = page.locator('#bloxLocalTestAuth');
  if (action === 'signin') {
    // The original game may auto-resume a guest session on boot and hide the
    // test helper after blox-auth-ready. Exercise Supabase's own password Auth
    // API directly so test correctness does not depend on overlay visibility.
    const result = await page.evaluate(async ({ email, password }) => {
      const c = window.__BLOX_SUPABASE_LOCAL__;
      if (!c || !c.auth) throw new Error('cliente Auth local ausente');
      const r = await c.auth.signInWithPassword({ email, password });
      if (r && r.error) throw r.error;
      return r && r.data && r.data.session && r.data.session.user && r.data.session.user.id;
    }, { email, password });
    assert(result, 'GoTrue não retornou uma sessão de login por senha');
    await waitForAccount(action);
    return;
  }
  await panel.locator('#bloxTestEmail').fill(email);
  await panel.locator('#bloxTestPassword').fill(password);
  // Trigger the helper button handler without bypassing the browser Auth client
  // or the local GoTrue API.
  await panel.locator(`button[data-test-auth="${action}"]`).evaluate(button => button.click());
  await waitForAccount(action);
}

async function rpc(name, args, slot) {
  const result = await page.evaluate(async ({ name, args, slot }) => {
    try {
      return { ok: true, data: await window.__bloxPersistenceV2.call(name, args, slot) };
    } catch (error) {
      return { ok: false, error: String(error && error.message || error) };
    }
  }, { name, args, slot });
  return result;
}

async function snapshot() {
  return page.evaluate(async () => {
    const state = window.__BLOX_GAME_STATE;
    const profile = window.__BLOX_PROFILE;
    const pass = await window.__BLOX_SUPABASE__.rpc('blox_my_pass_state_v2');
    const auth = await window.__BLOX_SUPABASE__.auth.getSession();
    return {
      uid: auth.data?.session?.user?.id || null,
      email: auth.data?.session?.user?.email || null,
      blox_id: profile?.blox_id || null,
      display_name: profile?.display_name || null,
      state_account_uuid: state?.account_uuid || null,
      bloxcoin: Number(state?.bloxcoin),
      bloxdima: Number(state?.bloxdima),
      inventory: Array.isArray(state?.inventory) ? [...state.inventory].map(Number).sort((a,b)=>a-b) : [],
      equipped: state?.equipped || {},
      pass: pass.data || null
    };
  });
}

try {
  const response = await page.goto('http://127.0.0.1:3000/', { waitUntil: 'domcontentloaded', timeout: 45000 });
  assert(response && response.ok(), `Web local respondeu ${response?.status()}`);
  assert.equal(await page.locator('#bloxOnlineRuntime').count(), 1, 'a raiz HTML original do jogo não carregou');
  await page.addScriptTag({ url: 'http://127.0.0.1:3000/supabase/tests/fixtures/local-test-auth.js' });
  assert.equal(await page.locator('#bloxLocalTestAuth').isVisible(), true, 'painel local de conta sintética precisa aparecer');
  assert.equal(await page.evaluate(() => Boolean(window.__BLOX_SUPABASE_LOCAL__ && window.__bloxPersistenceV2)), true, 'cliente Auth/RPC local não carregou');
  assert.equal(await page.evaluate(() => window.__BLOXFIRE_NETWORK_GUARD__?.permits('https://blocked-project.supabase.co/rest/v1/rpc', 'POST') === false), true, 'o guard precisa bloquear um endpoint Supabase hospedado');
  report.push('PASS Chromium abriu o index.html da raiz do jogo, usando exclusivamente Supabase Local');

  await login('signup');
  const first = await snapshot();
  assert(first.uid && first.blox_id && first.state_account_uuid === first.uid, 'signup não vinculou Auth, perfil, BLOX ID e estado ao mesmo UID');
  assert.equal(first.email, email);
  assert.equal(first.bloxcoin, 0);
  assert.equal(first.bloxdima, 0);
  report.push(`PASS GoTrue signup + RPC de perfil/estado; BLOX ID ${first.blox_id}; UID ${first.uid}`);

  // Verify the real email/password login path, not only the signup response.
  await page.evaluate(async () => { const r = await window.__BLOX_SUPABASE__.auth.signOut(); if (r.error) throw r.error; });
  await page.reload({ waitUntil: 'domcontentloaded' });
  await page.addScriptTag({ url: 'http://127.0.0.1:3000/supabase/tests/fixtures/local-test-auth.js' });
  await page.locator('#bloxLocalTestAuth').waitFor({ state: 'attached', timeout: 15000 });
  await login('signin');
  const signedIn = await snapshot();
  assert.equal(signedIn.uid, first.uid, 'login não recuperou a mesma identidade');
  report.push('PASS GoTrue password login recuperou a mesma identidade sintética');

  // Fund only this newly created test identity on the disposable local database.
  const client = new pg.Client({ connectionString: dbUrl, ssl: false });
  await client.connect();
  const wallet = await client.query(
    `update public.blox_game_state s set bloxcoin=1000,bloxdima=2000,updated_at=now()
     where s.account_uuid=$1 and exists (
       select 1 from auth.users u where u.id=s.account_uuid and u.email=$2 and u.is_anonymous=false
     )`, [signedIn.uid, email]
  );
  await client.end();
  assert.equal(wallet.rowCount, 1, 'fixture de saldo não foi limitado à conta sintética do teste');
  const refreshed = await page.evaluate(() => window.__bloxSyncGameState());
  assert.equal(refreshed.ok, true, `leitura de saldo sintético falhou: ${JSON.stringify(refreshed)}`);
  report.push('PASS fixture local restrita ao usuário e saldo retornado pelo RPC server-side');

  let result = await rpc('blox_purchase_v2', { p_product_key: 'item_1' }, 'e2e-shop-item-1');
  assert(result.ok && result.data?.ok, `compra item_1 falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_purchase_v2', { p_product_key: 'item_2' }, 'e2e-shop-item-2');
  assert(result.ok && result.data?.ok, `compra item_2 falhou: ${JSON.stringify(result)}`);
  const idempotency = await page.evaluate(async () => {
    const c=window.__BLOX_SUPABASE__;
    const args={p_product_key:'item_2',p_request_id:'61000000-0000-4000-8000-000000000001'};
    const a=await c.rpc('blox_purchase_v2',args); const b=await c.rpc('blox_purchase_v2',args);
    if(a.error) throw a.error; if(b.error) throw b.error;
    return {same:JSON.stringify(a.data)===JSON.stringify(b.data),first:a.data,again:b.data};
  });
  assert(idempotency.same, 'repetição da mesma operação cobrou/concedeu duas vezes');
  const afterShop = await snapshot();
  assert(afterShop.inventory.includes(1) && afterShop.inventory.includes(2), 'itens comprados não chegaram ao inventário do servidor');
  assert.equal(afterShop.bloxcoin, 1000, 'saldo BLOXCOIN mudou apesar de os itens serem cobrados em BLOXDIMA');
  assert.equal(afterShop.bloxdima, 1200, 'saldo BLOXDIMA não refletiu as duas compras no servidor');
  report.push('PASS compras atômicas, itens entregues e repetição do request_id idempotente');

  result = await rpc('blox_save_my_equipment_v2', { p_equipped: { '0': 1 } }, 'e2e-equip-item-1');
  assert(result.ok && result.data?.ok, `equipamento de item comprado falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_redeem_code_v2', { p_code: 'FIREBLOX100' }, 'e2e-code-fireblox100');
  assert(result.ok && result.data?.ok, `código V9 falhou: ${JSON.stringify(result)}`);
  report.push('PASS validação de posse/equipamento e resgate server-side de código V9');

  result = await rpc('blox_purchase_v2', { p_product_key: 'pass_premium' }, 'e2e-pass-premium');
  assert(result.ok && result.data?.ok, `Passe Premium falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_purchase_v2', { p_product_key: 'pass_levels_50' }, 'e2e-pass-levels-1');
  assert(result.ok && result.data?.ok, `primeiro lote de níveis falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_purchase_v2', { p_product_key: 'pass_levels_50' }, 'e2e-pass-levels-2');
  assert(result.ok && result.data?.ok, `segundo lote de níveis falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_claim_pass_reward_v2', { p_reward_key: 'p_100' }, 'e2e-sakura-p100');
  assert(result.ok && result.data?.ok, `claim da Sakura falhou: ${JSON.stringify(result)}`);
  result = await rpc('blox_save_my_equipment_v2', { p_equipped: { '2': 112, '4': 113, '5': 114 } }, 'e2e-equip-sakura');
  assert(result.ok && result.data?.ok, `equip Sakura falhou: ${JSON.stringify(result)}`);
  const passState = await page.evaluate(async () => {
    const r=await window.__BLOX_SUPABASE__.rpc('blox_my_pass_state_v2'); if(r.error) throw r.error; return r.data;
  });
  assert.equal(passState.paid, true);
  assert(Number(passState.xp) >= 10000, `XP server-side do Passe abaixo do nível 100: ${passState.xp}`);
  assert(passState.claimed?.includes('p_100'), 'claim Sakura não persistiu no estado do Passe');
  report.push(`PASS Passe Sakura Premium, 2 lotes de níveis, XP=${passState.xp}, claim p_100 e equipamento persistidos`);

  result = await rpc('blox_spin_roulette_v2', { p_roulette_key: 's' }, 'e2e-angelical-free-spin');
  assert(result.ok && result.data?.ok && result.data.free === true, `giro grátis Angelical falhou: ${JSON.stringify(result)}`);
  assert.equal(result.data.charged?.amount, 0);
  assert(['s101','s107','s108','s115','s116','d50','d20','d10'].includes(result.data.reward_key), `prêmio Angelical inesperado: ${result.data.reward_key}`);
  const paidAttempt = await rpc('blox_spin_roulette_v2', { p_roulette_key: 's' }, 'e2e-angelical-no-paid');
  assert.equal(paidAttempt.ok, false);
  assert.match(paidAttempt.error, /paid_spins_disabled/);
  report.push(`PASS giro grátis Angelical; servidor escolheu ${result.data.reward_key}; tentativa paga recusada sem débito`);

  const beforeReload = await snapshot();
  assert.equal(beforeReload.equipped['2'], 112);
  assert.equal(beforeReload.equipped['4'], 113);
  assert.equal(beforeReload.equipped['5'], 114);
  const history = await page.evaluate(async () => {
    const r=await window.__BLOX_SUPABASE__.rpc('blox_my_operation_history_v2',{p_limit:100}); if(r.error) throw r.error; return r.data;
  });
  assert(history.some(x=>x.kind==='roulette_spin' && x.result?.ok===true), 'recibo do giro não aparece no histórico da conta');
  assert(history.some(x=>x.kind==='pass_claim' && x.result?.ok===true), 'recibo do Passe não aparece no histórico da conta');
  report.push(`PASS histórico server-side retornou ${history.length} operações da própria conta`);

  await page.close();
  page = await context.newPage();
  observePage(page);
  const reopened = await page.goto('http://127.0.0.1:3000/', { waitUntil: 'domcontentloaded', timeout: 45000 });
  assert(reopened && reopened.ok(), `reabertura web respondeu ${reopened?.status()}`);
  await page.addScriptTag({ url: 'http://127.0.0.1:3000/supabase/tests/fixtures/local-test-auth.js' });
  await page.locator('#bloxLocalTestAuth').waitFor({ state: 'attached', timeout: 15000 });
  await login('signin');
  const afterReload = await snapshot();
  assert.equal(afterReload.uid, beforeReload.uid, 'reload perdeu a sessão Auth');
  assert.equal(afterReload.blox_id, beforeReload.blox_id, 'reload alterou o BLOX ID');
  assert.equal(afterReload.bloxcoin, beforeReload.bloxcoin, 'reload perdeu saldo de moedas');
  assert.equal(afterReload.bloxdima, beforeReload.bloxdima, 'reload perdeu saldo de diamantes');
  assert.deepEqual(afterReload.inventory, beforeReload.inventory, 'reload perdeu inventário');
  assert.deepEqual(afterReload.equipped, beforeReload.equipped, 'reload perdeu equipamento');
  assert.deepEqual(afterReload.pass, beforeReload.pass, 'reload perdeu o estado do Passe');
  report.push('PASS fechar a aba e abrir o jogo novamente recuperou sessão, perfil, saldos, inventário, equipamento e progresso do Passe');
  assert.deepEqual([...remoteBackendRequests], [], `houve requisição a backend remoto: ${[...remoteBackendRequests].join(', ')}`);
  report.push('PASS nenhum request HTTP foi enviado a Supabase/Firebase hospedado');

  await page.screenshot({ path: process.env.BLOXFIRE_SCREENSHOT, fullPage: false });
  console.log(report.join('\n'));
  console.log('E2E_RESULT ' + JSON.stringify({ email, blox_id: afterReload.blox_id, uid: afterReload.uid, bloxcoin: afterReload.bloxcoin, bloxdima: afterReload.bloxdima, inventory_items: afterReload.inventory.length, pass_xp: afterReload.pass.xp, angelical_prize: result.data.reward_key, reload: 'PASS' }));
  if (report.some(line => line.startsWith('PAGE_ERROR'))) throw new Error(report.filter(x=>x.startsWith('PAGE_ERROR')).join('\n'));
} catch (error) {
  console.error(report.join('\n'));
  console.error(error);
  process.exitCode = 1;
} finally {
  await browser.close();
}
