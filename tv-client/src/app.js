(function (root, document) {
  'use strict';
  var C = root.Nexo, app = document.getElementById('app'), modal = document.getElementById('modal');
  var profile = C.runtime.detect(), api, store, engine, demo = false, user = {}, view = 'login', section = 'home';
  var catalog = [], categories = [], categoryIndex = -1, kind = 'vod', gridIndex = 0, gridStart = -1, gridEnd = -1, scrollTop = 0;
  var searchText = '', searchSource = [], request = null, viewEpoch = 0, detail = null, detailData = null, detailOrigin = null;
  var activeItem = null, playerOrigin = null, channelList = [], playerEpisodes = null, paused = false, playerFailed = false, suspended = false;
  var lastPositionMs = 0, lastDurationMs = 0;
  var saveTimer = null, chromeTimer = null, toastTimer = null, frameTimer = null, modalFocus = '', modalClose = null;
  var season = '', episodeMap = {}, episodeKeys = [], episodePage = 0, seasonPage = 0, categoryPage = 0;
  var catalogFilter = 'all', catalogSort = 'default', continueExpanded = true, listExpanded = true, searchTimer = null;
  var homeKinds = ['live', 'vod', 'series'], homeUnits = { live: 'canales', vod: 'títulos', series: 'series' };
  var homeOwner = null, homeData = {}, homeLoads = {}, homeTargets = {};
  var artworkQueue = [], artworkTasks = [], pumpingArtwork = false;
  var stageScale = 1, viewportWidth = 0, viewportHeight = 0, resizeTimer = null;
  var pressNode = null, pressTimer = null, pressConsumed = false, homeTileFocus = 'tile-live', playlistPage = 0;
  var profileAvatar = 0, profileAccess = null, profileSaving = false, profileRequest = null, profileEpoch = 0;
  var nativeEditor = null, nativeKeyboardSeen = false, nativeKeyboardVisible = false;
  var nativeViewportReduced = false, released = false;
  var demoStore;
  var demoTitles = {
    live: { costa: 'Costa al amanecer', orbita: 'Órbita' },
    vod: { ciudad: 'Ciudad de neón' },
    series: { serie: 'Rutas de luz' },
    episode: { costa: 'Costa al amanecer', orbita: 'Órbita', ciudad: 'Ciudad de neón' }
  };
  /* Codepoints from this project's Flutter 3.41.6 icons.dart and bundled font. */
  var icons = { home: 0xf01af, live: 0xf860, vod: 0xf1f3, series: 0xf488, settings: 0xf0258,
    search: 0xe567, back: 0xf572, refresh: 0xf00e9, sort: 0xe5d2, profile: 0xf72f,
    list: 0xeee0, history: 0xe314, playlist: 0xf00a9, up: 0xf82e, down: 0xf82b,
    right: 0xf63b, outward: 0xf087d, clean: 0xf643, movie: 0xf1f4, star: 0xf01d4,
    play: 0xf00a0, pause: 0xf0056, previous: 0xf0193, next: 0xf0192, rewind: 0xf00f9,
    forward: 0xf79f, audio: 0xf593, subtitles: 0xf64a, aspect: 0xf581, close: 0xe16a,
    more: 0xe402, server: 0xf6c1, user: 0xf0071, lock: 0xf889, label: 0xf83d,
    happy: 0xf0152, rocket: 0xf0372, pets: 0xf0077, game: 0xf01bc,
    movieAvatar: 0xf8e6, awesome: 0xf596, badge: 0xeeb8, edit: 0xf00d,
    save: 0xf334, schedule: 0xf012b, logout: 0xf88b, info: 0xf815,
    visibility: 0xf4a1, visibilityOff: 0xf4a0 };
  var avatarPresets = [
    ['profile', '#00D4FF', '#1769FF', 'Rostro'], ['happy', '#FFC857', '#FF6B35', 'Sonrisa'],
    ['rocket', '#8B5CF6', '#4F46E5', 'Cohete'], ['pets', '#34D399', '#059669', 'Mascota'],
    ['game', '#FF4D8D', '#BE185D', 'Videojuegos'], ['movieAvatar', '#38BDF8', '#0369A1', 'Cine'],
    ['awesome', '#F472B6', '#7C3AED', 'Estrellas'], ['user', '#64748B', '#1E293B', 'Persona']
  ];
  function esc(text) { return String(text == null ? '' : text).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function el(id) { return document.getElementById(id); }
  function localStorageSafe() { try { return root.localStorage; } catch (ignore) { return null; } }
  function text(id, value) { var node = el(id); if (node) { node.textContent = value; } }
  function button(id, label, action, css) { return '<button type="button" id="' + id + '" data-action="' + (action || id) + '"' + (css ? ' class="' + css + '"' : '') + '>' + esc(label) + '</button>'; }
  function sectionToggle(id, expanded) { return '<button id="' + id + '" data-action="' + id + '" class="section-toggle">' + icon(expanded ? 'up' : 'down') + (expanded ? 'Ocultar' : 'Mostrar') + '</button>'; }
  function icon(name, css) { return '<span class="material-icon' + (css ? ' ' + css : '') + '" aria-hidden="true">&#' + (icons[name] || icons.movie) + ';</span>'; }
  function iconButton(id, label, name, action, css, disabled) {
    return '<button type="button" id="' + id + '" data-action="' + (action || id) + '" class="icon-button ' + (css || '') + '" aria-label="' + esc(label) + '" title="' + esc(label) + '"' + (disabled ? ' disabled' : '') + '>' + icon(name) + '<span class="sr-only">' + esc(label) + '</span></button>';
  }
  function stopArtwork() {
    artworkQueue = [];
    artworkTasks.slice().forEach(function (task) { task.cancel(); });
  }
  function loadArtwork(entry) {
    var node = entry.node, done = false, timer;
    var task = { node: node, cancel: function () { finish('cancel'); } };
    function finish(result) {
      if (done) { return; }
      done = true;
      root.clearTimeout(timer);
      node.onload = null;
      node.onerror = null;
      artworkTasks.splice(artworkTasks.indexOf(task), 1);
      if (result === 'loaded') { node.className += ' loaded'; }
      else if (result !== 'cancel') { node.style.display = 'none'; }
      if (result === 'cancel' || result === 'timeout') { node.removeAttribute('src'); }
      if (result !== 'cancel') { pumpArtwork(); }
    }
    artworkTasks.push(task);
    timer = root.setTimeout(function () { finish('timeout'); }, 8000);
    node.onload = function () { finish('loaded'); };
    node.onerror = function () { finish('error'); };
    node.src = entry.url;
  }
  function pumpArtwork() {
    if (pumpingArtwork) { return; }
    pumpingArtwork = true;
    while (artworkTasks.length < 2 && artworkQueue.length) { loadArtwork(artworkQueue.shift()); }
    pumpingArtwork = false;
  }
  function artwork(scope) {
    var nodes = scope.querySelectorAll('img[data-art]'), i, node;
    for (i = 0; i < nodes.length; i += 1) {
      node = nodes[i];
      artworkQueue.push({ node: node, url: node.getAttribute('data-art') });
      node.removeAttribute('data-art');
    }
    pumpArtwork();
  }
  function imageMarkup(url, css) { return url ? '<img class="' + (css || '') + '" data-art="' + esc(url) + '" alt="" referrerpolicy="no-referrer">' : ''; }
  function focus(id) {
    var node = typeof id === 'string' ? el(id) : id; if (!node) { return; }
    node = nativeFieldHost(node) || node;
    if (modal.style.display !== 'none' && !modal.contains(node)) { return; }
    try { node.focus(); revealFocused(node); } catch (ignore) {}
  }
  function revealFocused(node) {
    if (!node) { return; }
    var parent = node.parentNode, stage = el('stage'), rect, viewport;
    try {
      while (parent && parent !== stage && parent !== document.body) {
        if (parent.nodeType === 1 && parent !== el('catalog')) {
          rect = node.getBoundingClientRect(); viewport = parent.getBoundingClientRect();
          if (parent.scrollHeight > parent.clientHeight && parent.clientHeight > 0) {
            if (rect.top < viewport.top) { parent.scrollTop -= (viewport.top - rect.top) / stageScale; }
            else if (rect.bottom > viewport.bottom) { parent.scrollTop += (rect.bottom - viewport.bottom) / stageScale; }
          }
          if (parent.scrollWidth > parent.clientWidth && parent.clientWidth > 0) {
            if (rect.left < viewport.left) { parent.scrollLeft -= (viewport.left - rect.left) / stageScale; }
            else if (rect.right > viewport.right) { parent.scrollLeft += (rect.right - viewport.right) / stageScale; }
          }
        }
        parent = parent.parentNode;
      }
    } catch (ignore) {}
  }
  function toast(message) {
    var node = el('toast'); node.textContent = message; node.style.display = 'block';
    root.clearTimeout(toastTimer); toastTimer = root.setTimeout(function () { node.style.display = 'none'; }, 5000);
  }
  function cancelRequest() { finishNativeInput(false); viewEpoch += 1; if (request && request.cancel) { request.cancel(); } request = null; cancelHomeLoads(); stopArtwork(); root.clearTimeout(searchTimer); cancelCatalogFrame(); }
  function header(active) {
    var compact = active !== 'home', links = [['home', 'Inicio'], ['live', 'En directo'], ['vod', 'Películas'], ['series', 'Series']];
    return '<aside class="tv-rail' + (compact ? ' compact' : '') + '" aria-label="Secciones NEXO"><div class="rail-brand"><img src="assets/nexoLogoApp.png" alt="NEXO">' + (compact ? '' : '<strong>NEXO</strong>') + '</div><nav class="rail-nav">' + links.map(function (link) {
      return '<div class="rail-cell' + (link[0] === 'home' ? ' rail-home' : '') + '"><button id="nav-' + link[0] + '" data-action="nav-' + link[0] + '" class="rail-link' + (active === link[0] ? ' active' : '') + '" aria-label="' + link[1] + '" title="' + link[1] + '">' + icon(link[0]) + (compact ? '' : '<span>' + link[1] + '</span>') + '</button></div>';
    }).join('') + '</nav><div class="rail-bottom"><div class="rail-divider"></div><div class="rail-cell"><button id="nav-settings" data-action="nav-profile" class="rail-link' + (active === 'profile' ? ' active' : '') + '" aria-label="Ajustes" title="Ajustes">' + icon('settings') + (compact ? '' : '<span>Ajustes</span>') + '</button></div></div></aside>';
  }
  function shortExpiry() {
    if (demo || user.exp_date === null || String(user.exp_date) === '0') { return '∞'; }
    var seconds = Number(user.exp_date); return seconds > 0 ? Math.max(0, Math.ceil((seconds * 1000 - Date.now()) / 86400000)) + ' d' : '—';
  }
  function avatarMarkup(index, size) {
    var preset = avatarPresets[Math.max(0, Math.min(7, Number(index) || 0))];
    return '<span class="account-avatar" style="width:' + size + 'px;height:' + size + 'px;line-height:' + size + 'px;border-radius:' + (size * 0.24) + 'px;background:' + preset[1] + ';background:linear-gradient(120deg,' + preset[1] + ',' + preset[2] + ')">' + icon(preset[0]) + '</span>';
  }
  function accountButton() { return '<button id="nav-profile" data-action="profile-edit" class="account-button" aria-label="Editar perfil" title="Editar perfil: ' + esc(store.state.name) + '">' + avatarMarkup(store.state.avatarId, 32) + '<span class="expiry-badge">' + esc(shortExpiry()) + '</span></button>'; }
  function toolbar(label, type, loading, local) {
    return '<header class="catalog-toolbar">' + iconButton('catalog-back', 'Volver al inicio', 'back', 'nav-home') + '<h1>' + icon(type || 'vod') + '<span>' + esc(label) + '</span></h1><div class="toolbar-actions">' + iconButton('catalog-sort', 'Ordenar catálogo', 'sort', null, '', loading) + (local ? '' : iconButton('catalog-refresh', 'Actualizar contenido', 'refresh', null, '', loading)) + '</div></header>';
  }
  function fit() {
    var width = root.innerWidth, height = root.innerHeight, stage = el('stage'), transform;
    if (!(width > 0 && height > 0 && isFinite(width) && isFinite(height))) {
      width = document.documentElement.clientWidth; height = document.documentElement.clientHeight;
    }
    if (!(width > 0 && height > 0 && isFinite(width) && isFinite(height))) {
      if (viewportWidth) { return; }
      width = 1280; height = 720;
    }
    if (width === viewportWidth && height === viewportHeight) { return; }
    viewportWidth = width; viewportHeight = height;
    stageScale = Math.min(width / 1280, height / 720);
    transform = stageScale === 1 ? 'none' : 'scale(' + stageScale + ')';
    stage.style.transform = transform; stage.style.webkitTransform = transform;
    stage.style.left = Math.max(0, (width - 1280 * stageScale) / 2) + 'px';
    stage.style.top = Math.max(0, (height - 720 * stageScale) / 2) + 'px';
    return true;
  }
  function scheduleFit() {
    if (resizeTimer !== null) { return; }
    resizeTimer = root.setTimeout(function () {
      resizeTimer = null;
      if (nativeEditor && root.innerWidth === viewportWidth) {
        if (root.innerHeight > 0 && root.innerHeight < viewportHeight) {
          // Samsung resizes the web view for the IME. Keep the stage at TV scale.
          nativeViewportReduced = true;
          revealFocused(nativeFieldHost(nativeEditor));
          return;
        }
        if (nativeViewportReduced && root.innerHeight === viewportHeight) { finishNativeInput(true); }
      }
      if (fit() && engine && view === 'player' && (profile.platform !== 'tizen' || demo)) { engine.resize(); }
      if (nativeEditor) { revealFocused(nativeFieldHost(nativeEditor)); }
    }, 16);
  }
  function nativeFieldHost(input) {
    var host = input && input.parentNode;
    return input && input.tagName === 'INPUT' && host && host.getAttribute && host.getAttribute('data-native-input') === input.id ? host : null;
  }
  function beginNativeInput(host) {
    var input = el(host.getAttribute('data-native-input'));
    if (!input || input.disabled || input.readOnly) { return; }
    input.focus();
  }
  function showNativeInput(input) {
    var host = nativeFieldHost(input);
    if (!host || nativeEditor === input) { return; }
    nativeEditor = input; nativeKeyboardSeen = false; nativeKeyboardVisible = false;
    host.className += ' native-editing';
    el('stage').className = 'native-ime';
    revealFocused(host);
  }
  function finishNativeInput(restoreFocus) {
    var input = nativeEditor;
    if (!input) { return; }
    var host = nativeFieldHost(input);
    clearNativeInput(input);
    if (input === document.activeElement) { input.blur(); }
    if (restoreFocus && host && document.documentElement.contains(host)) {
      focus(host);
      if (input.id === 'search-input') { syncSearchInput(input, true); }
    }
  }
  function clearNativeInput(input) {
    var host = nativeFieldHost(input);
    if (host) { host.className = host.className.replace(/\s+native-editing\b/g, ''); }
    nativeEditor = null; nativeKeyboardSeen = false; nativeKeyboardVisible = false; nativeViewportReduced = false;
    el('stage').className = '';
  }
  function nativeKeyboardState(event) {
    if (!nativeEditor || profile.platform !== 'webos' || !event.detail || typeof event.detail.visibility !== 'boolean') { return; }
    // Native focus may move to the IME or to the voice UI without ending the edit.
    nativeKeyboardVisible = event.detail.visibility;
    if (nativeKeyboardVisible) {
      nativeKeyboardSeen = true; el('stage').className = 'native-ime';
      revealFocused(nativeFieldHost(nativeEditor));
    }
  }
  function loginField(id, label, glyph, attributes) {
    return '<label for="' + id + '">' + label + '</label><div class="input-frame" tabindex="0" data-native-input="' + id + '" aria-label="' + label + '">' +
      icon(glyph) + '<input id="' + id + '" tabindex="-1" autocomplete="off" ' + attributes + '></div>';
  }
  function login(message) {
    var leavingDemo = demo;
    cancelRequest(); closeDialog(false); stopPlayback(); api.clear(); demo = false; view = 'login'; activeItem = null;
    if (leavingDemo && profile.platform === 'tizen') { configurePlayer(); }
    homeOwner = null; homeData = {}; homeTargets = {};
    var accessAttrs = ' autocorrect="off" autocapitalize="none" spellcheck="false" required';
    app.innerHTML = '<main class="login"><section class="login-brand"><img src="assets/nexoLogoApp.png" alt="NEXO"><h1>NEXO</h1><p>Tu entretenimiento, a tu manera.</p><span class="brand-divider"></span><p class="brand-small">TV en directo · Películas · Series</p></section><section class="login-panel"><div class="login-method">' + icon('server') + '<div><h2>Xtream Codes</h2><p>Conecta tu cuenta IPTV</p></div></div><form id="login-form"><p class="input-help">Pulsa OK en un campo para abrir el teclado del televisor.</p>' +
      loginField('account-name', 'Nombre de la cuenta', 'label', 'maxlength="60" value="Mi Cuenta"') +
      loginField('server', 'URL del servidor', 'server', 'type="url" maxlength="2048" placeholder="http://servidor.com:8080"' + accessAttrs) +
      loginField('username', 'Usuario', 'user', 'maxlength="256" placeholder="Ingresa tu usuario"' + accessAttrs) +
      loginField('password', 'Contraseña', 'lock', 'type="password" maxlength="512" placeholder="Ingresa tu contraseña"' + accessAttrs) +
      '<div class="login-buttons"><button id="login-submit" class="primary" type="submit">Conectar</button>' + button('demo', 'Modo demo sin cuenta') + '</div><div id="login-error" class="error-text" role="alert">' + esc(message || '') + '</div></form></section></main>';
    focus('server');
  }
  function signIn() {
    var server = el('server').value, username = el('username').value, password = el('password').value, accountName = el('account-name').value.replace(/^\s+|\s+$/g, '').slice(0, 60);
    cancelRequest(); var epoch = viewEpoch; el('login-submit').disabled = true; text('login-error', 'Conectando…');
    request = api.login(server, username, password, function (err, info) {
      if (epoch !== viewEpoch) { return; }
      if (err) { text('login-error', err.message); el('login-submit').disabled = false; focus('login-submit'); return; }
      user = info; store = C.services.createStore(localStorageSafe(), api.namespace());
      if (accountName && (store.state.name === 'Mi perfil' || store.state.name === 'Mi Cuenta')) { store.state.name = accountName; store.save(); }
      el('toast').style.display = 'none';
      app.innerHTML = ''; navigate('home');
    });
    /* Do not retain a password in the DOM after submitting. */
    el('password').value = '';
  }
  function demoItem(type, id) {
    var title = demoTitles[type] && demoTitles[type][id];
    if (typeof title !== 'string') { return null; }
    return { id: id, kind: type, title: title, image: 'assets/demo/' + (type === 'episode' ? 'serie' : id) + '.jpg',
      extension: 'mp4', seriesId: type === 'episode' ? 'serie' : '',
      plot: type === 'series' ? 'Recorre tres paisajes en dos temporadas de muestra.' : 'Clip original incluido en NEXO para probar la reproducción.' };
  }
  function demoCatalog(type) {
    return Object.keys(demoTitles[type] || {}).map(function (id) { return demoItem(type, id); });
  }
  function demoDetail(item) {
    var data = { info: { plot: item.plot, name: item.title } };
    function episode(id, number) {
      return { id: id, episode_num: number, title: demoTitles.episode[id], container_extension: 'mp4' };
    }
    if (item.kind === 'series') { data.episodes = { 1: [episode('costa', 1), episode('orbita', 2)], 2: [episode('ciudad', 1)] }; }
    return data;
  }
  function cancelHomeLoads() {
    homeKinds.forEach(function (type) { if (homeLoads[type] && homeLoads[type].handle) { homeLoads[type].handle.cancel(); } });
    homeLoads = {};
  }
  function homeTileCount(type) {
    if (demo) {
      var count = Object.keys(demoTitles[type]).length;
      return count + ' ' + (count === 1 ? { live: 'canal', vod: 'título', series: 'serie' }[type] : homeUnits[type]);
    }
    var summary = homeData[type];
    if (summary && summary.checkedAt) { return summary.count + ' ' + homeUnits[type]; }
    return summary && summary.failed ? 'Sin datos' : 'Cargando…';
  }
  function paintHomeSummary() {
    var checkedAt = 0, busy = false, failed = false;
    homeKinds.forEach(function (type) {
      var summary = homeData[type], tile = el('tile-' + type);
      if (tile) { tile.setAttribute('aria-busy', homeLoads[type] ? 'true' : 'false'); }
      text('home-count-' + type, homeTileCount(type));
      busy = busy || !!homeLoads[type];
      if (summary) { checkedAt = Math.max(checkedAt, summary.checkedAt || 0); failed = failed || !!summary.failed; }
    });
    var status = checkedAt ? 'Última actualización: ' + new Date(checkedAt).toLocaleTimeString() : 'Última actualización: pendiente';
    if (busy) { status = 'Actualizando catálogo…'; }
    else if (failed) { status += ' · Revisa la conexión o mantén OK para reintentar'; }
    text('home-update-status', status);
  }
  function paintHomePosters(type) {
    var slots = app.querySelectorAll('.continue-art[data-cover-kind="' + type + '"]'), i, slot, url, img, taskIndex;
    for (i = 0; i < slots.length; i += 1) {
      slot = slots[i]; url = homeData[type].images['id:' + slot.getAttribute('data-cover-id')] || '';
      img = slot.querySelector('img');
      if ((slot.getAttribute('data-cover-url') || '') === url && (!img || img.style.display !== 'none')) { continue; }
      if (img) {
        for (taskIndex = artworkTasks.length - 1; taskIndex >= 0; taskIndex -= 1) { if (artworkTasks[taskIndex].node === img) { artworkTasks[taskIndex].cancel(); } }
        artworkQueue = artworkQueue.filter(function (entry) { return entry.node !== img; });
        slot.removeChild(img);
      }
      slot.setAttribute('data-cover-url', url);
      if (url) { slot.insertAdjacentHTML('beforeend', imageMarkup(url)); }
    }
    artwork(app);
  }
  function refreshHome(requestedKind, automatic) {
    if (view !== 'home' || demo) { return; }
    (requestedKind ? [requestedKind] : homeKinds).forEach(function (type) {
      if (homeKinds.indexOf(type) === -1) { return; }
      var ids = homeTargets[type], key = ids.join('|'), previous = homeData[type], pending = homeLoads[type];
      if (automatic && (pending || previous && previous.key === key && Date.now() - previous.checkedAt < 60000 && !previous.failed)) { return; }
      if (pending && pending.handle) { pending.handle.cancel(); }
      var job = {}; homeLoads[type] = job;
      job.handle = api.catalogOverview(type, ids, function (err, summary) {
        if (view !== 'home' || homeLoads[type] !== job) { return; }
        delete homeLoads[type];
        if (err) {
          homeData[type] = previous || { images: {} };
          homeData[type].failed = true;
        } else {
          homeData[type] = { key: key, count: summary.count, images: summary.images, checkedAt: Date.now() };
          paintHomePosters(type);
        }
        paintHomeSummary();
      });
    });
    paintHomeSummary();
  }
  function home() {
    stopArtwork();
    if (homeOwner !== store) { homeOwner = store; homeData = {}; }
    var seenSeries = {};
    var recent = store.state.history.filter(function (item) {
      if (item.kind === 'live') { return false; }
      if (item.kind !== 'episode' || !item.seriesId) { return true; }
      var key = 'id:' + item.seriesId;
      if (seenSeries[key]) { return false; }
      seenSeries[key] = true;
      return true;
    }).slice(0, 8);
    var saved = store.state.favorites.slice(0, 8);
    var titles = ['TV en directo', 'Películas', 'Series'];
    homeTargets = { live: [], vod: [], series: [] };
    recent.concat(saved).forEach(function (item) {
      var ids = homeTargets[item.kind === 'episode' ? 'series' : item.kind], id = item.kind === 'episode' ? item.seriesId : item.id;
      if (id && ids.indexOf(id) < 0) { ids.push(id); }
    });
    function strip(items, actionName) { return '<div class="home-strip">' + items.map(function (item) {
      var coverKind = item.kind === 'episode' ? 'series' : item.kind, coverId = item.kind === 'episode' ? item.seriesId : item.id;
      var progress = item.durationMs > 0 ? Math.min(100, item.positionMs / item.durationMs * 100) : 0;
      var sample = demo && demoItem(coverKind, coverId);
      return '<button class="continue-cell" data-action="' + actionName + '" data-item-id="' + esc(item.id) + '" data-item-kind="' + esc(item.kind) + '"><span class="continue-art" data-cover-kind="' + coverKind + '" data-cover-id="' + esc(coverId) + '">' + (sample ? imageMarkup(sample.image) : '') + '</span><span class="continue-content"><span class="type-badge">' + (coverKind === 'series' ? 'SERIE' : coverKind === 'live' ? demo ? 'DEMO' : 'DIRECTO' : 'PELICULA') + '</span><strong>' + esc(item.title) + '</strong>' + (actionName === 'recent' ? '<span class="resume-line"><span style="width:' + progress + '%"></span></span>' : '<span class="muted">Ver ficha</span>') + '</span></button>';
    }).join('') + '</div>'; }
    app.innerHTML = header('home') + '<header class="home-header"><h1>Hola, ' + esc(store.state.name) + '</h1><p>Tu biblioteca · <span id="home-update-status" aria-live="polite">' + (demo ? 'Modo demo · clips incluidos' : 'Última actualización: pendiente') + '</span></p>' + accountButton() + '</header><main class="home-content"><div class="home-navigation">' + homeKinds.map(function (type, index) {
      return '<button class="nav-tile" id="tile-' + type + '" data-action="nav-' + type + '"' + (demo ? '' : ' title="Mantén OK para actualizar"') + '><span class="tile-icon">' + icon(type) + '</span><span class="tile-tools">' + icon('refresh') + icon('outward') + '</span><strong>' + titles[index] + '</strong><span id="home-count-' + type + '" class="tile-subtitle">' + homeTileCount(type) + '</span>' + (demo ? '' : '<span class="tile-hold" aria-hidden="true">Mantén OK para actualizar</span>') + '</button>';
    }).join('') + '</div><div class="home-utilities"><button class="utility-tile" id="home-cache" data-action="home-cache">' + icon('clean') + '<span><strong>Liberar caché</strong><small>Administrar almacenamiento</small></span>' + icon('right', 'utility-chevron') + '</button><button class="utility-tile" id="home-settings" data-action="nav-profile">' + icon('settings') + '<span><strong>Ajustes</strong><small>Actualización manual</small></span>' + icon('right', 'utility-chevron') + '</button></div><section class="home-section"><div class="section-heading"><button id="nav-history" data-action="nav-history" class="heading-link">Continuar viendo</button><span class="count-badge">' + recent.length + '</span>' + sectionToggle('continue-toggle', continueExpanded) + '</div>' + (continueExpanded ? recent.length ? strip(recent, 'recent') : '<div class="empty-continue">' + icon('playlist') + '<span>Sin contenido pendiente</span></div>' : '') + '</section><section class="home-section"><div class="section-heading"><button id="nav-list" data-action="nav-list" class="heading-link">Mi lista</button><span class="count-badge">' + store.state.favorites.length + '</span>' + sectionToggle('list-toggle', listExpanded) + '</div>' + (listExpanded && saved.length ? strip(saved, 'saved-item') : '') + '</section></main>' + (demo ? '<div class="demo-note">Modo demo · contenido de muestra</div>' : '');
    homeKinds.forEach(function (type) { if (homeData[type]) { paintHomePosters(type); } });
    if (demo) { artwork(app); }
    focus('tile-live');
    refreshHome(null, true);
  }
  function navigate(next) {
    cancelRequest(); closeDialog(false);
    if (view === 'player') { stopPlayback(); }
    activeItem = null; detail = null; detailData = null; detailOrigin = null; episodeMap = {}; episodeKeys = []; channelList = [];
    catalog = []; searchSource = []; categories = [];
    view = next; section = next; gridIndex = 0; scrollTop = 0; gridStart = -1;
    catalogFilter = 'all'; catalogSort = 'default';
    if (next === 'home') { home(); }
    else if (next === 'profile') { renderProfile(); }
    else if (next === 'list' || next === 'history') {
      searchText = ''; applyCatalogFilters(); renderCatalog();
    } else {
      kind = next === 'live' ? 'live' : next === 'series' ? 'series' : 'vod';
      searchText = ''; loadCategories();
    }
  }
  function loadCategories() {
    cancelRequest(); categories = []; categoryIndex = -1; catalog = []; searchSource = [];
    renderCatalog('Cargando categorías…');
    if (demo) { categories = [{ category_id: 'demo', category_name: 'Clips de muestra' }]; loadCategory(-1); return; }
    var epoch = viewEpoch;
    request = api.categories(kind, function (err, data) {
      if (epoch !== viewEpoch) { return; }
      if (err && err.code === 'AUTH') { renderCatalog(err.message, true); return; }
      categories = err ? [] : data;
      loadCategory(-1);
    });
  }
  function loadCategory(index, returnFocus) {
    var category = index >= 0 ? categories[index] : null;
    if (index >= 0 && !category) { return; }
    cancelRequest(); categoryIndex = index; gridIndex = 0; scrollTop = 0; gridStart = -1; catalog = []; searchSource = [];
    renderCatalog('Cargando catálogo…');
    var epoch = viewEpoch;
    function ready(err, data) {
      if (epoch !== viewEpoch) { return; }
      if (err) {
        var message = err.message;
        if (!category && err.code !== 'AUTH') {
          message = err.code === 'LIMIT' ? 'El catálogo completo supera el límite de esta TV.' : 'No se pudo cargar el catálogo completo. ' + err.message;
          if (categories.length) { message += ' Elige una categoría para seguir.'; }
        }
        renderCatalog(message, true); return;
      }
      searchSource = data; applyCatalogFilters(); renderCatalog();
      if (returnFocus) { focus(returnFocus); }
    }
    if (demo) { ready(null, demoCatalog(kind)); }
    else { request = api.catalog(kind, category ? category.category_id : null, ready); }
  }
  function title() { return { live: 'TV en directo', vod: 'Películas', series: 'Series', list: 'Mi lista', history: 'Historial', search: 'Buscar' }[section] || 'Catálogo'; }
  function catalogLabel(category) {
    if (searchText) { return 'Resultados de búsqueda'; }
    if (category) { return 'Categoría: ' + category.category_name; }
    if (catalogFilter === 'recent') { return 'Novedades para ti'; }
    if (catalogFilter === 'favorites') { return 'Favoritos'; }
    if (catalogFilter === 'history') { return 'Retoma tu contenido'; }
    return 'Todo el catálogo';
  }
  function applyCatalogFilters() {
    var data, query = searchText.toLowerCase();
    if (view === 'list' || view === 'history') {
      data = (view === 'list' ? store.state.favorites : store.state.history).slice(0);
      if (demo) { data = data.map(function (item) { return demoItem(item.kind, item.id); }).filter(function (item) { return !!item; }); }
    } else {
      data = searchSource.slice(0);
      if (catalogFilter === 'favorites') { data = data.filter(function (item) { return store.hasStar(item); }); }
      if (catalogFilter === 'history') { data = data.filter(function (item) { return store.state.history.some(function (saved) { return item.id === saved.id && item.kind === saved.kind; }); }); }
      if (catalogFilter === 'recent') {
        if (data.some(function (item) { return Number(item.added) > 0; })) { data.sort(function (a, b) { return (Number(b.added) || 0) - (Number(a.added) || 0); }); }
        data = data.slice(0, 30);
      }
      if (query) { data = data.filter(function (item) { return item.title.toLowerCase().indexOf(query) >= 0; }); }
    }
    if (catalogSort === 'name') { data.sort(function (a, b) { return a.title.localeCompare(b.title); }); }
    if (catalogSort === 'added') { data.sort(function (a, b) { return (Number(b.added) || 0) - (Number(a.added) || 0); }); }
    catalog = data;
  }
  function gridMetrics() { return kind === 'live' && view !== 'list' && view !== 'history' ? { columns: 8, width: 131.25, height: 111.25, strideX: 145.25, strideY: 125.25, limit: 40 } : { columns: 6, width: 179.667, height: 349.5, strideX: 193.667, strideY: 363.5, limit: 18 }; }
  function chipsHtml(unavailable) {
    var html = '', count, selected = categoryIndex, global = selected < 0, start = Math.max(0, Math.min(selected - 1, categories.length - 3));
    var filters = kind === 'live' ? [['all', 'Todo'], ['favorites', 'Favoritos']] : [['recent', 'Recién añadido'], ['all', 'Todo'], ['favorites', 'Favoritos'], ['history', 'Continuar viendo']];
    filters.forEach(function (item) {
      count = null;
      if (global && !unavailable) {
        if (item[0] === 'recent') { count = Math.min(30, searchSource.length); }
        else if (item[0] === 'favorites') { count = searchSource.filter(function (entry) { return store.hasStar(entry); }).length; }
        else if (item[0] === 'history') { count = searchSource.filter(function (entry) { return store.state.history.some(function (saved) { return entry.id === saved.id && entry.kind === saved.kind; }); }).length; }
        else { count = searchSource.length; }
      }
      html += '<button id="filter-' + item[0] + '" class="category-chip' + (global && catalogFilter === item[0] ? ' selected' : '') + '" data-action="catalog-filter" data-filter="' + item[0] + '"' + (unavailable ? ' disabled' : '') + '>' + item[1] + (count === null ? '' : '<span>' + count + '</span>') + '</button>';
    });
    categories.slice(start, start + 3).forEach(function (category, index) {
      html += '<button class="category-chip provider-chip' + (start + index === selected ? ' selected' : '') + '" data-action="choose-category" data-index="' + (start + index) + '" title="' + esc(category.category_name) + '">' + esc(category.category_name) + '</button>';
    });
    return html + '<button id="category-button" class="category-chip more-categories" data-action="category" aria-label="Más categorías" title="Más categorías"' + (categories.length ? '' : ' disabled') + '>' + icon('more') + '</button>';
  }
  function renderCatalog(message, retry) {
    stopArtwork(); cancelCatalogFrame(); gridStart = -1;
    var scoped = view === 'search', local = view === 'list' || view === 'history', category = categories[categoryIndex], metrics = gridMetrics();
    var resultsLabel = catalogLabel(category);
    var emptyLabel = local ? view === 'list' ? 'Mi lista está vacía' : 'Aún no hay historial' : 'Sin resultados';
    var emptyAction = retry ? button('catalog-retry', 'Reintentar') : local ? button('catalog-explore', 'Explorar películas', 'nav-vod') : !message && searchSource.length ? '<p>Prueba otro título o elige una categoría diferente.</p>' + button('catalog-reset', 'Ver todo el catálogo') : '';
    app.innerHTML = header(section) + '<section class="catalog-panel' + (kind === 'live' && !local ? ' live-panel' : '') + '">' + toolbar(kind === 'live' && !local ? 'TV en Vivo' : title(), local ? view === 'list' ? 'list' : 'history' : kind, !!message, local) +
      (!local ? '<form id="search-form" class="catalog-search" role="search" aria-label="Buscar contenido" data-native-input="search-input" tabindex="' + (message ? '-1" aria-disabled="true' : '0') + '"><span class="search-symbol">' + icon('search') + '</span><input id="search-input" tabindex="-1" maxlength="160" aria-label="' + (category ? 'Buscar en la categoría seleccionada' : 'Buscar en el catálogo completo') + '" placeholder="Buscar ' + (kind === 'live' ? 'canales' : kind === 'series' ? 'series' : 'películas') + '..." value="' + esc(searchText) + '"' + (message ? ' disabled' : '') + '>' + (searchText && !message ? iconButton('search-clear', 'Limpiar búsqueda', 'close') : '') + (scoped ? button('search-kind', 'Tipo') : '') + '</form><nav class="category-bar" aria-label="Filtros y categorías">' + chipsHtml(!!message) + '</nav>' : '') +
      '<div class="results-bar"><strong id="results-label">' + esc(local ? title() : resultsLabel) + '</strong><span id="results-count">' + catalog.length + ' ' + (local ? 'contenidos' : kind === 'live' ? 'canales' : kind === 'series' ? 'series' : 'contenidos') + '</span>' + (!local && category ? '<small class="scope-note" title="Búsqueda en esta categoría">En ' + esc(category.category_name) + '</small>' : '') + '</div></section><main id="catalog" class="catalog' + (kind === 'live' && !local ? ' live-catalog' : '') + (local ? ' local-catalog' : '') + '" aria-label="Catálogo">' +
      (message || !catalog.length ? '<div class="empty">' + icon('search') + '<h2>' + esc(message || emptyLabel) + '</h2>' + emptyAction + '</div>' : '<div id="grid-spacer" class="grid-spacer" style="height:' + (Math.ceil(catalog.length / metrics.columns) * metrics.strideY) + 'px"></div>') + '</main>';
    var container = el('catalog');
    container.onscroll = function () {
      scrollTop = container.scrollTop;
      if (frameTimer === null) {
        frameTimer = root.setTimeout(function () {
          frameTimer = null;
          if (container === el('catalog')) { renderWindow(true); }
        }, 16);
      }
    };
    container.scrollTop = scrollTop;
    renderWindow();
    if (message) { focus(retry ? 'catalog-retry' : 'nav-' + section); }
    else if (scoped) { focus('search-input'); }
    else if (catalog.length) { focusCard(gridIndex); }
    else { focus(el('catalog-explore') || el('category-button') || el('catalog-back')); }
  }
  function cancelCatalogFrame() {
    if (frameTimer !== null) { root.clearTimeout(frameTimer); frameTimer = null; }
  }
  function renderWindow(keepVisibleFocus) {
    var spacer = el('grid-spacer'), container = el('catalog'); if (!spacer || !container) { return; }
    var metrics = gridMetrics(), top = container.scrollTop, bottom = top + container.clientHeight;
    var start = Math.floor(top / metrics.strideY) * metrics.columns;
    var visibleEnd = Math.ceil((bottom - 4) / metrics.strideY) * metrics.columns;
    var end = Math.min(Math.max(start + metrics.limit, visibleEnd), catalog.length);
    var active = document.activeElement, index = active && spacer.contains(active) ? Number(active.getAttribute('data-index')) : -1;
    if (start !== gridStart || end !== gridEnd) { updateCards(spacer, metrics, start, end); }
    if (keepVisibleFocus && index >= 0) {
      var cardTop = Math.floor(index / metrics.columns) * metrics.strideY + 4;
      if (!spacer.contains(active) || cardTop + metrics.height <= top || cardTop >= bottom) {
        var visibleRow = Math.max(0, Math.ceil((top - 4) / metrics.strideY));
        var next = Math.min(end - 1, visibleRow * metrics.columns + index % metrics.columns);
        focus('card-' + next);
        if (container.scrollTop !== top) { container.scrollTop = top; }
      }
    }
  }
  function updateCards(spacer, metrics, start, end) {
    var before = '', after = '', child = spacer.firstElementChild, next, index, first, i, item, saved, progress, html;
    while (child) {
      next = child.nextElementSibling;
      index = Number(child.getAttribute('data-index'));
      if (index < start || index >= end) {
        // Clear pending image sources while connected. Blink can retain the
        // detached card if its in-flight image loses src after removal.
        for (i = artworkTasks.length - 1; i >= 0; i -= 1) {
          if (child.contains(artworkTasks[i].node)) { artworkTasks[i].cancel(); }
        }
        spacer.removeChild(child);
      }
      child = next;
    }
    artworkQueue = artworkQueue.filter(function (entry) { return spacer.contains(entry.node); });
    first = spacer.firstElementChild ? Number(spacer.firstElementChild.getAttribute('data-index')) : end;
    for (i = start; i < end; i += 1) {
      if (el('card-' + i)) { continue; }
      item = catalog[i];
      saved = store.state.history.filter(function (entry) { return item.id === entry.id && item.kind === entry.kind; })[0];
      progress = saved && saved.durationMs > 0 ? Math.min(100, saved.positionMs / saved.durationMs * 100) : 0;
      html = '<button class="card' + (item.kind === 'live' && metrics.columns === 8 ? ' live' : '') + '" id="card-' + i + '" data-action="card" data-index="' + i + '" style="left:' + ((i % metrics.columns) * metrics.strideX) + 'px;top:' + (Math.floor(i / metrics.columns) * metrics.strideY + 4) + 'px;width:' + metrics.width + 'px;height:' + metrics.height + 'px" aria-label="' + esc(item.title) + '" title="Mantén OK para cambiar Favoritos"><span class="poster">' + imageMarkup(item.image) + (item.kind === 'live' ? '<span class="live-badge">' + (demo ? 'DEMO' : '● LIVE') + '</span>' : item.rating ? '<span class="rating-badge">' + icon('star') + esc(item.rating) + '</span>' : '') + (store.hasStar(item) ? '<span class="starred-badge" aria-label="Favorito">' + icon('star') + '</span>' : '') + '<span class="poster-play">' + icon('play') + '</span></span><span class="card-progress"><span style="width:' + progress + '%"></span></span><span class="card-info"><span class="title">' + esc(item.title) + '</span>' + (item.kind === 'live' ? '' : '<span class="card-meta">' + esc((item.year ? String(item.year).slice(0, 4) + ' · ' : '') + (item.kind === 'series' ? 'Serie' : 'Película')) + '</span>') + '</span></button>';
      if (i < first) { before += html; } else { after += html; }
    }
    if (before) { spacer.insertAdjacentHTML('afterbegin', before); }
    if (after) { spacer.insertAdjacentHTML('beforeend', after); }
    gridStart = start; gridEnd = end;
    artwork(spacer);
  }
  function focusCard(index) {
    if (!catalog.length) { return; } gridIndex = Math.max(0, Math.min(index, catalog.length - 1));
    var metrics = gridMetrics(), container = el('catalog'), top = Math.floor(gridIndex / metrics.columns) * metrics.strideY + 4;
    if (top < container.scrollTop) { container.scrollTop = top; }
    else if (top + metrics.height > container.scrollTop + container.clientHeight) { container.scrollTop = top + metrics.height - container.clientHeight; }
    scrollTop = container.scrollTop; renderWindow(); focus('card-' + gridIndex);
  }
  function filterSearch(keepInput) {
    if (searchText && catalogFilter === 'recent') { catalogFilter = 'all'; }
    applyCatalogFilters();
    gridIndex = 0; scrollTop = 0;
    if (keepInput && el('catalog') && el('search-input')) {
      var metrics = gridMetrics(), container = el('catalog'); stopArtwork(); cancelCatalogFrame(); gridStart = -1;
      container.scrollTop = 0; container.innerHTML = catalog.length ? '<div id="grid-spacer" class="grid-spacer" style="height:' + (Math.ceil(catalog.length / metrics.columns) * metrics.strideY) + 'px"></div>' : '<div class="empty"><h2>Sin resultados</h2><p>Prueba otro título o elige una categoría diferente.</p></div>';
      text('results-label', catalogLabel(categories[categoryIndex])); text('results-count', catalog.length + ' ' + (kind === 'live' ? 'canales' : kind === 'series' ? 'series' : 'contenidos'));
      var filters = document.querySelectorAll('.category-chip[data-filter]'), i;
      for (i = 0; i < filters.length; i += 1) { filters[i].className = 'category-chip' + (categoryIndex < 0 && filters[i].getAttribute('data-filter') === catalogFilter ? ' selected' : ''); }
      renderWindow();
    } else { renderCatalog(); if (catalog.length) { focusCard(0); } }
  }
  function snapshot() { var container = el('catalog'); return { view: view, section: section, kind: kind, catalog: catalog, categories: categories, categoryIndex: categoryIndex, gridIndex: gridIndex, scrollTop: container ? container.scrollTop : scrollTop, searchText: searchText, searchSource: searchSource, catalogFilter: catalogFilter, catalogSort: catalogSort }; }
  function restore(state) {
    cancelRequest(); view = state.view; section = state.section; kind = state.kind; catalog = state.catalog; categories = state.categories;
    categoryIndex = state.categoryIndex; gridIndex = state.gridIndex; scrollTop = state.scrollTop; searchText = state.searchText; searchSource = state.searchSource;
    catalogFilter = state.catalogFilter || 'all'; catalogSort = state.catalogSort || 'default';
    if (view === 'list' || view === 'history') { applyCatalogFilters(); }
    if (view === 'home') { home(); }
    else { renderCatalog(); focusCard(gridIndex); }
  }
  function openItem(item) {
    if (demo) { item = demoItem(item.kind, item.id); if (!item) { return; } }
    if (item.kind === 'live') {
      channelList = demo ? demoCatalog('live') : catalog.filter(function (candidate) { return candidate.kind === 'live'; });
      startPlayback(item, snapshot()); return;
    }
    if (item.kind === 'episode') { startPlayback(item, snapshot()); return; }
    detailOrigin = snapshot(); detail = item; detailData = null; episodeMap = {}; episodeKeys = []; season = ''; episodePage = 0;
    cancelRequest(); view = 'detail'; renderDetail(true);
    if (demo) { detailData = demoDetail(item); prepareEpisodes(); renderDetail(); return; }
    var epoch = viewEpoch;
    request = api.info(item, function (err, data) {
      if (epoch !== viewEpoch) { return; }
      if (err) { toast(err.message); renderDetail(false, err.message); return; }
      detailData = data || {}; prepareEpisodes(); renderDetail();
    });
  }
  function groupEpisodes(data) {
    var episodes = data && data.episodes, groups = Object.create(null);
    if (!episodes || typeof episodes !== 'object') { return groups; }
    function add(key, episode) {
      if (!episode || typeof episode !== 'object' || !/^[\w-]{1,96}$/.test(String(episode.id || ''))) { return; }
      if (!groups[key]) { groups[key] = []; }
      groups[key].push(episode);
    }
    Object.keys(episodes).forEach(function (key) {
      var value = episodes[key];
      if (Array.isArray(value)) { value.forEach(function (episode) { add(key, episode); }); }
      else if (Array.isArray(episodes) && value) { add(String(value.season == null ? 1 : value.season), value); }
    });
    Object.keys(groups).forEach(function (key) {
      groups[key].sort(function (a, b) { return (Number(a.episode_num) || 0) - (Number(b.episode_num) || 0); });
    });
    return groups;
  }
  function prepareEpisodes() {
    episodeMap = groupEpisodes(detailData);
    episodeKeys = Object.keys(episodeMap).sort(function (a, b) { return (Number(a) || 0) - (Number(b) || 0); });
    season = episodeKeys[0] || '';
  }
  function episodeItem(episode, series) {
    if (demo) { return demoItem('episode', episode.id); }
    var info = episode.info || {};
    var item = C.services.normalize({ id: episode.id, title: episode.title || series.title, container_extension: episode.container_extension,
      movie_image: info.movie_image || series.image }, 'episode');
    item.seriesId = series.id;
    return item;
  }
  function renderDetail(loading, failure) {
    stopArtwork();
    var info = detailData && detailData.info || {}, movie = detailData && detailData.movie_data || {}, plot = info.plot || info.description || detail.plot || 'Descripción no disponible.';
    detail = { id: detail.id, kind: detail.kind, title: detail.title, image: detail.image || C.services.normalize(info, detail.kind).image, extension: movie.container_extension || detail.extension,
      year: info.releasedate || info.release_date || detail.year, rating: info.rating || detail.rating, plot: plot };
    var backdrop = Array.isArray(info.backdrop_path) ? info.backdrop_path[0] : '', isSeries = detail.kind === 'series';
    var metadata = [detail.year ? String(detail.year).slice(0, 4) : '', detail.rating ? '★ ' + detail.rating : '', info.genre || '', isSeries ? episodeKeys.length ? episodeKeys.length + ' temporadas' : '' : info.duration || ''];
    app.innerHTML = '<header class="detail-toolbar">' + iconButton('detail-back', 'Volver', 'back') + '<strong>NEXO</strong><div class="detail-toolbar-actions">' + iconButton('detail-home', 'Inicio', 'home', 'nav-home') + iconButton('nav-search', 'Buscar contenido', 'search', 'detail-search') + accountButton() + '</div></header><main class="detail-scroll"><section class="detail-hero">' + (profile.animations && /^https?:\/\//i.test(backdrop) ? imageMarkup(backdrop, 'detail-backdrop') : '') + '<div class="hero-shade"></div><div class="hero-frame frame-tl"></div><div class="hero-frame frame-tr"></div><div class="hero-frame frame-bl"></div><div class="hero-frame frame-br"></div><div class="poster-large"><span class="placeholder">' + icon('movie') + '</span>' + imageMarkup(detail.image) + '</div><div class="detail-info"><h1>' + esc(detail.title) + '</h1><div class="detail-metadata">' + metadata.filter(function (value) { return value; }).map(function (value) { return '<span>' + esc(value) + '</span>'; }).join('') + '</div><div class="detail-actions">' +
      (isSeries ? '<button id="detail-season-play" data-action="detail-season-play" class="primary"' + (loading || !(episodeMap[season] || []).length ? ' disabled' : '') + '>' + icon('play') + 'Reproducir temporada</button>' : '<button id="detail-play" data-action="detail-play" class="primary"' + (loading ? ' disabled' : '') + '>' + icon('play') + esc(loading ? 'Cargando ficha…' : 'Reproducir') + '</button>' + (store.resume(detail) > 0 ? '<button id="detail-continue" data-action="detail-continue">' + icon('history') + 'Continuar viendo</button>' : '')) + '<button id="detail-favorite" data-action="detail-favorite">' + icon('list') + (store.hasFavorite(detail) ? 'Quitar de Mi lista' : 'Agregar a Mi lista') + '</button>' + (isSeries && season ? '<div class="season-footer"><button id="season-button" data-action="season">Temporada ' + esc(season) + icon('down') + '</button></div>' : '') + '</div>' + (failure ? '<p class="error-text">' + esc(failure) + '</p>' : '') + '</div></section><section class="detail-description"><h2>Sinopsis</h2><p tabindex="0" id="detail-plot">' + esc(plot) + '</p>' + (info.director ? '<p class="credits"><strong>Director:</strong> ' + esc(info.director) + '</p>' : '') + (info.cast ? '<p class="credits"><strong>Reparto:</strong> ' + esc(info.cast) + '</p>' : '') + (isSeries ? '<h2>Episodios</h2><div id="episodes" class="episodes">' + episodesHtml() + '</div>' : '') + '<button id="detail-top" data-action="detail-top">' + icon('up') + 'Volver arriba</button>' + '</section></main>';
    artwork(app);
    focus(loading ? 'detail-back' : isSeries ? (episodeMap[season] || []).length ? 'detail-season-play' : 'detail-favorite' : 'detail-play');
  }
  function episodesHtml() {
    var episodes = episodeMap[season] || [], start = episodePage * 10;
    return episodes.slice(start, start + 10).map(function (episode, index) {
      return '<button id="episode-' + (start + index) + '" data-action="episode" data-index="' + (start + index) + '">' + esc((episode.episode_num ? 'E' + episode.episode_num + ' · ' : '') + (episode.title || 'Episodio')) + '</button>';
    }).join('') + (start > 0 ? button('episodes-prev', 'Episodios anteriores') : '') + (start + 10 < episodes.length ? button('episodes-next', 'Más episodios') : '');
  }
  function expiry() {
    if (demo) { return 'Catálogo sin cuenta'; }
    if (user.exp_date === null || String(user.exp_date) === '0') { return '∞ · Sin fecha de vencimiento'; }
    var seconds = Number(user.exp_date); if (!(seconds > 0)) { return 'Vigencia no informada por el proveedor'; }
    return Math.max(0, Math.ceil((seconds * 1000 - Date.now()) / 86400000)) + ' días disponibles';
  }
  function renderProfile() {
    app.innerHTML = header('profile') + '<section class="catalog-panel settings-panel"><header class="catalog-toolbar">' + iconButton('settings-back', 'Volver al inicio', 'back', 'nav-home') + '<h1>Ajustes</h1></header></section><main class="profile settings-list"><h2 class="settings-heading">Cuentas</h2><button id="profile-edit" data-action="profile-edit" class="settings-account">' + avatarMarkup(store.state.avatarId, 42) + '<span class="settings-account-copy"><strong>' + esc(store.state.name) + '</strong><span>' + (demo ? 'Contenido local' : 'Xtream Codes') + '</span><small>' + esc(expiry()) + '</small></span><span class="account-active">Activa</span>' + icon('edit', 'settings-trailing') + '</button><button id="logout" data-action="logout" class="settings-action">' + icon('logout') + '<span>' + (demo ? 'Salir del modo demo' : 'Cambiar cuenta') + '</span></button><h2 class="settings-heading">Reproducción</h2><button id="format" data-action="format" class="settings-tile"' + (demo ? ' disabled' : '') + '>' + icon('live') + '<span><strong>Formato de TV en directo</strong><small>' + (demo ? 'La demo usa clips incluidos en la app.' : 'Elige el formato que permite tu televisor y proveedor.') + '</small></span><span class="settings-value">' + (demo ? 'MP4' : store.state.liveFormat === 'ts' ? 'MPEG-TS' : 'HLS') + '</span></button><h2 class="settings-heading">Almacenamiento</h2><button id="settings-cache" data-action="home-cache" class="settings-tile">' + icon('clean') + '<span><strong>Liberar caché temporal</strong><small>Conserva tu perfil, Mi lista e historial.</small></span>' + icon('right', 'settings-trailing') + '</button><div class="settings-storage">Mi lista: ' + store.state.favorites.length + '/100 · Favoritos: ' + store.state.starred.length + '/100 · Historial: ' + store.state.history.length + '/60</div><h2 class="settings-heading">Ayuda</h2><button id="profile-diagnostics" data-action="profile-diagnostics" class="settings-tile">' + icon('info') + '<span><strong>Ayuda y diagnóstico</strong><small>Información del reproductor y del televisor.</small></span>' + icon('right', 'settings-trailing') + '</button><p class="settings-version">NEXO TV 1.0.0</p></main>';
    focus('profile-edit');
  }
  function profileDialog() {
    profileAvatar = Math.max(0, Math.min(7, Number(store.state.avatarId) || 0));
    profileAccess = !demo && api.getAccess ? api.getAccess() : null; profileSaving = false;
    function field(id, label, image, password) {
      return '<div class="profile-name-field" tabindex="0" data-native-input="' + id + '" aria-label="' + label + '">' + icon(image) + '<label for="' + id + '">' + label + '</label><input id="' + id + '" tabindex="-1" type="' + (password ? 'password' : id === 'profile-server' ? 'url' : 'text') + '" maxlength="' + (id === 'profile-server' ? 2048 : password ? 512 : id === 'profile-user' ? 256 : 60) + '" autocomplete="off"' + (id === 'profile-name' ? '' : ' autocorrect="off" autocapitalize="none" spellcheck="false"') + '>' + icon('edit', 'field-edit') + '</div>';
    }
    openDialog('Editar perfil', '<div class="profile-editor-content"><div id="profile-preview">' + avatarMarkup(profileAvatar, 76) + '</div>' + field('profile-name', 'Nombre del perfil', 'badge') + (profileAccess ? field('profile-server', 'Servidor', 'server') + field('profile-user', 'Usuario', 'user') + field('profile-password', 'Contraseña', 'lock', true) + '<div class="password-action"><button type="button" id="profile-password-toggle" data-action="profile-password-toggle">' + icon('visibility') + '<span>Mostrar contraseña</span></button></div>' : '') + '<div class="avatar-choices" aria-label="Avatar del perfil">' + avatarPresets.map(function (preset, index) {
      return '<button type="button" id="avatar-option-' + index + '" data-action="profile-avatar" data-index="' + index + '" class="avatar-option' + (index === profileAvatar ? ' selected' : '') + '" aria-label="Avatar: ' + preset[3] + '" aria-pressed="' + (index === profileAvatar ? 'true' : 'false') + '">' + avatarMarkup(index, 48) + '</button>';
    }).join('') + '</div><p id="profile-error" class="error-text" role="alert"></p></div>', function () {
      profileEpoch += 1; if (profileRequest && profileRequest.cancel) { profileRequest.cancel(); } profileRequest = null; profileSaving = false;
      ['profile-server', 'profile-user', 'profile-password'].forEach(function (id) { if (el(id)) { el(id).value = ''; } }); profileAccess = null;
    });
    modal.className = 'profile-modal'; modal.querySelector('.dialog').className = 'dialog profile-editor' + (profileAccess ? ' has-access' : '');
    var cancel = el('dialog-close'); cancel.id = 'profile-cancel'; cancel.textContent = 'Cancelar'; cancel.className = 'profile-cancel';
    cancel.insertAdjacentHTML('afterend', '<button type="button" id="profile-save" data-action="profile-save" class="primary">' + icon('save') + 'Guardar</button>');
    el('profile-name').value = store.state.name;
    /* Access stays in memory and input properties; never serialized in markup or storage. */
    if (profileAccess) { el('profile-server').value = profileAccess.base; el('profile-user').value = profileAccess.username; el('profile-password').value = profileAccess.password; }
    focus('profile-name');
  }
  function profileMessage(message) {
    text('profile-error', message); var content = modal.querySelector('.profile-editor-content');
    if (content) { content.scrollTop = Math.max(0, content.scrollHeight - content.clientHeight); }
  }
  function saveProfile() {
    if (profileSaving) { return; }
    var profileName = el('profile-name').value.replace(/^\s+|\s+$/g, '').slice(0, 60), returnFocus = modalFocus, changed = false, candidate, previousState = store.state;
    if (!profileName) { profileMessage('Completa los datos del perfil y del servidor.'); focus('profile-name'); return; }
    if (profileAccess) {
      candidate = { base: C.services.normalizeBase(el('profile-server').value), username: el('profile-user').value.replace(/^\s+|\s+$/g, ''), password: el('profile-password').value };
      if (!candidate.base || !candidate.username || !candidate.password) { profileMessage('Completa los datos del perfil y del servidor.'); return; }
      changed = candidate.base !== profileAccess.base || candidate.username !== profileAccess.username || candidate.password !== profileAccess.password;
    }
    function commit(info) {
      if (changed) {
        user = info; store = C.services.createStore(localStorageSafe(), api.namespace());
        store.state.favorites = previousState.favorites.slice(0); store.state.starred = previousState.starred.slice(0);
        store.state.history = previousState.history.slice(0); store.state.liveFormat = previousState.liveFormat;
      }
      store.state.name = profileName; store.state.avatarId = profileAvatar;
      var savedProfile = store.save(); closeDialog(false);
      if (changed) { navigate('home'); }
      else if (view === 'home') { home(); } else if (view === 'profile') { renderProfile(); } else if (view === 'detail') { renderDetail(); }
      focus(returnFocus); toast(savedProfile ? 'Perfil guardado.' : 'No hay espacio para guardar el perfil.');
    }
    if (!changed) { commit(); return; }
    profileSaving = true; var epoch = profileEpoch;
    function busy(value) {
      var nodes = modal.querySelectorAll('input, .avatar-option, #profile-password-toggle, #profile-save'), i;
      for (i = 0; i < nodes.length; i += 1) { nodes[i].disabled = value; }
      el('profile-save').innerHTML = icon('save') + (value ? 'Guardando…' : 'Guardar');
    }
    busy(true); profileMessage('Validando acceso…');
    var handle = api.updateAccess(candidate, function (err, info) {
      if (epoch !== profileEpoch) { return; } profileRequest = null; profileSaving = false;
      if (err) { busy(false); profileMessage('No se pudo validar el acceso. Revisa servidor, usuario y contraseña. Tus datos anteriores se conservan.'); focus('profile-save'); return; }
      commit(info);
    });
    if (profileSaving && epoch === profileEpoch) { profileRequest = handle; }
  }
  function time(ms) { var seconds = Math.floor(Math.max(0, Number(ms) || 0) / 1000), minutes = Math.floor(seconds / 60); return (minutes >= 60 ? Math.floor(minutes / 60) + ':' + ('0' + minutes % 60).slice(-2) : String(minutes)) + ':' + ('0' + seconds % 60).slice(-2); }
  function saveProgress() {
    if (activeItem && store) {
      var positionMs = engine.position(), durationMs = engine.duration();
      if (positionMs > 0) { lastPositionMs = positionMs; } if (durationMs > 0) { lastDurationMs = durationMs; }
      store.remember(activeItem, lastPositionMs, lastDurationMs);
    }
  }
  function stopPlayback() {
    root.clearInterval(saveTimer); root.clearTimeout(chromeTimer); saveTimer = null;
    if (engine) { saveProgress(); engine.stop(); }
    document.body.className = profile.tier + (profile.animations ? '' : ' reduced');
  }
  function startPlayback(item, origin, resumeOverride, episodes) {
    if (document.hidden || document.webkitHidden) { return; }
    var sample = demo && demoItem(item.kind, item.id);
    if (demo && !sample) { return; }
    var previousSeries = activeItem && activeItem.kind === 'episode' ? activeItem.seriesId : '';
    stopPlayback(); closeDialog(false); cancelRequest(); activeItem = item; playerOrigin = origin || playerOrigin;
    if (item.kind !== 'episode' || !item.seriesId || item.seriesId !== previousSeries || (playerEpisodes && playerEpisodes.loading)) { playerEpisodes = null; }
    if (episodes) { playerEpisodes = { items: episodes }; }
    lastPositionMs = item.kind === 'live' ? 0 : typeof resumeOverride === 'number' ? resumeOverride : store.resume(item); lastDurationMs = 0;
    paused = false; playerFailed = false; suspended = false; view = 'player';
    document.body.className = profile.tier + ' playing';
    var avplay = profile.platform === 'tizen' && !demo;
    el('av-player').style.display = avplay ? 'block' : 'none';
    el('video-player').style.display = avplay ? 'none' : 'block';
    var live = item.kind === 'live', list = playlistItems(), position = 0, i;
    for (i = 0; i < list.length; i += 1) { if (list[i].id === item.id) { position = i; break; } }
    app.innerHTML = '<div id="player-status" class="player-status" role="status"><span id="player-status-text">Abriendo contenido…</span><div id="player-error-actions" style="display:none">' + button('player-retry', live ? 'Recargar canal' : 'Reintentar', null, 'primary') + button('player-diagnostics', 'Detalles del error') + '</div></div><div id="player-chrome" class="player-chrome' + (live ? ' live-player' : '') + '"><div class="player-top">' + iconButton('player-back', 'Volver', 'back') + '<h2>' + esc(item.title) + '</h2></div>' + (!live ? '<div class="player-timeline"><div class="timeline-track"><span id="player-progress-fill"></span></div><input type="range" id="player-progress" min="0" max="100" step="0.1" value="0" aria-label="Posición de reproducción"><div id="player-time">0:00 / 0:00</div></div>' : '<span id="player-time" class="sr-only">EN DIRECTO</span>') + '<div class="player-bottom"><div class="player-channel-info">' + (live ? '<span class="channel-number">' + (position + 1) + '</span>' : '') + '<span class="channel-emblem">' + icon('live') + '</span><div><strong>' + esc(item.title) + '</strong><small>NEXO · ' + (live ? 'Canal ' + (position + 1) + (demo ? ' · Clip de muestra' : ' · En vivo') : item.kind === 'episode' ? 'Serie' : 'Película') + '</small></div></div><div class="player-transport">' + iconButton('player-prev', live ? 'Canal anterior' : 'Anterior', 'previous', null, 'transport-secondary', list.length < 2) + (!live ? iconButton('player-rewind', 'Regresar 30 segundos', 'rewind', null, 'transport-secondary') + iconButton('player-toggle', 'Pausar', 'pause', null, 'transport-primary') + iconButton('player-forward', 'Adelantar 30 segundos', 'forward', null, 'transport-secondary') : '') + iconButton('player-next', live ? 'Canal siguiente' : 'Siguiente', 'next', null, 'transport-secondary', list.length < 2) + '</div><div class="player-tools">' + (live || item.kind === 'episode' ? iconButton('player-playlist', live ? 'Canales' : 'Episodios', live ? 'playlist' : 'series') : '') + iconButton('player-subtitles', 'Subtítulos', 'subtitles') + iconButton('player-audio', 'Audio', 'audio') + iconButton('player-aspect', 'Relación de aspecto', 'aspect') + '</div></div></div>';
    focus(live ? list.length > 1 ? 'player-next' : 'player-back' : 'player-toggle');
    engine.open({ url: sample ? 'assets/demo/' + sample.id + '.mp4' : api.url(item, store.state.liveFormat),
      localDemo: !!sample, isLive: live && !sample, startPositionMs: lastPositionMs });
    if (engine.state() !== 'idle') { saveTimer = root.setInterval(saveProgress, 10000); }
    if (item.kind === 'episode' && item.seriesId && !playerEpisodes) { loadPlayerEpisodes(item); }
  }
  function playerEvent(event) {
    C.diagnostics.record(event);
    if (view !== 'player') { return; }
    var status = el('player-status');
    if (event.type === 'playing') { playerFailed = false; paused = false; status.style.display = 'none'; toggleLabel('Pausar'); showChrome(); }
    if (event.type === 'loading') { status.style.display = 'block'; text('player-status-text', 'Preparando reproducción…'); }
    if (event.type === 'error') {
      saveProgress(); root.clearInterval(saveTimer); saveTimer = null;
      playerFailed = true; status.style.display = 'block'; text('player-status-text', demo ? 'El televisor no pudo reproducir el clip incluido.' : 'No se pudo reproducir. Revisa tu cuenta, conexión y el formato.'); el('player-error-actions').style.display = 'block';
      showChrome(); focus('player-retry');
    }
    if (event.type === 'position') {
      if (event.positionMs >= 0) { lastPositionMs = event.positionMs; } if (event.durationMs > 0) { lastDurationMs = event.durationMs; }
      text('player-time', activeItem.kind === 'live' ? demo ? 'DEMO' : 'EN DIRECTO' : time(event.positionMs) + ' / ' + time(event.durationMs));
      if (el('player-progress')) { el('player-progress').value = event.durationMs > 0 ? event.positionMs / event.durationMs * 100 : 0; }
      if (el('player-progress-fill')) { el('player-progress-fill').style.width = (event.durationMs > 0 ? Math.min(100, event.positionMs / event.durationMs * 100) : 0) + '%'; }
    }
    if (event.type === 'ended') {
      saveProgress(); engine.stop(); playerFailed = true; status.style.display = 'block';
      text('player-status-text', demo ? 'El clip de muestra terminó.' : 'La reproducción ha terminado.');
      el('player-error-actions').style.display = 'block';
      if (demo) { text('player-retry', 'Reproducir de nuevo'); el('player-diagnostics').style.display = 'none'; }
      showChrome(); focus(demo ? 'player-retry' : 'player-back');
    }
  }
  function showChrome() {
    var chrome = el('player-chrome'); if (!chrome) { return; } chrome.style.display = 'block'; root.clearTimeout(chromeTimer);
    if (!paused && !playerFailed && !suspended) { chromeTimer = root.setTimeout(function () { if (modal.style.display === 'none') { chrome.style.display = 'none'; } }, 6000); }
  }
  function leavePlayer() {
    var origin = playerOrigin; stopPlayback(); activeItem = null; playerEpisodes = null;
    if (origin && origin.detail) { cancelRequest(); view = 'detail'; renderDetail(); }
    else if (origin) { restore(origin); }
    else { navigate('home'); }
  }
  function switchChannel(delta) {
    if (suspended || !activeItem || activeItem.kind !== 'live' || channelList.length < 2) { return; }
    var index = -1, i; for (i = 0; i < channelList.length; i += 1) { if (channelList[i].id === activeItem.id) { index = i; break; } }
    startPlayback(channelList[(index + delta + channelList.length) % channelList.length]);
  }
  function playlistItems() {
    if (!activeItem) { return []; }
    if (activeItem.kind === 'live') { return channelList; }
    return playerEpisodes ? playerEpisodes.items : [];
  }
  function loadPlayerEpisodes(item) {
    var epoch = viewEpoch;
    playerEpisodes = { items: [], loading: true };
    function ready(err, data) {
      if (view !== 'player' || viewEpoch !== epoch || activeItem !== item) { return; }
      var groups = groupEpisodes(data), selected = [], key;
      for (key in groups) {
        if (groups[key].some(function (episode) { return String(episode.id) === item.id; })) { selected = groups[key]; break; }
      }
      var info = data && data.info || {};
      var series = { id: item.seriesId, title: info.name || item.title, image: C.services.normalize(info, 'series').image || item.image };
      playerEpisodes = {
        items: selected.map(function (episode) { return episodeItem(episode, series); }),
        error: err ? 'No se pudo cargar la lista de episodios. ' + err.message : ''
      };
      el('player-prev').disabled = playerEpisodes.items.length < 2;
      el('player-next').disabled = playerEpisodes.items.length < 2;
      if (el('playlist-episodes')) { openPlaylist(); }
    }
    if (demo) { ready(null, demoDetail(demoItem('series', item.seriesId))); }
    else { request = api.info({ kind: 'series', id: item.seriesId }, ready); }
  }
  function openPlaylist() {
    var items = playlistItems(), index = 0;
    if (activeItem.kind === 'episode') {
      items.some(function (item, position) {
        if (item.id !== activeItem.id) { return false; }
        index = position; return true;
      });
    }
    playlistPage = Math.floor(index / 8);
    playlistDialog();
  }
  function playlistDialog() {
    var items = playlistItems(), start = playlistPage * 8;
    var html = items.slice(start, start + 8).map(function (item, index) {
      return '<button class="track" data-action="playlist-item" data-index="' + (start + index) + '">' + (item.id === activeItem.id ? '▶ ' : '') + esc(item.title) + '</button>';
    }).join('') + (start ? button('playlist-prev', 'Anteriores') : '') + (start + 8 < items.length ? button('playlist-next', 'Más') : '');
    if (activeItem.kind === 'live') { openDialog('Canales', html); return; }
    if (!items.length) {
      if (playerEpisodes && playerEpisodes.loading) { html = '<p role="status">Cargando episodios…</p>'; }
      else if (playerEpisodes && playerEpisodes.error) { html = '<p>' + esc(playerEpisodes.error) + '</p>' + button('playlist-retry', 'Reintentar'); }
      else { html = '<p>No se encontró la temporada de este episodio. Abre la serie desde el catálogo.</p>'; }
    }
    openDialog('Episodios', '<div id="playlist-episodes">' + html + '</div>');
  }
  function toggleLabel(label, glyph) {
    var node = el('player-toggle'); if (!node) { return; }
    node.setAttribute('aria-label', label); node.setAttribute('title', label);
    node.innerHTML = icon(glyph || (paused ? 'play' : 'pause')) + '<span class="sr-only">' + esc(label) + '</span>';
  }
  function diagnosticDialog() {
    var video = el('video-player'), data = { platform: profile.platform, version: profile.version, mediaState: engine.state(), events: C.diagnostics.snapshot().events };
    if (video) {
      data.video = { readyState: video.readyState, networkState: video.networkState, errorCode: video.error ? video.error.code : null,
        width: video.videoWidth, height: video.videoHeight, hls: video.canPlayType('application/vnd.apple.mpegurl'), mp4: video.canPlayType('video/mp4'), mse: !!root.MediaSource };
      if (typeof video.webkitDecodedFrameCount === 'number') { data.video.decodedFrames = video.webkitDecodedFrameCount; }
      if (typeof video.webkitAudioDecodedByteCount === 'number') { data.video.audioDecodedBytes = video.webkitAudioDecodedByteCount; }
    }
    openDialog('Ayuda y diagnóstico', '<p>Si no ves imagen, revisa formato, red y compatibilidad del televisor. Estos datos permiten identificar en qué estado se detuvo el reproductor.</p><pre tabindex="0" class="diagnostic-data">' + esc(JSON.stringify(data, null, 2)) + '</pre>');
  }
  function openDialog(titleText, html, close) {
    if (modal.style.display === 'none') { modalFocus = document.activeElement && document.activeElement.id; }
    modalClose = close || null;
    modal.innerHTML = '<div class="dialog"><h2>' + esc(titleText) + '</h2>' + html + button('dialog-close', 'Cerrar') + '</div>';
    modal.style.display = 'block'; var first = modal.querySelector('button:not([disabled]), [data-native-input][tabindex="0"]'); focus(first);
  }
  function closeDialog(restoreFocus) {
    finishNativeInput(false);
    if (modal.style.display === 'none') { return; }
    var onClose = modalClose; modalClose = null; modal.style.display = 'none';
    if (onClose) { onClose(); } modal.innerHTML = ''; modal.className = '';
    if (restoreFocus !== false) { focus(modalFocus); }
  }
  function categoriesDialog() {
    if (!categories.length) { toast('No hay categorías disponibles.'); return; }
    var start = categoryPage * 8;
    openDialog('Categorías', categories.slice(start, start + 8).map(function (category, index) {
      return '<button class="track" data-action="choose-category" data-index="' + (start + index) + '">' + esc(category.category_name) + '</button>';
    }).join('') + (start > 0 ? button('category-prev', 'Anteriores') : '') + (start + 8 < categories.length ? button('category-next', 'Más categorías') : ''));
  }
  function seasonsDialog() {
    var start = seasonPage * 8;
    openDialog('Temporadas', episodeKeys.slice(start, start + 8).map(function (key) { return '<button class="track" data-action="choose-season" data-season="' + esc(key) + '">Temporada ' + esc(key) + '</button>'; }).join('') +
      (start > 0 ? button('season-prev', 'Anteriores') : '') + (start + 8 < episodeKeys.length ? button('season-next', 'Más temporadas') : '') || '<p>No hay episodios disponibles.</p>');
  }
  function tracksDialog(type) {
    var tracks = type === 'audio' ? engine.audioTracks() : engine.subtitleTracks(), html = '';
    if (type === 'subtitle') { html += '<button class="track" data-action="subtitle-off">Desactivar subtítulos</button>'; }
    if (!tracks.length) { html += '<p>Este TV o contenido no permite enumerar estas pistas mediante su API.</p>'; }
    html += tracks.map(function (track) { return '<button class="track" data-action="track-' + type + '" data-track="' + esc(track.id) + '">' + (track.selected ? '✓ ' : '') + esc(track.label || track.language || track.id) + '</button>'; }).join('');
    openDialog(type === 'audio' ? 'Pistas de audio' : 'Subtítulos', html);
  }
  function confirmExit() {
    openDialog('Salir de NEXO', '<p>La reproducción se cerrará al salir.</p>' + button('exit-confirm', 'Salir', null, 'primary'));
  }
  function back() {
    if (nativeEditor) { finishNativeInput(true); return; }
    if (modal.style.display !== 'none') { closeDialog(); return; }
    var active = document.activeElement;
    if (active && /INPUT|SELECT/.test(active.tagName)) { active.blur(); focus(view === 'login' ? 'login-submit' : 'nav-' + section); return; }
    if (view === 'player') { leavePlayer(); }
    else if (view === 'detail') { restore(detailOrigin); }
    else if (view === 'home' && demo) { login(); }
    else if (view === 'login' || view === 'home') { confirmExit(); }
    else { navigate('home'); }
  }
  function action(name, node) {
    var index = node ? Number(node.getAttribute('data-index')) : 0, result, episode;
    if (name.indexOf('nav-') === 0) { navigate(name.slice(4)); return; }
    if (name === 'demo') {
      api.clear(); demo = true; user = {};
      if (!demoStore) { demoStore = C.services.createStore(null, 'demo'); demoStore.state.name = 'Modo demo'; }
      if (profile.platform === 'tizen') { configurePlayer(); }
      store = demoStore; navigate('home');
    } else if (name === 'card') { gridIndex = index; openItem(catalog[index]); }
    else if (name === 'recent' || name === 'saved-item') {
      var savedList = name === 'recent' ? store.state.history : store.state.favorites;
      var savedItem = savedList.filter(function (saved) { return saved.id === node.getAttribute('data-item-id') && saved.kind === node.getAttribute('data-item-kind'); })[0];
      if (savedItem) { openItem(savedItem); }
    }
    else if (name === 'continue-toggle' || name === 'list-toggle') { if (name === 'continue-toggle') { continueExpanded = !continueExpanded; } else { listExpanded = !listExpanded; } home(); focus(name); }
    else if (name === 'home-cache') {
      api.clearCache(); toast('Caché temporal liberada. Tu cuenta, Mi lista e historial se conservan.');
    }
    else if (name === 'card-star') {
      var targetItem = catalog[index]; if (!targetItem) { return; }
      var marked = store.star(targetItem); if (view !== 'list' && view !== 'history') { applyCatalogFilters(); } gridStart = -1; renderCatalog(); focusCard(Math.min(index, catalog.length - 1));
      toast(marked ? 'Agregado a Favoritos.' : 'Eliminado de Favoritos.');
    }
    else if (name === 'category') { categoryPage = 0; categoriesDialog(); }
    else if (name === 'choose-category') { closeDialog(false); catalogFilter = 'all'; loadCategory(index); }
    else if (name === 'category-prev' || name === 'category-next') { categoryPage += name === 'category-prev' ? -1 : 1; categoriesDialog(); }
    else if (name === 'catalog-retry' || name === 'catalog-refresh') {
      if (name === 'catalog-refresh') { api.clearCache(); }
      if (categories.length) { loadCategory(categoryIndex); } else { loadCategories(); }
    }
    else if (name === 'catalog-filter') {
      catalogFilter = node.getAttribute('data-filter');
      if (categoryIndex >= 0) { loadCategory(-1, 'filter-' + catalogFilter); }
      else { applyCatalogFilters(); gridIndex = 0; scrollTop = 0; renderCatalog(); focus('filter-' + catalogFilter); }
    }
    else if (name === 'catalog-reset') {
      searchText = ''; catalogFilter = 'all';
      if (categoryIndex >= 0) { loadCategory(-1); } else { applyCatalogFilters(); renderCatalog(); }
    }
    else if (name === 'search-clear') { searchText = ''; filterSearch(); focus('search-input'); }
    else if (name === 'catalog-sort') {
      openDialog('Ordenar catálogo', button('sort-default', 'Por defecto') + button('sort-name', 'Por nombre') + button('sort-added', 'Recién añadido'));
    } else if (name.indexOf('sort-') === 0) { catalogSort = name.slice(5); closeDialog(false); applyCatalogFilters(); renderCatalog(); focus('catalog-sort'); }
    else if (name === 'search-kind') {
      openDialog('Buscar en', button('search-live', 'Directo') + button('search-vod', 'Películas') + button('search-series', 'Series'));
    } else if (/^search-(live|vod|series)$/.test(name)) { closeDialog(false); kind = name.slice(7); catalogFilter = 'all'; loadCategories();
    } else if (name === 'detail-back') { restore(detailOrigin); }
    else if (name === 'detail-play') { startPlayback(detail, { detail: true }, 0); }
    else if (name === 'detail-continue') { startPlayback(detail, { detail: true }); }
    else if (name === 'detail-search') { var origin = detailOrigin; restore(origin); focus('search-input'); }
    else if (name === 'detail-top') { var detailScroll = document.querySelector('.detail-scroll'); detailScroll.scrollTop = 0; focus(detail.kind === 'series' ? 'season-button' : 'detail-play'); }
    else if (name === 'detail-favorite') { store.favorite(detail); el('detail-favorite').innerHTML = icon('list') + (store.hasFavorite(detail) ? 'Quitar de Mi lista' : 'Agregar a Mi lista'); }
    else if (name === 'season') {
      seasonPage = 0; seasonsDialog();
    } else if (name === 'season-prev' || name === 'season-next') { seasonPage += name === 'season-prev' ? -1 : 1; seasonsDialog();
    } else if (name === 'choose-season') { season = node.getAttribute('data-season'); episodePage = 0; closeDialog(false); renderDetail(); focus('episode-0'); }
    else if (name === 'episodes-prev' || name === 'episodes-next') { episodePage += name === 'episodes-prev' ? -1 : 1; el('episodes').innerHTML = episodesHtml(); focus('episode-' + episodePage * 10); }
    else if (name === 'episode' || name === 'detail-season-play') {
      var episodes = episodeMap[season] || [];
      episode = episodes[index]; if (!episode) { return; }
      startPlayback(episodeItem(episode, detail), { detail: true }, undefined, episodes.map(function (entry) { return episodeItem(entry, detail); }));
    } else if (name === 'profile-edit') { profileDialog(); }
    else if (name === 'profile-password-toggle') {
      var passwordInput = el('profile-password'), hiddenPassword = passwordInput.type === 'password'; passwordInput.type = hiddenPassword ? 'text' : 'password';
      node.innerHTML = icon(hiddenPassword ? 'visibilityOff' : 'visibility') + '<span>' + (hiddenPassword ? 'Ocultar contraseña' : 'Mostrar contraseña') + '</span>';
    } else if (name === 'profile-avatar') {
      profileAvatar = Math.max(0, Math.min(7, index)); el('profile-preview').innerHTML = avatarMarkup(profileAvatar, 76);
      var choices = modal.querySelectorAll('.avatar-option'), choiceIndex;
      for (choiceIndex = 0; choiceIndex < choices.length; choiceIndex += 1) { choices[choiceIndex].className = 'avatar-option' + (choiceIndex === profileAvatar ? ' selected' : ''); choices[choiceIndex].setAttribute('aria-pressed', choiceIndex === profileAvatar ? 'true' : 'false'); }
    } else if (name === 'profile-save') { saveProfile(); }
    else if (name === 'logout') { login(); }
    else if (name === 'format') {
      store.state.liveFormat = store.state.liveFormat === 'ts' ? 'm3u8' : 'ts';
      store.save();
      el('format').querySelector('.settings-value').textContent = store.state.liveFormat === 'ts' ? 'MPEG-TS' : 'HLS';
      toast('Formato cambiado. La compatibilidad depende del TV y del proveedor.');
    }
    else if (name === 'dialog-close') { closeDialog(); }
    else if (name === 'profile-diagnostics' || name === 'player-diagnostics') { diagnosticDialog(); }
    else if (name === 'player-back') { leavePlayer(); }
    else if (name === 'player-retry') { startPlayback(activeItem); }
    else if (name === 'player-toggle') {
      if (playerFailed || suspended) { startPlayback(activeItem); return; }
      if (engine.state() === 'loading') { toast('El contenido todavía se está preparando.'); return; }
      result = paused ? engine.play() : engine.pause();
      if (result) { paused = !paused; if (paused) { saveProgress(); } toggleLabel(paused ? 'Reanudar' : 'Pausar'); }
      showChrome();
    } else if (name === 'player-rewind' || name === 'player-forward') {
      var target = Math.max(0, engine.position() + (name === 'player-rewind' ? -30000 : 30000)), limit = engine.duration();
      engine.seek(limit > 0 ? Math.min(target, Math.max(0, limit - 1000)) : target); showChrome();
    }
    else if (name === 'player-prev' || name === 'player-next') {
      if (activeItem.kind === 'live') { switchChannel(name === 'player-prev' ? -1 : 1); }
      else {
        var items = playlistItems(), current = -1, p;
        for (p = 0; p < items.length; p += 1) { if (items[p].id === activeItem.id) { current = p; break; } }
        if (items.length > 1) { startPlayback(items[(current + (name === 'player-prev' ? -1 : 1) + items.length) % items.length], playerOrigin); }
      }
    }
    else if (name === 'player-playlist') { openPlaylist(); }
    else if (name === 'playlist-retry') { loadPlayerEpisodes(activeItem); openPlaylist(); }
    else if (name === 'playlist-prev' || name === 'playlist-next') { playlistPage += name === 'playlist-prev' ? -1 : 1; playlistDialog(); }
    else if (name === 'playlist-item') { var playlist = playlistItems(); closeDialog(false); if (playlist[index]) { startPlayback(playlist[index], playerOrigin); } }
    else if (name === 'player-aspect') {
      openDialog('Relación de aspecto', '<button class="track" data-action="aspect" data-aspect="contain">Ajustar · conservar proporción</button><button class="track" data-action="aspect" data-aspect="fill">Estirar a pantalla completa</button><button class="track" data-action="aspect" data-aspect="cover">Llenar · recortar bordes</button>');
    } else if (name === 'aspect') { result = engine.setAspect(node.getAttribute('data-aspect')); closeDialog(); if (!result) { toast('Este televisor no permite ese ajuste.'); } showChrome(); }
    else if (name === 'player-audio') { tracksDialog('audio'); }
    else if (name === 'player-subtitles') { tracksDialog('subtitle'); }
    else if (name === 'track-audio' || name === 'track-subtitle' || name === 'subtitle-off') {
      result = name === 'track-audio' ? engine.selectAudio(node.getAttribute('data-track')) : engine.selectSubtitle(name === 'subtitle-off' ? null : node.getAttribute('data-track'));
      closeDialog(); toast(result.success ? 'Selección aplicada.' : 'El TV no permite aplicar esta selección en el contenido actual.'); showChrome();
    } else if (name === 'exit-confirm') { stopPlayback(); api.clear(); engine.dispose(); C.runtime.exit(); }
  }
  function click(event) {
    var node = event.target, editorHost = nativeFieldHost(nativeEditor);
    if (editorHost && !editorHost.contains(node)) { finishNativeInput(false); }
    while (node && node !== document) {
      var name = node.getAttribute && node.getAttribute('data-action');
      if (name && !node.disabled) { event.preventDefault(); finishNativeInput(false); action(name, node); return; }
      if (nativeFieldHost(node)) { return; } // Pointer selects the real input through the platform.
      if (node.getAttribute && node.getAttribute('data-native-input')) { event.preventDefault(); beginNativeInput(node); return; }
      node = node.parentNode;
    }
  }
  function spatial(code) {
    var scope = modal.style.display !== 'none' ? modal : app, active = document.activeElement;
    var nodes = scope.querySelectorAll('button:not([disabled]), input:not([disabled]):not([tabindex="-1"]), select:not([disabled]), [tabindex="0"]'), current = active && active.getBoundingClientRect(), best = null, bestScore = Infinity, i;
    if (!current || active === document.body) { focus(nodes[0]); return; }
    for (i = 0; i < nodes.length; i += 1) {
      var node = nodes[i], rect = node.getBoundingClientRect(); if (node === active || !rect.width || !rect.height) { continue; }
      var dx = rect.left + rect.width / 2 - current.left - current.width / 2, dy = rect.top + rect.height / 2 - current.top - current.height / 2;
      var primary = code === 37 ? -dx : code === 39 ? dx : code === 38 ? -dy : dy, secondary = code === 37 || code === 39 ? Math.abs(dy) : Math.abs(dx);
      if (primary <= 3) { continue; }
      var score = primary + secondary * 3;
      if (score < bestScore) { bestScore = score; best = node; }
    }
    if (best) { focus(best); }
  }
  function homeTileKind(node) {
    return view === 'home' && node && /^tile-(live|vod|series)$/.test(node.id) ? node.id.slice(5) : '';
  }
  function upperFocus(code, active) {
    if ((code !== 38 && code !== 40) || !active || modal.style.display !== 'none') { return false; }
    if (code === 38 && homeTileKind(active)) {
      homeTileFocus = active.id; focus('nav-profile'); return true;
    }
    if (code === 40 && view === 'home' && active.id === 'nav-profile') {
      focus(homeTileFocus); return true;
    }
    var search = el('search-input'), searchHost = nativeFieldHost(search), categoryBar = document.querySelector('.category-bar');
    if (!search || search.disabled) { return false; }
    if (code === 38 && categoryBar && categoryBar.contains(active)) { focus(search); return true; }
    if (code === 38 && (active === searchHost || active.id === 'search-clear' || active.id === 'search-kind')) {
      focus('catalog-sort'); return true;
    }
    if (code === 40 && (active.id === 'catalog-sort' || active.id === 'catalog-refresh' || active.id === 'catalog-back')) {
      focus(search); return true;
    }
    if (code === 40 && active === searchHost) {
      var chip = categoryBar && categoryBar.querySelector('.selected:not([disabled])');
      if (chip) { focus(chip); return true; }
    }
    return false;
  }
  function clearPress() {
    root.clearTimeout(pressTimer); pressTimer = null; pressNode = null; pressConsumed = false;
  }
  function keydown(event) {
    var code = event.keyCode || event.which, active = document.activeElement, tag = active && active.tagName;
    if (view === 'player' && (document.hidden || document.webkitHidden)) { return; }
    var backKey = code === 10009 || code === 461 || code === 27;
    if (nativeEditor) {
      // Samsung emits dedicated IME keys. LG and physical keyboards may emit OK/Back.
      if (code === 65376 || code === 65385) { finishNativeInput(true); return; }
      if (backKey || code === 13 && !event.isComposing) {
        event.preventDefault();
        if (!event.repeat) { finishNativeInput(true); }
        return;
      }
      var afterKeyboard = nativeKeyboardSeen && !nativeKeyboardVisible && code >= 37 && code <= 40;
      if (code !== 9 && !afterKeyboard) { return; }
      finishNativeInput(true); active = document.activeElement; tag = active && active.tagName;
    }
    if (backKey || code === 8 && tag !== 'INPUT') { event.preventDefault(); back(); return; }
    if (view === 'player' && modal.style.display === 'none') {
      if (code === 427 || code === 428) { event.preventDefault(); switchChannel(code === 427 ? 1 : -1); return; }
      if (code === 415 || code === 19 || code === 10252 || code === 413 || code === 412 || code === 417) {
        event.preventDefault();
        if (code === 413) { leavePlayer(); }
        else if (code === 412 || code === 417) { action(code === 412 ? 'player-rewind' : 'player-forward'); }
        else if (code === 415 && paused || code === 19 && !paused || code === 10252) { action('player-toggle'); } return;
      }
      if (code >= 37 && code <= 40 || code === 13) {
        var hidden = el('player-chrome').style.display === 'none'; showChrome();
        if (hidden) { event.preventDefault(); focus(activeItem.kind === 'live' ? channelList.length > 1 ? 'player-next' : 'player-back' : 'player-toggle'); return; }
      }
    }
    if (active && active.id === 'player-progress' && (code === 37 || code === 39)) { event.preventDefault(); action(code === 37 ? 'player-rewind' : 'player-forward'); return; }
    if (tag === 'INPUT' && (code === 37 || code === 39)) { return; }
    if (code === 13) {
      if (pressNode || event.repeat) { event.preventDefault(); return; }
      if (active && active.getAttribute('data-native-input')) { event.preventDefault(); beginNativeInput(active); return; }
      if (tag === 'BUTTON') {
        event.preventDefault();
        var tileKind = homeTileKind(active), card = active.getAttribute('data-action') === 'card';
        if (tileKind || card) {
          pressNode = active; pressConsumed = false;
          pressTimer = root.setTimeout(function () {
            if (document.activeElement !== active || pressNode !== active) { return; }
            pressConsumed = true;
            if (tileKind) { refreshHome(tileKind); }
            else { action('card-star', active); }
          }, tileKind ? 550 : 430);
        } else { active.click(); }
      } return;
    }
    if (code >= 37 && code <= 40) {
      event.preventDefault();
      if (upperFocus(code, active)) { return; }
      if (active && active.className === 'diagnostic-data' &&
          (code === 38 && active.scrollTop > 0 || code === 40 && active.scrollTop + active.clientHeight < active.scrollHeight)) {
        active.scrollTop += code === 38 ? -60 : 60;
        return;
      }
      if (active && active.getAttribute('data-action') === 'card' && modal.style.display === 'none') {
        gridIndex = Number(active.getAttribute('data-index'));
        var cols = gridMetrics().columns;
        if (code === 38 && gridIndex < cols) { focus(document.querySelector('.category-bar .provider-chip.selected') || el('filter-' + catalogFilter) || el('category-button') || el('nav-home')); }
        else if (code === 37 && gridIndex % cols === 0) { focus(el('nav-' + (kind === 'series' ? 'series' : kind === 'live' ? 'live' : 'vod')) || el('nav-home')); }
        else if (!(code === 39 && gridIndex % cols === cols - 1)) { focusCard(gridIndex + (code === 37 ? -1 : code === 39 ? 1 : code === 38 ? -cols : cols)); }
      } else { spatial(code); }
    }
    if (code === 9 && modal.style.display !== 'none') {
      var buttons = modal.querySelectorAll('button:not([disabled]), [tabindex="0"]'), index = Array.prototype.indexOf.call(buttons, active);
      event.preventDefault(); focus(buttons[(index + (event.shiftKey ? -1 : 1) + buttons.length) % buttons.length]);
    }
  }
  function visibility() {
    if (view !== 'player') { return; }
    if (document.hidden || document.webkitHidden) {
      if (suspended) { return; }
      closeDialog(false); saveProgress(); engine.stop(); root.clearInterval(saveTimer); saveTimer = null; suspended = true;
      text('player-status-text', 'Reproducción detenida al salir de la aplicación. Pulsa Reanudar para continuar.');
      el('player-status').style.display = 'block'; el('player-error-actions').style.display = 'block'; text('player-retry', 'Reanudar'); toggleLabel('Reanudar', 'play'); showChrome();
    } else if (suspended) { focus('player-retry'); }
  }
  function release() {
    if (released || !engine) { return; }
    released = true;
    cancelRequest(); closeDialog(false); stopPlayback(); api.clear(); engine.dispose();
  }
  function configurePlayer() {
    if (engine) { engine.dispose(); }
    // Use HTML video for packaged clips. AVPlay remains the provider player.
    var platform = demo && profile.platform === 'tizen' ? 'browser' : profile.platform;
    engine = C.createPlayer({ platform: platform, videoElement: el('video-player'), avplay: root.webapis && root.webapis.avplay, onEvent: playerEvent, sourceResolver: C.simulatorSourceResolver });
  }
  function init(nextProfile) {
    profile = nextProfile; demo = false; released = false; document.body.className = profile.tier;
    api = C.services.createApi(profile);
    configurePlayer();
    C.runtime.registerRemote(); fit();
    if (profile.platform === 'orsay' || (profile.platform === 'netcast' && !C.runtime.netcastEdition)) {
      app.innerHTML = '<div class="login"><div class="brand">NEXO</div><h1>Este sistema requiere otra edición</h1><p>Esta aplicación se empaqueta para webOS TV y Tizen TV. La integración de reproducción e instalación para NetCast y Samsung Legacy requiere validación independiente.</p></div>'; return;
    }
    login();
  }
  document.addEventListener('click', click, false);
  document.addEventListener('contextmenu', function (event) {
    var node = event.target; while (node && node !== document) {
      var tileKind = homeTileKind(node);
      if (tileKind) { event.preventDefault(); if (!pressNode) { refreshHome(tileKind); } return; }
      if (node.getAttribute && node.getAttribute('data-action') === 'card') { event.preventDefault(); action('card-star', node); return; }
      node = node.parentNode;
    }
  }, false);
  document.addEventListener('keyup', function (event) {
    if ((event.keyCode || event.which) !== 13 || !pressNode) { return; }
    event.preventDefault(); var node = pressNode, consumed = pressConsumed;
    clearPress();
    if (!consumed && node === document.activeElement) { node.click(); }
  }, false);
  function syncSearchInput(input, immediate) {
    if (!input || input !== el('search-input')) { return; }
    searchText = input.value.slice(0, 160); root.clearTimeout(searchTimer);
    if (searchText && !el('search-clear')) { input.parentNode.insertAdjacentHTML('beforeend', iconButton('search-clear', 'Limpiar búsqueda', 'close')); }
    if (!searchText && el('search-clear')) { el('search-clear').parentNode.removeChild(el('search-clear')); }
    if (immediate) { filterSearch(true); }
    else { searchTimer = root.setTimeout(function () { if (input === el('search-input')) { filterSearch(true); } }, 260); }
  }
  document.addEventListener('input', function (event) {
    if (event.target.id === 'search-input' && !event.isComposing) { syncSearchInput(event.target, false); }
  }, false);
  document.addEventListener('compositionend', function (event) { if (event.target.id === 'search-input') { syncSearchInput(event.target, false); } }, false);
  document.addEventListener('change', function (event) {
    if (event.target.id === 'search-input') { syncSearchInput(event.target, true); return; }
    if (event.target.id !== 'player-progress' || view !== 'player') { return; }
    var durationMs = engine.duration(), percent = Math.min(100, Math.max(0, Number(event.target.value) || 0));
    if (durationMs > 0) { engine.seek(Math.min(Math.max(0, durationMs - 1000), durationMs * percent / 100)); } showChrome();
  }, false);
  document.addEventListener('submit', function (event) {
    event.preventDefault();
    if (nativeEditor && event.target.contains(nativeEditor)) { finishNativeInput(true); return; }
    if (event.target.id === 'login-form') { signIn(); }
    if (event.target.id === 'search-form') { syncSearchInput(el('search-input'), true); }
  }, false);
  document.addEventListener('focusin', function (event) {
    if (event.target && event.target.getAttribute('data-action') === 'card') { gridIndex = Number(event.target.getAttribute('data-index')); }
  }, false);
  document.addEventListener('focus', function (event) {
    if (nativeEditor && event.target !== nativeEditor && el('stage').contains(event.target)) { clearNativeInput(nativeEditor); }
    showNativeInput(event.target);
  }, true);
  document.addEventListener('blur', function (event) {
    if (event.target !== nativeEditor) { return; }
    var next = event.relatedTarget;
    if ((profile.platform === 'webos' || nativeViewportReduced) && (!next || !next.nodeType || !el('stage').contains(next))) { return; }
    clearNativeInput(nativeEditor);
  }, true);
  document.addEventListener('keyboardStateChange', nativeKeyboardState, false);
  document.addEventListener('keydown', keydown, false);
  document.addEventListener('visibilitychange', visibility, false); document.addEventListener('webkitvisibilitychange', visibility, false);
  root.addEventListener('blur', clearPress, false);
  root.addEventListener('pagehide', release, false); root.addEventListener('beforeunload', release, false); root.addEventListener('resize', scheduleFit, false);
  root.addEventListener('pageshow', function (event) { if (event.persisted && released) { init(profile); } }, false);
  /* Startup does not allocate a WebGL canvas or require fetch, Promise, MSE, WebAssembly or service workers. */
  C.runtime.refineLG(profile, init);
}(this, document));
