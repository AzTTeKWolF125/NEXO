/* Simulator-only bridge adapter. This file is never copied into TV packages. */
(function (root) {
  'use strict';
  function createSimulatorSourceResolver(config, options) {
    options = options || {};
    var base = String(config && config.baseUrl || '').replace(/\/+$/, '');
    var token = String(config && config.token || '');
    var match = /^http:\/\/127\.0\.0\.1:([0-9]{1,5})$/.exec(base);
    if (!match || Number(match[1]) < 1 || Number(match[1]) > 65535 || !/^[A-Za-z0-9_-]{32,256}$/.test(token)) { throw new Error('SIMULATOR_CONFIG'); }
    var makeXHR = options.makeXHR || function () { return new root.XMLHttpRequest(); };
    var schedule = options.setTimeout || root.setTimeout, unschedule = options.clearTimeout || root.clearTimeout;
    var timeoutMs = Math.max(1000, Math.min(30000, Number(options.timeoutMs) || 25000));
    function bridgeError() { var error = new Error('El puente local del simulador no pudo preparar el contenido.'); error.code = 'SIMULATOR_BRIDGE'; return error; }
    function remove(id) {
      var xhr, timer; try { xhr = makeXHR(); } catch (ignoreXHR) { return; }
      function finish() { unschedule(timer); xhr.onreadystatechange = null; xhr.onerror = null; xhr.ontimeout = null; }
      xhr.onreadystatechange = function () { if (xhr.readyState === 4) { finish(); } };
      xhr.onerror = finish; xhr.ontimeout = finish;
      timer = schedule(function () { finish(); try { xhr.abort(); } catch (ignoreAbort) {} }, 5000);
      try { xhr.open('DELETE', base + '/session/' + encodeURIComponent(id), true); xhr.setRequestHeader('Authorization', 'Bearer ' + token); xhr.timeout = 5000; xhr.send(); }
      catch (ignoreDelete) { finish(); }
    }
    return function (source, callback) {
      var xhr, timer, cancelled = false, delivered = false, failed = false, sessionId = '', released = false;
      function release() { if (sessionId && !released) { released = true; remove(sessionId); } }
      function fail() {
        if (cancelled || delivered || failed) { return; } failed = true; unschedule(timer);
        try { xhr.abort(); } catch (ignoreAbort) {} callback(bridgeError());
      }
      function response() {
        if (xhr.readyState !== 4 || delivered) { return; }
        var result;
        if (xhr.status >= 200 && xhr.status < 300 && xhr.responseText.length <= 4096) {
          try { result = JSON.parse(xhr.responseText); } catch (ignoreJson) {}
        }
        if (result && /^[A-Za-z0-9_-]{1,128}$/.test(String(result.id || ''))) { sessionId = String(result.id); }
        if (cancelled || failed) { release(); return; }
        if (!sessionId || !result || typeof result.url !== 'string' || result.url.indexOf(base + '/media/') !== 0 || !/^\/media\/[A-Za-z0-9_-]+\/index\.m3u8$/.test(result.url.slice(base.length))) { release(); fail(); return; }
        unschedule(timer); delivered = true;
        callback(null, { url: result.url, release: release });
      }
      if (!source || !/^https?:\/\//i.test(String(source.url || ''))) {
        schedule(function () { if (!cancelled) { failed = true; callback(bridgeError()); } }, 0);
        return { cancel: function () { cancelled = true; } };
      }
      try { xhr = makeXHR(); } catch (ignoreXHR) { schedule(fail, 0); return { cancel: function () { cancelled = true; } }; }
      xhr.onreadystatechange = response; xhr.onerror = fail; xhr.ontimeout = fail;
      timer = schedule(fail, timeoutMs);
      try {
        xhr.open('POST', base + '/session', true); xhr.timeout = timeoutMs;
        xhr.setRequestHeader('Authorization', 'Bearer ' + token); xhr.setRequestHeader('Content-Type', 'application/json');
        xhr.send(JSON.stringify({ url: source.url }));
      } catch (ignorePost) { fail(); }
      return { cancel: function () {
        if (cancelled) { return; } cancelled = true; unschedule(timer); release();
        /* The bridge owns startup cancellation on an aborted POST. A late
           successful reply is also deleted by response(), never delivered. */
        if (!delivered) { try { xhr.abort(); } catch (ignoreAbort) {} }
      } };
    };
  }
  if (typeof module !== 'undefined' && module.exports) { module.exports = { createSimulatorSourceResolver: createSimulatorSourceResolver }; }
  var config = root.__NexoSimulatorBridge;
  if (config) {
    var C = root.Nexo = root.Nexo || {};
    C.simulatorSourceResolver = createSimulatorSourceResolver(config);
    try { delete root.__NexoSimulatorBridge; } catch (ignoreConfig) { root.__NexoSimulatorBridge = null; }
  }
}(this));
