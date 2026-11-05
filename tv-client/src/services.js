(function (root) {
  'use strict';
  var C = root.Nexo = root.Nexo || {}, own = Object.prototype.hasOwnProperty;
  function error(code) { return { code: code, message: {
    NETWORK: 'No se pudo conectar. Revisa la red, CORS y el certificado del servidor.',
    AUTH: 'Acceso rechazado o cuenta caducada.', LIMIT: 'Esta categoría supera el presupuesto del TV. Divide el catálogo en el proveedor.',
    FORMAT: 'Respuesta del proveedor no válida.', TIMEOUT: 'El proveedor no respondió a tiempo.',
    INPUT: 'Revisa servidor, usuario y contraseña.', CANCELLED: 'Solicitud cancelada.'
  }[code] || 'El proveedor devolvió un error.' }; }
  function normalizeBase(raw) {
    var text = String(raw || '').replace(/^\s+|\s+$/g, ''), match, path;
    if (!/^https?:\/\//i.test(text) || /[\s\\]/.test(text)) { return ''; }
    match = /^(https?):\/\/([^\/?#]+)([^?#]*)/i.exec(text);
    if (!match || /[@\s\\]/.test(match[2]) || /%20/i.test(match[2])) { return ''; }
    path = (match[3] || '').replace(/\/(player_api|panel_api|xmltv|enigma2|get)\.php\/?$/i, '').replace(/\/+$/, '');
    return match[1].toLowerCase() + '://' + match[2].toLowerCase() + path;
  }
  function validImage(raw) {
    var value = String(raw || ''), match = /^https?:\/\/([^\/?#]+)/i.exec(value);
    return match && !/[@\s\\]/.test(match[1]) ? value : '';
  }
  function itemId(item) { return String(item.stream_id || item.series_id || item.id || ''); }
  function normalize(item, kind) {
    item = item || {};
    return { id: itemId(item), kind: kind,
      title: String(item.name || item.title || 'Sin título').slice(0, 240), image: validImage(item.stream_icon || item.cover || item.movie_image),
      extension: /^[a-z0-9]{1,8}$/i.test(item.container_extension || '') ? item.container_extension : 'mp4',
      year: String(item.year || item.releaseDate || item.release_date || '').slice(0, 10),
      added: Math.max(0, Number(item.added || item.last_modified) || 0),
      rating: String(item.rating || '').slice(0, 8), plot: String(item.plot || '').slice(0, 6000) };
  }
  function createStore(storage, namespace) {
    var prefix = 'nexo.tv.v1.', indexKey = prefix + '_accounts';
    namespace = /^[a-z0-9_-]{1,96}$/i.test(String(namespace || '')) && namespace !== '_accounts' ? String(namespace) : 'session';
    var key = prefix + namespace, state = { name: 'Mi perfil', avatarId: 0, favorites: [], starred: [], history: [], liveFormat: 'm3u8' };
    function numeric(value) { value = Number(value); return isFinite(value) && value >= 0 ? Math.floor(value) : 0; }
    function clipped(value, limit) { return String(value == null ? '' : value).slice(0, limit); }
    /* UTF-8 payload bytes, independent of the engine's UTF-16 quota accounting. */
    function byteLength(value) {
      var count = 0, i, code;
      for (i = 0; i < value.length; i += 1) {
        code = value.charCodeAt(i);
        if (code < 128) { count += 1; }
        else if (code < 2048) { count += 2; }
        else if (code >= 55296 && code <= 56319 && i + 1 < value.length && value.charCodeAt(i + 1) >= 56320 && value.charCodeAt(i + 1) <= 57343) { count += 4; i += 1; }
        else { count += 3; }
      }
      return count;
    }
    function copy(item) {
      if (!item || typeof item !== 'object' || !/^[\w-]{1,96}$/.test(String(item.id || '')) || !/^(live|vod|series|episode)$/.test(item.kind || '')) { return null; }
      /* Whitelist on reads AND writes: never retain URLs (including poster path
         tokens), credentials, headers or provider response blobs from old data. */
      return { id: clipped(item.id, 96), kind: item.kind, title: clipped(item.title, 240) || 'Sin título', image: '',
        extension: /^[a-z0-9]{1,8}$/i.test(item.extension || '') ? item.extension : 'mp4', year: clipped(item.year, 10), rating: clipped(item.rating, 8),
        seriesId: /^[\w-]{1,96}$/.test(String(item.seriesId || '')) ? String(item.seriesId) : '',
        positionMs: numeric(item.positionMs), durationMs: numeric(item.durationMs) };
    }
    function same(a, b) { return a.id === b.id && a.kind === b.kind; }
    function cleanList(list, limit) {
      var result = [], i, next;
      if (!Array.isArray(list)) { return result; }
      for (i = 0; i < list.length && result.length < limit; i += 1) {
        next = copy(list[i]);
        if (next && !result.some(function (saved) { return same(saved, next); })) { result.push(next); }
      }
      return result;
    }
    function budgetAccounts() {
      var known = [], accounts = [namespace], keep = [key], stored, names = [], i, candidate, value;
      function add(name) { if (name && name !== indexKey && name.indexOf(prefix) === 0 && known.indexOf(name) < 0) { known.push(name); } }
      try { var indexRaw = storage.getItem(indexKey); stored = indexRaw && indexRaw.length <= 4096 ? JSON.parse(indexRaw) : []; } catch (ignoreIndex) { stored = []; }
      if (Array.isArray(stored)) {
        stored.slice(0, 100).forEach(function (name) { if (/^[a-z0-9_-]{1,96}$/i.test(String(name || '')) && name !== '_accounts') { add(prefix + name); } });
      }
      /* Only this app's prefix may be evicted; all unrelated storage is intact. */
      try {
        if (typeof storage.key === 'function') {
          for (i = 0; i < storage.length; i += 1) { names.push(storage.key(i)); }
          names.forEach(add);
        }
      } catch (ignoreEnumeration) {}
      for (i = 0; i < known.length; i += 1) {
        candidate = known[i]; if (candidate === key || keep.length >= 2) { continue; }
        if (!/^[a-z0-9_-]{1,96}$/i.test(candidate.slice(prefix.length))) { continue; }
        try { value = storage.getItem(candidate); } catch (ignoreRead) { value = null; }
        if (typeof value === 'string' && byteLength(value) <= 120000) {
          keep.push(candidate); accounts.push(candidate.slice(prefix.length));
        }
      }
      if (storage && typeof storage.removeItem === 'function') {
        known.forEach(function (name) { if (keep.indexOf(name) < 0) { try { storage.removeItem(name); } catch (ignoreRemove) {} } });
      }
      return accounts;
    }
    function persist() {
      state.name = clipped(state.name, 60) || 'Mi perfil';
      state.avatarId = Math.min(7, numeric(state.avatarId));
      state.liveFormat = state.liveFormat === 'ts' ? 'ts' : 'm3u8';
      state.favorites = cleanList(state.favorites, 100); state.starred = cleanList(state.starred, 100); state.history = cleanList(state.history, 60);
      var serialized = JSON.stringify(state), accounts;
      while (byteLength(serialized) > 120000 && (state.history.length || state.favorites.length || state.starred.length)) {
        if (state.history.length) { state.history.pop(); } else if (state.favorites.length) { state.favorites.pop(); } else { state.starred.pop(); }
        serialized = JSON.stringify(state);
      }
      try {
        accounts = budgetAccounts();
        storage.setItem(key, serialized);
        /* At most two <=120k payloads + tiny index: total below 256k UTF-8 bytes. */
        storage.setItem(indexKey, JSON.stringify(accounts)); return true;
      } catch (ignoreWrite) { return false; }
    }
    try {
      var raw = storage.getItem(key), parsed = raw && byteLength(raw) <= 131072 ? JSON.parse(raw) : null;
      if (parsed && typeof parsed === 'object') {
        state.name = clipped(parsed.name, 60) || 'Mi perfil';
        state.avatarId = Math.min(7, numeric(parsed.avatarId));
        state.favorites = cleanList(parsed.favorites, 100); state.starred = cleanList(parsed.starred, 100); state.history = cleanList(parsed.history, 60);
        state.liveFormat = parsed.liveFormat === 'ts' ? 'ts' : 'm3u8';
      }
    } catch (ignoreLoad) {}
    persist(); // Migrate unsafe old fields and update account MRU on account use.
    return { state: state, save: persist, favorite: function (item) {
      item = copy(item); if (!item) { return false; }
      var i; for (i = 0; i < state.favorites.length; i += 1) { if (same(state.favorites[i], item)) { state.favorites.splice(i, 1); persist(); return false; } }
      state.favorites.unshift(item); state.favorites = state.favorites.slice(0, 100); persist(); return true;
    }, hasFavorite: function (item) { return !!item && state.favorites.some(function (saved) { return same(saved, item); }); },
    star: function (item) {
      item = copy(item); if (!item) { return false; }
      var i; for (i = 0; i < state.starred.length; i += 1) { if (same(state.starred[i], item)) { state.starred.splice(i, 1); persist(); return false; } }
      state.starred.unshift(item); state.starred = state.starred.slice(0, 100); persist(); return true;
    }, hasStar: function (item) { return !!item && state.starred.some(function (saved) { return same(saved, item); }); },
    remember: function (item, positionMs, durationMs) {
      var next = copy(item); if (!next) { return; } next.positionMs = numeric(positionMs); next.durationMs = numeric(durationMs);
      state.history = state.history.filter(function (saved) { return !same(saved, item); });
      state.history.unshift(next); state.history = state.history.slice(0, 60); persist();
    }, resume: function (item) {
      var i, saved; for (i = 0; i < state.history.length; i += 1) { saved = state.history[i]; if (same(saved, item)) {
        return saved.durationMs > 0 && saved.positionMs >= saved.durationMs - 15000 ? 0 : saved.positionMs;
      } } return 0;
    } };
  }
  function createApi(profile, makeXHR) {
    var credentials = null, epoch = 0, active = 0, queue = [], pending = {}, cache = [], userInfo = null, verification = null;
    makeXHR = makeXHR || function () { return new root.XMLHttpRequest(); };
    function request(action, params, callback, cacheable, access) {
      var key = (access ? 'verify:' : '') + action + ':' + JSON.stringify(params || {}), requestEpoch = epoch, i, entry, watcher = { callback: callback, cancelled: false };
      for (i = 0; i < cache.length; i += 1) {
        if (cache[i].key === key && cache[i].expires > Date.now()) {
          (function (data) { root.setTimeout(function () { if (!watcher.cancelled && requestEpoch === epoch) { callback(null, data); } }, 0); }(cache[i].data));
          return { cancel: function () { watcher.cancelled = true; } };
        }
      }
      entry = pending[key];
      if (!entry) {
        entry = { key: key, action: action, params: params || {}, watchers: [], epoch: epoch, cacheable: cacheable,
          xhr: null, timer: null, retryTimer: null, retryCount: 0, done: false, access: access || null };
        pending[key] = entry; queue.push(entry);
      }
      entry.watchers.push(watcher); pump();
      return { cancel: function () {
        watcher.cancelled = true;
        if (!entry.done && entry.watchers.every(function (w) { return w.cancelled; })) {
          entry.aborted = true;
          if (entry.xhr) { try { entry.xhr.abort(); } catch (ignoreAbort) {} }
          finish(entry, error('CANCELLED'));
        }
      } };
    }
    function detachAttempt(entry) {
      if (entry.timer !== null) { root.clearTimeout(entry.timer); entry.timer = null; }
      if (entry.xhr) {
        entry.xhr.onreadystatechange = null; entry.xhr.onprogress = null;
        entry.xhr.onerror = null; entry.xhr.ontimeout = null;
        entry.xhr = null; active = Math.max(0, active - 1);
      }
    }
    function finish(entry, err, data) {
      if (entry.done) { return; } entry.done = true;
      if (entry.retryTimer !== null) { root.clearTimeout(entry.retryTimer); entry.retryTimer = null; }
      detachAttempt(entry);
      if (pending[entry.key] === entry) { delete pending[entry.key]; }
      if (entry.epoch === epoch && !entry.aborted) {
        if (!err && entry.cacheable) {
          cache.unshift({ key: entry.key, data: data, expires: Date.now() + 60000 }); cache = cache.slice(0, profile.cacheEntries);
        }
        entry.watchers.forEach(function (watcher) { if (!watcher.cancelled && entry.epoch === epoch) { watcher.callback(err, data); } });
      }
      pump();
    }
    function retry(entry) {
      /* Metadata GET only: one bounded retry, never login or media playback. */
      entry.retryCount += 1;
      detachAttempt(entry); // Waiting must not occupy either network slot.
      entry.retryTimer = root.setTimeout(function () {
        entry.retryTimer = null;
        if (entry.done || entry.aborted || entry.epoch !== epoch) { return; }
        queue.push(entry); pump();
      }, 1500);
      pump();
    }
    function pump() {
      var entry;
      while (active < 2 && queue.length) {
        entry = queue.shift();
        if (!entry.done && entry.epoch === epoch && !entry.aborted) { start(entry); }
      }
    }
    function start(entry) {
      var xhr, query, name, account = entry.access || credentials;
      if (!account) { finish(entry, error('AUTH')); return; }
      active += 1; xhr = entry.xhr = makeXHR();
      query = 'username=' + encodeURIComponent(account.username) + '&password=' + encodeURIComponent(account.password);
      if (entry.action) { query += '&action=' + encodeURIComponent(entry.action); }
      for (name in entry.params) { if (own.call(entry.params, name)) { query += '&' + encodeURIComponent(name) + '=' + encodeURIComponent(entry.params[name]); } }
      function currentAttempt() { return !entry.done && !entry.aborted && entry.epoch === epoch && entry.xhr === xhr; }
      xhr.onreadystatechange = function () {
        if (xhr.readyState !== 4 || !currentAttempt()) { return; }
        if (xhr.status === 401 || xhr.status === 403) { finish(entry, error('AUTH')); return; }
        if (entry.action && entry.retryCount < 1 && (xhr.status === 429 || xhr.status === 502 || xhr.status === 503 || xhr.status === 504)) { retry(entry); return; }
        if (xhr.status < 200 || xhr.status >= 300) { finish(entry, error(xhr.status === 0 ? 'NETWORK' : 'PROVIDER')); return; }
        if (xhr.responseText.length > profile.maxResponseChars) { finish(entry, error('LIMIT')); return; }
        var data; try { data = JSON.parse(xhr.responseText); } catch (ignore) { finish(entry, error('FORMAT')); return; }
        if (Array.isArray(data) && data.length > profile.maxCatalogItems) { finish(entry, error('LIMIT')); return; }
        if (data && data.user_info && (String(data.user_info.auth) === '0' || /expired|disabled|banned/i.test(data.user_info.status || ''))) { finish(entry, error('AUTH')); return; }
        finish(entry, null, data);
      };
      xhr.onprogress = function (event) {
        if (!currentAttempt()) { return; }
        if ((event.loaded > profile.maxResponseChars * 2) || (xhr.responseText && xhr.responseText.length > profile.maxResponseChars)) {
          finish(entry, error('LIMIT')); xhr.abort();
        }
      };
      xhr.onerror = function () { if (currentAttempt()) { finish(entry, error('NETWORK')); } };
      xhr.ontimeout = function () { if (currentAttempt()) { finish(entry, error('TIMEOUT')); } };
      entry.timer = root.setTimeout(function () { if (currentAttempt()) { finish(entry, error('TIMEOUT')); xhr.abort(); } }, 15000);
      try {
        /* No forbidden User-Agent/X-Requested-With and no TLS/cert bypass. */
        xhr.open('GET', account.base + '/player_api.php?' + query, true); xhr.timeout = 14000; xhr.send();
      } catch (ignore) { finish(entry, error('NETWORK')); }
    }
    function invalidateRequests() {
      var key, entries = []; epoch += 1; cache = []; queue = [];
      for (key in pending) { if (own.call(pending, key)) { entries.push(pending[key]); } } pending = {};
      entries.forEach(function (entry) { entry.aborted = true; if (entry.xhr) { try { entry.xhr.abort(); } catch (ignoreAbort) {} } finish(entry, error('CANCELLED')); });
    }
    function cancelVerification() {
      var previous = verification; verification = null;
      if (previous && previous.handle) { previous.handle.cancel(); }
    }
    function clear() {
      cancelVerification(); invalidateRequests(); credentials = null; userInfo = null;
    }
    function getAccess() {
      return credentials && userInfo ? { base: credentials.base, username: credentials.username, password: credentials.password } : null;
    }
    function catalogRequest(kind, categoryId, callback) {
      var action = kind === 'series' ? 'get_series' : kind === 'live' ? 'get_live_streams' : 'get_vod_streams';
      var scoped = categoryId != null && categoryId !== '';
      return request(action, scoped ? { category_id: categoryId } : {}, function (err, data) {
        if (err || !Array.isArray(data) || data.some(function (item) { return !item || typeof item !== 'object' || Array.isArray(item); })) { callback(err || error('FORMAT')); return; }
        callback(null, data);
      }, scoped); // The global response is never retained in the raw API cache.
    }
    return { login: function (base, username, password, callback) {
      clear(); base = normalizeBase(base); username = String(username || '').replace(/^\s+|\s+$/g, '');
      if (!base || !username || !password) { callback(error('INPUT')); return; }
      credentials = { base: base, username: username, password: String(password) };
      return request('', {}, function (err, data) {
        if (err || !data || !data.user_info || String(data.user_info.auth) !== '1') { clear(); callback(err || error('AUTH')); return; }
        userInfo = data.user_info;
        var expiry = Number(userInfo.exp_date);
        if (expiry > 0 && expiry * 1000 <= Date.now()) { clear(); callback(error('AUTH')); return; }
        callback(null, userInfo);
      }, false);
    }, getAccess: getAccess, updateAccess: function (candidate, callback) {
      /* Verify in isolated memory. A rejected edit must leave the working
         account intact; cancellation/logout must never commit a late reply. */
      cancelVerification(); candidate = candidate || {};
      var accepted = { base: normalizeBase(candidate.base), username: String(candidate.username || '').replace(/^\s+|\s+$/g, ''), password: String(candidate.password || '') };
      var transaction = { epoch: epoch, handle: null }, handle = { cancel: function () { if (verification === transaction) { cancelVerification(); } } };
      if (!accepted.base || !accepted.username || !accepted.password) { callback(error('INPUT')); return handle; }
      verification = transaction;
      /* Use the same two-slot queue so editing does not abort the catalogue
         beneath the dialog or exceed the TV's network budget. */
      transaction.handle = request('', {}, function (err, data) {
        if (verification !== transaction || transaction.epoch !== epoch) { return; }
        verification = null;
        if (err || !data || !data.user_info || String(data.user_info.auth) !== '1') { callback(err || error('AUTH')); return; }
        var expiry = Number(data.user_info.exp_date);
        if (expiry > 0 && expiry * 1000 <= Date.now()) { callback(error('AUTH')); return; }
        invalidateRequests(); credentials = accepted; userInfo = data.user_info; callback(null, userInfo);
      }, false, accepted);
      return handle;
    }, categories: function (kind, callback) {
      return request('get_' + (kind === 'live' ? 'live' : kind === 'series' ? 'series' : 'vod') + '_categories', {}, function (err, data) {
        callback(err || (!Array.isArray(data) || data.some(function (item) { return !item || typeof item !== 'object' || item.category_id == null; }) ? error('FORMAT') : null), data);
      }, true);
    }, catalog: function (kind, categoryId, callback) {
      return catalogRequest(kind, categoryId, function (err, data) {
        if (err) { callback(err); return; }
        callback(null, data.map(function (item) { return normalize(item, kind); }));
      });
    }, catalogOverview: function (kind, ids, callback) {
      return catalogRequest(kind, null, function (err, data) {
        if (err) { callback(err); return; }
        var images = {}, wanted = {}, remaining = ids.length, id, i;
        ids.forEach(function (value) { wanted['id:' + value] = true; });
        for (i = 0; i < data.length && remaining > 0; i += 1) {
          id = 'id:' + itemId(data[i]);
          if (wanted[id]) {
            images[id] = validImage(data[i].stream_icon || data[i].cover || data[i].movie_image);
            delete wanted[id]; remaining -= 1;
          }
        }
        callback(null, { count: data.length, images: images });
      });
    }, info: function (item, callback) {
      return request(item.kind === 'series' ? 'get_series_info' : 'get_vod_info', item.kind === 'series' ? { series_id: item.id } : { vod_id: item.id }, callback, true);
    }, url: function (item, liveFormat) {
      if (!credentials || !/^[\w-]+$/.test(item.id)) { return ''; }
      var path = item.kind === 'live' ? 'live' : item.kind === 'episode' ? 'series' : 'movie';
      var ext = item.kind === 'live' ? (liveFormat === 'ts' ? 'ts' : 'm3u8') : item.extension;
      if (!/^[a-z0-9]{1,8}$/i.test(ext || '')) { return ''; }
      return credentials.base + '/' + path + '/' + encodeURIComponent(credentials.username) + '/' + encodeURIComponent(credentials.password) + '/' + encodeURIComponent(item.id) + '.' + ext;
    }, namespace: function () {
      /* Two 32-bit hashes partition preferences; not encryption or an auth token. */
      var raw = credentials ? credentials.base + '|' + credentials.username + '|' + credentials.password : '', a = 5381, b = 52711, i;
      for (i = 0; i < raw.length; i += 1) { a = (a * 33) ^ raw.charCodeAt(i); b = (b * 31) ^ raw.charCodeAt(i); }
      return (a >>> 0).toString(16) + (b >>> 0).toString(16);
    }, clearCache: function () { cache = []; }, clear: clear, getUserInfo: function () { return userInfo; } };
  }
  C.services = { createApi: createApi, createStore: createStore, normalizeBase: normalizeBase, normalize: normalize, error: error };
}(this));
