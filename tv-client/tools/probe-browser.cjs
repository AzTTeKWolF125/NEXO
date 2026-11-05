/* Opt-in real-provider UI check. Credentials enter only through stdin. No media is opened. */
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const server = require('./serve.cjs');
const root = path.resolve(__dirname, '..');
async function main() {
  let input = ''; for await (const chunk of process.stdin) input += chunk;
  const config = JSON.parse(input); input = '';
  if (!/^https?:\/\//.test(config.base || '') || !config.username || !config.password) throw new Error('INVALID_INPUT');
  const executablePath = [process.env.NEXO_BROWSER, 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe', 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'].find(p => p && fs.existsSync(p));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const browser = await chromium.launch({ executablePath, headless: true });
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
  const report = { generatedUtc: new Date().toISOString(), environment: 'PC Chrome against authorized internal provider',
    providerHost: new URL(config.base).hostname, physicalTVTested: false, realMediaDecoded: false, mediaRequestsOpened: 0, results: [], failedRequests: [], pageErrorTypes: [] };
  page.on('pageerror', error => report.pageErrorTypes.push(error.name || 'Error'));
  page.on('requestfailed', request => {
    const failure = request.failure();
    report.failedRequests.push({ resourceType: request.resourceType(), code: /^net::[A-Z0-9_]+$/.test(failure?.errorText || '') ? failure.errorText : 'NETWORK_ERROR' });
  });
  page.on('request', request => { if (request.resourceType() === 'media') report.mediaRequestsOpened++; });
  try {
    await page.goto('http://127.0.0.1:' + server.address().port, { waitUntil: 'domcontentloaded' });
    await page.locator('#server').fill(config.base);
    await page.locator('#username').fill(config.username);
    await page.locator('#password').fill(config.password);
    await page.locator('#login-submit').click();
    await page.locator('#nav-home').waitFor({ timeout: 20000 });
    report.results.push({ name: 'real-provider login from packaged-source browser origin', result: 'passed', browserCORSPathPassed: true });
    for (const kind of ['live', 'vod', 'series']) {
      await page.locator('#nav-' + kind).click();
      await page.waitForFunction(() => document.querySelector('#catalog .card') ||
        document.querySelector('#catalog .empty h2') && !/Cargando/.test(document.querySelector('#catalog .empty h2').textContent), { timeout: 22000 });
      const mounted = await page.locator('#catalog .card').count();
      const summary = await page.locator('.subhead .muted').innerText();
      report.results.push({ name: kind + ' first-category catalog', result: mounted > 0 ? 'passed' : 'empty-or-blocked', mountedCards: mounted,
        itemCount: Number(/^(\d+)/.exec(summary)?.[1] || 0) });
      if (mounted && kind !== 'live') {
        await page.locator('#catalog .card').first().click();
        if (kind === 'vod') {
          await page.waitForFunction(() => { const b = document.querySelector('#detail-play'); return b && !b.disabled; }, { timeout: 20000 });
          report.results.push({ name: 'VOD details', result: 'passed' });
        } else {
          await page.waitForFunction(() => document.querySelector('#episodes button') ||
            document.querySelector('#season-button')?.textContent === 'Sin episodios', { timeout: 20000 });
          report.results.push({ name: 'series season/episode details', result: 'passed', episodeButtons: await page.locator('#episodes [data-action="episode"]').count() });
        }
        await page.locator('#detail-back').click();
      }
      if (kind === 'vod' && mounted) {
        fs.mkdirSync(path.join(root, 'artifacts'), { recursive: true });
        await page.screenshot({ path: path.join(root, 'artifacts', 'provider-ui-catalog.png') });
      }
    }
    report.storedCredentialFields = await page.evaluate(() => {
      for (let i = 0; i < localStorage.length; i++) { const text = localStorage.getItem(localStorage.key(i)); if (/"(?:password|username|baseUrl|url|headers)"\s*:/.test(text)) return true; }
      return false;
    });
    report.result = report.results.every(x => x.result === 'passed') && !report.storedCredentialFields ? 'passed' : 'partial';
    report.browserVersion = browser.version();
  } catch (error) { report.result = 'failed'; report.failureType = error.name || 'Error'; report.visibleStatus = await page.locator('#login-error').textContent().catch(() => null); }
  finally {
    config.username = ''; config.password = '';
    await browser.close(); await new Promise(resolve => server.close(resolve));
    fs.mkdirSync(path.join(root, 'artifacts'), { recursive: true });
    fs.writeFileSync(path.join(root, 'artifacts', 'provider-browser-results.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report));
  }
}
main().catch(() => { server.close(); console.error('PROBE_FAILED (native details suppressed)'); process.exitCode = 1; });
