/* BLOX FIRE V9 — local-only persistence RPC adapter.
 * Deliberately not wired into UI handlers yet. Safe default: disabled.
 * Calls are allowed only through a local Supabase client on loopback.
 */
(function (global) {
  'use strict';

  var RPC = Object.freeze({
    state: 'blox_my_game_state',
    purchase: 'blox_purchase_v2',
    passClaim: 'blox_claim_pass_reward_v2',
    roulette: 'blox_spin_roulette_v2',
    equipment: 'blox_save_my_equipment_v2'
  });
  var UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

  // The dev copy must opt in explicitly. Production URL/key are never consulted.
  if (typeof global.__BLOXFIRE_PERSISTENCE_V2_ENABLED !== 'boolean') global.__BLOXFIRE_PERSISTENCE_V2_ENABLED = false;

  function fail(status, requestId, error) {
    return { ok: false, status: status, request_id: requestId || null,
      error: error ? String(error.message || error) : null };
  }

  function localClient() {
    var c = global.__BLOX_SUPABASE_LOCAL__;
    if (!c || !c.auth || typeof c.auth.getUser !== 'function' || typeof c.rpc !== 'function') return null;
    var raw = c.supabaseUrl || (c.rest && c.rest.url);
    if (typeof raw !== 'string') return null;
    try {
      var u = new URL(raw, global.location.href);
      if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
      if (!['localhost', '127.0.0.1', '[::1]', '::1'].includes(u.hostname)) return null;
      return c;
    } catch (_) { return null; }
  }

  function newRequestId() {
    if (!global.crypto || typeof global.crypto.randomUUID !== 'function') {
      throw new Error('crypto.randomUUID indisponível; operação bloqueada');
    }
    return global.crypto.randomUUID();
  }

  async function identity(c) {
    var response = await c.auth.getUser();
    if (response && response.error) throw response.error;
    var user = response && response.data && response.data.user;
    if (!user || !user.id) throw new Error('sessão local autenticada necessária');
    if (user.is_anonymous) throw new Error('conta convidada não pode executar operações persistentes');
    return String(user.id);
  }

  async function execute(name, args, requestId, refreshAfter) {
    requestId = requestId || newRequestId();
    if (!UUID_RE.test(requestId)) return fail('invalid_request_id', requestId);
    if (global.__BLOXFIRE_PERSISTENCE_V2_ENABLED !== true) return fail('disabled', requestId);
    var c = localClient();
    if (!c) return fail('local_client_required', requestId);
    try {
      var uid = await identity(c);
      var result = await c.rpc(name, args(requestId));
      if (result && result.error) throw result.error;
      var value = result ? result.data : null;
      if (refreshAfter) {
        var stateResult = await c.rpc(RPC.state);
        if (stateResult && stateResult.error) throw stateResult.error;
        var state = Array.isArray(stateResult.data) ? stateResult.data[0] : stateResult.data;
        if (!state || String(state.account_uuid) !== uid) throw new Error('estado local não corresponde à sessão');
        global.__BLOX_DEV_GAME_STATE = state;
        global.dispatchEvent(new CustomEvent('blox-persistence-state', { detail: { state: state } }));
      }
      return { ok: true, request_id: requestId, data: value };
    } catch (error) {
      // Keep request_id in the response so callers can retry the exact same intent.
      return fail('server_or_network_error', requestId, error);
    }
  }

  var api = Object.freeze({
    version: 'v2-local-scaffold',
    enabled: function () { return global.__BLOXFIRE_PERSISTENCE_V2_ENABLED === true; },
    state: async function () {
      if (global.__BLOXFIRE_PERSISTENCE_V2_ENABLED !== true) return fail('disabled');
      var c = localClient();
      if (!c) return fail('local_client_required');
      try {
        var uid = await identity(c);
        var r = await c.rpc(RPC.state);
        if (r && r.error) throw r.error;
        var state = Array.isArray(r.data) ? r.data[0] : r.data;
        if (!state || String(state.account_uuid) !== uid) throw new Error('estado local não corresponde à sessão');
        global.__BLOX_DEV_GAME_STATE = state;
        return { ok: true, data: state };
      } catch (error) { return fail('server_or_network_error', null, error); }
    },
    purchase: function (productKey, requestId) {
      if (typeof productKey !== 'string' || !/^[a-z0-9][a-z0-9_.-]{0,63}$/.test(productKey)) return fail('invalid_product_key', requestId);
      return execute(RPC.purchase, function (id) { return { p_product_key: productKey, p_request_id: id }; }, requestId, true);
    },
    claimPassReward: function (rewardKey, requestId) {
      if (typeof rewardKey !== 'string' || !/^[a-zA-Z0-9_.:-]{1,100}$/.test(rewardKey)) return fail('invalid_reward_key', requestId);
      return execute(RPC.passClaim, function (id) { return { p_reward_key: rewardKey, p_request_id: id }; }, requestId, true);
    },
    spinRoulette: function (rouletteKey, requestId) {
      if (typeof rouletteKey !== 'string' || !/^[a-z0-9][a-z0-9_.-]{0,63}$/.test(rouletteKey)) return fail('invalid_roulette_key', requestId);
      return execute(RPC.roulette, function (id) { return { p_roulette_key: rouletteKey, p_request_id: id }; }, requestId, true);
    },
    history: async function (limit) {
      if (global.__BLOXFIRE_PERSISTENCE_V2_ENABLED !== true) return fail('disabled');
      var c = localClient();
      if (!c) return fail('local_client_required');
      try {
        await identity(c);
        var r = await c.rpc('blox_my_operation_history_v2', { p_limit: Math.max(1, Math.min(100, Number(limit) || 50)) });
        if (r && r.error) throw r.error;
        return { ok: true, data: Array.isArray(r.data) ? r.data : [] };
      } catch (error) { return fail('server_or_network_error', null, error); }
    },
    saveEquipment: function (equipped, requestId) {
      if (!equipped || typeof equipped !== 'object' || Array.isArray(equipped)) return fail('invalid_equipment', requestId);
      return execute(RPC.equipment, function (id) { return { p_equipped: equipped, p_request_id: id }; }, requestId, true);
    }
  });

  global.BLOXFIRE_PERSISTENCE_V2_DEV = api;
})(window);
