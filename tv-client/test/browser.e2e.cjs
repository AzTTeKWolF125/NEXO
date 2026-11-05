/* PC-only UI qualification. Synthetic Xtream responses and a mocked media
 * element deliberately do not qualify a physical TV, codecs, latency or XUI. */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { chromium } = require('playwright');

const root = path.resolve(__dirname, '..');
const artifacts = path.join(root, 'artifacts');
const syntheticPassword = 'synthetic-password-only';
const updatedSyntheticPassword = 'synthetic-updated-password-only';

function createFixtureServer(options = {}) {
  const requests = [];
  let origin;
  const server = http.createServer((request, response) => {
    const url = new URL(request.url, 'http://127.0.0.1');
    if (url.pathname === '/player_api.php' || url.pathname === '/updated/player_api.php') {
      const action = url.searchParams.get('action') || 'user_info';
      const originalAccess = url.pathname === '/player_api.php' && url.searchParams.get('username') === 'synthetic-user' && url.searchParams.get('password') === syntheticPassword;
      const updatedAccess = url.pathname === '/updated/player_api.php' && url.searchParams.get('username') === 'synthetic-user-updated' && url.searchParams.get('password') === updatedSyntheticPassword;
      const authorized = originalAccess || updatedAccess;
      requests.push({ action, category: url.searchParams.get('category_id'), accessVersion: originalAccess ? 'original' : updatedAccess ? 'updated' : 'invalid' });
      if (action !== 'user_info' && !authorized) { response.writeHead(401); response.end('{}'); return; }
      let data;
      if (action === 'user_info') {
        data = { user_info: {
          auth: authorized ? 1 : 0,
          status: 'Active', exp_date: options.androidParity ? null : String(Math.floor(Date.now() / 1000) + 86400 * 90),
          active_cons: '0', max_connections: '1', allowed_output_formats: ['m3u8', 'ts'],
        }, server_info: { url: '127.0.0.1', server_protocol: 'http' } };
      } else if (/_categories$/.test(action)) {
        data = options.androidParity
          ? [{ category_id: '1', category_name: 'Aventura' }, { category_id: '2', category_name: 'Drama' }]
          : Array.from({ length: action === 'get_live_categories' ? 7 : 3 }, (_, index) => ({ category_id: String(index + 1), category_name: `Categoría ${index + 1}`, parent_id: 0 }));
      } else if (action === 'get_live_streams' || action === 'get_vod_streams' || action === 'get_series') {
        const kind = action === 'get_live_streams' ? 'Canal' : action === 'get_series' ? 'Serie' : 'Película';
        const length = options.androidParity ? 36 : kind === 'Canal' ? 96 : 3000;
        const category = url.searchParams.get('category_id');
        data = Array.from({ length }, (_, index) => ({
          stream_id: String(options.androidParity ? index : index + 1), series_id: String(options.androidParity ? index : index + 1),
          name: options.androidParity ? ['Horizonte azul', 'La última órbita', 'Luces de invierno', 'Rumbo al norte', 'Tiempo de volver', 'Al otro lado'][index % 6] : `${kind} ${String(index + 1).padStart(4, '0')}`,
          stream_icon: options.androidParity ? '' : `${origin}/poster.svg?id=${index + 1}`, cover: options.androidParity ? '' : `${origin}/poster.svg?id=${index + 1}`,
          category_id: String(options.androidParity ? index % 2 + 1 : kind === 'Canal' ? index < 9 ? 1 : (index - 9) % 6 + 2 : index % 3 + 1), container_extension: 'mp4',
          year: options.androidParity ? '2026' : '2025', rating: options.androidParity ? '8.4' : '8.2',
          added: String(1000 - index), plot: 'Catálogo sintético exclusivo para comprobar la interfaz en PC.',
        })).filter(item => category === null || item.category_id === category);
      } else if (action === 'get_vod_info') {
        data = { info: { name: 'Película de prueba', plot: 'Ficha sintética para verificar navegación, foco y Mi lista.',
          movie_image: `${origin}/poster.svg`, backdrop_path: [`${origin}/poster.svg`],
          genre: 'Prueba', release_date: '2025-01-01', rating: '8.2', duration: '01:30:00',
        }, movie_data: { stream_id: Number(url.searchParams.get('vod_id')), container_extension: 'mp4' } };
      } else if (action === 'get_series_info') {
        const episode = (season, number) => ({ id: season * 100 + number, episode_num: number,
          title: `Episodio ${number}`, container_extension: 'mp4', season,
          info: { plot: `Temporada ${season}, episodio ${number}`, movie_image: `${origin}/poster.svg` } });
        data = { info: { name: 'Serie de prueba', plot: 'Temporadas deliberadamente desordenadas.', cover: `${origin}/poster.svg` },
          seasons: [{ season_number: 10 }, { season_number: 2 }, { season_number: 1 }],
          episodes: { 10: [episode(10, 2), episode(10, 1)], 2: [episode(2, 2), episode(2, 1)], 1: [episode(1, 2), episode(1, 1)] } };
      } else { response.writeHead(404); response.end(); return; }
      response.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      response.end(JSON.stringify(data));
      return;
    }
    if (url.pathname === '/poster.svg') {
      response.writeHead(200, { 'Content-Type': 'image/svg+xml', 'Cache-Control': 'max-age=120' });
      response.end('<svg xmlns="http://www.w3.org/2000/svg" width="360" height="540"><rect width="360" height="540" fill="#111520"/><path d="M0 360L360 120V540H0Z" fill="#0086A8"/><text x="28" y="100" fill="#00E5FF" font-family="sans-serif" font-size="42">NEXO</text><text x="28" y="150" fill="#EFF2FF" font-family="sans-serif" font-size="20">Catálogo de prueba</text></svg>');
      return;
    }
    let pathname;
    try { pathname = decodeURIComponent(url.pathname); } catch { response.writeHead(400); response.end(); return; }
    if (pathname === '/assets/nexoLogoApp.png') {
      response.writeHead(200, { 'Content-Type': 'image/png' });
      fs.createReadStream(path.join(root, '..', 'nexoLogoApp.png')).pipe(response);
      return;
    }
    const filename = path.resolve(root, `.${pathname === '/' ? '/index.html' : pathname}`);
    if (!filename.startsWith(root + path.sep) || /(?:^|[\\/])(?:node_modules|test|tools)(?:[\\/]|$)/.test(filename.slice(root.length))) {
      response.writeHead(403); response.end(); return;
    }
    fs.readFile(filename, (error, bytes) => {
      if (error) { response.writeHead(404); response.end(); return; }
      const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.jpg': 'image/jpeg',
        '.svg': 'image/svg+xml', '.mp4': 'video/mp4' }[path.extname(filename)] || 'application/octet-stream';
      response.writeHead(200, { 'Content-Type': `${type}; charset=utf-8`, 'Cache-Control': 'no-store' }); response.end(bytes);
    });
  });
  return {
    requests,
    async start() {
      await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
      origin = `http://127.0.0.1:${server.address().port}`;
      return origin;
    },
    async close() { await new Promise(resolve => server.close(resolve)); },
  };
}

if (require.main === module) test('NEXO PC browser: synthetic catalog, remote navigation, focus and session lifecycle', { timeout: 120000 }, async () => {
  fs.mkdirSync(artifacts, { recursive: true });
  const report = { environment: 'PC Chromium headless', date: new Date().toISOString(), physicalTVTested: false,
    realMediaDecoded: false, providerXUITested: false, catalogSize: 3000, tests: [], pageErrors: [],
    mockedMediaPath: 'Linux/native HTML media adapter; navigator.platform and HLS capability are explicit test doubles',
    disclaimer: 'The media element is mocked. These results do not prove TV rendering, decoder support, hardware performance, session sockets, administrative Kill or live latency.' };
  const fixture = createFixtureServer();
  let browser, page, cdp;
  async function step(name, action) {
    const started = Date.now();
    try { const detail = await action(); report.tests.push({ name, result: 'passed', automationElapsedMs: Date.now() - started, ...detail }); }
    catch (error) { report.tests.push({ name, result: 'failed', message: String(error.message).replaceAll(syntheticPassword, '[redacted]') }); throw error; }
  }
  async function activate(selector) {
    await page.locator(selector).focus();
    await page.keyboard.press('Enter');
  }
  async function cardCount() { return page.locator('#catalog .card').count(); }
  async function waitCatalog() { await page.locator('#catalog .card').first().waitFor({ state: 'visible' }); }
  async function assertVisibleAssets() {
    await page.waitForFunction(() => Array.from(document.querySelectorAll('#app img'))
      .every(image => image.getAttribute('src') && image.complete), undefined, { timeout: 5000 });
    const images = await page.locator('#app img').evaluateAll(nodes => ({
      count: nodes.length, broken: nodes.filter(image => image.naturalWidth === 0).length,
    }));
    assert.equal(images.broken, 0, 'Visible logo, cover or backdrop asset failed to load.');
    return images.count;
  }
  async function measureHeap() {
    if (!cdp) return null;
    try {
      await cdp.send('HeapProfiler.collectGarbage');
      await cdp.send('HeapProfiler.collectGarbage');
      const metrics = await cdp.send('Performance.getMetrics');
      const values = Object.fromEntries(metrics.metrics.map(metric => [metric.name, metric.value]));
      return { usedJSHeapBytes: values.JSHeapUsedSize, totalJSHeapBytes: values.JSHeapTotalSize,
        domNodes: (await cdp.send('Memory.getDOMCounters')).nodes, measurement: 'PC CDP estimate after forced GC; not TV RAM' };
    } catch { return null; }
  }
  try {
    const base = await fixture.start();
    const executablePath = process.env.NEXO_BROWSER || [
      'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
      'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
      'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
    ].find(filename => fs.existsSync(filename));
    browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    const context = await browser.newContext({ viewport: { width: 1920, height: 1080 } });
    await context.route('**/*', route => {
      const target = new URL(route.request().url());
      if (target.origin === base || ['data:', 'blob:'].includes(target.protocol)) return route.continue();
      return route.abort();
    });
    await context.addInitScript(() => {
      // Mock pipeline exclusively for UI/lifecycle assertions: no decoder or
      // provider connection is represented by this element.
      const stats = window.__syntheticMedia = { opens: 0, closes: 0, plays: 0, pauses: 0, active: 0, opensWhileActive: 0 };
      Object.defineProperty(navigator, 'platform', { configurable: true, get() { return 'Linux synthetic-native-player-mock'; } });
      Object.defineProperty(HTMLMediaElement.prototype, 'src', {
        configurable: true, get() { return this.__syntheticSource || ''; },
        set(value) {
          if (stats.active) stats.opensWhileActive++;
          this.__syntheticSource = String(value); stats.opens++; stats.active = 1;
        },
      });
      Object.defineProperty(HTMLMediaElement.prototype, 'currentTime', {
        configurable: true, get() { return this.__syntheticPosition || 0; }, set(value) { this.__syntheticPosition = Number(value); },
      });
      Object.defineProperty(HTMLMediaElement.prototype, 'duration', { configurable: true, get() { return 90; } });
      const canPlayType = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function (mime) {
        // Select the mocked native path explicitly. This is a UI/session test,
        // not a test of Chrome's real HLS capability or the optional MSE engine.
        return /mpegurl/i.test(String(mime)) ? 'probably' : canPlayType.call(this, mime);
      };
      const removeAttribute = Element.prototype.removeAttribute;
      HTMLMediaElement.prototype.removeAttribute = function (name) {
        if (name === 'src' && this.__syntheticSource) { this.__syntheticSource = ''; stats.closes++; stats.active = 0; }
        return removeAttribute.call(this, name);
      };
      HTMLMediaElement.prototype.load = function () {
        if (this.__syntheticSource) setTimeout(() => this.dispatchEvent(new Event('loadedmetadata')), 0);
      };
      HTMLMediaElement.prototype.play = function () {
        stats.plays++;
        setTimeout(() => { this.dispatchEvent(new Event('playing')); this.dispatchEvent(new Event('timeupdate')); }, 0);
        return Promise.resolve();
      };
      HTMLMediaElement.prototype.pause = function () { stats.pauses++; };
      let hidden = false;
      Object.defineProperty(document, 'hidden', { configurable: true, get() { return hidden; } });
      Object.defineProperty(document, 'visibilityState', { configurable: true, get() { return hidden ? 'hidden' : 'visible'; } });
      window.__testVisibility = value => { hidden = value; document.dispatchEvent(new Event('visibilitychange')); };
    });
    page = await context.newPage();
    page.on('pageerror', error => report.pageErrors.push(String(error.message).replaceAll(syntheticPassword, '[redacted]')));
    cdp = await context.newCDPSession(page);
    await cdp.send('Performance.enable');
    await page.goto(base, { waitUntil: 'networkidle' });
    report.browserVersion = browser.version();

    await step('Rejected credentials then successful synthetic login', async () => {
      await page.locator('#server').fill(base);
      await page.locator('#username').fill('synthetic-user');
      await page.locator('#password').fill('invalid-password');
      await activate('#login-submit');
      await page.getByText(/Acceso rechazado|cuenta caducada/i).first().waitFor({ state: 'visible' });
      assert.equal(await page.locator('#login-form').count(), 1);
      await page.locator('#password').fill(syntheticPassword);
      await activate('#login-submit');
      await page.locator('#nav-live').waitFor({ state: 'visible' });
      await page.waitForFunction(() => document.getElementById('home-count-live')?.textContent === '96 canales' &&
        document.getElementById('home-count-vod')?.textContent === '3000 títulos' &&
        document.getElementById('home-count-series')?.textContent === '3000 series');
      assert.match(await page.locator('#home-update-status').innerText(), /Última actualización: \d/);
      return { credentialPersistence: 'checked separately' };
    });

    await step('D-pad reaches the upper actions and a held OK refreshes only the focused home section', async () => {
      const focusIs = id => page.evaluate(expected => document.activeElement.id === expected ||
        document.activeElement.getAttribute('data-native-input') === expected, id);
      assert.ok(await focusIs('tile-live'));
      await page.keyboard.press('ArrowRight');
      assert.ok(await focusIs('tile-vod'));
      await page.keyboard.press('ArrowUp');
      assert.ok(await focusIs('nav-profile'));
      await page.keyboard.press('ArrowDown');
      assert.ok(await focusIs('tile-vod'));
      const requests = () => fixture.requests.filter(request => request.action === 'get_vod_streams').length;
      const before = requests();
      await page.keyboard.down('Enter');
      await page.waitForTimeout(620);
      await page.keyboard.down('Enter');
      await page.keyboard.up('Enter');
      await page.waitForFunction(() => document.getElementById('tile-vod')?.getAttribute('aria-busy') === 'false');
      assert.equal(requests(), before + 1);
      assert.ok(await focusIs('tile-vod'));
      await page.keyboard.press('Enter');
      await waitCatalog();
      await page.keyboard.press('ArrowUp');
      assert.ok(await focusIs('filter-all'));
      await page.keyboard.press('ArrowUp');
      assert.ok(await focusIs('search-input'));
      await page.keyboard.press('ArrowUp');
      assert.ok(await focusIs('catalog-sort'));
      await page.keyboard.press('ArrowRight');
      assert.ok(await focusIs('catalog-refresh'));
      await page.keyboard.press('ArrowDown');
      assert.ok(await focusIs('search-input'));
      return { longPressReloadsOnce: true, focusRestored: true, catalogToolbarReachable: true };
    });

    await step('Todo opens the whole catalog and categories remain usable when the global response exceeds budget', async () => {
      const count = async expected => page.waitForFunction(value => document.getElementById('results-count')?.textContent === value, expected);
      const firstCategory = '.category-bar .provider-chip[data-index="0"]';
      await activate('#nav-live'); await count('96 canales');
      assert.equal(await page.locator('#catalog .card .poster .placeholder').count(), 0);
      assert.equal(fixture.requests.find(request => request.action === 'get_live_streams').category, null);
      assert.match(await page.locator('#filter-all').getAttribute('class'), /selected/);
      await activate(firstCategory); await count('9 canales');
      assert.match(await page.locator('.scope-note').innerText(), /Categoría 1/);
      assert.doesNotMatch(await page.locator('#filter-all').getAttribute('class'), /selected/);
      assert.equal(await page.locator('#filter-all').innerText(), 'Todo');
      const globalLive = url => url.searchParams.get('action') === 'get_live_streams' && !url.searchParams.has('category_id');
      await page.route(globalLive, route => route.fulfill({ json: Array.from({ length: 12001 }, (_, index) => ({ stream_id: index + 1 })) }));
      try {
        await activate('#filter-all');
        await page.getByText(/El catálogo completo supera el límite/).waitFor();
        assert.equal(await cardCount(), 0);
        assert.equal(await page.locator(firstCategory).isEnabled(), true);
        await activate(firstCategory); await count('9 canales');
        assert.doesNotMatch(await page.locator('#filter-all').getAttribute('class'), /selected/);
      } finally { await page.unroute(globalLive); }
      await activate('#filter-all'); await count('96 canales');
      assert.equal(await page.locator('#filter-all').evaluate(element => element === document.activeElement), true);
      await activate('#nav-series'); await count('3000 series');
      assert.equal(fixture.requests.find(request => request.action === 'get_series').category, null);
      return { fullLiveCatalog: 96, firstCategory: 9, scopeDistinct: true, oversizedGlobalFallback: 'explicit category selection', globalSeries: 3000 };
    });

    await step('Catalog loading prevents a search draft from being lost', async () => {
      const categoriesRequest = url => url.searchParams.get('action') === 'get_vod_categories';
      let releaseCategories;
      const gate = new Promise(resolve => { releaseCategories = resolve; });
      await page.route(categoriesRequest, async route => { await gate; await route.fallback(); });
      try {
        await activate('#nav-vod');
        assert.equal(await page.locator('#search-input').isDisabled(), true);
        assert.equal(await page.locator('#filter-all').isDisabled(), true);
        assert.equal(await page.locator('#catalog-sort').isDisabled(), true);
      } finally {
        releaseCategories();
      }
      await waitCatalog();
      await page.unroute(categoriesRequest);
      assert.equal(await page.locator('#results-count').innerText(), '3000 contenidos');
      assert.equal(fixture.requests.find(request => request.action === 'get_vod_streams').category, null);
      assert.equal(await page.locator('#search-input').isEnabled(), true);
      const searchField = page.locator('[data-native-input="search-input"]');
      await searchField.focus(); await page.keyboard.press('Enter');
      assert.ok(await page.locator('#search-input').evaluate(element => element === document.activeElement));
      await page.keyboard.press('Escape');
      assert.ok(await searchField.evaluate(element => element === document.activeElement));
      return { searchAvailableAfterLoading: true };
    });

    await step('3000-item catalog reuses cards and survives 100 down/up movements', async () => {
      await activate('#filter-all'); await waitCatalog();
      await page.locator('#catalog .card').first().focus();
      const retainedCard = await page.locator('#card-6').elementHandle();
      const retainedImage = await page.locator('#card-6 img').elementHandle();
      await page.locator('#catalog').evaluate(container => { container.scrollTop = 364; });
      await page.waitForFunction(() => document.activeElement.id === 'card-6' && !document.getElementById('card-0'));
      assert.equal(await retainedCard.evaluate(node => node === document.getElementById('card-6')), true);
      assert.equal(await retainedImage.evaluate(node => node === document.querySelector('#card-6 img')), true);
      await retainedCard.dispose();
      await retainedImage.dispose();
      assert.equal(await page.locator('#catalog').evaluate(container => container.clientWidth), 1150);
      await page.locator('#catalog').evaluate(container => { container.scrollTop = 0; });
      await page.locator('#card-0').focus();
      await page.evaluate(() => {
        const refs = [];
        const observer = new MutationObserver(changes => {
          for (const change of changes) for (const node of change.removedNodes) refs.push(new WeakRef(node));
        });
        observer.observe(document.getElementById('grid-spacer'), { childList: true });
        window.__cardRetentionProbe = { refs, observer };
      });
      let maxCards = await cardCount();
      report.memoryBeforeNavigation = await measureHeap();
      for (let index = 0; index < 100; index++) {
        await page.keyboard.press('ArrowDown');
        maxCards = Math.max(maxCards, await cardCount());
      }
      const distantIndex = await page.locator('#catalog .card:focus').getAttribute('data-index');
      assert.ok(Number(distantIndex) >= 100, 'Directional movement must reach a distant virtualized item.');
      await page.locator('#toast').waitFor({ state: 'hidden' });
      const visibleImagesChecked = await assertVisibleAssets();
      const focusStyle = await page.locator('#catalog .card:focus').evaluate(element => ({
        outline: getComputedStyle(element).outlineColor, width: getComputedStyle(element).outlineWidth,
        border: getComputedStyle(element).borderTopColor, borderWidth: getComputedStyle(element).borderTopWidth,
      }));
      assert.ok(focusStyle.outline === 'rgb(0, 229, 255)' && Number.parseFloat(focusStyle.width) > 0 ||
        focusStyle.border === 'rgb(0, 229, 255)' && Number.parseFloat(focusStyle.borderWidth) > 0);
      await page.screenshot({ path: path.join(artifacts, 'ui-catalog.png') });
      for (let index = 0; index < 100; index++) {
        await page.keyboard.press('ArrowUp');
        maxCards = Math.max(maxCards, await cardCount());
      }
      assert.ok(maxCards <= 24, `Mounted catalog cards exceeded budget: ${maxCards}`);
      assert.equal(await page.locator('#catalog .card:focus').getAttribute('data-index'), '0');
      await assertVisibleAssets();
      report.memoryAfterNavigation = await measureHeap();
      assert.ok(report.memoryAfterNavigation, 'Renderer garbage collection must complete for the retention check.');
      const retention = await page.evaluate(() => {
        const { refs, observer } = window.__cardRetentionProbe;
        observer.disconnect();
        delete window.__cardRetentionProbe;
        return { detached: refs.length, reachable: refs.filter(ref => ref.deref()).length };
      });
      assert.ok(retention.detached > 0);
      assert.ok(retention.reachable <= maxCards, `Detached catalog cards retained: ${retention.reachable}`);
      return { keyMovements: 200, maxMountedCards: maxCards, distantIndex: Number(distantIndex), reusedCardAndImage: true,
        visibleImagesChecked, retention, cyanFocusVisible: true, screenshot: 'ui-catalog.png' };
    });

    await step('Detail back restores the same focused card and scroll window', async () => {
      await page.locator('#catalog .card').first().focus();
      for (let index = 0; index < 15; index++) await page.keyboard.press('ArrowDown');
      const index = await page.locator('#catalog .card:focus').getAttribute('data-index');
      const before = await page.locator('#catalog').evaluate(element => ({ scrollTop: element.scrollTop, top: element.getBoundingClientRect().top }));
      await page.keyboard.press('Enter');
      await page.locator('#detail-back').waitFor({ state: 'visible' });
      await assertVisibleAssets();
      await activate('#detail-back'); await waitCatalog();
      assert.equal(await page.locator('#catalog .card:focus').getAttribute('data-index'), index);
      const after = await page.locator('#catalog').evaluate(element => ({ scrollTop: element.scrollTop, top: element.getBoundingClientRect().top }));
      assert.deepEqual(after, before);
      return { restoredIndex: Number(index) };
    });

    await step('Catalog stars remain independent while Mi lista updates immediately after detail removal', async () => {
      await page.keyboard.down('Enter'); await page.waitForTimeout(500); await page.keyboard.up('Enter');
      assert.equal(await page.locator('#detail-play').count(), 0, 'long OK marks a star without opening the detail');
      await page.keyboard.press('Enter');
      await page.locator('#detail-favorite').waitFor({ state: 'visible' });
      await activate('#detail-favorite');
      await activate('#detail-back');
      await activate('#nav-home');
      await activate('#nav-list'); await waitCatalog();
      assert.equal(await cardCount(), 1);
      await activate('#catalog-sort'); await activate('#sort-name');
      assert.equal(await cardCount(), 1, 'sorting Mi lista must keep its saved content');
      const bothCollections = await page.evaluate(() => Object.keys(localStorage)
        .map(key => { try { return JSON.parse(localStorage.getItem(key)); } catch { return {}; } })
        .find(value => Array.isArray(value.favorites) && value.favorites.length));
      assert.equal(bothCollections.starred.length, 1);
      assert.equal(bothCollections.starred[0].id, bothCollections.favorites[0].id);
      await page.locator('#catalog .card').first().focus(); await page.keyboard.press('Enter');
      await page.locator('#detail-favorite').waitFor({ state: 'visible' });
      await activate('#detail-favorite');
      await activate('#detail-back');
      await page.waitForFunction(() => document.querySelector('#catalog') && !document.querySelector('#catalog .card'));
      assert.equal(await cardCount(), 0);
      assert.match(await page.locator('#catalog').innerText(), /Mi lista está vacía/i);
      await activate('#nav-home'); await activate('#nav-vod'); await waitCatalog();
      await activate('#filter-favorites'); await waitCatalog();
      assert.equal(await cardCount(), 1, 'removing Mi lista must preserve the catalog star');
      await page.locator('#catalog .card').first().focus();
      await page.keyboard.down('Enter'); await page.waitForTimeout(500); await page.keyboard.up('Enter');
      await page.waitForFunction(() => document.querySelector('#catalog') && !document.querySelector('#catalog .card'));
      return { addedFavoriteVisible: true, removedFavoriteDisappearsOnBack: true, independentCatalogStars: true,
        longOkDoesNotOpenDetail: true, savedFavorites: 0 };
    });

    await step('Season selector orders numeric seasons and groups episodes', async () => {
      await activate('#nav-series'); await waitCatalog();
      await page.locator('#catalog .card').first().focus(); await page.keyboard.press('Enter');
      await page.locator('#season-button').waitFor({ state: 'visible' });
      await activate('#season-button');
      const modal = page.locator('#modal'); await modal.waitFor({ state: 'visible' });
      const labels = await modal.locator('button').allTextContents();
      const seasonNumbers = labels.map(label => /(?:Temporada\s*)?(\d+)/i.exec(label)).filter(Boolean).map(match => Number(match[1]));
      assert.deepEqual(seasonNumbers, [1, 2, 10]);
      const season2 = modal.locator('button').filter({ hasText: /Temporada\s*2\b/i }).first();
      await season2.focus(); await page.keyboard.press('Enter');
      await modal.waitFor({ state: 'hidden' });
      const body = await page.locator('#app').innerText();
      assert.match(body, /Episodio 1/); assert.match(body, /Episodio 2/);
      await assertVisibleAssets();
      return { numericSeasonOrder: seasonNumbers, episodeGrouping: 'season 2' };
    });

    await step('Continuar viendo restores the saved episode season and retries episode metadata without restarting playback', async () => {
      await activate('#episode-1');
      await page.locator('#player-back').waitFor({ state: 'visible' });
      await page.evaluate(() => { document.getElementById('video-player').currentTime = 17.345; });
      await activate('#player-back');
      await activate('#detail-back');
      await activate('#nav-home');
      await activate('#home-cache');

      let releaseFailure;
      const pendingFailure = new Promise(resolve => { releaseFailure = resolve; });
      const seriesInfo = url => url.searchParams.get('action') === 'get_series_info';
      await page.route(seriesInfo, async route => {
        await pendingFailure;
        await route.fulfill({ status: 500, json: {} });
      }, { times: 1 });
      try {
        await activate('button[data-action="recent"][data-item-kind="episode"][data-item-id="202"]');
        await activate('#player-playlist');
        assert.match(await page.locator('#playlist-episodes').innerText(), /Cargando episodios/);
        const opens = await page.evaluate(() => window.__syntheticMedia.opens);
        releaseFailure();
        await page.locator('#playlist-retry').waitFor({ state: 'visible' });
        await activate('#playlist-retry');
        const items = page.locator('#playlist-episodes [data-action="playlist-item"]');
        await items.first().waitFor({ state: 'visible' });
        assert.deepEqual(await items.allTextContents(), ['Episodio 1', '▶ Episodio 2']);
        assert.equal(await page.locator('#player-prev').isEnabled(), true);
        assert.equal(await page.locator('#player-next').isEnabled(), true);
        assert.equal(await page.evaluate(() => window.__syntheticMedia.opens), opens);
        await items.first().focus(); await page.keyboard.press('Enter');
        await page.locator('#modal').waitFor({ state: 'hidden' });
        assert.equal(await page.locator('#video-player').evaluate(video => video.src.endsWith('/201.mp4')), true);
      } finally { releaseFailure(); }
      await page.evaluate(() => { document.getElementById('video-player').currentTime = 24.125; });
      await activate('#player-back');
      const recent = page.locator('.continue-cell[data-action="recent"]');
      const recentEpisodes = recent.filter({ has: page.locator('[data-cover-kind="series"]') });
      assert.deepEqual(await recentEpisodes.evaluateAll(nodes => nodes.map(node => node.dataset.itemId)), ['201']);
      assert.equal(Number(await page.locator('#nav-history + .count-badge').innerText()), await recent.count());
      const episodeProgress = await page.evaluate(() => Object.keys(localStorage)
        .flatMap(key => JSON.parse(localStorage.getItem(key)).history || [])
        .filter(item => item.kind === 'episode').map(item => [item.id, item.positionMs]));
      assert.deepEqual(episodeProgress, [['201', 24125], ['202', 17345]]);
      await activate('#nav-series'); await waitCatalog();
      await activate('#card-0');
      await page.locator('#season-button').waitFor({ state: 'visible' });
      return { historyEpisode: 202, siblingEpisode: 201, episodeMetadataRetry: true, recentEpisodePerSeries: true };
    });

    await step('Profile name and avatar save while cancellation preserves the previous profile', async () => {
      await activate('#detail-back');
      await activate('#nav-home');
      await activate('#nav-profile');
      await page.locator('#modal').waitFor({ state: 'visible' });
      assert.equal(await page.locator('[id^="avatar-option-"]').count(), 8);
      const authorizationsBeforeMetadataEdit = fixture.requests.filter(request => request.action === 'user_info').length;
      await page.locator('#profile-name').fill('Perfil de prueba');
      await activate('#avatar-option-4');
      await activate('#profile-save');
      await page.locator('#modal').waitFor({ state: 'hidden' });
      assert.equal(fixture.requests.filter(request => request.action === 'user_info').length, authorizationsBeforeMetadataEdit,
        'name/avatar-only edit must not reauthenticate');
      assert.equal(await page.locator('#nav-profile').evaluate(element => element === document.activeElement), true);
      await activate('#nav-profile');
      await page.locator('#profile-name').fill('Cambio que se cancela');
      await page.locator('#profile-server').fill(base + '/cancelled');
      await page.locator('#profile-user').fill('cancelled-user');
      await page.locator('#profile-password').fill('cancelled-password-material');
      await activate('#avatar-option-1'); await activate('#profile-cancel');
      await page.locator('#modal').waitFor({ state: 'hidden' });
      assert.equal(await page.locator('#nav-profile').evaluate(element => element === document.activeElement), true);
      const profile = await page.evaluate(() => Object.keys(localStorage)
        .map(key => { try { return JSON.parse(localStorage.getItem(key)); } catch { return {}; } })
        .find(value => value.name === 'Perfil de prueba'));
      assert.equal(profile.avatarId, 4);
      await activate('#nav-profile');
      assert.equal(await page.locator('#profile-server').inputValue(), base);
      assert.equal(await page.locator('#profile-user').inputValue(), 'synthetic-user');
      assert.equal(await page.locator('#profile-password').inputValue(), syntheticPassword);
      await activate('#profile-password-toggle');
      assert.equal(await page.locator('#profile-password').getAttribute('type'), 'text');
      await activate('#profile-password-toggle');
      assert.equal(await page.locator('#profile-password').getAttribute('type'), 'password');
      await page.locator('#profile-server').fill(base + '/updated');
      await page.locator('#profile-user').fill('synthetic-user-updated');
      await page.locator('#profile-password').fill('rejected-password-material');
      await page.keyboard.press('Enter');
      await activate('#profile-save');
      await page.waitForFunction(() => document.getElementById('profile-error').textContent.trim() && !document.getElementById('profile-save').disabled);
      assert.equal(fixture.requests.at(-1).accessVersion, 'invalid');
      assert.equal(await page.locator('#modal').isVisible(), true);
      await activate('#profile-cancel'); await page.locator('#modal').waitFor({ state: 'hidden' });
      await activate('#nav-vod'); await waitCatalog(); await activate('#category-button');
      const untouchedCategory = page.locator('#modal button').filter({ hasText: 'Categoría 3' }).first();
      await untouchedCategory.focus(); await page.keyboard.press('Enter');
      await page.locator('#modal').waitFor({ state: 'hidden' }); await waitCatalog();
      assert.equal(fixture.requests.at(-1).accessVersion, 'original', 'failed validation must leave the old API usable');
      await activate('#nav-home');
      await activate('#nav-profile');
      assert.equal(await page.locator('#profile-server').inputValue(), base, 'failed validation must preserve the active server');
      assert.equal(await page.locator('#profile-user').inputValue(), 'synthetic-user');
      assert.equal(await page.locator('#profile-password').inputValue(), syntheticPassword);
      await page.locator('#profile-server').fill(base + '/updated');
      await page.locator('#profile-user').fill('synthetic-user-updated');
      await page.locator('#profile-password').fill(updatedSyntheticPassword);
      await page.keyboard.press('Enter');
      await activate('#profile-save'); await page.locator('#modal').waitFor({ state: 'hidden' });
      assert.equal(fixture.requests.at(-1).accessVersion, 'updated');
      await activate('#nav-profile');
      assert.equal(await page.locator('#profile-name').inputValue(), 'Perfil de prueba');
      assert.equal(await page.locator('#profile-server').inputValue(), base + '/updated');
      assert.equal(await page.locator('#profile-user').inputValue(), 'synthetic-user-updated');
      assert.equal(await page.locator('#profile-password').inputValue(), updatedSyntheticPassword);
      await activate('#profile-cancel'); await page.locator('#modal').waitFor({ state: 'hidden' });
      await assertVisibleAssets();
      const saved = await page.evaluate(() => Object.keys(localStorage).map(key => localStorage.getItem(key)).join('\n'));
      assert.ok(saved.includes('Perfil de prueba'));
      assert.ok(!saved.includes(syntheticPassword));
      assert.ok(!saved.includes(updatedSyntheticPassword));
      assert.ok(!saved.includes('cancelled-password-material'));
      assert.ok(!saved.includes('rejected-password-material'));
      assert.ok(!saved.includes('synthetic-user'));
      return { avatarPreset: 4, cancelledEditsPersisted: false, modalFocusRestored: true,
        unchangedAccessReauthenticated: false, failedValidationKeptPreviousAccount: true,
        changedAccessValidated: true, credentialMaterialFoundInLocalStorage: false };
    });

    await step('Home, scoped search and category dialog remain keyboard accessible', async () => {
      await activate('#nav-home');
      assert.equal(await page.locator('.nav-tile').count(), 3);
      await assertVisibleAssets();
      await activate('#nav-vod'); await waitCatalog();
      await page.locator('#search-input').fill('2999');
      await page.locator('#search-input').press('Enter');
      await page.waitForFunction(() => document.querySelectorAll('#catalog .card').length === 1);
      await waitCatalog();
      assert.equal(await cardCount(), 1);
      assert.match(await page.locator('#catalog .card').innerText(), /2999/);
      await activate('#category-button');
      await page.locator('#modal').waitFor({ state: 'visible' });
      const category2 = page.locator('#modal button').filter({ hasText: 'Categoría 2' }).first();
      await category2.focus(); await page.keyboard.press('Enter');
      await page.locator('#modal').waitFor({ state: 'hidden' }); await waitCatalog();
      assert.match(await page.locator('.scope-note').innerText(), /Categoría 2/);
      assert.equal(await cardCount(), 1);
      await activate('#category-button');
      await page.keyboard.press('Escape');
      await page.locator('#modal').waitFor({ state: 'hidden' });
      assert.equal(await page.locator('#category-button').evaluate(element => element === document.activeElement), true);
      return { searchScope: 'selected category', modalBackRestoresFocus: true };
    });

    await step('Mock playback closes on hide and requires explicit restart on return', async () => {
      await activate('#nav-vod'); await waitCatalog();
      await page.locator('#catalog .card').first().focus(); await page.keyboard.press('Enter');
      await page.locator('#detail-play:not([disabled])').waitFor({ state: 'visible' });
      await activate('#detail-play');
      await page.locator('#player-back').waitFor({ state: 'visible' });
      await page.waitForFunction(() => Nexo.diagnostics.snapshot().events.some(event => event.type === 'playing'));
      await activate('#player-toggle');
      assert.match(await page.locator('#player-toggle').getAttribute('aria-label'), /Reanudar|Reproducir/);
      await activate('#player-toggle');
      assert.match(await page.locator('#player-toggle').getAttribute('aria-label'), /Pausar/);
      await page.evaluate(() => {
        const video = document.getElementById('video-player');
        video.currentTime = 42;
        video.dispatchEvent(new Event('timeupdate'));
      });
      await activate('#player-back'); await activate('#detail-back');
      await activate('#nav-home');
      const poster = page.locator('.continue-cell[data-item-kind="vod"] .continue-art img.loaded').first();
      await poster.waitFor({ state: 'visible' });
      assert.equal(await page.locator('.continue-art .material-icon').count(), 0);
      assert.ok(await poster.evaluate(node => node.naturalWidth > 0));
      assert.ok(!await page.evaluate(() => Object.keys(localStorage).some(key => localStorage.getItem(key).includes('/poster.svg'))));
      await activate('#nav-live'); await waitCatalog();
      await page.locator('#catalog .card').first().focus(); await page.keyboard.press('Enter');
      if (await page.locator('#detail-play').count()) await activate('#detail-play');
      await page.locator('#player-back').waitFor({ state: 'visible' });
      await page.waitForFunction(() => window.__syntheticMedia.plays > 0);
      await activate('#player-audio');
      await page.locator('#modal').waitFor({ state: 'visible' });
      assert.match(await page.locator('#modal').innerText(), /no permite enumerar/i);
      await page.keyboard.press('Escape');
      assert.equal(await page.locator('#player-audio').evaluate(element => element === document.activeElement), true);
      const opensBeforeSwitches = await page.evaluate(() => window.__syntheticMedia.opens);
      await page.evaluate(() => {
        for (let index = 0; index < 80; index++) {
          document.dispatchEvent(new KeyboardEvent('keydown', { keyCode: 427, which: 427, bubbles: true }));
        }
      });
      await page.waitForFunction(expected => window.__syntheticMedia.opens === expected, opensBeforeSwitches + 80);
      assert.equal(await page.evaluate(() => window.__syntheticMedia.opensWhileActive), 0);
      const opens = await page.evaluate(() => window.__syntheticMedia.opens);
      const channel = await page.locator('.player-top h2').innerText();
      await page.evaluate(() => window.__testVisibility(true));
      await page.waitForFunction(() => window.__syntheticMedia.active === 0);
      await page.evaluate(() => document.dispatchEvent(new KeyboardEvent('keydown', { keyCode: 427, which: 427, bubbles: true })));
      assert.equal(await page.evaluate(() => window.__syntheticMedia.opens), opens);
      await page.evaluate(() => window.__testVisibility(false));
      assert.equal(await page.evaluate(() => window.__syntheticMedia.opens), opens);
      assert.equal(await page.locator('#player-retry').evaluate(element => element === document.activeElement), true);
      await page.keyboard.press('Enter');
      await page.waitForFunction(expected => window.__syntheticMedia.opens === expected, opens + 1);
      assert.equal(await page.locator('.player-top h2').innerText(), channel);
      await activate('#player-back');
      return { simulatedMediaSessions: await page.evaluate(() => window.__syntheticMedia), realPlaybackTested: false };
    });

    await step('History remains bounded after repeated synthetic channel changes', async () => {
      await activate('#nav-home');
      await activate('#nav-history'); await waitCatalog();
      assert.ok(await cardCount() <= 18);
      const savedHistories = await page.evaluate(() => Object.keys(localStorage)
        .map(key => { try { return JSON.parse(localStorage.getItem(key)).history || []; } catch { return []; } }));
      assert.ok(savedHistories.some(history => history.length === 60));
      assert.ok(savedHistories.every(history => history.length <= 60));
      return { historyLimit: 60, rapidSyntheticChannelChanges: 80, noPhysicalSocketsMeasured: true };
    });

    await step('Settings retain focus and the diagnostic panel scrolls with the remote', async () => {
      await activate('#nav-home'); await activate('#nav-settings');
      await activate('#format');
      assert.equal(await page.locator('#format').evaluate(node => node === document.activeElement), true);
      await activate('#format');
      await activate('#profile-diagnostics');
      await page.keyboard.press('ArrowUp');
      assert.equal(await page.locator('.diagnostic-data').evaluate(node => node === document.activeElement), true);
      await page.keyboard.press('ArrowDown');
      assert.ok(await page.locator('.diagnostic-data').evaluate(node => node.scrollTop > 0));
      await page.keyboard.press('Escape');
      assert.equal(await page.locator('#profile-diagnostics').evaluate(node => node === document.activeElement), true);
      return { formatRetainsFocus: true, diagnosticScrollsByRemote: true };
    });

    await step('Logout clears the session and leaves no credential material in storage', async () => {
      await activate('#nav-home');
      await activate('#nav-settings'); await activate('#logout');
      await page.locator('#login-form').waitFor({ state: 'visible' });
      const saved = await page.evaluate(() => Object.keys(localStorage).map(key => localStorage.getItem(key)).join('\n'));
      assert.ok(!saved.includes(syntheticPassword));
      assert.ok(!saved.includes(updatedSyntheticPassword));
      assert.ok(!saved.includes('synthetic-user'));
      assert.equal(await page.evaluate(() => window.__syntheticMedia.active), 0);
      assert.equal(await page.locator('#password').inputValue(), '');
      return { credentialMaterialFoundInLocalStorage: false };
    });
    await step('A restored page does not show a catalog with a disposed session', async () => {
      await activate('#demo');
      await page.locator('#tile-live').waitFor({ state: 'visible' });
      await page.evaluate(() => {
        window.dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true }));
        window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));
      });
      assert.equal(await page.locator('[data-native-input="server"]').evaluate(node => node === document.activeElement), true);
      return { returnsToLogin: true };
    });
    assert.deepEqual(report.pageErrors, []);
    report.result = 'passed';
  } catch (error) {
    report.result = 'failed';
    if (page) await page.screenshot({ path: path.join(artifacts, 'ui-failure.png') }).catch(() => {});
    throw error;
  } finally {
    report.requests = fixture.requests;
    fs.writeFileSync(path.join(artifacts, 'browser-results.json'), JSON.stringify(report, null, 2) + '\n');
    if (browser) await browser.close();
    await fixture.close();
  }
});

module.exports = { createFixtureServer, syntheticPassword };
