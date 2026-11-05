'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const fsp = fs.promises;
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const { EventEmitter } = require('node:events');
const { createMediaBridge, argsFor } = require('../tools/simulator-media-bridge.cjs');
const source = 'http://provider.test/live/user-secret/password-secret/42.m3u8';
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(predicate) { for (let i = 0; i < 200; i++) { if (await predicate()) return; await wait(10); } throw new Error('condition_not_observed'); }
function fakeEncoder({ ready = true, killDelay = 0, fail = false } = {}) {
  const calls = [], live = new Set(); let maxConcurrent = 0;
  function spawn(executable, args, options) {
    const child = new EventEmitter(), directory = path.dirname(args.at(-1)); child.stdout = new EventEmitter();
    calls.push({ executable, args, options, directory, child }); live.add(child); maxConcurrent = Math.max(maxConcurrent, live.size);
    child.kill = signal => { child.lastSignal = signal; setTimeout(() => { if (live.delete(child)) child.emit('close', 0); }, killDelay); return true; };
    if (fail) setImmediate(() => { live.delete(child); child.emit('error', new Error('vendor unsafe URL ' + source)); });
    else if (ready) setImmediate(() => {
      if (!live.has(child)) return;
      fs.writeFileSync(path.join(directory, 'seg000000.ts'), Buffer.alloc(188, 0x47));
      fs.writeFileSync(path.join(directory, 'index.m3u8'), '#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\nseg000000.ts\n');
    });
    return child;
  }
  return { spawn, calls, live, maxConcurrent: () => maxConcurrent };
}
async function setup(t, settings = {}) {
  const directory = await fsp.mkdtemp(path.join(os.tmpdir(), 'nexo-bridge-test-'));
  const encoder = fakeEncoder(settings.encoder), events = [];
  const bridge = await createMediaBridge({ spawn: encoder.spawn, tempRoot: directory, allowedSourceHosts: ['provider.test'], onEvent: e => events.push(e), ...settings.bridge });
  const authorization = { Authorization: 'Bearer ' + bridge.token };
  t.after(async () => {
    await bridge.close();
    assert.equal(path.dirname(directory), path.resolve(os.tmpdir()));
    assert.ok(path.basename(directory).startsWith('nexo-bridge-test-'));
    await fsp.rm(directory, { recursive: true, force: true });
  });
  return { bridge, encoder, directory, events, authorization,
    post: async (url = source) => fetch(bridge.url + '/session', { method: 'POST', headers: { ...authorization, 'Content-Type': 'application/json' }, body: JSON.stringify({ url }) }) };
}
test('loopback binding, bearer control and exact HTTP(S) source validation precede FFmpeg', async t => {
  await assert.rejects(createMediaBridge({ host: '0.0.0.0' }), /LOOPBACK_REQUIRED/);
  const { bridge, encoder, post, authorization } = await setup(t);
  assert.match(bridge.baseUrl, /^http:\/\/127\.0\.0\.1:\d+$/);
  assert.equal((await fetch(bridge.url + '/session', { method: 'POST', body: JSON.stringify({ url: source }) })).status, 401);
  for (const url of ['file:///private', 'http://user:pass@provider.test/a.ts', 'https://other.test/stream.ts', source + '#fragment', 'http://provider.test/a\nsecret']) {
    assert.equal((await post(url)).status, 400);
  }
  assert.equal((await fetch(bridge.url + '/session', { method: 'POST', headers: authorization, body: 'x'.repeat(16385) })).status, 413);
  assert.equal(encoder.calls.length, 0);
});
test('session media is capability scoped, source credentials never enter output or files, DELETE cleans only owned data', async t => {
  const { bridge, encoder, post, authorization, directory, events } = await setup(t);
  await fsp.writeFile(path.join(directory, 'foreign.txt'), 'preserve');
  const response = await post(), session = await response.json();
  assert.equal(response.status, 201); assert.match(session.id, /^[a-f0-9]{32}$/);
  assert.match(session.url, /\/media\/[a-f0-9]{48}\/index\.m3u8$/);
  assert.ok(!JSON.stringify(session).includes('user-secret'));
  const manifest = await fetch(session.url); assert.equal(manifest.status, 200); assert.match(await manifest.text(), /^#EXTM3U/);
  const segment = await fetch(session.url.replace('index.m3u8', 'seg000000.ts')); assert.equal((await segment.arrayBuffer()).byteLength, 188);
  assert.equal((await fetch(session.url.replace(/media\/[a-f0-9]+/, 'media/' + '0'.repeat(48)))).status, 404);
  assert.equal((await fetch(bridge.url + '/session/' + session.id, { method: 'DELETE', headers: authorization })).status, 200);
  assert.equal(encoder.live.size, 0); await until(() => !fs.existsSync(encoder.calls[0].directory));
  assert.equal((await fetch(session.url)).status, 404);
  assert.equal(await fsp.readFile(path.join(directory, 'foreign.txt'), 'utf8'), 'preserve');
  assert.ok(!JSON.stringify(events).includes('password-secret'));
  assert.deepEqual(encoder.calls[0].options, { shell: false, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] });
});
test('rapid replacement stops the earlier child before spawning the next, and late DELETE cannot stop it', async t => {
  const { bridge, encoder, post, authorization } = await setup(t, { encoder: { killDelay: 30 } });
  const first = await (await post()).json(), second = await (await post(source.replace('42', '43'))).json();
  assert.notEqual(first.id, second.id); assert.equal(encoder.maxConcurrent(), 1); assert.equal(encoder.live.size, 1);
  const obsolete = await fetch(bridge.url + '/session/' + first.id, { method: 'DELETE', headers: authorization });
  assert.deepEqual(await obsolete.json(), { stopped: false }); assert.equal(encoder.live.size, 1);
  assert.equal((await fetch(first.url)).status, 404); assert.equal((await fetch(second.url)).status, 200);
});
test('cancel during startup tears down its owned process; timeout exposes only fixed safe errors', async t => {
  const { bridge, encoder, post } = await setup(t, { encoder: { ready: false }, bridge: { startupTimeoutMs: 300 } });
  const request = http.request(bridge.url + '/session', { method: 'POST', headers: { Authorization: 'Bearer ' + bridge.token, 'Content-Type': 'application/json' } });
  request.on('error', () => {}); request.end(JSON.stringify({ url: source }));
  await until(() => encoder.calls.length === 1); request.destroy();
  await until(() => encoder.live.size === 0);
  const response = await post(); assert.equal(response.status, 503);
  const result = await response.json(); assert.equal(result.error, 'STARTUP_TIMEOUT');
  assert.ok(!JSON.stringify(result).includes('provider.test')); await until(() => encoder.live.size === 0);
});
test('idle and disk budgets stop children and release the rolling media files', async t => {
  const { bridge, encoder, post, authorization, events } = await setup(t, { bridge: { idleTimeoutMs: 300 } });
  await (await post()).json(); await until(() => encoder.live.size === 0);
  assert.ok(events.some(event => event.type === 'idle'));
  await (await post()).json();
  await fsp.writeFile(path.join(encoder.calls[1].directory, 'oversize.ts'), Buffer.alloc(16777217));
  await until(() => encoder.live.size === 0);
  assert.ok(events.some(event => event.type === 'resource_limit'));
  const status = await (await fetch(bridge.url + '/status', { headers: authorization })).json();
  assert.deepEqual(status, { active: false, phase: 'idle', ownedProcesses: 0 });
});
test('FFmpeg spawn errors and shutdown cannot expose vendor messages or preserve sessions', async t => {
  const { bridge, encoder, post } = await setup(t, { encoder: { fail: true } });
  const response = await post(), result = await response.json();
  assert.equal(response.status, 503); assert.equal(result.error, 'FFMPEG_EXIT');
  assert.ok(!JSON.stringify(result).includes('secret')); await bridge.close(); await bridge.close();
  assert.equal(encoder.calls.length, 1);
});
test('FFmpeg profile explicitly produces periodic IDR AVC/AAC and a bounded HLS ring without reconnect flags', () => {
  const args = argsFor(source, 'C:\\owned-directory');
  assert.equal(args[args.indexOf('-c:v') + 1], 'libx264'); assert.equal(args[args.indexOf('-c:a') + 1], 'aac');
  assert.equal(args[args.indexOf('-x264-params') + 1], 'open-gop=0:repeat-headers=1');
  assert.equal(args[args.indexOf('-hls_list_size') + 1], '5'); assert.equal(args[args.indexOf('-hls_delete_threshold') + 1], '1');
  assert.equal(args[args.indexOf('-protocol_whitelist') + 1], 'http,https,tcp,tls,crypto');
  assert.equal(args.some(value => /reconnect|headers|password|Authorization/.test(value) && value !== source && value !== 'open-gop=0:repeat-headers=1'), false);
});
test('status exposes only validated numerical progress and bounded local output facts', async t => {
  const { bridge, encoder, post, authorization } = await setup(t);
  await (await post()).json();
  encoder.calls[0].child.stdout.emit('data', Buffer.from('frame=120\nfps=29.97\nout_time_u'));
  encoder.calls[0].child.stdout.emit('data', Buffer.from('s=4000000\nspeed=1.05x\nurl=' + source + '\ndup_frames=2\ndrop_frames=1\nfps=NaN\nspeed=Infinityx\nframe=1.5\n'));
  await fsp.writeFile(path.join(encoder.calls[0].directory, 'seg000009.ts'), Buffer.alloc(188));
  const status = await (await fetch(bridge.url + '/status', { headers: authorization })).json();
  assert.equal(status.progress.frame, 120); assert.equal(status.progress.fps, 29.97);
  assert.equal(status.progress.outTimeUs, 4000000); assert.equal(status.progress.speed, 1.05);
  assert.equal(status.progress.dupFrames, 2); assert.equal(status.progress.dropFrames, 1);
  assert.equal(status.media.generatedSegments, 10); assert.equal(status.media.cachedSegments, 2);
  assert.ok(status.progress.lastProgressAgeMs >= 0); assert.ok(status.media.lastOutputAgeMs >= 0); assert.ok(status.processAgeMs >= 0);
  assert.ok(!JSON.stringify(status).includes('secret')); assert.ok(!JSON.stringify(status).includes('provider.test'));
});
test('optional pacing and no-upscale profiles require explicit activation and readiness can wait for three segments', async t => {
  const { bridge, encoder, post, authorization } = await setup(t, { bridge: { realtimeHlsInput: true, avoidUpscale: true, initialBurstSeconds: 6, readySegments: 3, playlistSegments: 8, startupTimeoutMs: 1500 } });
  const pending = post(); await until(() => encoder.calls.length === 1 && fs.existsSync(path.join(encoder.calls[0].directory, 'index.m3u8')));
  const starting = await (await fetch(bridge.url + '/status', { headers: authorization })).json(); assert.equal(starting.phase, 'starting');
  for (const name of ['seg000001.ts', 'seg000002.ts']) await fsp.writeFile(path.join(encoder.calls[0].directory, name), Buffer.alloc(188));
  await fsp.writeFile(path.join(encoder.calls[0].directory, 'index.m3u8'), '#EXTM3U\n#EXTINF:2,\nseg000000.ts\n#EXTINF:2,\nseg000001.ts\n#EXTINF:2,\nseg000002.ts\n');
  assert.equal((await pending).status, 201);
  const args = encoder.calls[0].args;
  assert.equal(args[args.indexOf('-readrate') + 1], '1'); assert.equal(args[args.indexOf('-readrate_initial_burst') + 1], '6');
  assert.equal(args[args.indexOf('-hls_list_size') + 1], '8');
  assert.match(args[args.indexOf('-vf') + 1], /min\(1280,iw\).*reset_sar=1/);
  assert.equal(argsFor(source, 'owned').includes('-readrate'), false);
  assert.equal(argsFor(source.replace('.m3u8', '.ts'), 'owned', { realtimeHlsInput: true }).includes('-readrate'), false);
});
