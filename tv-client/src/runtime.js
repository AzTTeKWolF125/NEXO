/* ES5 intentionally: packaged TV app engines, not the television browser app. */
(function (root) {
  'use strict';
  var C = root.Nexo = root.Nexo || {};
  var diagnostics = [];
  C.diagnostics = {
    record: function (event) {
      var safe = { atMs: Date.now(), type: event.type, sessionId: event.sessionId || 0, engine: event.engine || '', code: event.code || '' };
      if (typeof event.startupMs === 'number') { safe.startupMs = event.startupMs; safe.firstFrameMs = null; safe.playbackSignal = event.playbackSignal; }
      diagnostics.push(safe); if (diagnostics.length > 128) { diagnostics.shift(); }
    },
    snapshot: function () { return JSON.parse(JSON.stringify({ physicalTVTested: false, events: diagnostics })); }
  };
  function versionParts(version) {
    if (typeof version !== 'string' && typeof version !== 'number') { return null; }
    var match = /^(\d+)(?:\.(\d+))?(?:\.\d+)*$/.exec(String(version));
    return match && isFinite(Number(match[1])) && isFinite(Number(match[2] || 0)) ? match : null;
  }
  function reducedEffectsRequested() {
    if (typeof root.matchMedia !== 'function') { return false; }
    try {
      return root.matchMedia('(prefers-reduced-motion: reduce), (prefers-reduced-transparency: reduce)').matches === true;
    } catch (ignore) { return false; }
  }
  function classify(platform, version) {
    var parts = versionParts(version), major = parts ? Number(parts[1]) : 0, minor = parts ? Number(parts[2] || 0) : 0;
    var modern = (platform === 'webos' && major >= 5) || (platform === 'tizen' && (major > 5 || (major === 5 && minor >= 5)));
    var standardEffects = modern && !reducedEffectsRequested();
    // Graphics preferences do not change the catalog limits of the platform.
    return { platform: platform, version: version || 'unknown', tier: standardEffects ? 'standard' : 'legacy',
      animations: standardEffects, maxImages: standardEffects ? 18 : 12, maxRows: 3, columns: 6,
      cacheEntries: modern ? 3 : 2, maxResponseChars: modern ? 8000000 : 4000000,
      maxCatalogItems: modern ? 30000 : 12000, physicalTested: false };
  }
  function detect() {
    var ua = (root.navigator && root.navigator.userAgent || '').toLowerCase(), match, sdkVersion, platform = 'browser', version = '';
    if (/netcast/.test(ua)) { platform = 'netcast'; }
    else if (root.tizen || /tizen/.test(ua)) {
      platform = 'tizen'; match = /\btizen[\s\/]+(\d+(?:\.\d+)*)(?=[\s;)]|$)/.exec(ua); version = match ? match[1] : '';
      try {
        sdkVersion = root.tizen.systeminfo.getCapability('http://tizen.org/feature/platform.version');
        if (versionParts(sdkVersion)) { version = sdkVersion; }
      } catch (ignore) {}
    } else if (root.PalmSystem || /web[o0]s/.test(ua)) {
      platform = 'webos';
      /* UA "Web0S" without an OS version must stay conservative. */
      match = /\bweb[o0]s[\s\/]+(\d+(?:\.\d+)*)(?=[\s;)]|$)/.exec(ua); version = match ? match[1] : '';
    } else if (root.Common || /smart-tv|smarttv/.test(ua)) { platform = 'orsay'; }
    return classify(platform, version);
  }
  function refineLG(profile, callback) {
    if (profile.platform !== 'webos' || !root.PalmServiceBridge) { callback(profile); return; }
    var bridge, timer, done = false;
    function finish(next) { if (done) { return; } done = true; root.clearTimeout(timer); callback(next); }
    try {
      bridge = new root.PalmServiceBridge();
      bridge.onservicecallback = function (raw) {
        var data; try { data = JSON.parse(raw); } catch (ignore) { finish(profile); return; }
        finish(data && data.returnValue === true && versionParts(data.sdkVersion) ? classify('webos', data.sdkVersion) : profile);
      };
      timer = root.setTimeout(function () { finish(profile); }, 1500);
      bridge.call('luna://com.webos.service.tv.systemproperty/getSystemInfo', JSON.stringify({ keys: ['sdkVersion'] }));
    } catch (ignore) { finish(profile); }
  }
  function registerRemote() {
    var keys = ['MediaPlayPause', 'MediaPlay', 'MediaPause', 'MediaStop', 'MediaRewind', 'MediaFastForward', 'ChannelUp', 'ChannelDown'];
    var i;
    if (root.tizen && root.tizen.tvinputdevice) {
      for (i = 0; i < keys.length; i += 1) { try { root.tizen.tvinputdevice.registerKey(keys[i]); } catch (ignore) {} }
    }
  }
  function exit() {
    try { if (root.tizen) { root.tizen.application.getCurrentApplication().exit(); return true; } } catch (ignore) {}
    try { if (root.PalmSystem && root.PalmSystem.close) { root.PalmSystem.close(); return true; } } catch (ignore2) {}
    root.close(); return false;
  }
  C.runtime = { detect: detect, classify: classify, refineLG: refineLG, registerRemote: registerRemote, exit: exit };
}(this));
