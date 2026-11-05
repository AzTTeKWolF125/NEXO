const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../src/player.js'), 'utf8');

test('bundled demo allows only the packaged clips and never calls the LG bridge', () => {
  const video = videoMock();
  const f = fixture({
    platform: 'webos', preferMse: true, videoElement: video,
    sourceResolver() { assert.fail('local clip called the simulator bridge'); }
  });
  for (const source of [
    { url: 'assets/demo/costa.mp4' },
    { url: 'assets/demo/../costa.mp4', localDemo: true },
    { url: 'https://example.test/costa.mp4', localDemo: true },
  ]) {
    f.player.open(source);
    assert.equal(f.events.at(-1).code, 'invalid_source');
  }
  f.player.open({ url: 'assets/demo/costa.mp4', localDemo: true, isLive: true });
  assert.equal(video.src, 'assets/demo/costa.mp4');
});

function fixture(options = {}) {
  let nextTimer = 1;
  let clock = 0;
  const timers = new Map();
  const events = [];
  const context = {
    setTimeout(fn, delay) { const id = nextTimer++; timers.set(id, { fn, dueAt: clock + delay }); return id; },
    clearTimeout(id) { timers.delete(id); },
    Date,
    ...(options.globals || {}),
  };
  vm.createContext(context);
  vm.runInContext(source, context);
  const player = context.Nexo.createPlayer({
    now: () => clock,
    ...options,
    onEvent(event) { events.push(JSON.parse(JSON.stringify(event))); if (options.onEvent) options.onEvent(event); },
  });
  return {
    player, events, timers,
    expire() { const pending = [...timers.values()]; timers.clear(); pending.forEach(timer => timer.fn()); },
    advance(ms) {
      const end = clock + ms;
      for (;;) {
        const due = [...timers].filter(([, timer]) => timer.dueAt <= end).sort((a, b) => a[1].dueAt - b[1].dueAt)[0];
        if (!due) break;
        clock = due[1].dueAt;
        timers.delete(due[0]);
        due[1].fn();
      }
      clock = end;
    },
  };
}

function nativeMock() {
  const calls = [];
  const prepares = [];
  const seeks = [];
  const listeners = [];
  const selected = { AUDIO: 2, TEXT: 7 };
  const avplay = {
    open(url) { calls.push(['open', url]); },
    close() { calls.push(['close']); },
    stop() { calls.push(['stop']); },
    setDisplayRect(...rect) { calls.push(['rect', ...rect]); },
    setDisplayMethod(mode) { calls.push(['display', mode]); },
    setListener(listener) { listeners.push(listener); },
    prepareAsync(success, error) { prepares.push({ success, error }); },
    play() { calls.push(['play']); },
    pause() { calls.push(['pause']); },
    seekTo(position, success, error) { calls.push(['seek', position]); seeks.push({ success, error }); },
    getCurrentTime() { return 30456; },
    getDuration() { return 90000; },
    getTotalTrackInfo() {
      return [
        { type: 'VIDEO', index: 0, extra_info: '{}' },
        { type: 'AUDIO', index: 2, extra_info: '{"language":"es"}' },
        { type: 'AUDIO', index: 5, extra_info: '{"language":"en"}' },
        { type: 'TEXT', index: 7, extra_info: '{"track_lang":"es"}' },
      ];
    },
    getCurrentStreamInfo() { return Object.keys(selected).map(type => ({ type, index: selected[type] })); },
    setSelectTrack(type, index) { calls.push(['track', type, index]); selected[type] = index; },
    setSilentSubtitle(off) { calls.push(['silent', off]); },
  };
  return { avplay, calls, prepares, seeks, listeners };
}

function videoMock() {
  const handlers = {};
  const removed = [];
  const calls = [];
  return {
    handlers, removed, calls, currentTime: 0, duration: 90, src: '',
    addEventListener(name, callback) { handlers[name] = callback; },
    removeEventListener(name, callback) { if (handlers[name] === callback) delete handlers[name]; removed.push(callback); },
    removeAttribute(name) { calls.push(['remove', name]); if (name === 'src') this.src = ''; },
    load() { calls.push(['load']); },
    pause() { calls.push(['pause']); },
    play() { calls.push(['play']); },
    dispatch(name) { if (handlers[name]) handlers[name](); },
  };
}

function hlsMock() {
  const instances = [];
  function Hls(config) { this.config = config; this.handlers = {}; this.calls = []; this.audioTracks = [{ name: 'Español', lang: 'es' }, { name: 'English', lang: 'en' }]; this.audioTrack = 0; this.subtitleTracks = [{ name: 'Español', lang: 'es' }]; this.subtitleTrack = 0; this.subtitleDisplay = true; instances.push(this); }
  Hls.Events = { ERROR: 'error', MEDIA_ATTACHED: 'attached' }; Hls.ErrorTypes = { NETWORK_ERROR: 'networkError' };
  Hls.isSupported = () => true;
  Hls.prototype.on = function (name, fn) { this.handlers[name] = fn; };
  Hls.prototype.attachMedia = function () { this.calls.push('attach'); this.handlers.attached(); };
  Hls.prototype.loadSource = function () { this.calls.push('source'); };
  Hls.prototype.stopLoad = function () { this.calls.push('stop'); };
  Hls.prototype.destroy = function () { this.calls.push('destroy'); };
  return { Hls, instances };
}

test('SDK source resolver cancels pending work, releases late and active bridges, and cannot replace a newer channel', () => {
  const video = videoMock(), callbacks = []; let cancelled = 0, released = 0;
  const f = fixture({ platform: 'webos', preferMse: true, videoElement: video,
    sourceResolver(input, callback) { callbacks.push(callback); return { cancel() { cancelled++; } }; } });
  f.player.open({ url: 'https://provider.test/live/1.m3u8', isLive: true });
  assert.equal(video.src, '');
  f.player.open({ url: 'https://provider.test/live/2.m3u8', isLive: true });
  assert.equal(cancelled, 1);
  callbacks[0](null, { url: 'http://127.0.0.1:1234/old.m3u8', release() { released++; } });
  assert.equal(released, 1); assert.equal(video.src, '');
  callbacks[1](null, { url: 'http://127.0.0.1:1234/new.m3u8', release() { released++; } });
  assert.equal(video.src, 'http://127.0.0.1:1234/new.m3u8');
  f.player.stop(); f.player.stop(); assert.equal(released, 2);
  assert.equal(f.player.state(), 'idle');
});

test('native LG and Samsung never resolve through the desktop bridge; invalid SDK destinations fail closed', () => {
  let called = 0; const video = videoMock();
  const nativeLG = fixture({ platform: 'webos', videoElement: video, sourceResolver() { called++; } });
  nativeLG.player.open({ url: 'https://provider.test/live/1.m3u8', isLive: true });
  assert.equal(called, 0); assert.equal(video.src, 'https://provider.test/live/1.m3u8');
  const n = nativeMock(), samsung = fixture({ platform: 'tizen', avplay: n.avplay, preferMse: true, sourceResolver() { called++; } });
  samsung.player.open({ url: 'https://provider.test/live/1.m3u8', isLive: true }); assert.equal(called, 0);
  const sdk = fixture({ platform: 'webos', preferMse: true, videoElement: video,
    sourceResolver(input, callback) { callback(null, { url: 'https://outside.test/test.m3u8' }); } });
  sdk.player.open({ url: 'https://provider.test/live/1.m3u8', isLive: true });
  assert.equal(sdk.player.state(), 'idle');
  assert.equal(sdk.events.at(-1).code, 'simulator_source_failed');
});

test('HLS without native support uses the optional MSE adapter and destroys it before replacement', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => '';
  const f = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls });
  f.player.open({ url: 'https://provider.test/live/user/password/1.m3u8', isLive: true });
  assert.equal(h.instances.length, 1); assert.deepEqual(h.instances[0].calls, ['attach', 'source']);
  assert.equal(h.instances[0].config.maxBufferSize, 8388608);
  assert.equal(h.instances[0].config.fragLoadPolicy.default.errorRetry, null);
  video.dispatch('loadedmetadata'); video.dispatch('playing');
  assert.equal(f.events.find(event => event.type === 'playing').engine, 'hls-mse');
  f.player.open({ url: 'https://provider.test/next.mp4' });
  assert.deepEqual(h.instances[0].calls.slice(-2), ['stop', 'destroy']);
  assert.equal(JSON.stringify(f.events).includes('password'), false);
});

test('positive native HLS support preserves the LG TV path without loading MSE', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => 'probably';
  const f = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls });
  f.player.open({ url: 'https://provider.test/live.m3u8', isLive: true });
  assert.equal(video.src, 'https://provider.test/live.m3u8'); assert.equal(h.instances.length, 0);
});

test('explicit SDK MSE preference handles a desktop HLS maybe answer without waiting for an absent error', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => 'maybe';
  const f = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls, preferMse: true });
  f.player.open({ url: 'https://provider.test/live.m3u8', isLive: true });
  assert.equal(h.instances.length, 1); assert.equal(video.src, '');
});

test('old engines without MSE never request the optional library and retain native HLS', () => {
  const video = videoMock(); video.canPlayType = () => '';
  const f = fixture({ platform: 'webos', videoElement: video, loadHls() { assert.fail('old engine must not load modern dependency'); } });
  f.player.open({ url: 'https://provider.test/live.m3u8', isLive: true });
  assert.equal(video.src, 'https://provider.test/live.m3u8');
});

test('a library load or HLS callback from a replaced session cannot start or stop the new session', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => '';
  let ready;
  const f = fixture({ platform: 'webos', videoElement: video,
    globals: { MediaSource: { isTypeSupported: () => true }, Promise, Map, Set }, loadHls(callback) { ready = callback; } });
  f.player.open({ url: 'https://provider.test/old.m3u8', isLive: true });
  f.player.open({ url: 'https://provider.test/new.mp4' }); ready(h.Hls);
  assert.equal(h.instances.length, 0); assert.equal(video.src, 'https://provider.test/new.mp4');
  const next = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls });
  next.player.open({ url: 'https://provider.test/first.m3u8', isLive: true }); const previousError = h.instances[0].handlers.error;
  next.player.open({ url: 'https://provider.test/current.mp4' }); previousError('error', { fatal: true });
  assert.equal(next.player.state(), 'loading'); assert.equal(video.src, 'https://provider.test/current.mp4');
});

test('open snapshots a temporary source before asynchronous library loading so callers can erase it', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => '';
  let ready, received;
  h.Hls.prototype.loadSource = function (url) { received = url; };
  const f = fixture({ platform: 'webos', videoElement: video,
    globals: { MediaSource: { isTypeSupported: () => true }, Promise, Map, Set }, loadHls(callback) { ready = callback; } });
  const temporary = { url: 'https://provider.test/live/secret.m3u8', isLive: true };
  f.player.open(temporary); temporary.url = ''; ready(h.Hls);
  assert.equal(received, 'https://provider.test/live/secret.m3u8');
  assert.equal(JSON.stringify(f.events).includes('secret'), false);
});

test('only initial unsupported-format can select MSE once; network errors and cuts never reopen', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => 'probably';
  const f = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls });
  f.player.open({ url: 'https://provider.test/live.m3u8', isLive: true });
  video.error = { code: 4, message: 'https://private/user/password' }; video.dispatch('error');
  assert.equal(h.instances.length, 1);
  video.dispatch('loadedmetadata'); video.dispatch('playing');
  const oldError = h.instances[0].handlers.error;
  oldError('error', { type: 'networkError', fatal: false, response: { code: 403 }, details: 'https://private/user/password' });
  assert.equal(f.events.at(-1).code, 'authorization_rejected'); assert.equal(f.player.state(), 'idle');
  assert.deepEqual(h.instances[0].calls.slice(-2), ['stop', 'destroy']);
  oldError('error', { fatal: true }); f.expire();
  assert.equal(h.instances.length, 1); assert.equal(JSON.stringify(f.events).includes('password'), false);
  f.player.open({ url: 'https://provider.test/new.m3u8', isLive: true });
  video.error = { code: 2 }; video.dispatch('error');
  assert.equal(h.instances.length, 1, 'network error does not select another engine');
});

test('MSE audio/subtitle selection uses adapter indexes with exactly one selection and subtitle off', () => {
  const video = videoMock(), h = hlsMock(); video.canPlayType = () => '';
  const f = fixture({ platform: 'webos', videoElement: video, Hls: h.Hls });
  f.player.open({ url: 'https://provider.test/live.m3u8', isLive: true });
  assert.equal(f.player.selectAudio('hls-audio:1').success, true);
  assert.equal(f.player.audioTracks().filter(track => track.selected).length, 1);
  assert.equal(f.player.audioTracks()[1].selected, true);
  assert.equal(f.player.selectSubtitle(null).success, true);
  assert.equal(h.instances[0].subtitleTrack, -1); assert.equal(h.instances[0].subtitleDisplay, false);
  assert.equal(f.player.selectSubtitle('hls-subtitle:0').success, true);
  assert.equal(h.instances[0].subtitleTrack, 0); assert.equal(h.instances[0].subtitleDisplay, true);
});

test('aspect changes use real HTML sizing and reject unsupported Samsung cover instead of mislabelling auto DAR', () => {
  const video = videoMock(); video.style = { objectFit: '' };
  const f = fixture({ platform: 'webos', videoElement: video });
  assert.equal(f.player.setAspect('cover'), true); assert.equal(video.style.objectFit, 'cover');
  assert.equal(f.player.getAspect(), 'cover'); assert.equal(f.player.setAspect('invented'), false);
  const legacy = videoMock(); legacy.style = {}; legacy.videoWidth = 640; legacy.videoHeight = 480;
  const old = fixture({ platform: 'webos', videoElement: legacy, displayRect: { x: 0, y: 0, width: 1280, height: 720 } });
  assert.equal(old.player.setAspect('contain'), true); assert.equal(legacy.style.width, '960px'); assert.equal(legacy.style.left, '160px');
  assert.equal(old.player.setAspect('cover'), true); assert.equal(legacy.style.height, '960px'); assert.equal(legacy.style.top, '-120px');
  assert.equal(old.player.setAspect('fill'), true); assert.equal(legacy.style.width, '100%');
  const n = nativeMock(), samsung = fixture({ platform: 'tizen', avplay: n.avplay });
  samsung.player.open({ url: 'https://provider.test/live.ts' });
  assert.equal(samsung.player.setAspect('fill'), true); assert.deepEqual(n.calls.at(-1), ['display', 'PLAYER_DISPLAY_MODE_FULL_SCREEN']);
  const before = n.calls.length; assert.equal(samsung.player.setAspect('cover'), false); assert.equal(n.calls.length, before);
  assert.equal(samsung.player.getAspect(), 'fill');
});

test('Tizen requires AVPlay, never silently uses HTML video', () => {
  const video = videoMock();
  const f = fixture({ platform: 'tizen', videoElement: video });
  f.player.open({ url: 'https://example.test/live.m3u8' });
  assert.equal(f.events.at(-1).code, 'native_api_unavailable');
  assert.equal(video.src, '');
  assert.equal(f.timers.size, 0);
});

test('rapid replacement closes before opening, ignores stale prepare/error/progress callbacks', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/one.ts', isLive: true });
  const firstListener = n.listeners[0];
  f.player.open({ url: 'https://example.test/two.ts', isLive: true });
  const sequence = n.calls.filter(call => ['open', 'stop', 'close'].includes(call[0]));
  assert.deepEqual(sequence.map(call => call[0]), ['open', 'stop', 'close', 'open']);
  n.prepares[0].success();
  n.prepares[0].error('PLAYER_ERROR_CONNECTION_FAILED');
  firstListener.oncurrentplaytime(1000);
  firstListener.onerror('PLAYER_ERROR_CONNECTION_FAILED');
  firstListener.onstreamcompleted();
  assert.equal(n.calls.filter(call => call[0] === 'play').length, 0);
  assert.equal(f.events.length, 2);
  n.prepares[1].success();
  n.listeners.at(-1).oncurrentplaytime(3000);
  assert.equal(f.events.at(-1).type, 'position');
  assert.equal(f.events.at(-1).sessionId, 2);
  assert.equal(f.timers.size, 1);
  f.player.stop();
  assert.equal(f.timers.size, 0);
});

test('AVPlay uses the callback time and stops when playback is silent without a buffering event', () => {
  const n = nativeMock();
  n.avplay.getCurrentTime = () => 0;
  const f = fixture({ platform: 'tizen', avplay: n.avplay, timeoutMs: 1200 });
  f.player.open({ url: 'https://example.test/live.m3u8', isLive: true });
  n.prepares[0].success();
  const listener = n.listeners[0];
  for (const value of [NaN, -1, Infinity, '1500']) listener.oncurrentplaytime(value);
  assert.equal(f.player.state(), 'loading');
  listener.oncurrentplaytime(1500);
  assert.equal(f.events.at(-1).positionMs, 1500);
  assert.equal(f.player.position(), 1500);
  assert.equal(f.events.find(event => event.type === 'playing').firstFrameMs, null);
  f.advance(1199);
  assert.equal(f.player.state(), 'playing');
  f.advance(1);
  assert.equal(f.events.at(-1).code, 'buffer_timeout');
  assert.equal(f.player.state(), 'idle');
  assert.deepEqual(n.calls.filter(call => ['open', 'stop', 'close'].includes(call[0])).map(call => call[0]), ['open', 'stop', 'close']);
  assert.equal(f.timers.size, 0);
});

test('AVPlay only renews its progress deadline on advancing time, even when zeros alternate with duplicates', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay, timeoutMs: 1200 });
  f.player.open({ url: 'https://example.test/live.ts', isLive: true });
  n.prepares[0].success();
  const listener = n.listeners[0];
  listener.oncurrentplaytime(0);
  f.advance(900);
  listener.oncurrentplaytime(0);
  listener.oncurrentplaytime(1000);
  f.advance(900);
  listener.oncurrentplaytime(0);
  listener.oncurrentplaytime(1000);
  listener.onbufferingstart();
  assert.equal(f.player.position(), 1000);
  assert.equal(f.timers.size, 1);
  f.advance(299);
  assert.equal(f.player.state(), 'playing');
  f.advance(1);
  assert.equal(f.events.at(-1).code, 'buffer_timeout');
});

test('AVPlay pause suspends the progress deadline and resume starts a new deadline', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay, timeoutMs: 1200 });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  n.prepares[0].success();
  const listener = n.listeners[0];
  listener.oncurrentplaytime(1000);
  const oldWatchdog = [...f.timers.values()][0].fn;
  f.advance(900);
  assert.equal(f.player.pause(), true);
  listener.oncurrentplaytime(2000);
  f.advance(5000);
  assert.equal(f.timers.size, 0);
  assert.equal(f.player.state(), 'paused');
  assert.equal(f.player.position(), 1000);
  assert.equal(f.player.play(), true);
  oldWatchdog();
  f.advance(1199);
  assert.equal(f.player.state(), 'playing');
  f.advance(1);
  assert.equal(f.events.at(-1).code, 'buffer_timeout');
});

test('AVPlay user seek suspends progress checks and ignores callbacks from earlier seeks and channels', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay, timeoutMs: 1200 });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  n.prepares[0].success();
  const oldListener = n.listeners[0];
  oldListener.oncurrentplaytime(8000);
  f.advance(900);
  assert.equal(f.player.seek(1000), true);
  const duringSeek = f.events.length;
  oldListener.oncurrentplaytime(9000);
  f.advance(900);
  assert.equal(f.events.length, duringSeek);
  n.seeks[0].success();
  oldListener.oncurrentplaytime(1000);
  assert.equal(f.player.position(), 1000);
  assert.equal(f.player.seek(2000), true);
  n.seeks[0].error();
  assert.equal(f.player.pause(), false);
  n.seeks[1].error();
  assert.equal(f.timers.size, 1);

  const oldWatchdog = [...f.timers.values()][0].fn;
  f.player.open({ url: 'https://example.test/new.m3u8', isLive: true });
  oldWatchdog();
  oldListener.oncurrentplaytime(12000);
  assert.equal(f.player.state(), 'loading');
  assert.equal(f.timers.size, 1);
  assert.equal(f.events.some(event => event.type === 'error'), false);
  f.player.stop();
  assert.equal(f.timers.size, 0);
});

test('exact resume waits for seek completion and never subtracts nine seconds', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/vod.mp4', startPositionMs: 69456 });
  n.prepares[0].success();
  assert.deepEqual(n.calls.at(-1), ['seek', 69456]);
  assert.equal(n.calls.some(call => call[0] === 'play'), false);
  n.listeners[0].oncurrentplaytime(69456);
  assert.equal(f.events.some(event => event.type === 'playing'), false);
  n.seeks[0].success();
  assert.deepEqual(n.calls.at(-1), ['play']);
  n.listeners[0].oncurrentplaytime(69456);
  const playing = f.events.find(event => event.type === 'playing');
  assert.equal(playing.requestedResumeMs, 69456);
  assert.equal(playing.firstFrameMs, null);
  assert.equal(playing.playbackSignal, 'native-time-callback');
});

test('replacing pending resume ignores late seek success', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/vod.mp4', startPositionMs: 30000 });
  n.prepares[0].success();
  f.player.open({ url: 'https://example.test/live.ts', isLive: true, startPositionMs: 80000 });
  n.seeks[0].success();
  assert.equal(n.calls.some(call => call[0] === 'play'), false);
  n.prepares[1].success();
  assert.equal(n.calls.filter(call => call[0] === 'seek').length, 1);
});

test('timeout closes pending preparation; its late completion cannot start playback', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay, timeoutMs: 1200 });
  f.player.open({ url: 'https://example.test/slow.m3u8' });
  f.expire();
  assert.equal(f.events.at(-1).code, 'open_timeout');
  assert.equal(f.player.state(), 'idle');
  n.prepares[0].success();
  assert.equal(n.calls.some(call => call[0] === 'play'), false);
  assert.equal(n.calls.at(-1)[0], 'close');
});

test('dispose cancels preparation and prevents future opens', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/live.ts' });
  f.player.dispose();
  n.prepares[0].success();
  n.prepares[0].error('secret https://host/user/password');
  f.player.open({ url: 'https://example.test/next.ts' });
  assert.equal(f.player.state(), 'disposed');
  assert.equal(n.calls.filter(call => call[0] === 'open').length, 1);
  assert.equal(f.timers.size, 0);
});

test('failed native close prevents overlapping opens', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/one.ts' });
  n.avplay.close = function () { throw new Error('https://secret/user/password'); };
  f.player.open({ url: 'https://example.test/two.ts' });
  assert.equal(n.calls.filter(call => call[0] === 'open').length, 1);
  assert.equal(f.events.at(-1).code, 'release_failed');
  assert.equal(JSON.stringify(f.events).includes('password'), false);
});

test('network/unknown native errors terminate without reconnect or leaked credentials', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://secret.test/live/user/password/1.ts', isLive: true });
  n.listeners[0].onerror('PLAYER_ERROR_CONNECTION_FAILED');
  f.expire();
  assert.equal(n.calls.filter(call => call[0] === 'open').length, 1);
  const error = f.events.at(-1);
  assert.equal(error.code, 'network_failed');
  assert.equal(error.administrativeKillSignal, 'unknown');
  assert.equal(error.terminal, true);
  assert.equal(JSON.stringify(f.events).includes('password'), false);
});

test('handle cancellation is session scoped', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  const first = f.player.open({ url: 'https://example.test/one.ts' });
  const second = f.player.open({ url: 'https://example.test/two.ts' });
  first.cancel();
  assert.equal(f.player.state(), 'loading');
  second.cancel();
  assert.equal(f.player.state(), 'idle');
  assert.equal(f.timers.size, 0);
});

test('Samsung track IDs are native indexes, selection and subtitle off are explicit', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  n.prepares[0].success();
  n.listeners[0].oncurrentplaytime(1);
  assert.equal(f.player.audioTracks()[1].id, '5');
  assert.equal(f.player.audioTracks()[0].language, 'es');
  assert.equal(f.player.selectAudio('5').success, true);
  assert.equal(f.player.audioTracks().filter(track => track.selected).length, 1);
  assert.equal(f.player.selectSubtitle(null).success, true);
  assert.deepEqual(n.calls.at(-1), ['silent', true]);
  assert.equal(f.player.subtitleTracks()[0].selected, false);
  assert.equal(f.player.selectSubtitle('7').success, true);
  assert.deepEqual(n.calls.at(-2), ['track', 'TEXT', 7]);
  assert.deepEqual(n.calls.at(-1), ['silent', false]);
  assert.equal(f.player.selectAudio('untrusted').success, false);
});

test('no other AVPlay control is invoked during a user seek; timeout closes session', () => {
  const n = nativeMock();
  const f = fixture({ platform: 'tizen', avplay: n.avplay });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  n.prepares[0].success();
  n.listeners[0].oncurrentplaytime(1);
  assert.equal(f.player.seek(42001), true);
  const count = n.calls.length;
  assert.equal(f.player.play(), false);
  assert.equal(f.player.pause(), false);
  assert.equal(f.player.seek(50000), false);
  assert.equal(f.player.selectAudio('2').success, false);
  assert.equal(f.player.resize({ x: 0, y: 0, width: 1280, height: 720 }), false);
  assert.equal(n.calls.length, count);
  f.expire();
  assert.equal(f.events.at(-1).code, 'seek_timeout');
  assert.equal(f.player.state(), 'idle');
});

test('LG HTML video applies exact resume, removes old handlers and aborts source on stop', () => {
  const video = videoMock();
  const f = fixture({ platform: 'webos', videoElement: video });
  f.player.open({ url: 'https://example.test/vod.mp4', startPositionMs: 69456 });
  const oldPlaying = video.handlers.playing;
  video.dispatch('loadedmetadata');
  assert.equal(video.currentTime, 69.456);
  video.dispatch('playing');
  assert.equal(f.events.find(event => event.type === 'playing').requestedResumeMs, 69456);
  assert.equal(f.timers.size, 0);
  f.player.open({ url: 'https://example.test/two.mp4' });
  oldPlaying();
  assert.equal(f.events.at(-1).type, 'loading');
  f.player.stop();
  assert.equal(video.src, '');
  assert.equal(Object.keys(video.handlers).length, 0);
  assert.ok(video.calls.some(call => call[0] === 'remove' && call[1] === 'src'));
});

test('LG track support is reported only when native collections expose it', () => {
  const video = videoMock();
  const f = fixture({ platform: 'webos', videoElement: video });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  assert.equal(f.player.audioTracks().length, 0);
  assert.equal(f.player.selectAudio('audio:0').supported, false);
  assert.equal(f.player.selectSubtitle(null).supported, false);
  video.audioTracks = [{ language: 'es', enabled: true }, { language: 'en', enabled: false }];
  video.textTracks = [
    { kind: 'metadata', mode: 'hidden' },
    { kind: 'subtitles', language: 'es', mode: 'showing' },
    { kind: 'subtitles', language: 'en', mode: 'disabled' },
  ];
  assert.equal(f.player.selectAudio('audio:1').success, true);
  assert.deepEqual(video.audioTracks.map(track => track.enabled), [false, true]);
  assert.equal(f.player.selectSubtitle('subtitle:2').success, true);
  assert.deepEqual(video.textTracks.map(track => track.mode), ['hidden', 'disabled', 'showing']);
  f.player.selectSubtitle(null);
  assert.equal(f.player.subtitleTracks().filter(track => track.selected).length, 0);
});

test('HTML media error never exports native message and never retries', () => {
  const video = videoMock();
  const f = fixture({ platform: 'webos', videoElement: video });
  f.player.open({ url: 'https://example.test/user/password/live.ts', isLive: true });
  video.error = { code: 2, message: 'https://example.test/user/password/live.ts' };
  video.dispatch('error');
  f.expire();
  assert.equal(f.events.at(-1).code, 'network_failed');
  assert.equal(JSON.stringify(f.events).includes('password'), false);
  assert.equal(video.src, '');
});

test('HTML stalled watchdog clears when media time advances and stays disabled while paused', () => {
  const video = videoMock();
  const f = fixture({ platform: 'webos', videoElement: video });
  f.player.open({ url: 'https://example.test/live.m3u8', isLive: true });
  video.dispatch('loadedmetadata');
  video.dispatch('playing');
  video.dispatch('stalled');
  assert.equal(f.timers.size, 1);
  video.currentTime = 1;
  video.dispatch('timeupdate');
  assert.equal(f.timers.size, 0);
  video.dispatch('waiting');
  assert.equal(f.timers.size, 1);
  f.player.pause();
  assert.equal(f.timers.size, 0);
  video.dispatch('waiting');
  assert.equal(f.timers.size, 0);
  assert.equal(f.player.state(), 'paused');
  f.player.play();
  video.dispatch('waiting');
  f.expire();
  assert.equal(f.events.at(-1).code, 'buffer_timeout');
  assert.equal(f.player.state(), 'idle');
});

test('consumer can open another source from terminal callback without it being stopped', () => {
  const n = nativeMock();
  let f;
  f = fixture({ platform: 'tizen', avplay: n.avplay, onEvent(event) {
    if (event.type === 'ended') f.player.open({ url: 'https://example.test/episode2.mp4' });
  } });
  f.player.open({ url: 'https://example.test/episode1.mp4' });
  n.listeners[0].onstreamcompleted();
  assert.equal(f.player.state(), 'loading');
  assert.equal(n.calls.at(-1)[0], 'display');
  assert.equal(n.calls.filter(call => call[0] === 'open').length, 2);
});

test('Samsung screensaver turns off only after playback and returns on pause, stop and dispose', () => {
  const n = nativeMock();
  const screensaver = [];
  const appcommon = {
    AppCommonScreenSaverState: { SCREEN_SAVER_ON: 'on-enum', SCREEN_SAVER_OFF: 'off-enum' },
    setScreenSaver(state, success) { screensaver.push(state); success(); },
  };
  const f = fixture({ platform: 'tizen', avplay: n.avplay, appcommon });
  f.player.open({ url: 'https://example.test/vod.mp4' });
  assert.equal(screensaver.includes('off-enum'), false);
  n.prepares[0].success();
  assert.equal(screensaver.at(-1), 'off-enum');
  f.player.pause();
  assert.equal(screensaver.at(-1), 'on-enum');
  f.player.play();
  assert.equal(screensaver.at(-1), 'off-enum');
  f.player.stop();
  assert.equal(screensaver.at(-1), 'on-enum');
  f.player.open({ url: 'https://example.test/other.mp4' });
  n.prepares[1].success();
  assert.equal(screensaver.at(-1), 'off-enum');
  f.player.dispose();
  assert.equal(screensaver.at(-1), 'on-enum');
});

test('Samsung screensaver is restored after preparation failure, terminal error and failed native close', () => {
  const n = nativeMock();
  const screensaver = [];
  const f = fixture({ platform: 'tizen', avplay: n.avplay,
    appcommon: { setScreenSaver(state) { screensaver.push(state); } },
  });
  f.player.open({ url: 'https://example.test/one.mp4' });
  n.prepares[0].error('PLAYER_ERROR_CONNECTION_FAILED');
  assert.equal(screensaver.at(-1), 'SCREEN_SAVER_ON');
  assert.equal(screensaver.includes('SCREEN_SAVER_OFF'), false);
  f.player.open({ url: 'https://example.test/two.mp4' });
  n.prepares[1].success();
  assert.equal(screensaver.at(-1), 'SCREEN_SAVER_OFF');
  n.avplay.close = function () { throw new Error('close rejected'); };
  n.listeners.at(-1).onerror('PLAYER_ERROR_CONNECTION_FAILED');
  assert.equal(screensaver.at(-1), 'SCREEN_SAVER_ON');
});

test('missing, synchronously throwing or asynchronously rejected screensaver API never breaks playback', () => {
  for (const appcommon of [undefined, {},
    { setScreenSaver() { throw new Error('sensitive vendor error'); } },
    { setScreenSaver(state, success, error) { error(new Error('sensitive vendor error')); } },
  ]) {
    const n = nativeMock();
    const f = fixture({ platform: 'tizen', avplay: n.avplay, appcommon });
    assert.doesNotThrow(() => f.player.open({ url: 'https://example.test/live.ts' }));
    assert.doesNotThrow(() => n.prepares[0].success());
    assert.ok(n.calls.some(call => call[0] === 'play'));
    assert.equal(f.player.pause(), true);
    assert.equal(f.player.play(), true);
    assert.doesNotThrow(() => f.player.stop());
    assert.doesNotThrow(() => f.player.dispose());
    assert.equal(f.events.some(event => event.type === 'error'), false);
    assert.equal(JSON.stringify(f.events).includes('sensitive'), false);
  }
});
