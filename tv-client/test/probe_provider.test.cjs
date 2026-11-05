'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { runProbe, safeBase } = require('../tools/probe-provider.cjs');

test('provider probe bounds concurrency and exports only sanitized schemas, counts and formats', async () => {
  let active = 0, peak = 0;
  const calls = [];
  const fakeFetch = async url => {
    calls.push(String(url)); active++; peak = Math.max(peak, active);
    await new Promise(resolve => setImmediate(resolve)); active--;
    const parsed = new URL(url), action = parsed.searchParams.get('action'), category = parsed.searchParams.get('category_id');
    let value;
    if (!action) value = { user_info: { auth: 1, status: 'Active', exp_date: null, allowed_output_formats: ['m3u8', 'ts'], password: 'password-secret' } };
    else if (action.endsWith('_categories')) value = [{ category_id: 1 }, { category_id: 2 }];
    else if (action.endsWith('_info')) value = action === 'get_series_info' ? { info: {}, episodes: { 1: [{ id: 20 }] } } : { info: { video: { codec_name: 'h264' }, audio: { codec_name: 'aac' } }, movie_data: { container_extension: 'mkv', password: 'password-secret' } };
    else value = category === '1' ? [] : [{ stream_id: 10, series_id: 10, name: 'title-secret', stream_icon: 'http://images.example/path-secret/poster?token=token-secret', container_extension: 'mp4' }];
    return new Response(JSON.stringify(value), { headers: { 'content-type': 'application/json; charset=utf-8' } });
  };
  const result = await runProbe({ base: 'http://provider.example/path-secret', username: 'user-secret', password: 'password-secret' }, { fetchImpl: fakeFetch });
  const output = JSON.stringify(result);
  assert.equal(result.status, 'completed_bounded_probe'); assert.ok(peak <= 2);
  assert.equal(result.kinds.live.categoriesAttempted, 2); assert.equal(result.kinds.series.episodeCount, 1);
  assert.equal(result.kinds.vod.reportedVideoCodec, 'h264'); assert.equal(result.kinds.vod.reportedAudioCodec, 'aac');
  assert.equal(result.physicalTVTested, false); assert.equal(result.playbackCompatibilityProven, false);
  assert.equal(result.mediaProbeEnabled, false);
  assert.ok(calls.every(url => url.includes('/player_api.php?')), 'default never opens playback URLs');
  assert.doesNotMatch(output, /user-secret|password-secret|path-secret|title-secret|token-secret|images\.example/);
});

test('provider probe blocks redirects to other origins or URL userinfo without forwarding credentials', async () => {
  let calls = 0;
  const result = await runProbe({ base: 'https://provider.example', username: 'user-secret', password: 'password-secret' }, {
    fetchImpl: async () => { calls++; return new Response(null, { status: 302, headers: { location: 'http://bad-user:bad-password@other.example/private?token=private' } }); }
  });
  assert.equal(calls, 1); assert.equal(result.endpoints[0].outcome, 'redirect_blocked');
  assert.equal(result.status, 'authorization_not_usable');
  assert.doesNotMatch(JSON.stringify(result), /bad-user|bad-password|other\.example|private|user-secret|password-secret/);
});

test('provider probe never reads further endpoints for rejected authorization and rejects invalid base credentials', async () => {
  let calls = 0;
  const result = await runProbe({ base: 'https://provider.example', username: 'user-secret', password: 'password-secret' }, {
    fetchImpl: async () => { calls++; return new Response('{"user_info":{"auth":0,"status":"Expired"}}', { headers: { 'content-type': 'application/json' } }); }
  });
  assert.equal(calls, 1); assert.equal(result.auth.authenticated, false);
  for (const base of ['file:///tmp/a', 'https://name:pass@provider.example', '//provider.example', 'http://bad\\host']) assert.equal(safeBase(base), null);
});

test('opt-in media probe reads at most 64KB and still never reports a playback URL', async () => {
  const result = await runProbe({ base: 'https://provider.example', username: 'user-secret', password: 'password-secret', probeMedia: true }, {
    fetchImpl: async (url, options) => {
      const parsed = new URL(url), action = parsed.searchParams.get('action');
      if (!parsed.pathname.endsWith('/player_api.php')) {
        assert.equal(options.headers.Range, 'bytes=0-65535');
        return new Response(new Uint8Array(100000), { headers: { 'content-type': 'video/mp2t' } });
      }
      let data;
      if (!action) data = { user_info: { auth: 1, status: 'Active', exp_date: null } };
      else if (action.endsWith('_categories')) data = [{ category_id: 1 }];
      else if (action.endsWith('_info')) data = { info: {}, movie_data: { container_extension: 'mp4' } };
      else data = [{ stream_id: 2, series_id: 2, container_extension: 'mp4' }];
      return new Response(JSON.stringify(data), { headers: { 'content-type': 'application/json' } });
    }
  });
  assert.equal(result.mediaSamples.length, 2);
  for (const sample of result.mediaSamples) assert.equal(sample.bytesRead, 65536);
  assert.doesNotMatch(JSON.stringify(result), /user-secret|password-secret|\/live\/|\/movie\/|player_api\.php/);
});

