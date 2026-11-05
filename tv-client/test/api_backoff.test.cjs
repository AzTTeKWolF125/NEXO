'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function harness() {
  let now = 1793808000000, nextTimer = 1, peak = 0;
  const timers = new Map(), requests = [];
  class XHR {
    constructor() { this.readyState = 0; this.status = 0; this.responseText = ''; this.closed = false; requests.push(this); }
    open(method, url) { this.method = method; this.url = url; this.readyState = 1; }
    send() { this.sent = true; peak = Math.max(peak, requests.filter(xhr => xhr.sent && !xhr.closed).length); }
    abort() { this.closed = true; this.readyState = 0; if (this.onreadystatechange) this.onreadystatechange(); }
    respond(status, body = []) {
      this.closed = true; this.status = status; this.responseText = JSON.stringify(body); this.readyState = 4;
      if (this.onreadystatechange) this.onreadystatechange();
    }
    failNetwork() { this.closed = true; if (this.onerror) this.onerror(); }
  }
  const context = vm.createContext({ Date: { now: () => now }, XMLHttpRequest: XHR,
    setTimeout(fn, delay) { const id = nextTimer++; timers.set(id, { fn, at: now + delay, delay }); return id; },
    clearTimeout(id) { timers.delete(id); }
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../src/services.js'), 'utf8'), context);
  const api = context.Nexo.services.createApi({ cacheEntries: 2, maxResponseChars: 10000, maxCatalogItems: 100 });
  function advance(ms) {
    const target = now + ms;
    for (let limit = 0; limit < 1000; limit++) {
      const due = [...timers].filter(([, task]) => task.at <= target).sort((a, b) => a[1].at - b[1].at || a[0] - b[0]);
      if (!due.length) { now = target; return; }
      const [id, task] = due[0]; timers.delete(id); now = task.at; task.fn();
    }
    throw new Error('Unexpected unbounded timer loop.');
  }
  function login(user = 'fixture-user') {
    api.login('https://provider.example', user, 'fixture-password', err => assert.equal(err, null));
    requests.at(-1).respond(200, { user_info: { auth: 1, status: 'Active' } });
  }
  return { api, requests, timers, advance, login, peak: () => peak };
}

test('503 metadata backs off for 1500ms, deduplicates observers and ignores callbacks of the replaced attempt', () => {
  const h = harness(); h.login();
  const delivered = [];
  h.api.categories('live', (err, data) => delivered.push({ err, data }));
  const first = h.requests[1], lateCallback = first.onreadystatechange;
  first.respond(503);
  assert.deepEqual([...h.timers.values()].map(task => task.delay), [1500], 'old watchdog cleared before waiting');
  h.api.categories('live', (err, data) => delivered.push({ err, data }));
  h.advance(1499); assert.equal(h.requests.length, 2); assert.equal(delivered.length, 0);
  h.advance(1); assert.equal(h.requests.length, 3);
  lateCallback();
  assert.equal(delivered.length, 0, 'an old 503 event must not terminate its newer attempt');
  h.requests[2].respond(200, [{ category_id: 'news' }]);
  assert.equal(delivered.length, 2);
  assert.equal(delivered[0].err, null); assert.equal(delivered[0].data[0].category_id, 'news');
  assert.equal(h.timers.size, 0);
});

test('429/502/503/504 receive one retry and a second transient error is terminal', () => {
  for (const status of [429, 502, 503, 504]) {
    const h = harness(); h.login(); const results = [];
    h.api.catalog('vod', 'films', err => results.push(err));
    h.requests[1].respond(status);
    h.advance(1500); assert.equal(h.requests.length, 3);
    h.requests[2].respond(status);
    assert.equal(results.length, 1); assert.equal(results[0].code, 'PROVIDER');
    h.advance(60000); assert.equal(h.requests.length, 3, 'no reconnect loop for HTTP ' + status);
    assert.equal(h.timers.size, 0);
  }
});

test('login failures, HTTP authorization and unknown network errors are never retried', () => {
  const loginHarness = harness(), loginResults = [];
  loginHarness.api.login('https://provider.example', 'fixture-user', 'fixture-password', err => loginResults.push(err));
  loginHarness.requests[0].respond(503); loginHarness.advance(60000);
  assert.equal(loginResults[0].code, 'PROVIDER'); assert.equal(loginHarness.requests.length, 1);
  for (const status of [401, 403]) {
    const h = harness(); h.login(); const results = [];
    h.api.info({ id: '3', kind: 'vod' }, err => results.push(err));
    h.requests[1].respond(status); h.advance(60000);
    assert.equal(results[0].code, 'AUTH'); assert.equal(h.requests.length, 2);
  }
  const network = harness(); network.login(); const errors = [];
  network.api.categories('series', err => errors.push(err));
  network.requests[1].failNetwork(); network.advance(60000);
  assert.equal(errors[0].code, 'NETWORK'); assert.equal(network.requests.length, 2);
});

test('cancel during backoff removes the timer only after the last observer cancels', () => {
  const h = harness(); h.login(); let delivered = 0;
  const first = h.api.categories('vod', () => delivered++);
  const second = h.api.categories('vod', () => delivered++);
  h.requests[1].respond(503);
  first.cancel(); assert.equal(h.timers.size, 1);
  const alreadyQueuedTimer = [...h.timers.values()][0].fn;
  second.cancel(); assert.equal(h.timers.size, 0);
  alreadyQueuedTimer(); h.advance(60000);
  assert.equal(h.requests.length, 2); assert.equal(delivered, 0);
  h.api.categories('vod', () => delivered++);
  assert.equal(h.requests.length, 3, 'same key may be requested again after complete cancellation');
  h.requests[2].respond(200); assert.equal(delivered, 1);
});

test('clear and account replacement cancel waiting retries and suppress old-epoch observers', () => {
  const h = harness(); h.login(); let stale = 0;
  h.api.categories('live', () => stale++); h.requests[1].respond(503);
  const alreadyQueuedTimer = [...h.timers.values()][0].fn;
  h.api.clear(); assert.equal(h.timers.size, 0);
  h.login('other-fixture-user');
  alreadyQueuedTimer(); h.advance(60000);
  assert.equal(h.requests.length, 3); assert.equal(stale, 0);
  let fresh = 0;
  h.api.categories('live', err => { assert.equal(err, null); fresh++; });
  h.requests[3].respond(200); assert.equal(fresh, 1);
});

test('backoff releases its slot, then queues behind two active metadata requests', () => {
  const h = harness(); h.login(); const results = [];
  h.api.catalog('live', 'a', err => results.push(['a', err]));
  h.api.catalog('live', 'b', err => results.push(['b', err]));
  h.api.catalog('live', 'c', err => results.push(['c', err]));
  assert.equal(h.requests.length, 3);
  h.requests[1].respond(503);
  assert.equal(h.requests.length, 4, 'queued C starts during A backoff');
  h.advance(1500);
  assert.equal(h.requests.length, 4, 'retry A waits behind active B and C');
  h.requests[2].respond(200);
  assert.equal(h.requests.length, 5, 'retry starts once B releases its slot');
  h.requests[3].respond(200); h.requests[4].respond(200);
  assert.equal(results.length, 3); assert.ok(results.every(([, err]) => err === null));
  assert.ok(h.peak() <= 2); assert.equal(h.timers.size, 0);
});
