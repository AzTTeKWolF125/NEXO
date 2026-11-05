(function (root) {
  'use strict';

  var Nexo = root.Nexo = root.Nexo || {};

  /* A local optional bundle is loaded only after a positive modern-MSE check.
     webOS 1/2 and the native TV path do not parse or allocate this dependency. */
  var hlsLoading = false, hlsCallbacks = [];
  function loadHls(callback) {
    if (root.Hls) { callback(root.Hls); return; }
    hlsCallbacks.push(callback);
    if (hlsLoading) { return; }
    hlsLoading = true;
    var doc = root.document, script;
    function complete() {
      var callbacks = hlsCallbacks; hlsCallbacks = []; hlsLoading = false;
      callbacks.forEach(function (next) { next(root.Hls || null); });
    }
    if (!doc || !doc.createElement) { complete(); return; }
    script = doc.createElement('script');
    script.src = 'vendor/hls-1.7.4.min.js'; script.charset = 'UTF-8';
    script.onload = complete; script.onerror = complete;
    (doc.head || doc.getElementsByTagName('head')[0]).appendChild(script);
  }

  // ES5 intentionally: native TV playback remains the default, with an optional
  // capability-gated HLS/MSE adapter for desktop SDK media stacks. There is no
  // reconnect loop: administrative cuts and network failures can look alike.
  Nexo.createPlayer = function (options) {
    options = options || {};
    var platform = options.platform || 'browser';
    var nativePlayer = options.avplay || (root.webapis && root.webapis.avplay);
    var appCommon = options.appcommon || (root.webapis && root.webapis.appcommon);
    var video = options.videoElement;
    var notify = options.onEvent || function () {};
    var schedule = options.setTimeout || root.setTimeout;
    var unschedule = options.clearTimeout || root.clearTimeout;
    var now = options.now || function () { return Date.now(); };
    var timeoutMs = Math.max(1000, Number(options.timeoutMs) || 20000);
    var active = null;
    var generation = 0;
    var disposed = false;
    var nativeOwned = false;
    var videoOwned = false;
    var engine = platform === 'tizen' ? 'samsung-avplay' : 'html5-native';
    var HlsClass = options.Hls || null;
    /* LG Simulator masks its UA as a TV but still runs a desktop media stack.
       A desktop OS platform is not a commercial Linux TV. Its "maybe" HLS
       answer is insufficient: prefer the same MSE route as LG's SDK sample. */
    var preferMse = options.preferMse === true || !!(root.navigator && /^(Win|Mac)/i.test(root.navigator.platform || ''));
    var rect = options.displayRect || { x: 0, y: 0, width: 1920, height: 1080 };
    var aspect = 'contain';

    function applyAspect(mode) {
      if (!/^(contain|fill|cover)$/.test(mode)) { return false; }
      if (platform === 'tizen') {
        if (!active || active.seeking || !nativePlayer || typeof nativePlayer.setDisplayMethod !== 'function') { return false; }
        /* AUTO_ASPECT_RATIO means DAR/PAR-based presentation, not CSS cover.
           Do not label that distinct Samsung mode as an implemented crop. */
        if (mode === 'cover') { return false; }
        try { nativePlayer.setDisplayMethod(mode === 'fill' ? 'PLAYER_DISPLAY_MODE_FULL_SCREEN' : 'PLAYER_DISPLAY_MODE_LETTER_BOX'); }
        catch (ignoredAspect) { return false; }
      } else {
        if (!video || !video.style) { return mode === 'contain'; }
        var style = video.style, width = root.innerWidth || rect.width, height = root.innerHeight || rect.height;
        if ('objectFit' in style) {
          style.objectFit = mode; style.objectPosition = '50% 50%';
          style.width = '100%'; style.height = '100%'; style.left = '0px'; style.top = '0px';
        } else if (mode === 'fill' || !video.videoWidth || !video.videoHeight) {
          if (mode === 'cover') { return false; }
          style.width = '100%'; style.height = '100%'; style.left = '0px'; style.top = '0px';
        } else {
          var scale = mode === 'cover' ? Math.max(width / video.videoWidth, height / video.videoHeight) : Math.min(width / video.videoWidth, height / video.videoHeight);
          var targetWidth = video.videoWidth * scale, targetHeight = video.videoHeight * scale;
          style.position = 'absolute'; style.width = targetWidth + 'px'; style.height = targetHeight + 'px';
          style.left = (width - targetWidth) / 2 + 'px'; style.top = (height - targetHeight) / 2 + 'px';
        }
      }
      aspect = mode; return true;
    }

    function screenSaver(enabled) {
      if (platform !== 'tizen' || !appCommon || typeof appCommon.setScreenSaver !== 'function') { return; }
      try {
        var states = appCommon.AppCommonScreenSaverState || {};
        var name = enabled ? 'SCREEN_SAVER_ON' : 'SCREEN_SAVER_OFF';
        // Samsung AppCommon >=2.3. An unavailable/rejected screensaver command
        // must not interrupt media playback or expose vendor exception strings.
        appCommon.setScreenSaver(states[name] || name, function () {}, function () {});
      } catch (ignoredScreenSaver) {}
    }

    function valid(session) {
      return !disposed && active === session && !session.cancelled;
    }

    function emit(session, type, values) {
      if (!valid(session)) { return; }
      var event = { type: type, sessionId: session.id, engine: session.engine || engine };
      var key;
      for (key in values) {
        if (Object.prototype.hasOwnProperty.call(values, key)) { event[key] = values[key]; }
      }
      try { notify(event); } catch (ignored) { /* UI errors cannot break teardown. */ }
    }

    function clearStallTimer(session) {
      if (session.stallTimer === null) { return; }
      unschedule(session.stallTimer);
      session.stallTimer = null;
    }

    function clearSession(session) {
      if (!session) { return; }
      session.cancelled = true;
      if (session.timer !== null) { unschedule(session.timer); session.timer = null; }
      if (session.seekTimer !== null) { unschedule(session.seekTimer); session.seekTimer = null; }
      clearStallTimer(session);
      if (session.hls) {
        try { session.hls.stopLoad(); } catch (ignoredHlsStop) {}
        try { session.hls.destroy(); } catch (ignoredHlsDestroy) {}
        session.hls = null;
      }
      if (session.sourceRequest && session.sourceRequest.cancel) {
        try { session.sourceRequest.cancel(); } catch (ignoredSourceCancel) {}
        session.sourceRequest = null;
      }
      if (session.sourceRelease) {
        try { session.sourceRelease(); } catch (ignoredSourceRelease) {}
        session.sourceRelease = null;
      }
      if (video && session.handlers) {
        var name;
        for (name in session.handlers) {
          if (Object.prototype.hasOwnProperty.call(session.handlers, name)) {
            video.removeEventListener(name, session.handlers[name], false);
          }
        }
      }
    }

    function release() {
      var previous = active;
      active = null; // Invalidate callbacks before invoking native stop/close.
      clearSession(previous);
      var released = true;
      if (nativeOwned) {
        try { nativePlayer.stop(); } catch (ignoredStop) { /* close is mandatory. */ }
        try {
          nativePlayer.close();
          nativeOwned = false;
          try { nativePlayer.setListener({}); } catch (ignoredListener) {}
        } catch (ignoredClose) { released = false; }
      }
      if (videoOwned && video) {
        try { video.pause(); } catch (ignoredPause) {}
        try {
          video.removeAttribute('src');
          video.load(); // Explicitly abort network loading, not just decoding.
          videoOwned = false;
        } catch (ignoredVideoRelease) { released = false; }
      }
      screenSaver(true);
      return released;
    }

    function failure(session, code, message) {
      if (!valid(session)) { return; }
      emit(session, 'error', {
        code: code,
        message: message,
        terminal: true,
        requiresUserAction: true,
        authorizationSignal: 'unknown',
        administrativeKillSignal: 'unknown'
      });
      // notify can synchronously open a newer session. Never stop that session.
      if (valid(session)) { release(); }
    }

    function numeric(value) {
      value = Number(value);
      return isFinite(value) && value >= 0 ? Math.floor(value) : 0;
    }

    function position() {
      if (!active || active.seeking) { return 0; }
      if (platform === 'tizen' && active.started && active.lastPositionMs !== null) {
        return active.lastPositionMs;
      }
      try {
        return numeric(platform === 'tizen' ? nativePlayer.getCurrentTime() : video.currentTime * 1000);
      } catch (ignored) { return 0; }
    }

    function duration() {
      if (!active || active.seeking) { return 0; }
      try {
        return numeric(platform === 'tizen' ? nativePlayer.getDuration() : video.duration * 1000);
      } catch (ignored) { return 0; }
    }

    function progress(session, positionMs) {
      if (!valid(session)) { return; }
      if (platform !== 'tizen') {
        positionMs = position();
        if (positionMs !== session.lastPositionMs) { clearStallTimer(session); }
      }
      session.lastPositionMs = positionMs;
      if (!session.started) {
        session.started = true;
        if (session.timer !== null) { unschedule(session.timer); session.timer = null; }
        emit(session, 'playing', {
          startupMs: Math.max(0, now() - session.openedAt),
          firstFrameMs: null,
          playbackSignal: platform === 'tizen' ? 'native-time-callback' : 'html5-playing',
          requestedResumeMs: session.resumeMs
        });
      }
      if (valid(session)) {
        emit(session, 'position', { positionMs: positionMs, durationMs: duration() });
      }
    }

    function watchNativeProgress(session, resetDeadline) {
      if (platform !== 'tizen' || !valid(session) || !session.started || session.paused || session.seeking) { return; }
      if (resetDeadline || session.lastNativeAdvanceAt === null) { session.lastNativeAdvanceAt = now(); }
      if (session.stallTimer !== null) { return; }

      // Keep one timer per session. Frequent native time updates only move its deadline.
      var remaining = timeoutMs - Math.max(0, now() - session.lastNativeAdvanceAt);
      var watchdog = schedule(function () {
        if (!valid(session) || session.stallTimer !== watchdog || session.paused || session.seeking) { return; }
        session.stallTimer = null;
        if (now() - session.lastNativeAdvanceAt < timeoutMs) {
          watchNativeProgress(session, false);
          return;
        }
        failure(session, 'buffer_timeout', 'La reproducción dejó de avanzar. Vuelve a intentarlo manualmente.');
      }, Math.max(1, remaining));
      session.stallTimer = watchdog;
    }

    function nativeProgress(session, currentTime) {
      if (!valid(session) || !session.playIssued || session.paused || session.seeking) { return; }
      if (typeof currentTime !== 'number' || !isFinite(currentTime) || currentTime < 0) { return; }

      // A zero sample can signal startup, but it must not reset an established clock.
      var positionMs = Math.floor(currentTime);
      if (positionMs === 0 && session.lastPositionMs > 0) { return; }
      if (positionMs > session.lastPositionMs) { session.lastNativeAdvanceAt = now(); }
      progress(session, positionMs);
      watchNativeProgress(session, false);
    }

    function buffering(session) {
      if (!valid(session) || !session.started || session.paused || session.seeking || session.stallTimer !== null) { return; }
      session.stallTimer = schedule(function () {
        failure(session, 'buffer_timeout', 'La fuente dejó de enviar vídeo. Vuelve a intentarlo manualmente.');
      }, timeoutMs);
    }

    function nativeError(session, code) {
      var known = {
        PLAYER_ERROR_CONNECTION_FAILED: 'network_failed',
        PLAYER_ERROR_INVALID_URI: 'invalid_source',
        PLAYER_ERROR_NOT_SUPPORTED_FORMAT: 'unsupported_format',
        PLAYER_ERROR_NOT_SUPPORTED_FILE: 'unsupported_format',
        PLAYER_ERROR_SEEK_FAILED: 'seek_failed'
      };
      // Never export a native exception/message: vendors sometimes include URLs
      // containing Xtream credentials. Only fixed, non-sensitive codes leave here.
      failure(session, known[code] || 'playback_failed', 'La reproducción se interrumpió. Comprueba la fuente y vuelve a intentarlo.');
    }

    function isHls(source) {
      return /\.m3u8(?:[?#]|$)/i.test(source.url || '') || /^(application\/(?:x-mpegurl|vnd\.apple\.mpegurl))$/i.test(source.mimeType || '');
    }

    function nativeHls() {
      try { return !!(video && video.canPlayType && (video.canPlayType('application/vnd.apple.mpegurl') || video.canPlayType('application/x-mpegURL'))); }
      catch (ignoredCapability) { return false; }
    }

    function mseAvailable() {
      if (HlsClass) { try { return HlsClass.isSupported(); } catch (ignoredHlsSupport) { return false; } }
      var mse = root.MediaSource;
      /* The optional full hls.js UMD runtime needs these modern APIs. Native
         playback remains available when any is absent, including old WebKit. */
      if (!mse || !mse.isTypeSupported || !root.Promise || !root.Map || !root.Set ||
          !Object.entries || !Object.assign || !Array.from || !Array.prototype.find || !Array.prototype.includes ||
          !String.prototype.includes || !String.prototype.startsWith || !Number.isFinite || !Number.isInteger || !Number.isSafeInteger || !root.Uint8Array || !root.Uint8Array.from ||
          !root.Uint8Array.prototype.indexOf || !root.Uint8Array.prototype.slice) { return false; }
      try { return mse.isTypeSupported('video/mp4; codecs="avc1.42E01E"'); }
      catch (ignoredMseSupport) { return false; }
    }

    function openMse(session, source) {
      if (!valid(session) || session.mseAttempted) { return; }
      session.mseAttempted = true; session.engine = 'hls-mse';
      /* Clear the old native URL before any manifest/segment request is made. */
      try { video.pause(); video.removeAttribute('src'); video.load(); } catch (ignoredDetach) {}
      videoOwned = true;
      emit(session, 'loading', { requestedResumeMs: session.resumeMs, playbackPath: 'hls-mse' });
      function ready(Hls) {
        if (!valid(session)) { return; }
        var supported = false;
        try { supported = !!(Hls && Hls.isSupported()); } catch (ignoredSupport) {}
        if (!supported) {
          failure(session, 'hls_mse_unavailable', 'Este entorno no dispone de un motor compatible con esta fuente HLS.'); return;
        }
        var hls, noRetries = { maxTimeToFirstByteMs: 8000, maxLoadTimeMs: 10000, timeoutRetry: null, errorRetry: null };
        try {
          hls = new Hls({
            debug: false, enableWorker: false, lowLatencyMode: false,
            maxBufferLength: 12, maxMaxBufferLength: 20, maxBufferSize: 8388608,
            backBufferLength: 10, liveSyncDurationCount: 2, liveMaxLatencyDurationCount: 4,
            maxLiveSyncPlaybackRate: 1, startPosition: session.resumeMs > 0 ? session.resumeMs / 1000 : -1,
            manifestLoadPolicy: { default: noRetries }, playlistLoadPolicy: { default: noRetries },
            fragLoadPolicy: { default: noRetries }, keyLoadPolicy: { default: noRetries }
          });
          session.hls = hls;
          hls.on(Hls.Events.ERROR, function (eventName, data) {
            if (!valid(session)) { return; }
            data = data || {};
            if (data.fatal || data.type === Hls.ErrorTypes.NETWORK_ERROR) {
              var code = data.response && data.response.code;
              failure(session, code === 401 || code === 403 ? 'authorization_rejected' : 'hls_playback_failed',
                'No se pudo reproducir esta fuente HLS. Comprueba el formato y la conexión antes de reintentar.');
            }
          });
          hls.on(Hls.Events.MEDIA_ATTACHED, function () {
            if (valid(session)) { hls.loadSource(source.url); }
          });
          hls.attachMedia(video);
        } catch (ignoredHlsOpen) {
          failure(session, 'hls_mse_open_failed', 'No se pudo iniciar el motor HLS en este entorno.');
        }
      }
      if (HlsClass || root.Hls) { ready(HlsClass || root.Hls); }
      else if (typeof options.loadHls === 'function') { options.loadHls(ready); }
      else { loadHls(ready); }
    }

    function openNative(session, source) {
      if (!nativePlayer || typeof nativePlayer.open !== 'function' ||
          typeof nativePlayer.prepareAsync !== 'function') {
        failure(session, 'native_api_unavailable', 'Samsung AVPlay no está disponible en este dispositivo.');
        return;
      }
      try {
        nativeOwned = true; // Also close a partially successful native open.
        nativePlayer.open(source.url);
        nativePlayer.setDisplayRect(rect.x, rect.y, rect.width, rect.height);
        if (typeof nativePlayer.setDisplayMethod === 'function') {
          nativePlayer.setDisplayMethod(aspect === 'fill' ? 'PLAYER_DISPLAY_MODE_FULL_SCREEN' : 'PLAYER_DISPLAY_MODE_LETTER_BOX');
        }
        nativePlayer.setListener({
          oncurrentplaytime: function (currentTime) { nativeProgress(session, currentTime); },
          onbufferingstart: function () { watchNativeProgress(session, false); },
          onstreamcompleted: function () {
            if (!valid(session)) { return; }
            emit(session, 'ended', { isLive: session.isLive, administrativeKillSignal: 'unknown' });
            if (valid(session)) { release(); }
          },
          onerror: function (code) { nativeError(session, code); }
        });
        nativePlayer.prepareAsync(function () {
          if (!valid(session)) { return; }
          function begin() {
            if (!valid(session)) { return; }
            session.seeking = false;
            session.playIssued = true;
            try {
              nativePlayer.play();
              if (valid(session) && !session.paused) { screenSaver(false); }
            }
            catch (ignoredPlay) { nativeError(session, ''); }
          }
          // Never invoke play while the seek operation is pending. Pass the exact
          // marker; physical decoder/keyframe rounding still requires device QA.
          try {
            if (session.resumeMs > 0) {
              session.seeking = true;
              nativePlayer.seekTo(session.resumeMs, begin, function () {
                nativeError(session, 'PLAYER_ERROR_SEEK_FAILED');
              });
            } else { begin(); }
          }
          catch (ignoredPlay) { nativeError(session, ''); }
        }, function (code) { nativeError(session, code); });
      } catch (ignoredOpen) {
        failure(session, 'native_open_failed', 'No se pudo preparar la fuente en el reproductor Samsung.');
      }
    }

    function openVideo(session, source) {
      if (!video || typeof video.addEventListener !== 'function') {
        failure(session, 'native_api_unavailable', 'El reproductor de vídeo nativo no está disponible.');
        return;
      }
      var playRequested = false;
      function start() {
        if (!valid(session) || playRequested) { return; }
        try {
          applyAspect(aspect);
          if (session.resumeMs > 0) { video.currentTime = session.resumeMs / 1000; }
          playRequested = true;
          var attempt = video.play();
          // Some TVs return undefined; modern browsers return a thenable.
          if (attempt && typeof attempt.then === 'function') {
            attempt.then(function () {}, function () {
              failure(session, 'play_rejected', 'El dispositivo no permitió iniciar la reproducción.');
            });
          }
        } catch (ignoredPlay) {
          failure(session, 'native_open_failed', 'No se pudo iniciar o reanudar el vídeo nativo.');
        }
      }
      session.handlers = {
        loadedmetadata: start,
        canplay: start,
        playing: function () { progress(session); },
        waiting: function () { buffering(session); },
        stalled: function () { buffering(session); },
        timeupdate: function () {
          if (valid(session) && session.started) {
            progress(session);
          }
        },
        ended: function () {
          if (!valid(session)) { return; }
          emit(session, 'ended', { isLive: session.isLive, administrativeKillSignal: 'unknown' });
          if (valid(session)) { release(); }
        },
        error: function () {
          var errorCode = video.error && video.error.code;
          /* Source-not-supported before playback may select the optional MSE
             adapter once. Network/decode/stall errors and administrative cuts
             never reopen or switch an already playing stream automatically. */
          if (errorCode === 4 && !session.started && !session.mseAttempted && isHls(source) && mseAvailable()) {
            openMse(session, source); return;
          }
          if (!errorCode && session.mseAttempted && !session.started) { return; }
          var safeCode = errorCode === 2 ? 'network_failed' :
            (errorCode === 3 ? 'decode_failed' : (errorCode === 4 ? 'unsupported_format' : 'playback_failed'));
          failure(session, safeCode, 'El televisor no pudo reproducir esta fuente.');
        }
      };
      var name;
      for (name in session.handlers) {
        if (Object.prototype.hasOwnProperty.call(session.handlers, name)) {
          video.addEventListener(name, session.handlers[name], false);
        }
      }
      try {
        videoOwned = true;
        video.preload = 'metadata';
        if (isHls(source) && (preferMse || video.canPlayType && !nativeHls()) && mseAvailable()) { openMse(session, source); }
        else {
          video.src = source.url;
          video.load();
        }
      } catch (ignoredSource) {
        failure(session, 'native_open_failed', 'No se pudo abrir la fuente de vídeo.');
      }
    }

    function open(source) {
      source = source || {};
      /* Lazy adapters must own an immutable primitive snapshot. Callers may
         erase their temporary credential-bearing config immediately after open. */
      source = { url: source.url, isLive: !!source.isLive, mimeType: source.mimeType,
        startPositionMs: source.startPositionMs, localDemo: source.localDemo === true };
      var id = ++generation;
      var handle = {
        id: id,
        cancel: function () { if (active && active.id === id) { release(); } }
      };
      if (disposed) { return handle; }
      var released = release();
      var session = {
        id: id, cancelled: false, openedAt: now(), started: false,
        resumeMs: source.isLive ? 0 : numeric(source.startPositionMs),
        isLive: !!source.isLive, timer: null, seekTimer: null, stallTimer: null, handlers: null,
        subtitleOff: false, seeking: false, playIssued: false, paused: false, lastPositionMs: 0, lastNativeAdvanceAt: null,
        hls: null, mseAttempted: false, engine: engine
      };
      active = session;
      if (!released) {
        failure(session, 'release_failed', 'La sesión anterior no se pudo cerrar. Sal de la aplicación antes de reintentar.');
        return handle;
      }
      var bundled = source.localDemo && /^assets\/demo\/(costa|orbita|ciudad)\.mp4$/.test(source.url);
      if (typeof source.url !== 'string' || (source.localDemo ? !bundled || platform === 'tizen' : !/^https?:\/\/[^\s]+$/i.test(source.url))) {
        failure(session, 'invalid_source', 'La fuente debe utilizar HTTP o HTTPS.');
        return handle;
      }
      emit(session, 'loading', { requestedResumeMs: session.resumeMs });
      if (!valid(session)) { return handle; }
      session.timer = schedule(function () {
        failure(session, 'open_timeout', 'La fuente no inició dentro del tiempo permitido.');
      }, timeoutMs);
      if (platform === 'tizen') { openNative(session, source); }
      else if (!bundled && platform === 'webos' && preferMse && source.isLive && typeof options.sourceResolver === 'function') {
        /* The SDK-only launcher injects this optional loopback resolver. The
           commercial TV packages contain no bridge configuration or service
           requirement, and native TVs never enter this desktop branch. */
        var settled = false, sourceRequest;
        try {
          sourceRequest = options.sourceResolver(source, function (err, resolved) {
            if (settled) { return; } settled = true;
            if (!valid(session)) {
              if (resolved && resolved.release) { try { resolved.release(); } catch (ignoredLateRelease) {} }
              return;
            }
            session.sourceRequest = null;
            if (err || !resolved || !/^http:\/\/127\.0\.0\.1(?::\d+)?\//.test(resolved.url || '')) {
              if (resolved && resolved.release) { try { resolved.release(); } catch (ignoredInvalidRelease) {} }
              failure(session, 'simulator_source_failed', 'El puente multimedia del simulador no pudo preparar la señal.'); return;
            }
            session.sourceRelease = typeof resolved.release === 'function' ? resolved.release : null;
            source.url = resolved.url; source.mimeType = 'application/vnd.apple.mpegurl'; openVideo(session, source);
          });
          if (!settled && valid(session)) { session.sourceRequest = sourceRequest; }
          else if (!valid(session) && sourceRequest && sourceRequest.cancel) { sourceRequest.cancel(); }
        } catch (ignoredResolver) { failure(session, 'simulator_source_failed', 'El puente multimedia del simulador no está disponible.'); }
      } else { openVideo(session, source); }
      return handle;
    }

    function finishNativeSeek(session, seekTimer, succeeded) {
      if (!valid(session) || session.seekTimer !== seekTimer) { return; }
      unschedule(seekTimer);
      session.seekTimer = null;
      session.seeking = false;
      if (succeeded) { session.lastPositionMs = null; }
      watchNativeProgress(session, true);
    }

    function command(name, value) {
      var session = active;
      if (!session || disposed) { return false; }
      var wasPaused = session.paused;
      try {
        if (platform === 'tizen') {
          if (name === 'seek') {
            if (session.seeking) { return false; }
            session.seeking = true;
            clearStallTimer(session);
            var seekTimer = schedule(function () {
              if (session.seekTimer === seekTimer) {
                failure(session, 'seek_timeout', 'El televisor no completó el desplazamiento del vídeo.');
              }
            }, timeoutMs);
            session.seekTimer = seekTimer;
            nativePlayer.seekTo(numeric(value), function () {
              finishNativeSeek(session, seekTimer, true);
            }, function () {
              finishNativeSeek(session, seekTimer, false);
            });
          }
          else if (session.seeking) { return false; }
          else { nativePlayer[name](); }
        } else if (name === 'seek') { video.currentTime = numeric(value) / 1000; }
        else {
          var attempt = video[name]();
          if (attempt && typeof attempt.then === 'function') {
            attempt.then(function () {}, function () {
              failure(session, 'play_rejected', 'No se pudo reanudar la reproducción.');
            });
          }
        }
        if (!valid(session)) { return false; }
        if (name === 'pause') {
          session.paused = true;
          clearStallTimer(session);
          screenSaver(true);
        } else if (name === 'play') {
          session.paused = false;
          watchNativeProgress(session, wasPaused);
          screenSaver(false);
        }
        return true;
      } catch (ignoredCommand) {
        if (name === 'seek' && valid(session)) {
          session.seeking = false;
          if (session.seekTimer !== null) { unschedule(session.seekTimer); session.seekTimer = null; }
          watchNativeProgress(session, false);
        }
        return false;
      }
    }

    function nativeTracks(kind) {
      var list = [];
      if (!active || active.seeking || !nativePlayer || typeof nativePlayer.getTotalTrackInfo !== 'function') { return list; }
      try {
        var total = nativePlayer.getTotalTrackInfo();
        var current = typeof nativePlayer.getCurrentStreamInfo === 'function' ? nativePlayer.getCurrentStreamInfo() : [];
        var i, j, info, extra, selected;
        for (i = 0; i < total.length; i += 1) {
          info = total[i];
          if (info.type !== kind) { continue; }
          extra = {};
          try { extra = typeof info.extra_info === 'string' ? JSON.parse(info.extra_info) : (info.extra_info || {}); }
          catch (ignoredExtra) {}
          selected = false;
          for (j = 0; j < current.length; j += 1) {
            if (current[j].type === kind && current[j].index === info.index) { selected = true; }
          }
          list.push({
            id: String(info.index), type: kind === 'AUDIO' ? 'audio' : 'subtitle',
            language: String(extra.language || extra.track_lang || 'und'),
            label: String(extra.language || extra.track_lang || (kind === 'AUDIO' ? 'Audio' : 'Subtítulo')),
            selected: kind === 'TEXT' && active.subtitleOff ? false : selected
          });
        }
      } catch (ignoredTracks) { return []; }
      return list;
    }

    function htmlTracks(kind) {
      var list = [];
      if (!active || !video) { return list; }
      if (active.hls) {
        var hlsTracks = kind === 'audio' ? active.hls.audioTracks : active.hls.subtitleTracks, index;
        hlsTracks = hlsTracks || [];
        for (index = 0; index < hlsTracks.length; index += 1) {
          list.push({ id: 'hls-' + kind + ':' + index, type: kind, language: String(hlsTracks[index].lang || 'und'),
            label: String(hlsTracks[index].name || hlsTracks[index].lang || (kind === 'audio' ? 'Audio' : 'Subtítulo')),
            selected: kind === 'audio' ? active.hls.audioTrack === index : active.hls.subtitleDisplay && active.hls.subtitleTrack === index });
        }
        if (list.length) { return list; }
      }
      var tracks = kind === 'audio' ? video.audioTracks : video.textTracks;
      if (!tracks || typeof tracks.length !== 'number') { return list; }
      var i, track;
      for (i = 0; i < tracks.length; i += 1) {
        track = tracks[i];
        if (kind !== 'audio' && track.kind !== 'subtitles' && track.kind !== 'captions') { continue; }
        list.push({
          id: kind + ':' + i, type: kind,
          language: String(track.language || 'und'),
          label: String(track.label || track.language || (kind === 'audio' ? 'Audio' : 'Subtítulo')),
          selected: kind === 'audio' ? !!track.enabled : track.mode === 'showing'
        });
      }
      return list;
    }

    function tracks(kind) {
      return platform === 'tizen' ? nativeTracks(kind === 'audio' ? 'AUDIO' : 'TEXT') : htmlTracks(kind);
    }

    function select(kind, id) {
      if (!active) { return { supported: false, success: false, reason: 'no_active_session' }; }
      if (active.seeking) { return { supported: false, success: false, reason: 'seek_pending' }; }
      var available = tracks(kind);
      var off = kind === 'subtitle' && (id === null || id === undefined || id === 'off');
      var found = false;
      var i;
      for (i = 0; i < available.length; i += 1) {
        if (available[i].id === String(id)) { found = true; }
      }
      if (!off && !found) { return { supported: false, success: false, reason: 'track_unavailable' }; }
      try {
        if (platform === 'tizen') {
          if (kind === 'subtitle') {
            if (typeof nativePlayer.setSilentSubtitle !== 'function') {
              return { supported: false, success: false, reason: 'subtitle_switch_unavailable' };
            }
            if (!off) { nativePlayer.setSelectTrack('TEXT', Number(id)); }
            nativePlayer.setSilentSubtitle(off);
            active.subtitleOff = off;
          } else { nativePlayer.setSelectTrack('AUDIO', Number(id)); }
        } else {
          if (active.hls && (off || String(id).indexOf('hls-' + kind + ':') === 0)) {
            if (kind === 'audio') { active.hls.audioTrack = Number(String(id).split(':')[1]); }
            else {
              active.hls.subtitleDisplay = !off;
              active.hls.subtitleTrack = off ? -1 : Number(String(id).split(':')[1]);
            }
            return { supported: true, success: true };
          }
          var nativeList = kind === 'audio' ? video.audioTracks : video.textTracks;
          if (!nativeList) { return { supported: false, success: false, reason: 'native_track_api_unavailable' }; }
          for (i = 0; i < nativeList.length; i += 1) {
            if (kind === 'audio') { nativeList[i].enabled = 'audio:' + i === String(id); }
            else if (nativeList[i].kind === 'subtitles' || nativeList[i].kind === 'captions') {
              nativeList[i].mode = !off && 'subtitle:' + i === String(id) ? 'showing' : 'disabled';
            }
          }
        }
      } catch (ignoredSelect) { return { supported: false, success: false, reason: 'native_track_switch_rejected' }; }
      return { supported: true, success: true };
    }

    return {
      open: open,
      stop: release,
      dispose: function () { release(); disposed = true; },
      play: function () { return command('play'); },
      pause: function () { return command('pause'); },
      seek: function (milliseconds) { return command('seek', milliseconds); },
      position: position,
      duration: duration,
      audioTracks: function () { return tracks('audio'); },
      subtitleTracks: function () { return tracks('subtitle'); },
      selectAudio: function (id) { return select('audio', id); },
      selectSubtitle: function (id) { return select('subtitle', id); },
      setAspect: applyAspect,
      getAspect: function () { return aspect; },
      resize: function (displayRect) {
        rect = displayRect || rect;
        if (platform !== 'tizen') { return applyAspect(aspect); }
        if (!active) { return true; }
        if (active.seeking) { return false; }
        try { nativePlayer.setDisplayRect(rect.x, rect.y, rect.width, rect.height); return true; }
        catch (ignoredRect) { return false; }
      },
      state: function () {
        return disposed ? 'disposed' : (!active ? 'idle' : (active.paused ? 'paused' : (active.started ? 'playing' : 'loading')));
      }
    };
  };
}(typeof window !== 'undefined' ? window : this));
