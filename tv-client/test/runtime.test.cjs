'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function runtime(globals = {}) {
  const tasks = new Map(); let next = 0;
  const context = vm.createContext({ navigator: { userAgent: '' },
    setTimeout(fn) { const id = ++next; tasks.set(id, fn); return id; }, clearTimeout(id) { tasks.delete(id); },
    close() {}, ...globals });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../src/runtime.js'), 'utf8'), context);
  return { api: context.Nexo.runtime, flush() { for (const [id, fn] of [...tasks]) { tasks.delete(id); fn(); } }, tasks };
}

test('unknown or malformed TV versions keep conservative budgets and no physical certification', () => {
  const { api } = runtime();
  for (const platform of ['webos', 'tizen', 'netcast', 'orsay', 'browser']) {
    for (const version of ['', 'unknown', 'not-a-version', '5broken']) {
      const profile = api.classify(platform, version);
      assert.equal(profile.tier, 'legacy', platform + ':' + version);
      assert.equal(profile.animations, false); assert.equal(profile.physicalTested, false);
      assert.ok(profile.maxImages <= 12); assert.ok(profile.cacheEntries <= 2);
    }
  }
});

test('only known platform thresholds enable the standard visual budget', () => {
  const { api } = runtime();
  for (const [platform, before, after] of [['webos', '4.5', '5.0'], ['tizen', '5.0', '5.5']]) {
    assert.equal(api.classify(platform, before).tier, 'legacy');
    const newer = api.classify(platform, after);
    assert.equal(newer.tier, 'standard'); assert.equal(newer.animations, true);
    assert.equal(newer.physicalTested, false);
  }
  assert.equal(api.classify('browser', '132').tier, 'legacy');
});

test('LG packaged Web0S UA without sdkVersion is not mistaken for Chromium generation', () => {
  const { api } = runtime({ navigator: { userAgent: 'Mozilla/5.0 (Web0S; Linux/SmartTV) AppleWebKit/537.36 Chrome/132.0.6834.207 Safari/537.36 WebAppManager' } });
  const profile = api.detect();
  assert.equal(profile.platform, 'webos'); assert.equal(profile.version, 'unknown'); assert.equal(profile.tier, 'legacy');
  assert.equal(runtime({ navigator: { userAgent: 'Mozilla/5.0 Chrome/132.0.0.0 Safari/537.36' } }).api.detect().platform, 'browser');
});

test('platform APIs and explicit versions take priority over generic SmartTV tokens', () => {
  assert.equal(runtime({ navigator: { userAgent: 'Mozilla WebOS 3.5 SmartTV' } }).api.detect().version, '3.5');
  const tizen = runtime({ navigator: { userAgent: 'Mozilla (SMART-TV; Tizen 2.3)' }, tizen: { systeminfo: { getCapability: () => '5.5' } } }).api.detect();
  assert.equal(tizen.platform, 'tizen'); assert.equal(tizen.version, '5.5'); assert.equal(tizen.tier, 'standard');
  assert.equal(runtime({ navigator: { userAgent: 'NetCast SmartTV' } }).api.detect().platform, 'netcast');
  assert.equal(runtime({ navigator: { userAgent: 'SMART-TV' } }).api.detect().platform, 'orsay');
});

test('LG asynchronous sdkVersion refinement delivers once and ignores late responses', () => {
  let bridge;
  function Bridge() { bridge = this; this.call = (uri, body) => { assert.match(uri, /getSystemInfo$/); assert.deepEqual(JSON.parse(body), { keys: ['sdkVersion'] }); }; }
  const h = runtime({ PalmSystem: {}, PalmServiceBridge: Bridge }), values = [];
  h.api.refineLG(h.api.detect(), profile => values.push(profile));
  bridge.onservicecallback(JSON.stringify({ returnValue: true, sdkVersion: '5.0.0' })); h.flush();
  bridge.onservicecallback(JSON.stringify({ returnValue: true, sdkVersion: '26.0' }));
  assert.equal(values.length, 1); assert.equal(values[0].tier, 'standard');
  const timeout = runtime({ PalmSystem: {}, PalmServiceBridge: Bridge }), expired = [];
  timeout.api.refineLG(timeout.api.detect(), profile => expired.push(profile)); timeout.flush();
  bridge.onservicecallback(JSON.stringify({ returnValue: true, sdkVersion: '6.0' }));
  assert.equal(expired.length, 1); assert.equal(expired[0].tier, 'legacy');
});

test('malformed LG bridge replies safely retain legacy mode', () => {
  for (const payload of ['bad JSON', '{}', '{"returnValue":false,"sdkVersion":"5.0"}']) {
    let bridge;
    const h = runtime({ PalmSystem: {}, PalmServiceBridge: function () { bridge = this; this.call = () => {}; } });
    let profile;
    h.api.refineLG(h.api.detect(), value => { profile = value; }); bridge.onservicecallback(payload);
    assert.equal(profile.tier, 'legacy'); assert.equal(h.tasks.size, 0);
  }
});

test('remote key registration tolerates unavailable optional keys and preserves remaining controls', () => {
  const registered = [];
  runtime({ tizen: { tvinputdevice: { registerKey(key) { registered.push(key); if (key === 'MediaPlay') throw new Error('unsupported'); } } } }).api.registerRemote();
  assert.ok(registered.includes('MediaPlayPause')); assert.ok(registered.includes('ChannelDown'));
  assert.equal(registered.length, 8);
  assert.doesNotThrow(() => runtime().api.registerRemote());
});
