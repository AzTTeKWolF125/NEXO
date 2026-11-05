'use strict';
// Visual QA against real production Flutter RenderBoxes. No provider account,
// live media, TV decoder or pixel-equivalence claim is involved.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { chromium } = require('playwright');
const { createFixtureServer, syntheticPassword } = require('../test/browser.e2e.cjs');

const root = path.resolve(__dirname, '..');
const artifacts = path.join(root, 'artifacts');
const hashSources = () => Object.fromEntries(['src/app.js', 'src/services.js', 'src/runtime.js', 'src/player.js', 'styles.css', 'index.html']
  .map(filename => [filename, crypto.createHash('sha256').update(fs.readFileSync(path.join(root, filename))).digest('hex')]));
const maps = {
  home: { rail: '.tv-rail', homeHeader: '.home-header', homeGreeting: '.home-header h1',
    homeLive: '#tile-live', homeVod: '#tile-vod', homeSeries: '#tile-series' },
  catalog: { rail: '.tv-rail', catalogToolbar: '.catalog-toolbar', catalogSearch: '#search-form',
    categoryBar: '.category-bar', catalogCard0: '#card-0', catalogCard1: '#card-1', catalogCard6: '#card-6' },
};

function compareGeometry(expected, measured, tolerance = 4) {
  return Object.entries(expected).filter(([name]) => measured[name]).map(([name, reference]) => {
    // Flutter Text RenderBox measures intrinsic width; a DOM h1 occupies its
    // block. Compare line-box position/height rather than those unlike widths.
    const axes = name === 'homeGreeting' ? ['x', 'y', 'height'] : ['x', 'y', 'width', 'height'];
    const delta = Object.fromEntries(axes.map(axis => [axis, Math.round((measured[name][axis] - reference[axis]) * 1000) / 1000]));
    return { name, reference, measured: measured[name], delta, toleranceLogicalPixels: tolerance,
      result: Object.values(delta).every(value => Math.abs(value) <= tolerance) ? 'within_tolerance' : 'differs' };
  });
}

async function main() {
  fs.mkdirSync(artifacts, { recursive: true });
  const report = { generatedUtc: new Date().toISOString(), environment: 'Chrome PC, synthetic fixtures, HTML client',
    physicalTVTested: false, realMediaDecoded: false, pixelEqualityClaimed: false,
    reference: 'Flutter production widgets + actual RenderBox geometry', toleranceLogicalPixels: 4,
    sourceHashes: hashSources(), scenes: [], mediaRequests: 0, pageErrors: [] };
  const fixture = createFixtureServer({ androidParity: true });
  let browser, page;
  try {
    const base = await fixture.start();
    const executablePath = process.env.NEXO_BROWSER || [
      'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
      'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    ].find(filename => fs.existsSync(filename));
    browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    const context = await browser.newContext({ viewport: { width: 1280, height: 720 } });
    await context.route('**/*', route => new URL(route.request().url()).origin === base ? route.continue() : route.abort());
    // Black video surface with deterministic metadata for visual controls only.
    // Intercept src before the browser can create any real media connection.
    await context.addInitScript(() => {
      Object.defineProperty(navigator, 'platform', { configurable: true, get() { return 'Linux synthetic-native-visual-mock'; } });
      Object.defineProperty(HTMLMediaElement.prototype, 'src', { configurable: true,
        get() { return this.__visualSource || ''; }, set(value) { this.__visualSource = String(value); } });
      Object.defineProperty(HTMLMediaElement.prototype, 'duration', { configurable: true, get() { return 6480; } });
      Object.defineProperty(HTMLMediaElement.prototype, 'currentTime', { configurable: true,
        get() { return this.__visualPosition || 0; }, set(value) { this.__visualPosition = Number(value); } });
      const originalCanPlayType = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function (mime) { return /mpegurl/i.test(String(mime)) ? 'probably' : originalCanPlayType.call(this, mime); };
      const originalRemove = Element.prototype.removeAttribute;
      HTMLMediaElement.prototype.removeAttribute = function (name) { if (name === 'src') this.__visualSource = ''; return originalRemove.call(this, name); };
      HTMLMediaElement.prototype.load = function () { if (this.__visualSource) setTimeout(() => this.dispatchEvent(new Event('loadedmetadata')), 0); };
      HTMLMediaElement.prototype.play = function () { setTimeout(() => { this.dispatchEvent(new Event('playing')); this.dispatchEvent(new Event('timeupdate')); }, 0); return Promise.resolve(); };
      HTMLMediaElement.prototype.pause = function () {};
    });
    page = await context.newPage();
    page.on('pageerror', error => report.pageErrors.push(String(error.message).replaceAll(syntheticPassword, '[redacted]')));
    page.on('request', request => { if (request.resourceType() === 'media') report.mediaRequests++; });
    await page.goto(base, { waitUntil: 'networkidle' });
    // Seed precisely the same five history titles/progress values used by the
    // Flutter Home preview. This API and account exist only on localhost.
    await page.evaluate(({ base, password }) => new Promise((resolve, reject) => {
      const api = Nexo.services.createApi(Nexo.runtime.detect());
      api.login(base, 'synthetic-user', password, error => {
        if (error) { reject(new Error('synthetic_seed_login_failed')); return; }
        const store = Nexo.services.createStore(localStorage, api.namespace());
        store.state.name = 'Perfil de ejemplo';
        ['Horizonte azul', 'La última órbita', 'Luces de invierno', 'Rumbo al norte', 'Tiempo de volver'].forEach((title, index) => {
          store.remember({ id: String(index), kind: 'vod', title, image: '', extension: 'mp4' }, 400000 + index * 200000, 7000000);
        });
        store.save(); api.clear(); resolve();
      });
    }), { base, password: syntheticPassword });
    await page.locator('#account-name').fill('Perfil de ejemplo');
    await page.locator('#server').fill(base); await page.locator('#username').fill('synthetic-user');
    await page.locator('#password').fill(syntheticPassword); await page.locator('#login-submit').focus(); await page.keyboard.press('Enter');
    await page.locator('#tile-live').waitFor({ state: 'visible' });
    await page.evaluate(() => document.fonts.ready);
    report.fonts = await page.evaluate(() => Array.from(document.fonts).map(face => ({ family: face.family, status: face.status, weight: face.weight })));
    report.requiredFontsLoaded = report.fonts.some(font => /Roboto/i.test(font.family) && font.status === 'loaded') &&
      report.fonts.some(font => /NexoMaterial|MaterialIcons/i.test(font.family) && font.status === 'loaded');

    async function capture(scene) {
      const filename = `parity-client-${scene}-1280.png`;
      const expected = JSON.parse(fs.readFileSync(path.join(artifacts, `android-reference-${scene}-1280-geometry.json`), 'utf8'));
      const measured = {}, painted = {};
      for (const [name, selector] of Object.entries(maps[scene])) {
        const node = page.locator(selector).first();
        painted[name] = await node.boundingBox();
        // Flutter exports the outer Focus/RenderBox before the focus child's
        // scale. Measure the corresponding DOM layout box, then restore its
        // paint transform synchronously before screenshots or another frame.
        measured[name] = await node.evaluate(element => {
          const before = element.getAttribute('style');
          element.style.setProperty('transform', 'none', 'important');
          element.style.setProperty('transition', 'none', 'important');
          const rect = element.getBoundingClientRect();
          const result = { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
          if (before === null) element.removeAttribute('style'); else element.setAttribute('style', before);
          return result;
        });
        if (!measured[name]) throw new Error(`missing_geometry:${scene}:${name}`);
      }
      const styles = await page.evaluate(() => ({ bodyFont: getComputedStyle(document.body).fontFamily,
        background: getComputedStyle(document.getElementById('app')).backgroundColor,
        cardTitleSize: document.querySelector('.card .title') ? getComputedStyle(document.querySelector('.card .title')).fontSize : null,
        headingSize: document.querySelector('.home-header h1') ? getComputedStyle(document.querySelector('.home-header h1')).fontSize : null }));
      await page.screenshot({ path: path.join(artifacts, filename) });
      report.scenes.push({ scene, clientScreenshot: filename, referenceScreenshot: `android-reference-${scene}-1280.png`,
        comparisons: compareGeometry(expected.rectangles, measured), paintedRectangles: painted,
        geometryMethod: 'outer layout rectangles; matching Flutter outer RenderBoxes; paint/focus effects also captured separately', styles });
    }
    await capture('home');
    await page.locator('#nav-profile').focus(); await page.keyboard.press('Enter');
    await page.locator('#profile-preview').waitFor({ state: 'visible' });
    await page.screenshot({ path: path.join(artifacts, 'parity-client-profile-editor-1280.png') });
    report.profile = { scene: 'Editor de perfil', clientScreenshot: 'parity-client-profile-editor-1280.png',
      referenceScreenshot: 'android-reference-profile-editor-1280.png', comparison: 'visual review; no automatic geometry or pixel equality' };
    await page.locator('#profile-cancel').focus(); await page.keyboard.press('Enter');
    await page.locator('#modal').waitFor({ state: 'hidden' });
    await page.locator('#nav-vod').focus(); await page.keyboard.press('Enter');
    await page.locator('#card-0').waitFor({ state: 'visible' });
    await page.locator('#search-input').focus();
    await page.evaluate(() => { document.getElementById('catalog').scrollTop = 0; });
    await capture('catalog');
    await page.locator('#card-0').focus(); await page.keyboard.press('Enter');
    await page.locator('#detail-play:not([disabled])').waitFor({ state: 'visible' });
    await page.screenshot({ path: path.join(artifacts, 'parity-client-vod-detail-1280.png') });
    report.detail = { clientScreenshot: 'parity-client-vod-detail-1280.png', referenceScreenshot: 'android-reference-vod-detail-1280.png',
      comparison: 'visual review; fixture titles differ between independently generated detail and catalog references' };
    report.players = [];
    async function capturePlayer(kind) {
      await page.locator('#player-back').waitFor({ state: 'visible' });
      await page.waitForFunction(() => document.getElementById('player-status').style.display === 'none');
      if (kind === 'vod') await page.evaluate(() => {
        const video = document.getElementById('video-player'); video.currentTime = 2056; video.dispatchEvent(new Event('timeupdate'));
      });
      await page.locator(kind === 'vod' ? '#player-toggle' : '#player-next').focus();
      const filename = `parity-client-player-${kind}-1280.png`;
      await page.screenshot({ path: path.join(artifacts, filename) });
      report.players.push({ scene: `Player ${kind.toUpperCase()}`, clientScreenshot: filename,
        referenceScreenshot: `android-reference-player-${kind}-1280.png`, nativeSurface: 'black synthetic mock; no decoder',
        comparison: 'visual control review; no automated geometry or pixel equality',
        pausedControlShown: await page.locator('#player-toggle').count() > 0 });
    }
    await page.locator('#detail-play').focus(); await page.keyboard.press('Enter'); await capturePlayer('vod');
    await page.locator('#player-back').focus(); await page.keyboard.press('Enter');
    await page.locator('#detail-back').focus(); await page.keyboard.press('Enter');
    await page.locator('#nav-live').focus(); await page.keyboard.press('Enter');
    await page.locator('#card-0').waitFor({ state: 'visible' });
    await page.locator('#card-0').focus(); await page.keyboard.press('Enter'); await capturePlayer('live');
    report.sourceStableDuringRun = JSON.stringify(report.sourceHashes) === JSON.stringify(hashSources());
    report.geometryDifferences = report.scenes.flatMap(scene => scene.comparisons.filter(comparison => comparison.result === 'differs').map(comparison => ({ scene: scene.scene, ...comparison })));
    report.result = report.geometryDifferences.length === 0 && report.requiredFontsLoaded && report.sourceStableDuringRun &&
      report.pageErrors.length === 0 && report.mediaRequests === 0 ? 'within_geometry_tolerance' : 'review_required';
  } catch (error) {
    report.result = 'failed'; report.error = String(error.message).replaceAll(syntheticPassword, '[redacted]');
    if (page) await page.screenshot({ path: path.join(artifacts, 'parity-failure.png') }).catch(() => {});
  } finally {
    fs.writeFileSync(path.join(artifacts, 'android-parity-results.json'), JSON.stringify(report, null, 2) + '\n');
    const panels = [...report.scenes, ...(report.profile ? [report.profile] : []), ...(report.detail ? [report.detail] : []), ...(report.players || [])].map(scene =>
      `<section><h2>${scene.scene || 'Detalle VOD'}</h2><p>Flutter de producción / cliente HTML. No es comparación de decoder ni igualdad píxel a píxel.</p><div><figure><img src="${scene.referenceScreenshot}"><figcaption>Referencia Flutter</figcaption></figure><figure><img src="${scene.clientScreenshot}"><figcaption>Cliente TV</figcaption></figure></div></section>`).join('');
    fs.writeFileSync(path.join(artifacts, 'android-parity-comparison.html'), `<!doctype html><meta charset="utf-8"><title>NEXO · Paridad Android</title><style>body{background:#0A0D14;color:#EFF2FF;font:16px Arial;margin:24px}h1{color:#00E5FF}section{margin:30px 0}section div{display:flex}figure{margin:8px;width:49%}img{width:100%;border:1px solid #0086A8}figcaption{padding:8px}</style><h1>NEXO · Revisión de paridad</h1><p>Resultado: ${report.result}. Consultar android-parity-results.json para diferencias geométricas y límites.</p>${panels}`);
    if (browser) await browser.close(); await fixture.close();
  }
  console.log(JSON.stringify({ result: report.result, geometryDifferences: report.geometryDifferences?.length,
    requiredFontsLoaded: report.requiredFontsLoaded, mediaRequests: report.mediaRequests,
    report: 'artifacts/android-parity-results.json', comparison: 'artifacts/android-parity-comparison.html' }));
  return report.result === 'within_geometry_tolerance' ? 0 : 1;
}

if (require.main === module) main().then(code => { process.exitCode = code; });
module.exports = { compareGeometry };
