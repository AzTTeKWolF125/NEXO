/* PC-only, opt-in LG Simulator helper. Never copied into TV release packages.
 * Source URLs arrive only in authenticated POST bodies and process memory.
 * The owned FFmpeg child sees its URL in argv; stdout/stderr are discarded.
 * One child at a time, closed-GOP AVC/AAC, bounded HLS ring, explicit teardown.
 */
'use strict';
const http = require('node:http');
const fs = require('node:fs');
const fsp = fs.promises;
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { spawn } = require('node:child_process');

const BODY_LIMIT = 16384, SEGMENT_LIMIT = 2 * 1024 * 1024, RING_LIMIT = 16 * 1024 * 1024;
const wait = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
const safeError = code => Object.assign(new Error(code), { code });
function findFfmpeg() {
  const candidate = process.env.LOCALAPPDATA && path.join(process.env.LOCALAPPDATA, 'Programs', 'aTube Catcher', 'resources', 'ffmpeg', 'win-x64', 'ffmpeg.exe');
  return candidate && fs.existsSync(candidate) ? candidate : 'ffmpeg';
}
function sourceUrl(value, allowedHosts) {
  if (typeof value !== 'string' || value.length > 8192 || /[\u0000-\u0020\u007f]/.test(value)) { throw safeError('INVALID_SOURCE'); }
  let parsed; try { parsed = new URL(value); } catch { throw safeError('INVALID_SOURCE'); }
  if (!/^https?:$/.test(parsed.protocol) || parsed.username || parsed.password || parsed.hash || !parsed.hostname) { throw safeError('INVALID_SOURCE'); }
  if (allowedHosts && !allowedHosts.includes(parsed.hostname.toLowerCase())) { throw safeError('SOURCE_HOST_REJECTED'); }
  return parsed.href;
}
function argsFor(source, directory, profile = {}) {
  const isHls = /\.m3u8(?:[?#]|$)/i.test(source);
  const args = ['-hide_banner', '-nostdin', '-nostats', '-loglevel', 'error', '-y', '-filter_threads', '2',
    '-progress', 'pipe:1', '-stats_period', '1',
    '-threads', '2', '-rw_timeout', '10000000', '-analyzeduration', '2000000', '-probesize', '2000000',
    '-protocol_whitelist', 'http,https,tcp,tls,crypto'];
  // The authorized provider uses valid TS resources without conventional suffixes.
  // This relaxes filename checks only: local file/data/concat protocols stay banned.
  if (isHls) {
    args.push('-allowed_extensions', 'ALL', '-extension_picky', '0', '-live_start_index', '-2');
    if (profile.realtimeHlsInput) { args.push('-readrate', '1', '-readrate_initial_burst', String(Math.max(0, Math.min(10, Number(profile.initialBurstSeconds) || 6)))); }
  }
  const scale = profile.avoidUpscale
    ? "scale=w='min(1280,iw)':h='min(720,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2:reset_sar=1"
    : "scale=w='if(gt(dar,16/9),1280,max(2,trunc(720*dar/2)*2))':h='if(gt(dar,16/9),max(2,trunc(1280/dar/2)*2),720)',setsar=1";
  args.push('-i', source, '-map', '0:v:0', '-map', '0:a:0?', '-map_metadata', '-1', '-map_chapters', '-1', '-sn', '-dn',
    '-vf', 'bwdif=mode=send_frame:parity=auto:deint=interlaced,' + scale,
    '-c:v', 'libx264', '-threads', '2', '-preset', 'veryfast', '-profile:v', 'main', '-level:v', '3.1', '-pix_fmt', 'yuv420p',
    '-r', '30', '-g', '60', '-keyint_min', '60', '-sc_threshold', '0', '-x264-params', 'open-gop=0:repeat-headers=1',
    '-b:v', '1800k', '-maxrate', '2200k', '-bufsize', '4400k',
    '-c:a', 'aac', '-ar', '48000', '-ac', '2', '-b:a', '128k',
    '-f', 'hls', '-hls_time', '2', '-hls_list_size', String(Math.max(3, Math.min(8, Math.floor(Number(profile.playlistSegments) || 5)))), '-hls_delete_threshold', '1',
    '-hls_flags', 'delete_segments+omit_endlist+independent_segments+temp_file',
    '-hls_segment_filename', path.join(directory, 'seg%06d.ts'), path.join(directory, 'index.m3u8'));
  return args;
}
function progressReader(record) {
  let pending = '';
  return chunk => {
    const text = String(chunk);
    if (text.length > 8192) { pending = ''; return; }
    pending += text;
    const lines = pending.split('\n'); pending = lines.pop();
    if (pending.length > 256) { pending = ''; }
    for (const line of lines) {
      if (line.length > 256) { continue; }
      const match = /^(frame|fps|out_time_us|speed|dup_frames|drop_frames)=(.{1,80})\r?$/.exec(line);
      if (!match) { continue; }
      const key = match[1], raw = match[2].trim(); let value;
      if (key === 'speed') { if (!/^\d+(?:\.\d+)?x$/.test(raw)) { continue; } value = Number(raw.slice(0, -1)); }
      else { if (!/^-?\d+(?:\.\d+)?$/.test(raw)) { continue; } value = Number(raw); }
      if (!Number.isFinite(value) || Math.abs(value) > Number.MAX_SAFE_INTEGER || (key !== 'out_time_us' && value < 0)) { continue; }
      if (key !== 'fps' && key !== 'speed' && !Number.isSafeInteger(value)) { continue; }
      record.progress[key] = value; record.lastProgressAt = Date.now();
    }
  };
}
async function createMediaBridge(options = {}) {
  if (options.host && options.host !== '127.0.0.1') { throw safeError('LOOPBACK_REQUIRED'); }
  const port = options.port === undefined ? 0 : Number(options.port);
  if (!Number.isInteger(port) || port < 0 || port > 65535) { throw safeError('INVALID_PORT'); }
  const token = options.token || crypto.randomBytes(32).toString('hex');
  if (typeof token !== 'string' || !/^[A-Za-z0-9_-]{32,128}$/.test(token)) { throw safeError('INVALID_CONTROL_TOKEN'); }
  const allowedHosts = options.allowedSourceHosts && options.allowedSourceHosts.map(host => String(host).toLowerCase());
  const ffmpeg = options.ffmpegPath || findFfmpeg();
  const spawnChild = options.spawn || spawn;
  const idleMs = Math.max(250, Math.min(300000, Number(options.idleTimeoutMs) || 45000));
  const startupMs = Math.max(250, Math.min(20000, Number(options.startupTimeoutMs) || 15000));
  const readySegments = Math.max(1, Math.min(5, Math.floor(Number(options.readySegments) || 1)));
  const inputProfile = { realtimeHlsInput: options.realtimeHlsInput === true, initialBurstSeconds: Number(options.initialBurstSeconds) || 6,
    playlistSegments: Math.max(3, Math.min(8, Math.floor(Number(options.playlistSegments) || 5))), avoidUpscale: options.avoidUpscale === true };
  const parentDirectory = path.resolve(options.tempRoot || os.tmpdir());
  await fsp.mkdir(parentDirectory, { recursive: true });
  const ownedDirectory = await fsp.mkdtemp(path.join(parentDirectory, 'nexo-simulator-media-'));
  let active = null, closed = false, closingPromise = null, serial = Promise.resolve(), baseUrl = '';
  const processes = new Set();
  function event(type, record) {
    try { if (options.onEvent) { options.onEvent({ type, id: record ? record.id : null }); } } catch { /* no source data in diagnostics */ }
  }
  function enqueue(action) { const result = serial.then(action, action); serial = result.catch(() => {}); return result; }
  function ownedSessionDirectory(directory) {
    const resolved = path.resolve(directory);
    if (!resolved.startsWith(ownedDirectory + path.sep) || path.dirname(resolved) !== ownedDirectory) { throw safeError('CLEANUP_PATH_REJECTED'); }
    return resolved;
  }
  async function cleanup(record) {
    if (record.cleaned || !record.exited) { return; }
    record.cleaned = true;
    await fsp.rm(ownedSessionDirectory(record.directory), { recursive: true, force: true });
  }
  async function refreshMedia(record) {
    const files = await fsp.readdir(record.directory);
    const entries = await Promise.all(files.slice(0, 17).map(async name => ({ name, stat: await fsp.stat(path.join(record.directory, name)).catch(() => null) })));
    let size = 0, count = 0, latest = record.lastOutputAt || 0, highest = record.media.generatedSegments - 1, segmentOversize = false;
    for (const entry of entries) {
      if (!entry.stat) { continue; } size += entry.stat.size;
      const segment = /^seg(\d{6})\.ts$/.exec(entry.name);
      if (segment) { count += 1; highest = Math.max(highest, Number(segment[1])); latest = Math.max(latest, entry.stat.mtimeMs); if (entry.stat.size > SEGMENT_LIMIT) { segmentOversize = true; } }
    }
    record.media.generatedSegments = highest + 1; record.media.cachedSegments = count; record.media.bytes = size; record.lastOutputAt = latest || null;
    const manifest = entries.find(entry => entry.name === 'index.m3u8' && entry.stat);
    if (manifest && manifest.stat.size <= 65536) {
      const text = await fsp.readFile(path.join(record.directory, 'index.m3u8'), 'utf8');
      record.media.manifestEntries = text.split(/\r?\n/).filter(line => /^seg\d{6}\.ts$/.test(line)).length;
    }
    return files.length > 16 || size > RING_LIMIT || segmentOversize || !!(manifest && manifest.stat.size > 65536);
  }
  async function stopRecord(record, reason = 'stopped') {
    if (!record) { return; }
    if (record.stopPromise) { return record.stopPromise; }
    record.stopped = true; if (active === record) { active = null; }
    record.rejectReady(safeError(reason === 'idle' ? 'SESSION_IDLE' : 'SESSION_STOPPED'));
    record.stopPromise = (async () => {
      if (!record.exited) {
        try { record.child.kill('SIGTERM'); } catch {}
        await Promise.race([record.exitPromise, wait(1500)]);
        if (!record.exited) { try { record.child.kill('SIGKILL'); } catch {} await Promise.race([record.exitPromise, wait(1000)]); }
      }
      if (!record.exited) { event('stop_failed', record); throw safeError('STOP_FAILED'); }
      await cleanup(record); event(reason, record);
    })();
    return record.stopPromise;
  }
  async function start(source, abandoned) {
    return enqueue(async () => {
      if (closed || abandoned()) { throw safeError('REQUEST_CANCELLED'); }
      if (active) { await stopRecord(active, 'replaced'); }
      if (processes.size) { throw safeError('STOP_FAILED'); }
      if (closed || abandoned()) { throw safeError('REQUEST_CANCELLED'); }
      const record = { id: crypto.randomBytes(16).toString('hex'), capability: crypto.randomBytes(24).toString('hex'),
        directory: await fsp.mkdtemp(path.join(ownedDirectory, 'session-')), startedAt: Date.now(), lastAccess: Date.now(),
        stopped: false, exited: false, cleaned: false, phase: 'starting', progress: {}, lastProgressAt: null, lastOutputAt: null,
        media: { generatedSegments: 0, cachedSegments: 0, bytes: 0, manifestEntries: 0 } };
      record.ready = new Promise((resolve, reject) => { record.resolveReady = resolve; record.rejectReady = reject; });
      record.ready.catch(() => {});
      let resolveExit;
      record.exitPromise = new Promise(resolve => { resolveExit = resolve; });
      active = record;
      const finish = () => {
        if (record.exited) { return; }
        record.exited = true; record.phase = record.stopped ? 'stopped' : 'failed'; processes.delete(record);
        record.rejectReady(safeError('FFMPEG_EXIT')); resolveExit();
        if (active === record) { active = null; }
        cleanup(record).catch(() => {}); event(record.stopped ? 'process_stopped' : 'ffmpeg_exit', record);
      };
      try {
        record.child = spawnChild(ffmpeg, argsFor(source, record.directory, inputProfile), { shell: false, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] });
        processes.add(record); record.child.once('error', finish); record.child.once('close', finish);
        if (record.child.stdout && record.child.stdout.on) { record.child.stdout.on('data', progressReader(record)); }
      } catch { finish(); throw safeError('FFMPEG_START_FAILED'); }
      event('starting', record);
      (async () => {
        try {
          while (!record.stopped && !record.exited && Date.now() - record.startedAt < startupMs) {
            let manifest;
            try { manifest = await fsp.readFile(path.join(record.directory, 'index.m3u8'), 'utf8'); } catch {}
            if (manifest && manifest.length < 65536 && manifest.startsWith('#EXTM3U')) {
              const segments = manifest.split(/\r?\n/).filter(line => /^seg\d{6}\.ts$/.test(line));
              if (segments.length >= readySegments && await fsp.stat(path.join(record.directory, segments[0])).then(stat => stat.size > 0 && stat.size <= SEGMENT_LIMIT, () => false)) {
                record.phase = 'ready'; record.resolveReady(); event('ready', record); return;
              }
            }
            await wait(50);
          }
          if (!record.stopped && !record.exited) { record.rejectReady(safeError('STARTUP_TIMEOUT')); await stopRecord(record, 'startup_timeout'); }
        } catch { record.rejectReady(safeError('STARTUP_FAILED')); await stopRecord(record, 'startup_failed').catch(() => {}); }
      })();
      return record;
    });
  }
  function authorized(request) {
    const actual = Buffer.from(request.headers.authorization || ''), expected = Buffer.from('Bearer ' + token);
    return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
  }
  function send(response, status, value) {
    if (response.destroyed || response.writableEnded) { return; }
    response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'Access-Control-Allow-Origin': '*' });
    response.end(JSON.stringify(value));
  }
  async function body(request) {
    if (Number(request.headers['content-length']) > BODY_LIMIT) { throw safeError('BODY_LIMIT'); }
    let bytes = 0, chunks = [];
    for await (const chunk of request) { bytes += chunk.length; if (bytes > BODY_LIMIT) { throw safeError('BODY_LIMIT'); } chunks.push(chunk); }
    try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { throw safeError('INVALID_JSON'); }
  }
  const server = http.createServer((request, response) => {
    (async () => {
      if (!baseUrl || request.headers.host !== baseUrl.slice('http://'.length)) { send(response, 403, { error: 'INVALID_HOST' }); return; }
      if (request.method === 'OPTIONS') {
        response.writeHead(204, { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'GET,HEAD,POST,DELETE,OPTIONS',
          'Access-Control-Allow-Headers': 'Authorization,Content-Type', 'Cache-Control': 'no-store' }); response.end(); return;
      }
      const route = request.url || '';
      if (request.method === 'POST' && route === '/session') {
        if (!authorized(request)) { send(response, 401, { error: 'UNAUTHORIZED' }); return; }
        const input = await body(request); let source = sourceUrl(input && input.url, allowedHosts), record, abandoned = false;
        function abandon() { if (!response.writableEnded) { abandoned = true; if (record) { enqueue(() => stopRecord(record, 'request_cancelled')).catch(() => {}); } } }
        request.once('aborted', abandon); response.once('close', abandon);
        record = await start(source, () => abandoned || response.destroyed); source = ''; input.url = '';
        if (abandoned || response.destroyed) { await enqueue(() => stopRecord(record, 'request_cancelled')); return; }
        await record.ready;
        if (record !== active || record.stopped || abandoned) { throw safeError('SESSION_STOPPED'); }
        record.lastAccess = Date.now(); send(response, 201, { id: record.id, url: baseUrl + '/media/' + record.capability + '/index.m3u8' }); return;
      }
      if (request.method === 'DELETE' && /^\/session\/[a-f0-9]{32}$/.test(route)) {
        if (!authorized(request)) { send(response, 401, { error: 'UNAUTHORIZED' }); return; }
        const record = active && active.id === route.slice(9) ? active : null;
        if (record) { await enqueue(() => stopRecord(record, 'deleted')); }
        send(response, 200, { stopped: !!record }); return;
      }
      if (request.method === 'GET' && route === '/status') {
        if (!authorized(request)) { send(response, 401, { error: 'UNAUTHORIZED' }); return; }
        const record = active, status = { active: !!record, phase: record ? record.phase : 'idle', ownedProcesses: processes.size };
        if (record) {
          await refreshMedia(record).catch(() => {});
          status.processAgeMs = Date.now() - record.startedAt;
          status.progress = { frame: record.progress.frame ?? null, fps: record.progress.fps ?? null, outTimeUs: record.progress.out_time_us ?? null,
            speed: record.progress.speed ?? null, dupFrames: record.progress.dup_frames ?? null, dropFrames: record.progress.drop_frames ?? null,
            lastProgressAgeMs: record.lastProgressAt ? Date.now() - record.lastProgressAt : null };
          status.media = { ...record.media, lastOutputAgeMs: record.lastOutputAt ? Math.max(0, Date.now() - record.lastOutputAt) : null };
          status.profile = { realtimeHlsInput: inputProfile.realtimeHlsInput, initialBurstSeconds: inputProfile.realtimeHlsInput ? inputProfile.initialBurstSeconds : 0,
            playlistSegments: inputProfile.playlistSegments, avoidUpscale: inputProfile.avoidUpscale, readySegments };
        }
        send(response, 200, status); return;
      }
      const media = /^\/media\/([a-f0-9]{48})\/(index\.m3u8|seg\d{6}\.ts)$/.exec(route);
      if (media && (request.method === 'GET' || request.method === 'HEAD')) {
        const record = active;
        if (!record || record.stopped || record.capability !== media[1]) { send(response, 404, { error: 'SESSION_NOT_FOUND' }); return; }
        const filename = path.join(record.directory, media[2]);
        const stat = await fsp.stat(filename).catch(() => null);
        if (!stat || !stat.isFile()) { send(response, 404, { error: 'MEDIA_NOT_FOUND' }); return; }
        if (stat.size > (media[2] === 'index.m3u8' ? 65536 : SEGMENT_LIMIT)) { await enqueue(() => stopRecord(record, 'resource_limit')); send(response, 413, { error: 'RESOURCE_LIMIT' }); return; }
        record.lastAccess = Date.now();
        response.writeHead(200, { 'Content-Type': media[2] === 'index.m3u8' ? 'application/vnd.apple.mpegurl' : 'video/mp2t',
          'Content-Length': stat.size, 'Cache-Control': 'no-store', 'Access-Control-Allow-Origin': '*' });
        if (request.method === 'HEAD') { response.end(); return; }
        const stream = fs.createReadStream(filename); stream.on('error', () => response.destroy()); stream.pipe(response);
        response.once('close', () => stream.destroy()); return;
      }
      send(response, 404, { error: 'NOT_FOUND' });
    })().catch(error => {
      const code = error && error.code;
      const publicCodes = ['INVALID_SOURCE', 'SOURCE_HOST_REJECTED', 'BODY_LIMIT', 'INVALID_JSON', 'FFMPEG_START_FAILED', 'FFMPEG_EXIT', 'STARTUP_TIMEOUT', 'STARTUP_FAILED', 'STOP_FAILED', 'REQUEST_CANCELLED', 'SESSION_STOPPED', 'SESSION_IDLE'];
      send(response, code === 'BODY_LIMIT' ? 413 : /^(INVALID_|SOURCE_HOST)/.test(code || '') ? 400 : 503, { error: publicCodes.includes(code) ? code : 'BRIDGE_FAILURE' });
    });
  });
  server.requestTimeout = 10000; server.headersTimeout = 10000;
  try { await new Promise((resolve, reject) => { server.once('error', reject); server.listen(port, '127.0.0.1', resolve); }); }
  catch { await fsp.rm(ownedDirectory, { recursive: true, force: true }); throw safeError('BRIDGE_BIND_FAILED'); }
  baseUrl = 'http://127.0.0.1:' + server.address().port;
  let guardRunning = false;
  const guard = setInterval(async () => {
    if (closed || guardRunning || !active) { return; }
    guardRunning = true; const record = active;
    try {
      if (Date.now() - record.lastAccess > idleMs) { await enqueue(() => stopRecord(record, 'idle')); }
      else {
        if (await refreshMedia(record)) { await enqueue(() => stopRecord(record, 'resource_limit')); }
      }
    } catch { /* close/replacement can remove the directory while inspecting it */ }
    finally { guardRunning = false; }
  }, Math.min(1000, Math.max(100, idleMs / 2)));
  guard.unref();
  async function close() {
    if (closingPromise) { return closingPromise; }
    closed = true; clearInterval(guard);
    closingPromise = (async () => {
      await enqueue(async () => { for (const record of Array.from(processes)) { await stopRecord(record, 'bridge_closed'); } });
      await new Promise(resolve => { server.close(resolve); if (server.closeIdleConnections) { server.closeIdleConnections(); } });
      if (path.dirname(ownedDirectory) !== parentDirectory || !path.basename(ownedDirectory).startsWith('nexo-simulator-media-')) { throw safeError('CLEANUP_PATH_REJECTED'); }
      await fsp.rm(ownedDirectory, { recursive: true, force: true }); event('closed');
    })();
    return closingPromise;
  }
  return { url: baseUrl, baseUrl, token, close };
}
module.exports = { createMediaBridge, startBridge: createMediaBridge, findFfmpeg, argsFor, progressReader };
