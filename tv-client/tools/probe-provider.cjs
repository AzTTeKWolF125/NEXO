'use strict';
/* Provider diagnostics. Credentials enter through stdin only and never leave this
 * process in output, files, exception text or command arguments. No media opens
 * unless the stdin object explicitly sets probeMedia:true. */
const fs = require('node:fs');
const { performance } = require('node:perf_hooks');
const MAX_JSON_BYTES = 8 * 1024 * 1024;
const MAX_MEDIA_BYTES = 64 * 1024;
const MAX_CATEGORY_ATTEMPTS = 3;
const TIMEOUT_MS = 10000;
const FORMATS = new Set(['mp4', 'mkv', 'ts', 'm3u8', 'avi', 'mov', 'mpeg', 'mpg', 'webm', 'm4v', 'vob', 'flv', 'wmv', 'ogg']);
const CODECS = new Set(['h264', 'avc', 'hevc', 'h265', 'mpeg1video', 'mpeg2video', 'mpeg4', 'vp8', 'vp9', 'av1', 'aac', 'ac3', 'eac3', 'mp3', 'mp2', 'dts', 'truehd', 'flac', 'opus', 'vorbis', 'pcm_s16le']);
const SCHEMA_FIELDS = ['stream_id', 'series_id', 'id', 'name', 'title', 'stream_icon', 'cover', 'movie_image', 'container_extension', 'category_id', 'year', 'rating', 'plot', 'episode_num', 'info', 'movie_data', 'episodes', 'seasons'];
function extension(value) { value = String(value || '').toLowerCase(); return FORMATS.has(value) ? value : 'other_or_unspecified'; }
function codec(value) { value = String(value || '').toLowerCase(); return CODECS.has(value) ? value : 'other_or_unspecified'; }
function schema(value) {
  const output = {};
  if (!value || typeof value !== 'object' || Array.isArray(value)) return { type: Array.isArray(value) ? 'array' : typeof value };
  for (const field of SCHEMA_FIELDS) if (Object.hasOwn(value, field)) output[field] = Array.isArray(value[field]) ? 'array' : value[field] === null ? 'null' : typeof value[field];
  return output;
}
function contentType(value) {
  const mime = String(value || '').split(';')[0].trim().toLowerCase();
  return ['application/json', 'text/json', 'text/html', 'text/plain', 'application/octet-stream', 'video/mp2t', 'video/mp4', 'video/x-matroska', 'application/x-mpegurl', 'application/vnd.apple.mpegurl'].includes(mime) ? mime : 'other_or_unspecified';
}
function safeBase(raw) {
  if (typeof raw !== 'string' || !/^https?:\/\//i.test(raw.trim()) || /[\s\\]/.test(raw.trim())) return null;
  try {
    const value = new URL(raw.trim());
    if (!['http:', 'https:'].includes(value.protocol) || value.username || value.password) return null;
    value.pathname = value.pathname.replace(/\/(?:player_api|panel_api|xmltv|enigma2|get)\.php\/?$/i, '').replace(/\/+$/, '');
    value.search = ''; value.hash = '';
    return value;
  } catch { return null; }
}
function limiter(maximum) {
  let active = 0; const queue = [];
  return async function limited(fn) {
    await new Promise(resolve => { if (active < maximum) { active++; resolve(); } else queue.push(resolve); });
    try { return await fn(); } finally { if (queue.length) queue.shift()(); else active--; }
  };
}
function validId(value) { return /^[\w-]{1,96}$/.test(String(value == null ? '' : value)); }

async function runProbe(input, options = {}) {
  const started = new Date().toISOString(), base = safeBase(input && input.base);
  if (!base || typeof input.username !== 'string' || !input.username.trim() || typeof input.password !== 'string' || !input.password || input.username.length > 1024 || input.password.length > 4096) {
    return { status: 'input_error', code: 'INVALID_STDIN_INPUT', credentialsExported: false };
  }
  const username = input.username.trim(), password = input.password;
  const fetchImpl = options.fetchImpl || fetch, limited = limiter(2), endpoints = [];
  let networkRequests = 0;
  const report = {
    status: 'running', capturedAtUtc: started, environment: 'node-provider-probe',
    physicalTVTested: false, playbackCompatibilityProven: false, credentialsExported: false,
    server: { protocol: base.protocol.slice(0, -1), host: base.host },
    budgets: { concurrency: 2, requestTimeoutMs: TIMEOUT_MS, jsonResponseBytes: MAX_JSON_BYTES, categoryAttemptsPerKind: MAX_CATEGORY_ATTEMPTS, mediaBytes: MAX_MEDIA_BYTES },
    mediaProbeEnabled: input.probeMedia === true, endpoints, kinds: {}
  };
  function urlFor(action, params = {}) {
    const url = new URL(base.origin + base.pathname.replace(/\/$/, '') + '/player_api.php');
    url.searchParams.set('username', username); url.searchParams.set('password', password);
    if (action) url.searchParams.set('action', action);
    for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));
    return url;
  }
  async function request(operation, url, media = false) {
    return limited(async () => {
      const mark = performance.now(), controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), TIMEOUT_MS);
      const result = { operation, httpStatus: null, contentType: 'other_or_unspecified', bytesRead: 0, elapsedMs: null, outcome: 'pending', redirectsFollowed: 0 };
      endpoints.push(result);
      let reader;
      try {
        for (let redirects = 0; redirects <= 3; redirects++) {
          networkRequests++;
          const response = await fetchImpl(url, { method: 'GET', redirect: 'manual', signal: controller.signal, headers: media ? { Range: 'bytes=0-65535', Accept: '*/*' } : { Accept: 'application/json' } });
          result.httpStatus = response.status; result.contentType = contentType(response.headers.get('content-type'));
          if ([301, 302, 303, 307, 308].includes(response.status)) {
            let next;
            try { next = new URL(response.headers.get('location') || '', url); } catch {}
            if (response.body) await response.body.cancel();
            if (!next || next.username || next.password || next.origin !== base.origin || redirects === 3) {
              result.outcome = 'redirect_blocked'; result.redirectRule = 'same-origin-only-no-userinfo-max-three'; return { result };
            }
            result.redirectsFollowed++; url = next; continue;
          }
          if (response.status < 200 || response.status >= 300) {
            if (response.body) await response.body.cancel();
            result.outcome = response.status === 401 || response.status === 403 ? 'authorization_http_error' : 'http_error';
            return { result };
          }
          if (!response.body) { result.outcome = 'empty_body'; return { result }; }
          const cap = media ? MAX_MEDIA_BYTES : MAX_JSON_BYTES, chunks = [];
          reader = response.body.getReader();
          while (true) {
            const chunk = await reader.read(); if (chunk.done) break;
            if (result.bytesRead + chunk.value.byteLength > cap) {
              if (media) {
                result.bytesRead = cap; result.outcome = 'sample_capped'; await reader.cancel(); controller.abort(); break;
              }
              result.outcome = 'response_limit'; await reader.cancel(); controller.abort(); return { result };
            }
            result.bytesRead += chunk.value.byteLength;
            if (!media) chunks.push(Buffer.from(chunk.value));
            if (media && result.bytesRead >= cap) { result.outcome = 'sample_capped'; await reader.cancel(); controller.abort(); break; }
          }
          if (media) {
            result.rangeStatus206 = response.status === 206; result.outcome = result.outcome === 'sample_capped' ? result.outcome : 'sample_received';
            return { result };
          }
          let data;
          try { data = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { result.outcome = 'invalid_json'; return { result }; }
          result.outcome = 'json_received'; return { result, data };
        }
      } catch {
        result.outcome = controller.signal.aborted ? 'timeout_or_aborted' : 'network_error';
        return { result };
      } finally {
        clearTimeout(timeout);
        if (reader) try { await reader.cancel(); } catch {}
        result.elapsedMs = Math.round(performance.now() - mark);
      }
    });
  }
  const login = await request('login', urlFor(''));
  const info = login.data && login.data.user_info;
  const authenticated = !!info && String(info.auth) === '1';
  const rawStatus = String(info && info.status || '').toLowerCase();
  const normalizedStatus = ['active', 'expired', 'disabled', 'banned'].includes(rawStatus) ? rawStatus : 'other_or_unspecified';
  const expires = Number(info && info.exp_date), now = Date.now();
  const expired = expires > 0 && expires * 1000 <= now;
  report.auth = {
    authenticated, status: normalizedStatus, expired,
    expiry: info && (info.exp_date === null || String(info.exp_date) === '0') ? 'unlimited_reported' : expires > 0 && Number.isFinite(expires) && expires < 253402300799 ? new Date(expires * 1000).toISOString() : 'unspecified',
    allowedOutputFormats: info && Array.isArray(info.allowed_output_formats) ? [...new Set(info.allowed_output_formats.map(extension))].slice(0, 16) : []
  };
  if (!authenticated || expired || ['expired', 'disabled', 'banned'].includes(normalizedStatus)) {
    report.status = 'authorization_not_usable'; report.networkRequests = networkRequests; return report;
  }
  const definitions = [
    { kind: 'live', categories: 'get_live_categories', catalog: 'get_live_streams', id: 'stream_id' },
    { kind: 'vod', categories: 'get_vod_categories', catalog: 'get_vod_streams', id: 'stream_id' },
    { kind: 'series', categories: 'get_series_categories', catalog: 'get_series', id: 'series_id' }
  ];
  const samples = {};
  await Promise.all(definitions.map(async def => {
    const categoryResult = await request(def.kind + '.categories', urlFor(def.categories));
    const output = report.kinds[def.kind] = { categoryCount: null, categoriesAttempted: 0, selectedCategoryItemCount: null, sampleSchema: null, containerExtension: 'unspecified' };
    if (!Array.isArray(categoryResult.data)) { output.outcome = 'categories_not_array_or_unavailable'; return; }
    output.categoryCount = categoryResult.data.length;
    for (const category of categoryResult.data.slice(0, MAX_CATEGORY_ATTEMPTS)) {
      if (!category || !validId(category.category_id)) continue;
      output.categoriesAttempted++;
      const catalog = await request(def.kind + '.catalog', urlFor(def.catalog, { category_id: category.category_id }));
      if (!Array.isArray(catalog.data)) { output.outcome = 'catalog_not_array_or_unavailable'; continue; }
      if (!catalog.data.length) { output.outcome = 'empty_category'; continue; }
      output.selectedCategoryItemCount = catalog.data.length;
      const sample = catalog.data.find(value => value && validId(value[def.id] || value.id));
      if (!sample) { output.outcome = 'no_usable_sample_id'; return; }
      output.sampleSchema = schema(sample); output.containerExtension = extension(sample.container_extension);
      output.imageUrlPresent = !!(sample.stream_icon || sample.cover || sample.movie_image);
      output.outcome = 'bounded_category_sample'; samples[def.kind] = sample; return;
    }
    if (!output.outcome) output.outcome = 'no_sample_within_category_budget';
  }));
  await Promise.all(['vod', 'series'].map(async kind => {
    const sample = samples[kind]; if (!sample) return;
    const id = kind === 'series' ? sample.series_id || sample.id : sample.stream_id || sample.id;
    const response = await request(kind + '.detail', urlFor(kind === 'series' ? 'get_series_info' : 'get_vod_info', kind === 'series' ? { series_id: id } : { vod_id: id }));
    const output = report.kinds[kind];
    if (!response.data || typeof response.data !== 'object' || Array.isArray(response.data)) { output.detailOutcome = 'unavailable_or_invalid'; return; }
    output.detailSchema = schema(response.data); output.detailOutcome = 'bounded_detail_received';
    if (kind === 'vod') {
      const metadata = response.data.info || {}, movie = response.data.movie_data || {};
      output.detailContainerExtension = extension(movie.container_extension);
      output.reportedVideoCodec = codec(metadata.video && metadata.video.codec_name);
      output.reportedAudioCodec = codec(metadata.audio && metadata.audio.codec_name);
    } else {
      const episodes = response.data.episodes;
      output.seasonCount = episodes && typeof episodes === 'object' ? Object.keys(episodes).length : 0;
      output.episodeCount = episodes && typeof episodes === 'object' ? Object.values(episodes).reduce((sum, values) => sum + (Array.isArray(values) ? values.length : 0), 0) : 0;
    }
  }));
  if (input.probeMedia === true) {
    report.mediaSamples = [];
    // One sample per live/VOD type; the response never contains their paths.
    for (const kind of ['live', 'vod']) {
      const sample = samples[kind]; if (!sample) continue;
      const id = sample.stream_id || sample.id, ext = kind === 'live' ? 'm3u8' : extension(sample.container_extension);
      if (!validId(id) || ext === 'other_or_unspecified') continue;
      const mediaUrl = new URL(base.origin + base.pathname.replace(/\/$/, '') + '/' + (kind === 'live' ? 'live' : 'movie') + '/' + encodeURIComponent(username) + '/' + encodeURIComponent(password) + '/' + encodeURIComponent(id) + '.' + ext);
      const response = await request(kind + '.media-range-sample', mediaUrl, true);
      report.mediaSamples.push({ kind, host: base.host, requestedContainer: ext, result: response.result.outcome, httpStatus: response.result.httpStatus, bytesRead: response.result.bytesRead, playbackCompatibilityProven: false });
    }
  }
  report.status = 'completed_bounded_probe'; report.networkRequests = networkRequests;
  return report;
}

async function main() {
  if (process.argv.length !== 2) { process.stdout.write(JSON.stringify({ status: 'input_error', code: 'USE_STDIN_JSON_ONLY' }) + '\n'); process.exitCode = 1; return; }
  let input;
  try {
    const raw = fs.readFileSync(0);
    if (raw.length > 16384) throw new Error();
    input = JSON.parse(raw.toString('utf8'));
  } catch { process.stdout.write(JSON.stringify({ status: 'input_error', code: 'INVALID_STDIN_JSON' }) + '\n'); process.exitCode = 1; return; }
  try {
    const report = await runProbe(input);
    process.stdout.write(JSON.stringify(report, null, 2) + '\n');
    if (report.status === 'input_error' || report.status === 'authorization_not_usable') process.exitCode = 1;
  } catch { process.stdout.write(JSON.stringify({ status: 'probe_error', code: 'DIAGNOSTIC_FAILED_SAFE_OUTPUT' }) + '\n'); process.exitCode = 1; }
}
if (require.main === module) main();
module.exports = { runProbe, safeBase };

