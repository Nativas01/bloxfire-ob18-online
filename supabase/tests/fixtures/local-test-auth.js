/* Local-only synthetic email/password sign-in helper for isolated automated tests.
 * It is injected only by the isolated automated test runner; never included in the original game HTML.
 * No password is stored or logged. The panel disappears after the server gate succeeds.
 */
(function (w, d) {
  'use strict';
  var c = w.__BLOX_SUPABASE_LOCAL__;
  if (!c || !c.auth || !w.__BLOXFIRE_NETWORK_GUARD__ ||
      !w.__BLOXFIRE_NETWORK_GUARD__.permits(w.__BLOXFIRE_LOCAL_SUPABASE_URL || 'http://127.0.0.1:54321', 'GET')) return;

  var style = d.createElement('style');
  style.textContent = '#bloxLocalTestAuth{position:fixed;z-index:2147483647;isolation:isolate;pointer-events:auto;left:12px;bottom:12px;width:min(340px,calc(100vw - 24px));box-sizing:border-box;padding:12px;background:rgba(12,12,20,.96);border:1px solid #7e57c2;color:#fff;font:14px system-ui,sans-serif;box-shadow:0 4px 20px #0009}#bloxLocalTestAuth[hidden]{display:none}#bloxLocalTestAuth strong{display:block;color:#d4b6ff;margin-bottom:8px}#bloxLocalTestAuth input{display:block;width:100%;box-sizing:border-box;margin:6px 0;padding:9px;border:1px solid #777;background:#181821;color:#fff;font:14px system-ui,sans-serif}#bloxLocalTestAuth button{margin:6px 6px 0 0;padding:8px 10px;border:1px solid #9c7bd4;background:#33264a;color:#fff;font-weight:700}#bloxLocalTestAuth output{display:block;min-height:18px;margin-top:6px;color:#ffd36a;font-size:12px}';
  d.head.appendChild(style);
  var panel = d.createElement('section');
  panel.id = 'bloxLocalTestAuth';
  panel.setAttribute('aria-label', 'Acesso local de teste');
  panel.innerHTML = '<strong>CONTA SINTÉTICA · SUPABASE LOCAL</strong>' +
    '<input id="bloxTestEmail" type="email" autocomplete="email" placeholder="E-mail sintético" aria-label="E-mail sintético">' +
    '<input id="bloxTestPassword" type="password" autocomplete="current-password" minlength="8" placeholder="Senha (mínimo 8 caracteres)" aria-label="Senha">' +
    '<button type="button" data-test-auth="signup">CRIAR CONTA</button>' +
    '<button type="button" data-test-auth="signin">ENTRAR</button>' +
    '<output role="status" aria-live="polite"></output>';
  d.body.appendChild(panel);
  var email = panel.querySelector('#bloxTestEmail');
  var password = panel.querySelector('#bloxTestPassword');
  var output = panel.querySelector('output');
  async function auth(action) {
    var e = String(email.value || '').trim().toLowerCase();
    var p = String(password.value || '');
    if (!e || p.length < 8) { output.textContent = 'Informe e-mail sintético e senha de pelo menos 8 caracteres.'; return; }
    panel.querySelectorAll('button').forEach(function (b) { b.disabled = true; });
    output.textContent = action === 'signup' ? 'Criando conta local…' : 'Entrando na conta local…';
    try {
      var result = action === 'signup'
        ? await c.auth.signUp({ email: e, password: p, options: { data: { display_name: 'JOGADOR' } } })
        : await c.auth.signInWithPassword({ email: e, password: p });
      if (result && result.error) throw result.error;
      if (!result || !result.data || !result.data.session) {
        output.textContent = 'Conta criada; confirme o e-mail no Mailpit local e depois entre.';
      } else {
        output.textContent = 'Sessão local recebida; carregando perfil e saldos…';
        password.value = '';
      }
    } catch (err) {
      output.textContent = String(err && err.message || err || 'Falha no Auth local');
    } finally {
      panel.querySelectorAll('button').forEach(function (b) { b.disabled = false; });
    }
  }
  panel.addEventListener('click', function (event) {
    var button = event.target.closest && event.target.closest('[data-test-auth]');
    if (button) auth(button.getAttribute('data-test-auth'));
  });
  w.__BLOXFIRE_LOCAL_TEST_AUTH__ = Object.freeze({ create: function () { return auth('signup'); }, signIn: function () { return auth('signin'); } });
  w.addEventListener('blox-auth-ready', function (event) {
    if (event && event.detail && event.detail.user) { panel.hidden = true; password.value = ''; }
  });
})(window, document);
