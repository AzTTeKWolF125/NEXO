/* Browser coverage of the app's native IME integration and layout.
 * The OS keyboard UI itself is checked separately in the vendor SDKs. */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const { createFixtureServer, syntheticPassword } = require('./browser.e2e.cjs');

test('Native TV fields remain visible and accept text without an app keyboard', { timeout: 60000 }, async () => {
  const report = { generatedUtc: new Date().toISOString(), environment: 'Chromium, simulated TV IME notifications and local fixture',
    physicalTVTested: false, nativeIMEWindowTested: false, realMediaDecoded: false, tests: [] };
  const fixture = createFixtureServer();
  let browser;
  const input = (page, id) => page.locator('#' + id);
  const field = (page, id) => page.locator('[data-native-input="' + id + '"]');
  async function focus(locator) { assert.ok(await locator.evaluate(node => node === document.activeElement)); }
  async function activate(page, locator) { await locator.focus(); await page.keyboard.press('Enter'); }
  async function edit(page, id) {
    await activate(page, field(page, id));
    await focus(input(page, id));
    assert.equal(await page.locator('#tv-keyboard').count(), 0);
  }
  async function assertFieldVisible(page, id) {
    await page.waitForFunction(id => {
      const stage = document.querySelector('#stage.native-ime');
      if (!stage) return false;
      const rect = document.getElementById(id).getBoundingClientRect();
      const panel = document.getElementById(id).closest('.login-panel,.profile-editor-content,.catalog-panel');
      const bounds = panel.getBoundingClientRect();
      // scrollTop can be rounded to a pixel while layout retains fractions.
      const scrollRounding = 1;
      return rect.height > 0 && rect.top >= Math.max(0, bounds.top) - scrollRounding &&
        rect.bottom <= Math.min(350, window.innerHeight, bounds.bottom) + scrollRounding;
    }, id);
  }
  async function lgVisibility(page, visibility) {
    await page.evaluate(visibility => document.dispatchEvent(new CustomEvent('keyboardStateChange', { detail: { visibility } })), visibility);
  }
  async function tizenKey(page, code) {
    await page.evaluate(code => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {
      keyCode: code, which: code, bubbles: true, cancelable: true
    })), code);
  }
  const artifacts = path.resolve(__dirname, '..', 'artifacts');
  try {
    const base = await fixture.start();
    const executablePath = process.env.NEXO_BROWSER || [
      'C:/Program Files/Google/Chrome/Application/chrome.exe',
      'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
      'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
    ].find(filename => fs.existsSync(filename));
    browser = await chromium.launch({ headless: true, ...(executablePath ? { executablePath } : {}) });
    for (const platform of ['webOS 26.0', 'Tizen 10.0']) {
      const context = await browser.newContext({ viewport: { width: 1280, height: 720 },
        userAgent: 'Mozilla/5.0 AppleWebKit/537.36 Chrome/130.0.0.0 ' + platform });
      await context.route('**/*', route => new URL(route.request().url()).origin === base ? route.continue() : route.abort());
      const page = await context.newPage();
      const errors = [];
      page.on('pageerror', error => errors.push(error.name));
      await page.goto(base);
      await focus(field(page, 'server'));
      const samsung = platform.indexOf('Tizen') === 0;
      const done = async () => samsung ? tizenKey(page, 65376) : page.keyboard.press('Enter');
      for (const [id, value] of [['server', base], ['username', 'synthetic-user'], ['password', syntheticPassword]]) {
        await edit(page, id);
        if (!samsung) await lgVisibility(page, true);
        await assertFieldVisible(page, id);
        await page.keyboard.insertText(value);
        if (samsung && id === 'password') {
          await page.setViewportSize({ width: 1280, height: 432 });
          await page.waitForFunction(() => window.innerHeight === 432);
          await page.waitForTimeout(100);
          assert.equal(await page.locator('#stage').evaluate(stage => stage.getBoundingClientRect().width), 1280);
          await assertFieldVisible(page, id);
          await page.setViewportSize({ width: 1280, height: 720 });
          await page.waitForFunction(() => !document.querySelector('#stage.native-ime'));
        } else await done();
        await focus(field(page, id));
        assert.equal(await input(page, id).inputValue(), value);
      }
      assert.equal(await input(page, 'password').getAttribute('type'), 'password');
      await activate(page, input(page, 'login-submit'));
      await input(page, 'tile-live').waitFor({ state: 'visible' });
      await activate(page, input(page, 'nav-profile'));
      await edit(page, 'profile-password');
      if (!samsung) await lgVisibility(page, true);
      await assertFieldVisible(page, 'profile-password');
      if (samsung) await tizenKey(page, 65385);
      else {
        await lgVisibility(page, false);
        await input(page, 'profile-password').evaluate(input => input.blur());
        await assertFieldVisible(page, 'profile-password');
        await lgVisibility(page, true);
        await assertFieldVisible(page, 'profile-password');
        await page.keyboard.press('Escape');
      }
      assert.ok(await input(page, 'modal').isVisible());
      await focus(field(page, 'profile-password'));
      await activate(page, input(page, 'profile-cancel'));
      await activate(page, input(page, 'nav-vod'));
      await input(page, 'card-0').waitFor({ state: 'visible' });
      await edit(page, 'search-input');
      if (!samsung) await lgVisibility(page, true);
      await assertFieldVisible(page, 'search-input');
      await page.keyboard.insertText('never-matches-fixture');
      await page.waitForTimeout(320);
      await focus(input(page, 'search-input'));
      await input(page, 'search-input').fill('2999');
      await done();
      await page.waitForFunction(() => document.querySelectorAll('#catalog .card').length === 1);
      assert.match(await page.locator('#catalog .card').innerText(), /2999/);
      assert.deepEqual(errors, []);
      report.tests.push({ platform, result: 'passed', loginAndProfileInputVisible: true, searchRemainsEditableWithoutMatches: true });
      await context.close();
    }
    report.result = 'passed';
  } finally {
    report.result ||= 'failed';
    fs.writeFileSync(path.join(artifacts, 'keyboard-results.json'), JSON.stringify(report, null, 2) + '\n');
    if (browser) await browser.close();
    await fixture.close();
  }
});
