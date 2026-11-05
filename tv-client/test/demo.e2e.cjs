'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { chromium } = require('playwright');
const { createFixtureServer } = require('./browser.e2e.cjs');

test('Demo plays its packaged channels, film and episodes without provider access', { timeout: 60000 }, async () => {
  const fixture = createFixtureServer();
  let browser;
  try {
    const base = await fixture.start();
    const executablePath = process.env.NEXO_BROWSER || [
      'C:/Program Files/Google/Chrome/Application/chrome.exe',
      'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
      'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
    ].find(file => fs.existsSync(file));
    browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    const context = await browser.newContext({ viewport: { width: 1280, height: 720 } });
    const externalRequests = [];
    await context.route('**/*', route => {
      const url = new URL(route.request().url());
      if (url.origin === base || url.protocol === 'data:' || url.protocol === 'blob:') { return route.continue(); }
      externalRequests.push(url.origin);
      return route.abort();
    });
    const page = await context.newPage();
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.name));
    const cards = page.locator('#catalog .card');
    const video = page.locator('#video-player');
    const player = page.locator('#player-chrome');
    const title = page.locator('.player-top h2');

    async function activate(selector) {
      await page.locator(selector).focus();
      await page.keyboard.press('Enter');
    }
    async function catalog(section, count) {
      await activate('#nav-' + section);
      await cards.first().waitFor({ state: 'visible' });
      assert.equal(await cards.count(), count);
      const poster = cards.first().locator('.poster img.loaded');
      await poster.waitFor({ state: 'visible' });
      assert.ok(await poster.evaluate(node => node.naturalWidth > 0 && new URL(node.src).pathname.startsWith('/assets/demo/')));
    }
    async function playing(asset, previousSource = '') {
      await player.waitFor({ state: 'visible' });
      await page.waitForFunction(({ base, asset, previousSource }) => {
        const node = document.getElementById('video-player');
        if (!node || !node.currentSrc || node.currentSrc === previousSource) { return false; }
        const url = new URL(node.currentSrc);
        return url.origin === base && url.pathname === '/assets/demo/' + asset + '.mp4' && node.videoWidth > 0 &&
          node.readyState >= 2 && !node.paused && node.currentTime >= 0.25;
      }, { base, asset, previousSource });
      return video.evaluate(node => node.currentSrc);
    }

    await page.goto(base);
    const originalStorage = await page.evaluate(() => Object.entries(localStorage));
    assert.equal(await page.locator('#demo').innerText(), 'Modo demo sin cuenta');
    await activate('#demo');
    await catalog('live', 2);
    await activate('#card-0');
    const firstChannel = await playing('costa');
    assert.equal(await title.innerText(), 'Costa al amanecer');
    await activate('#player-next');
    await playing('orbita', firstChannel);
    assert.equal(await title.innerText(), 'Órbita');
    await activate('#player-back');

    await catalog('vod', 1);
    await activate('#card-0');
    await activate('#detail-play');
    await playing('ciudad');
    assert.equal(await title.innerText(), 'Ciudad de neón');
    await activate('#player-toggle');
    assert.equal(await video.evaluate(node => node.paused), true);
    await activate('#player-toggle');
    await playing('ciudad');
    await activate('#player-back');
    await activate('#detail-back');

    await catalog('series', 1);
    await activate('#card-0');
    assert.equal(await page.locator('#episodes [data-action="episode"]').count(), 2);
    await activate('#episode-0');
    const firstEpisode = await playing('costa');
    await activate('#player-next');
    await playing('orbita', firstEpisode);
    assert.match(await title.innerText(), /Órbita/);
    await activate('#player-back');
    await activate('#detail-home');
    await activate('.continue-cell[data-action="recent"][data-item-kind="episode"]');
    await playing('orbita');
    assert.match(await title.innerText(), /Órbita/);
    await activate('#player-playlist');
    const playlist = page.locator('#modal [data-action="playlist-item"]');
    assert.deepEqual(await playlist.allTextContents(), ['Costa al amanecer', '▶ Órbita']);
    await page.keyboard.press('Escape');
    await activate('#player-back');

    await catalog('series', 1);
    await activate('#card-0');
    await activate('#season-button');
    const seasons = page.locator('#modal [data-action="choose-season"]');
    assert.deepEqual(await seasons.allTextContents(), ['Temporada 1', 'Temporada 2']);
    await activate('#modal [data-season="2"]');
    assert.equal(await page.locator('#episodes [data-action="episode"]').count(), 1);
    await activate('#episode-0');
    await playing('ciudad', firstEpisode);
    assert.equal(await title.innerText(), 'Ciudad de neón');
    await activate('#player-back');
    await activate('#detail-back');

    await activate('#nav-settings');
    assert.match(await page.locator('#logout').innerText(), /Salir del modo demo/);
    await activate('#logout');
    await page.locator('#login-form').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#server').inputValue(), '');
    assert.equal(await page.locator('#username').inputValue(), '');
    assert.equal(await page.locator('#password').inputValue(), '');
    assert.equal(await video.evaluate(node => node.paused && !node.getAttribute('src')), true);
    assert.deepEqual(await page.evaluate(() => Object.entries(localStorage)), originalStorage);
    assert.deepEqual(fixture.requests, []);
    assert.deepEqual(externalRequests, []);
    assert.deepEqual(pageErrors, []);
  } finally {
    if (browser) { await browser.close(); }
    await fixture.close();
  }
});
