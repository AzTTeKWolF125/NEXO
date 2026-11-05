'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { EventEmitter } = require('node:events');
const { startBridge } = require('../tools/simulator-media-bridge.cjs');
const { createSimulatorSourceResolver } = require('../tools/simulator-source-resolver.js');
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(predicate) { for (let i = 0; i < 100; i++) { if (await predicate()) return; await wait(10); } throw new Error('Fixture condition not observed'); }

class LocalXHR {
  constructor() { this.headers = {}; this.readyState = 0; this.status = 0; this.responseText = ''; }
  open(method, url) { this.method = method; this.url = url; }
  setRequestHeader(name, value) { this.headers[name] = value; }
  send(body) {
    const parsed = new URL(this.url); assert.equal(parsed.hostname, '127.0.0.1', 'integration transport never contacts a provider');
    this.request = http.request(parsed, { method: this.method, headers: { ...this.headers, Origin: 'null' } }, response => {
      let body = ''; response.setEncoding('utf8'); response.on('data', chunk => { body += chunk; });
      response.on('end', () => { this.status = response.statusCode; this.responseText = body; this.readyState = 4; if (this.onreadystatechange) this.onreadystatechange(); });
    });
    this.request.on('error', () => { if (!this.aborted && this.onerror) this.onerror(); }); this.request.end(body);
  }
  abort() { this.aborted = true; this.readyState = 0; if (this.request) this.request.destroy(); }
}
test('resolver and real loopback bridge agree on POST, capability media, release and startup abort using an owned encoder fixture', async t => {
  let live = 0, peak = 0, starts = 0, writeMedia = true;
  const spawn = (executable, args) => {
    const child = new EventEmitter(), directory = path.dirname(args.at(-1));
    live++; starts++; peak = Math.max(peak, live); let ended = false;
    child.kill = () => { if (!ended) { ended = true; live--; setImmediate(() => child.emit('close', 0)); } return true; };
    if (writeMedia) setImmediate(() => {
      if (ended) return;
      fs.writeFileSync(path.join(directory, 'seg000000.ts'), Buffer.alloc(188, 0x47));
      fs.writeFileSync(path.join(directory, 'index.m3u8'), '#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\nseg000000.ts\n');
    });
    return child;
  };
  const bridge = await startBridge({ spawn, allowedSourceHosts: ['fixture.invalid'], startupTimeoutMs: 1000 });
  t.after(() => bridge.close());
  const resolver = createSimulatorSourceResolver(bridge, { makeXHR: () => new LocalXHR(), setTimeout, clearTimeout });
  const source = { url: 'http://fixture.invalid/synthetic.ts', isLive: true };
  const resolved = await new Promise((resolve, reject) => resolver(source, (err, result) => err ? reject(err) : resolve(result)));
  assert.equal(source.url, 'http://fixture.invalid/synthetic.ts'); assert.equal(live, 1);
  const manifest = await fetch(resolved.url); assert.equal(manifest.status, 200); assert.equal(manifest.headers.get('access-control-allow-origin'), '*');
  assert.match(await manifest.text(), /^#EXTM3U/);
  const segment = await fetch(resolved.url.replace('index.m3u8', 'seg000000.ts')); assert.equal((await segment.arrayBuffer()).byteLength, 188);
  resolved.release(); resolved.release(); await until(() => live === 0);
  assert.equal((await fetch(resolved.url)).status, 404);
  writeMedia = false; let callbacks = 0;
  const pending = resolver(source, () => callbacks++); await until(() => starts === 2); pending.cancel();
  await until(() => live === 0); await wait(25); assert.equal(callbacks, 0); assert.equal(peak, 1);
  const status = await (await fetch(bridge.baseUrl + '/status', { headers: { Authorization: 'Bearer ' + bridge.token } })).json();
  assert.deepEqual(status, { active: false, phase: 'idle', ownedProcesses: 0 });
  t.diagnostic('Real loopback HTTP/CORS/control lifecycle; synthetic encoder bytes, no media decoding or provider connection.');
});
