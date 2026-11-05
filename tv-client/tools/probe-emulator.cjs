/* Explicit authorized-provider emulator test. Input/credentials only through stdin. */
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
async function run() {
  let raw = ''; for await (const chunk of process.stdin) raw += chunk;
  const config = JSON.parse(raw); raw = '';
  if (!/^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(config.cdp || '')) throw new Error('INVALID_LOCAL_CDP');
  const browser = await chromium.connectOverCDP(config.cdp);
  const page = browser.contexts().flatMap(c => c.pages()).find(p => /index\.html/.test(p.url()));
  if (!page) throw new Error('APP_PAGE_NOT_FOUND');
  const report = { generatedUtc: new Date().toISOString(), platform: config.platform || 'tizen', environment: 'installed SDK emulator via CDP',
    browserVersion: browser.version(), physicalTVTested: false, samples: [], ui: [] };
  async function connections() {
    try {
      const u = new URL(config.base + '/player_api.php'); u.searchParams.set('username', config.username); u.searchParams.set('password', config.password);
      const response = await fetch(u, { signal: AbortSignal.timeout(5000) }); const data = await response.json();
      return Number(data.user_info?.active_cons);
    } catch { return null; }
  }
  async function snapshot() {
    return page.evaluate(() => {
      const result = { statusText: document.querySelector('#player-status')?.textContent || '', diagnostic: window.Nexo?.diagnostics?.snapshot() || null };
      const a = window.webapis?.avplay, v = document.querySelector('#video-player');
      if (a) { try { result.avplay = { state: a.getState(), currentTimeMs: a.getCurrentTime(), durationMs: a.getDuration(), totalTracks: a.getTotalTrackInfo().map(t => ({ type: t.type, index: t.index })) }; } catch { result.avplay = { unavailableInState: true }; } }
      if (v) result.htmlVideo = { currentTime: v.currentTime, readyState: v.readyState, networkState: v.networkState, width: v.videoWidth, height: v.videoHeight, errorCode: v.error?.code || null,
        hlsCanPlayType: v.canPlayType('application/vnd.apple.mpegurl'), mp4CanPlayType: v.canPlayType('video/mp4; codecs="avc1.42E01E, mp4a.40.2"') };
      return result;
    });
  }
  try {
    if (await page.locator('#login-form').count()) {
      await page.locator('#server').fill(config.base); await page.locator('#username').fill(config.username); await page.locator('#password').fill(config.password); await page.locator('#login-submit').click();
      await page.locator('#nav-home').waitFor({ timeout: 20000 }); report.ui.push({ name: 'provider login', result: 'passed' });
    } else { report.ui.push({ name: 'session already open', result: 'observed' }); }
    report.profile = await page.evaluate(() => window.Nexo.runtime.detect());
    for (const format of ['m3u8', 'ts']) {
      await page.locator('#nav-profile').click();
      const label = await page.locator('#format').textContent();
      if (format === 'ts' && !/MPEG-TS/.test(label) || format === 'm3u8' && !/HLS/.test(label)) await page.locator('#format').click();
      await page.locator('#nav-live').click(); await page.locator('#card-0').waitFor({ timeout: 20000 });
      const before = await connections(); await page.locator('#card-0').click();
      console.log(JSON.stringify({ phase: 'opened', sample: 'live_' + format }));
      await pause(3000); const first = await snapshot(), during = await connections(); await pause(3000); const second = await snapshot();
      await page.locator('#player-back').click(); await pause(1000);
      report.samples.push({ sample: 'live_' + format, observedSeconds: 6, first, second, providerConnections: { before, during, afterClose: await connections() }, visibleDecodedFrameProven: false });
    }
    await page.locator('#nav-vod').click(); await page.locator('#card-0').waitFor({ timeout: 20000 }); await page.locator('#card-0').click();
    await page.waitForFunction(() => { const b = document.querySelector('#detail-play'); return b && !b.disabled; });
    report.ui.push({ name: 'real VOD details', result: 'passed' });
    const before = await connections(); await page.locator('#detail-play').click(); console.log(JSON.stringify({ phase: 'opened', sample: 'vod' }));
    await pause(3000); const first = await snapshot(), during = await connections(); await pause(3000); const second = await snapshot();
    await page.locator('#player-back').click(); await pause(1000);
    report.samples.push({ sample: 'vod', observedSeconds: 6, first, second, providerConnections: { before, during, afterClose: await connections() }, visibleDecodedFrameProven: false });
    await page.locator('#nav-live').click(); await page.locator('#card-0').waitFor({ timeout: 20000 });
    await page.locator('#card-0').focus(); await page.keyboard.press('ArrowRight');
    report.ui.push({ name: 'D-pad catalog focus', result: await page.locator('#card-1').evaluate(n => n === document.activeElement) ? 'passed' : 'failed' });
    report.result = 'completed';
  } catch (error) { report.result = 'partial-or-blocked'; report.failureType = error.name; }
  finally {
    config.username = ''; config.password = '';
    const out = path.join(__dirname, '..', 'artifacts'); fs.mkdirSync(out, { recursive: true });
    fs.writeFileSync(path.join(out, report.platform + '-emulator-results.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report)); await browser.close();
  }
}
run().catch(() => { console.error('EMULATOR_PROBE_FAILED (native details suppressed)'); process.exitCode = 1; });
