'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const acorn = require('acorn');
const { createSimulatorSourceResolver } = require('../tools/simulator-source-resolver.js');
const baseUrl = 'http://127.0.0.1:31416', token = 'a'.repeat(64);

function harness() {
  const requests = [], timers = new Map(); let nextTimer = 0;
  class XHR {
    constructor() { this.headers = {}; this.responseText = ''; this.readyState = 0; requests.push(this); }
    open(method, url) { this.method = method; this.url = url; }
    setRequestHeader(name, value) { this.headers[name] = value; }
    send(body) { this.body = body; }
    abort() { this.aborted = true; this.readyState = 0; if (this.onreadystatechange) this.onreadystatechange(); }
    respond(status, data) { this.status = status; this.responseText = JSON.stringify(data); this.readyState = 4; if (this.onreadystatechange) this.onreadystatechange(); }
  }
  const options = { makeXHR: () => new XHR(), setTimeout(fn, delay) { const id = ++nextTimer; timers.set(id, { fn, delay }); return id; }, clearTimeout(id) { timers.delete(id); } };
  return { resolver: createSimulatorSourceResolver({ baseUrl, token }, options), requests, timers };
}
test('resolver is ES5 and installs only when an ephemeral simulator configuration is present', () => {
  const source = fs.readFileSync(path.join(__dirname, '../tools/simulator-source-resolver.js'), 'utf8');
  acorn.parse(source, { ecmaVersion: 5 });
  const production = vm.createContext({}); vm.runInContext(source, production);
  assert.equal(production.Nexo, undefined);
  const simulator = vm.createContext({ __NexoSimulatorBridge: { baseUrl, token } }); vm.runInContext(source, simulator);
  assert.equal(typeof simulator.Nexo.simulatorSourceResolver, 'function');
  assert.equal(simulator.__NexoSimulatorBridge, undefined);
  assert.throws(() => createSimulatorSourceResolver({ baseUrl: 'http://192.168.1.2:9000', token }), /SIMULATOR_CONFIG/);
});
test('authorized local POST delivers a new URL without mutating source and release deletes exactly once', () => {
  const h = harness(), source = { url: 'https://fixture.invalid/control.m3u8', isLive: true }, results = [];
  const pending = h.resolver(source, (err, value) => results.push({ err, value }));
  const post = h.requests[0];
  assert.equal(post.method, 'POST'); assert.equal(post.url, baseUrl + '/session');
  assert.equal(post.headers.Authorization, 'Bearer ' + token); assert.deepEqual(JSON.parse(post.body), { url: source.url });
  post.respond(200, { id: 'session_1', url: baseUrl + '/media/capability_1/index.m3u8' });
  assert.equal(results.length, 1); assert.equal(results[0].err, null);
  assert.equal(results[0].value.url, baseUrl + '/media/capability_1/index.m3u8');
  assert.equal(source.url, 'https://fixture.invalid/control.m3u8');
  results[0].value.release(); results[0].value.release(); pending.cancel();
  assert.equal(h.requests.length, 2); assert.equal(h.requests[1].method, 'DELETE');
  assert.equal(h.requests[1].url, baseUrl + '/session/session_1');
  assert.equal(h.requests[1].headers.Authorization, 'Bearer ' + token);
  h.requests[1].respond(204, {}); assert.equal(h.timers.size, 0);
});
test('cancel aborts startup, suppresses delivery and deletes a successful late session', () => {
  const h = harness(); let calls = 0;
  const handle = h.resolver({ url: 'http://fixture.invalid/control.ts' }, () => calls++);
  const post = h.requests[0]; handle.cancel(); handle.cancel();
  assert.equal(post.aborted, true); assert.equal(h.timers.size, 0);
  post.respond(200, { id: 'late', url: baseUrl + '/media/late_cap/index.m3u8' });
  assert.equal(calls, 0); assert.equal(h.requests.length, 2); assert.equal(h.requests[1].method, 'DELETE');
});
test('timeout reports a safe error once, aborts startup and cleans late sessions', () => {
  const h = harness(), errors = [];
  h.resolver({ url: 'http://fixture.invalid/secret-source.ts' }, err => errors.push(err));
  const timeout = [...h.timers.values()].find(task => task.delay === 25000); timeout.fn();
  assert.equal(h.requests[0].aborted, true); assert.equal(errors.length, 1);
  assert.equal(errors[0].code, 'SIMULATOR_BRIDGE'); assert.ok(!errors[0].message.includes('secret-source'));
  h.requests[0].respond(200, { id: 'late', url: baseUrl + '/media/late_cap/index.m3u8' });
  assert.equal(errors.length, 1); assert.equal(h.requests[1].method, 'DELETE');
});
test('invalid bridge destinations are rejected and allocated sessions are released', () => {
  for (const url of ['http://other.invalid/media/cap/index.m3u8', baseUrl + '/media/../session/index.m3u8', baseUrl + '/media/cap/index.m3u8?url=source']) {
    const h = harness(), errors = [];
    h.resolver({ url: 'https://fixture.invalid/video.mp4' }, err => errors.push(err));
    h.requests[0].respond(200, { id: 'unsafe_reply', url });
    assert.equal(errors.length, 1); assert.equal(errors[0].code, 'SIMULATOR_BRIDGE');
    assert.equal(h.requests[1].method, 'DELETE');
  }
});
test('invalid source and canceled invalid source never send network requests', () => {
  const h = harness(), errors = [];
  h.resolver({ url: 'file:///local-file' }, err => errors.push(err));
  [...h.timers.values()][0].fn(); assert.equal(errors.length, 1); assert.equal(h.requests.length, 0);
  const second = harness(); let called = false;
  second.resolver({ url: 'file:///local-file' }, () => { called = true; }).cancel();
  [...second.timers.values()][0].fn(); assert.equal(called, false);
});
