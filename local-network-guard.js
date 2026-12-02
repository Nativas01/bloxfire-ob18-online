/* Network fence for the original BLOX FIRE project.
 * Default: loopback only. Phone testing allows only the configured Supabase/app origins on private IPv4 LAN.
 * Never allow hosted Supabase/Firebase or any public remote service.
 */
(function (w) {
  'use strict';
  var assetHosts = new Set(['cdnjs.cloudflare.com', 'fonts.googleapis.com', 'fonts.gstatic.com']);
  var loopbacks = new Set(['localhost', '127.0.0.1', '[::1]', '::1']);

  function isPrivateIPv4(host) {
    var p = String(host || '').split('.');
    if (p.length !== 4 || p.some(function (x) { return !/^\d{1,3}$/.test(x) || +x > 255; })) return false;
    var a = +p[0], b = +p[1];
    return a === 10 || a === 192 && b === 168 || a === 172 && b >= 16 && b <= 31;
  }
  function configuredEndpoint(raw) {
    try {
      var u = new URL(raw);
      if (!['http:', 'https:'].includes(u.protocol) || u.username || u.password || u.pathname !== '/' || u.search || u.hash) return null;
      if (!loopbacks.has(u.hostname) && !isPrivateIPv4(u.hostname)) return null;
      return u;
    } catch (_) { return null; }
  }
  var api = configuredEndpoint(w.__BLOXFIRE_LOCAL_SUPABASE_URL || 'http://127.0.0.1:54321');
  var app = configuredEndpoint(w.__BLOXFIRE_LOCAL_ASSET_ORIGIN || 'http://127.0.0.1:3000');
  function matchesEndpoint(u, endpoint) {
    if (!endpoint || u.hostname !== endpoint.hostname || u.port !== endpoint.port) return false;
    return u.protocol === endpoint.protocol ||
      (endpoint.protocol === 'http:' && u.protocol === 'ws:') ||
      (endpoint.protocol === 'https:' && u.protocol === 'wss:');
  }
  function permitted(url, method) {
    try {
      var u = new URL(url, w.location.href);
      var m = String(method || 'GET').toUpperCase();
      if (loopbacks.has(u.hostname)) return true;
      if (matchesEndpoint(u, api)) return true;
      if (matchesEndpoint(u, app)) return m === 'GET' || m === 'HEAD';
      return (m === 'GET' || m === 'HEAD') && assetHosts.has(u.hostname);
    } catch (_) { return false; }
  }
  var originalFetch = w.fetch && w.fetch.bind(w);
  if (originalFetch) {
    w.fetch = function (input, init) {
      var url = typeof input === 'string' || input instanceof URL ? String(input) : input.url;
      var method = (init && init.method) || (input && input.method) || 'GET';
      if (!permitted(url, method)) return Promise.reject(new TypeError('BLOX FIRE local network guard blocked non-local request'));
      return originalFetch(input, init);
    };
  }
  var originalOpen = XMLHttpRequest.prototype.open;
  var originalSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__bloxDevBlocked = !permitted(url, method);
    if (this.__bloxDevBlocked) return;
    return originalOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function () {
    if (this.__bloxDevBlocked) throw new DOMException('BLOX FIRE local network guard blocked non-local request', 'NetworkError');
    return originalSend.apply(this, arguments);
  };
  var NativeWebSocket = w.WebSocket;
  if (NativeWebSocket) {
    w.WebSocket = function (url, protocols) {
      if (!permitted(url, 'GET')) throw new DOMException('BLOX FIRE local network guard blocked remote WebSocket', 'NetworkError');
      return protocols === undefined ? new NativeWebSocket(url) : new NativeWebSocket(url, protocols);
    };
    w.WebSocket.prototype = NativeWebSocket.prototype;
    w.WebSocket.CONNECTING = NativeWebSocket.CONNECTING;
    w.WebSocket.OPEN = NativeWebSocket.OPEN;
    w.WebSocket.CLOSING = NativeWebSocket.CLOSING;
    w.WebSocket.CLOSED = NativeWebSocket.CLOSED;
  }
  if (navigator.sendBeacon) {
    var originalBeacon = navigator.sendBeacon.bind(navigator);
    navigator.sendBeacon = function (url, data) {
      if (!permitted(url, 'POST')) return false;
      return originalBeacon(url, data);
    };
  }
  w.__BLOXFIRE_NETWORK_GUARD__ = Object.freeze({
    mode: 'loopback-plus-explicit-private-lan-endpoints-and-static-cdn-get',
    permits: function (url, method) { return permitted(url, method); }
  });
})(window);
