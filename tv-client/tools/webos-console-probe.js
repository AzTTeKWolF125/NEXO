/* Simulator-only QA helper. Not shipped. Account config is fetched once from a
   loopback server in memory; no URL, credentials or vendor message is recorded. */
(function (root) {
  'use strict';
  var probe = root.NexoQA = { events: [], frames: 0, running: false, audioRmsPeak: 0, audio: root.__qaAudio || null };
  var engine, frameId, sampler, reportTimer, openedAt, video;
  function record(type, values) {
    var event = { type: type, elapsedMs: Date.now() - openedAt }, key;
    for (key in values) { if (Object.prototype.hasOwnProperty.call(values, key)) { event[key] = values[key]; } }
    probe.events.push(event); if (probe.events.length > 60) { probe.events.shift(); }
  }
  function sample() {
    if (!probe.running) { return; }
    if (probe.audio) {
      try {
        var samples = new Float32Array(256), sum = 0, i;
        probe.audio.analyser.getFloatTimeDomainData(samples);
        for (i = 0; i < samples.length; i += 1) { sum += samples[i] * samples[i]; }
        probe.audioRmsPeak = Math.max(probe.audioRmsPeak, Math.sqrt(sum / samples.length));
      } catch (ignore) {}
    }
  }
  probe.stop = function () {
    probe.running = false; root.clearInterval(sampler); root.clearTimeout(reportTimer);
    if (engine) { engine.stop(); }
    if (frameId && video && video.cancelVideoFrameCallback) { video.cancelVideoFrameCallback(frameId); }
  };
  probe.stats = function () {
    var quality = video && video.getVideoPlaybackQuality && video.getVideoPlaybackQuality();
    var buffers = {}, type, track, ranges, i;
    for (type in probe.tracks || {}) { if (Object.prototype.hasOwnProperty.call(probe.tracks, type)) {
      track = probe.tracks[type]; ranges = [];
      try { for (i = 0; i < track.buffer.buffered.length; i += 1) { ranges.push([track.buffer.buffered.start(i), track.buffer.buffered.end(i)]); } } catch (ignoreRange) {}
      buffers[type] = { codec: track.codec, ranges: ranges, timestampOffset: track.buffer && track.buffer.timestampOffset,
        appendWindowStart: track.buffer && track.buffer.appendWindowStart, appendWindowEnd: track.buffer && String(track.buffer.appendWindowEnd), mode: track.buffer && track.buffer.mode };
    } }
    return { platform: root.navigator.platform, hlsCanPlay: video && video.canPlayType('application/vnd.apple.mpegurl'),
      running: probe.running, events: probe.events, time: video && video.currentTime, ready: video && video.readyState,
      network: video && video.networkState, errorCode: video && video.error && video.error.code,
      width: video && video.videoWidth, height: video && video.videoHeight,
      decodedFrames: quality ? quality.totalVideoFrames : video && video.webkitDecodedFrameCount,
      presentedFrameCallbacks: probe.frames, audioDecodedBytes: video && video.webkitAudioDecodedByteCount,
      audioRmsPeak: probe.audioRmsPeak, bufferedRanges: video && video.buffered.length,
      hlsGlobal: typeof root.Hls, hlsVersion: root.Hls && root.Hls.version,
      hlsInstrumented: !!probe.hls, hlsMediaAttached: !!(probe.hls && probe.hls.media),
      hlsLevels: probe.hls && probe.hls.levels.length, sourceBuffers: buffers, videoOnlyDiagnostic: !!probe.videoOnlyDiagnostic };
  };
  probe.run = function (endpoint) {
    probe.stop(); probe.events = []; probe.frames = 0; probe.audioRmsPeak = 0; openedAt = Date.now();
    probe.mp4Count = 0;
    if (root.__qp) { root.__qp.stop(); }
    video = document.getElementById('video-player');
    if (document.activeElement && document.activeElement.blur) { document.activeElement.blur(); }
    document.getElementById('app').style.display = 'none'; document.body.className = 'playing'; video.style.display = 'block';
    var xhr = new XMLHttpRequest();
    xhr.open('GET', endpoint, true);
    xhr.onload = function () {
      var config; try { config = JSON.parse(xhr.responseText); } catch (ignore) { record('config-error', {}); return; }
      function HlsWrapper(options) {
        if (config.videoOnlyDiagnostic) {
          var Base = root.Hls.DefaultConfig.streamController;
          options.streamController = function (hls, tracker, keyLoader) {
            var controller = new Base(hls, tracker, keyLoader), original = controller._handleTransmuxComplete;
            controller._handleTransmuxComplete = function (result) {
              var remux = result.remuxResult;
              if (remux.audio) { delete remux.audio; }
              if (remux.initSegment && remux.initSegment.tracks && remux.initSegment.tracks.audio) { delete remux.initSegment.tracks.audio; }
              return original.call(controller, result);
            }; return controller;
          };
          probe.videoOnlyDiagnostic = true;
        }
        var hls = new root.Hls(options);
        probe.hls = hls;
        ['ERROR', 'MEDIA_ATTACHED', 'MANIFEST_LOADING', 'MANIFEST_PARSED', 'LEVEL_LOADED', 'FRAG_LOADING', 'FRAG_LOADED', 'BUFFER_APPENDING', 'BUFFER_CREATED'].forEach(function (name) {
          if (!root.Hls.Events[name]) { return; }
          hls.on(root.Hls.Events[name], function (event, data) {
            if (name === 'BUFFER_CREATED') { probe.tracks = data.tracks; }
            if (name === 'BUFFER_APPENDING' && data.type === 'video' && root.NexoMP4Facts && probe.mp4Count < 8) {
              probe.mp4Count += 1; record('MP4', { mediaType: data.type, offset: Number(data.offset) || 0, facts: root.NexoMP4Facts(data.data) });
            }
            record(name, { details: data && /^[a-zA-Z0-9_]{1,64}$/.test(data.details || '') ? data.details : '',
              fatal: !!(data && data.fatal), bytes: data && data.payload ? data.payload.byteLength : 0,
              httpStatus: Number(data && data.response && data.response.code) || 0,
              pipelineCode: String(data && data.error && data.error.message || '').match(/PIPELINE_ERROR_[A-Z_]+/) ? String(data.error.message).match(/PIPELINE_ERROR_[A-Z_]+/)[0] : '',
              mediaType: data && /^(audio|video|audiovideo)$/.test(data.type || '') ? data.type : '' });
          });
        });
        return hls;
      }
      HlsWrapper.isSupported = root.Hls && root.Hls.isSupported;
      HlsWrapper.Events = root.Hls && root.Hls.Events;
      HlsWrapper.ErrorTypes = root.Hls && root.Hls.ErrorTypes;
      engine = root.Nexo.createPlayer({ platform: 'webos', videoElement: video, Hls: root.Hls ? HlsWrapper : null,
        loadHls: function (done) {
          var library = document.createElement('script'); library.src = 'vendor/hls-1.7.4.min.js';
          library.onload = function () { HlsWrapper.isSupported = root.Hls.isSupported; HlsWrapper.Events = root.Hls.Events; HlsWrapper.ErrorTypes = root.Hls.ErrorTypes; done(HlsWrapper); };
          library.onerror = function () { done(null); }; document.head.appendChild(library);
        },
        timeoutMs: 45000, onEvent: function (event) { if (event.type !== 'position') { record(event.type, { engine: event.engine, code: event.code || '' }); } } });
      probe.running = true;
      if (!probe.audio && (root.AudioContext || root.webkitAudioContext)) {
        try {
          var Context = root.AudioContext || root.webkitAudioContext, context = new Context(), source = context.createMediaElementSource(video), analyser = context.createAnalyser();
          analyser.fftSize = 256; source.connect(analyser); analyser.connect(context.destination);
          probe.audio = { context: context, analyser: analyser }; context.resume();
          root.__qaAudio = probe.audio;
        } catch (ignoreAudio) { record('audio-probe-unavailable', {}); }
      } else if (probe.audio) { probe.audio.context.resume(); }
      sampler = root.setInterval(sample, 100);
      function frame() { if (!probe.running) { return; } probe.frames += 1; frameId = video.requestVideoFrameCallback(frame); }
      if (video.requestVideoFrameCallback) { frameId = video.requestVideoFrameCallback(frame); }
      engine.open({url:config.url,isLive:config.isLive,contentType:config.contentType,mimeType:'application/vnd.apple.mpegurl'});
      if (config.reportEndpoint) {
        var reportEndpoint = config.reportEndpoint;
        reportTimer = root.setTimeout(function () {
          var summary = probe.stats(); probe.stop();
          var request = new XMLHttpRequest(); request.open('POST', reportEndpoint, true);
          request.setRequestHeader('Content-Type', 'text/plain'); request.send(JSON.stringify(summary));
          if (probe.onReport) { probe.onReport(summary); }
        }, Math.max(3000, Math.min(45000, Number(config.observationMs) || 20000)));
      }
      config.url = ''; xhr = null;
    };
    xhr.onerror = function () { record('config-network-error', {}); };
    xhr.send();
  };
}(window));
