'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { execFileSync } = require('node:child_process');
const { chromium } = require('playwright');

test('NetCast App Test ZIP loads and plays both packaged demo channels', { timeout: 60000 }, async () => {
  const root = path.resolve(__dirname, '..');
  const tempRoot = fs.realpathSync(os.tmpdir());
  const temporary = fs.mkdtempSync(path.join(tempRoot, 'nexo-netcast-'));
  let browser;
  try {
    const python = process.env.NEXO_PYTHON || 'python';
    const preview = path.join(temporary, 'preview');
    execFileSync(python, ['-B', '-c', [
      'import runpy, sys, zipfile',
      'from pathlib import Path',
      "pack = runpy.run_path('tools/package-netcast.py')['make_package']",
      'archive = pack(Path(sys.argv[1]))',
      'with zipfile.ZipFile(archive) as contents: contents.extractall(sys.argv[2])',
    ].join('\n'), temporary, preview], { cwd: root, encoding: 'utf8' });

    const manifest = fs.readFileSync(path.join(preview, 'lgconfig.xml'), 'utf8');
    assert.match(manifest, /<sdk_version>03\.00\.00<\/sdk_version>/);
    assert.match(manifest, /<resolution>1280,720<\/resolution>/);
    assert.equal(fs.existsSync(path.join(preview, 'appinfo.json')), false);
    assert.equal(fs.existsSync(path.join(preview, 'config.xml')), false);
    const executablePath = process.env.NEXO_BROWSER || [
      'C:/Program Files/Google/Chrome/Application/chrome.exe',
      'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
      'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
    ].find(file => fs.existsSync(file));
    browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
    const network = [];
    const pageErrors = [];
    page.on('request', request => { if (/^https?:/.test(request.url())) { network.push(request.url()); } });
    page.on('pageerror', error => pageErrors.push(error.message));
    await page.addInitScript(() => { window.NetCastExit = () => { window.exitedByNetCast = true; }; });
    await page.goto(pathToFileURL(path.join(preview, 'index.html')).href);
    assert.deepEqual(await page.evaluate(() => {
      const profile = Nexo.runtime.detect();
      return [profile.platform, profile.animations, document.body.className];
    }), ['netcast', false, 'legacy reduced']);
    async function activate(selector) {
      await page.locator(selector).focus();
      await page.keyboard.press('Enter');
    }
    async function playing(asset) {
      await page.waitForFunction(name => {
        const video = document.getElementById('video-player');
        return video.currentSrc.endsWith('/assets/demo/' + name + '.mp4') && video.videoWidth > 0 &&
          video.currentTime >= 0.2 && !video.paused;
      }, asset, { timeout: 10000 });
    }
    async function netcastBack() {
      await page.evaluate(() => document.dispatchEvent(new KeyboardEvent('keydown', {
        keyCode: 461, bubbles: true, cancelable: true
      })));
    }
    assert.equal(await page.evaluate(() => document.activeElement.getAttribute('data-native-input')), 'server');
    for (let step = 0; step < 4; step += 1) { await page.keyboard.press('ArrowDown'); }
    assert.equal(await page.evaluate(() => document.activeElement.id), 'demo');
    await page.keyboard.press('Enter');
    await activate('#tile-live');
    await activate('#card-0');
    await playing('costa');
    await activate('#player-next');
    await playing('orbita');
    await netcastBack();
    assert.equal(await page.locator('#video-player').evaluate(video => !video.getAttribute('src')), true);
    await netcastBack();
    await netcastBack();
    await page.locator('#login-form').waitFor({ state: 'visible' });
    await netcastBack();
    await activate('#exit-confirm');
    assert.equal(await page.evaluate(() => window.exitedByNetCast), true);
    assert.deepEqual(network, []);
    assert.deepEqual(pageErrors, []);
  } finally {
    if (browser) { await browser.close(); }
    if (path.dirname(path.resolve(temporary)) === tempRoot) { fs.rmSync(temporary, { recursive: true, force: true }); }
  }
});
