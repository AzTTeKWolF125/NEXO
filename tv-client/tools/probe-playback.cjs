/* Opt-in sanitized playback proof. Stdin config only; no provider URL is exported.
 * This local HTTP server only serves diagnostic assets; no proxy or transcode. */
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { chromium } = require('playwright');
const { safeBase } = require('./probe-provider.cjs');
const root = path.resolve(__dirname, '..');
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function main() {
  let raw = ''; for await (const chunk of process.stdin) { raw += chunk; if (raw.length > 16384) throw new Error('INPUT_LIMIT'); }
  const config = JSON.parse(raw); raw = '';
  const isControl = config.localControl === true || config.localControl === 'hls', controlFormat = config.localControl === 'hls' ? 'hls' : 'mp4';
  const base = isControl ? new URL('http://127.0.0.1') : safeBase(config.base);
  if (!base || !isControl && (!config.username || !config.password)) throw new Error('INVALID_INPUT');
  async function api(action, parameters = {}) {
    const url = new URL(base.origin + base.pathname.replace(/\/$/, '') + '/player_api.php');
    url.searchParams.set('username', config.username); url.searchParams.set('password', config.password);
    if (action) url.searchParams.set('action', action);
    for (const [key, value] of Object.entries(parameters)) url.searchParams.set(key, value);
    const response = await fetch(url, { signal: AbortSignal.timeout(8000) });
    if (!response.ok) throw new Error('API_FAILURE');
    const text = await response.text(); if (text.length > 4000000) throw new Error('API_LIMIT');
    return JSON.parse(text);
  }
  const categories = isControl ? [] : await api('get_live_categories');
  const catalog = isControl ? [{ stream_id: 'local-control' }] : await api('get_live_streams', { category_id: categories[0].category_id });
  const item = config.streamId ? catalog.find(value => String(value.stream_id) === String(config.streamId)) : catalog[0];
  if (!item || !/^[\w-]{1,96}$/.test(String(item.stream_id))) throw new Error('NO_SAMPLE');
  let mediaUrl = isControl ? '' : base.origin + base.pathname.replace(/\/$/, '') + '/live/' + [config.username, config.password, String(item.stream_id)].map(encodeURIComponent).join('/') + '.m3u8';
  const server = http.createServer((request, response) => {
    const routes = { '/player.js': path.join(root, 'src/player.js'), '/vendor/hls-1.7.4.min.js': path.join(root, 'node_modules/hls.js/dist/hls.min.js') };
    if (request.url === '/') {
      response.writeHead(200, { 'Content-Type': 'text/html' });
      response.end('<!doctype html><meta charset="utf-8"><button id="start">Start authorized sample</button><video id="video" style="width:640px;height:360px" crossorigin="anonymous"></video><script src="/player.js"></script>');
    } else if (routes[request.url]) {
      response.writeHead(200, { 'Content-Type': 'text/javascript', 'Cache-Control': 'no-store' }); fs.createReadStream(routes[request.url]).pipe(response);
    } else if (isControl && request.url === '/control.mp4') {
      response.writeHead(200, { 'Content-Type': 'video/mp4', 'Cache-Control': 'no-store' }); fs.createReadStream(path.join(root, 'artifacts/control-h264-aac.mp4')).pipe(response);
    } else if (isControl && (request.url === '/control.m3u8' || /^\/control-hls-\d{3}\.ts$/.test(request.url))) {
      response.writeHead(200, { 'Content-Type': request.url.endsWith('.m3u8') ? 'application/vnd.apple.mpegurl' : 'video/mp2t', 'Cache-Control': 'no-store' }); fs.createReadStream(path.join(root, 'artifacts', request.url.slice(1))).pipe(response);
    } else { response.writeHead(404); response.end(); }
  });
  const report = { generatedUtc: new Date().toISOString(), environment: 'PC Chrome optional MSE adapter against authorized provider',
    physicalTVTested: false, simulatorTested: false, credentialsExported: false, localSyntheticControl: isControl, sampleStreamId: String(item.stream_id), videoOnlyDiagnostic: config.videoOnlyDiagnostic === true, samples: [] };
  let browser;
  try {
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    if (isControl) mediaUrl = 'http://127.0.0.1:' + server.address().port + (controlFormat === 'hls' ? '/control.m3u8' : '/control.mp4');
    const executablePath = ['C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe', 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'].find(file => fs.existsSync(file));
    browser = await chromium.launch({ executablePath, headless: true });
    const page = await browser.newPage();
    await page.goto('http://127.0.0.1:' + server.address().port);
    await page.evaluate(settings => {
      const url = settings.url;
      window.probeEvents = []; window.probeCodecs = []; window.probeHlsErrors = []; window.probeNativeErrorFlags = [];
      const video = document.getElementById('video');
      video.addEventListener('error', () => {
        const message = video.error?.message || '';
        for (const code of ['PIPELINE_ERROR_DECODE', 'DEMUXER_ERROR_COULD_NOT_OPEN', 'FFmpegAudioDecoder', 'FFmpegVideoDecoder', 'AudioDecoder', 'VideoDecoder']) if (message.includes(code)) window.probeNativeErrorFlags.push(code);
      });
      window.probePlayer = Nexo.createPlayer({ platform: 'webos', videoElement: video, preferMse: true,
        loadHls(callback) {
          const script = document.createElement('script'); script.src = 'vendor/hls-1.7.4.min.js';
          script.onload = () => {
            const RealHls = window.Hls;
            function ObservedHls(options) {
              if (settings.videoOnlyDiagnostic) {
                const Base = RealHls.DefaultConfig.streamController;
                options.streamController = function (hls, fragmentTracker, keyLoader) {
                  const controller = new Base(hls, fragmentTracker, keyLoader), original = controller._handleTransmuxComplete;
                  controller._handleTransmuxComplete = function (result) {
                    if (result.remuxResult.audio) { delete result.remuxResult.audio; window.probeAudioFiltered = true; }
                    if (result.remuxResult.initSegment?.tracks?.audio) delete result.remuxResult.initSegment.tracks.audio;
                    return original.call(controller, result);
                  };
                  return controller;
                };
              }
              const hls = new RealHls(options);
              hls.on(RealHls.Events.BUFFER_CODECS, (event, tracks) => {
                for (const type of ['video', 'audio']) if (tracks[type]) window.probeCodecs.push({ type, codec: /^[a-z0-9., "_-]{1,80}$/i.test(tracks[type].codec || '') ? tracks[type].codec : 'unspecified', container: /^[a-z0-9/.-]{1,40}$/i.test(tracks[type].container || '') ? tracks[type].container : 'unspecified' });
              });
              hls.on(RealHls.Events.ERROR, (event, data) => window.probeHlsErrors.push({ fatal: !!data.fatal, type: Object.values(RealHls.ErrorTypes).includes(data.type) ? data.type : 'other', detail: Object.values(RealHls.ErrorDetails).includes(data.details) ? data.details : 'other' }));
              return hls;
            }
            ObservedHls.Events = RealHls.Events; ObservedHls.ErrorTypes = RealHls.ErrorTypes; ObservedHls.isSupported = () => RealHls.isSupported();
            callback(ObservedHls);
          };
          script.onerror = () => callback(null); document.head.appendChild(script);
        }, onEvent: event => {
        window.probeEvents.push({ type: event.type, engine: event.engine, code: event.code || null });
        window.probeEvents = window.probeEvents.slice(-30);
      } });
      document.getElementById('start').addEventListener('click', () => {
        try {
          const AudioContext = window.AudioContext || window.webkitAudioContext;
          window.probeAudio = new AudioContext(); window.probeAnalyser = window.probeAudio.createAnalyser();
          window.probeAnalyser.fftSize = 2048;
          window.probeAudio.createMediaElementSource(video).connect(window.probeAnalyser); window.probeAnalyser.connect(window.probeAudio.destination); window.probeAudio.resume();
        } catch {}
        window.probePlayer.open({ url, isLive: !settings.isControl });
      }, { once: true });
    }, { url: mediaUrl, videoOnlyDiagnostic: config.videoOnlyDiagnostic === true, isControl });
    await page.locator('#start').click();
    for (let i = 0; i < 4; i++) {
      await wait(4000);
      report.samples.push(await page.evaluate(() => {
        const v = document.getElementById('video'), quality = v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality() : {};
        let rms = null;
        if (window.probeAnalyser) {
          const data = new Float32Array(window.probeAnalyser.fftSize); window.probeAnalyser.getFloatTimeDomainData(data);
          rms = Math.sqrt(data.reduce((sum, value) => sum + value * value, 0) / data.length);
        }
        return { currentTime: v.currentTime, readyState: v.readyState, networkState: v.networkState, width: v.videoWidth, height: v.videoHeight,
          paused: v.paused, errorCode: v.error ? v.error.code : null, decodedVideoFrames: quality.totalVideoFrames || 0,
          droppedVideoFrames: quality.droppedVideoFrames || 0, audioDecodedBytes: v.webkitAudioDecodedByteCount || 0, audioRms: rms,
          nativeHlsCapability: v.canPlayType('application/vnd.apple.mpegurl'), state: window.probePlayer.state(), events: window.probeEvents.slice(),
          bufferCodecs: window.probeCodecs, hlsErrors: window.probeHlsErrors, nativeErrorFlags: window.probeNativeErrorFlags, audioFilteredDiagnostic: !!window.probeAudioFiltered };
      }));
      if (report.samples.at(-1).state === 'idle' && report.samples.at(-1).events.some(event => event.type === 'error')) break;
    }
    await page.evaluate(() => { window.probePlayer.dispose(); if (window.probeAudio) window.probeAudio.close(); });
    report.decodedFramesObserved = report.samples.some(sample => sample.decodedVideoFrames > 0 && sample.width > 0);
    report.nonSilentDecodedAudioObserved = report.samples.some(sample => sample.audioRms > 0.00001);
    report.mediaTimeAdvanced = report.samples.at(-1).currentTime > report.samples[0].currentTime;
    report.browserVersion = browser.version(); report.result = report.decodedFramesObserved && report.nonSilentDecodedAudioObserved && report.mediaTimeAdvanced ? 'video_and_non_silent_audio_decoded' : 'needs_investigation';
    if (config.videoOnlyDiagnostic && report.decodedFramesObserved) report.result = 'video_only_diagnostic_not_complete_playback';
  } catch (error) { report.result = 'safe_probe_error'; report.failureType = error.name || 'Error'; }
  finally {
    config.username = ''; config.password = '';
    if (browser) await browser.close(); await new Promise(resolve => server.close(resolve));
    fs.mkdirSync(path.join(root, 'artifacts'), { recursive: true }); fs.writeFileSync(path.join(root, 'artifacts', isControl ? 'playback-control-results.json' : 'playback-mse-results.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report));
  }
}
main().catch(() => { console.error('PLAYBACK_PROBE_FAILED_SAFE_OUTPUT'); process.exitCode = 1; });

