package com.nexo.player.video

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.media.AudioManager
import android.media.MediaCodecList
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceHolder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import tv.danmaku.ijk.media.player.IMediaPlayer
import tv.danmaku.ijk.media.player.IjkMediaPlayer
import tv.danmaku.ijk.media.player.misc.ITrackInfo
import tv.danmaku.ijk.media.player.misc.IjkMediaFormat
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class NexoVideoEngine private constructor() :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    companion object {
        val instance = NexoVideoEngine()
        private const val TAG = "NEXOVIDEO"
        private const val METHOD_CHANNEL = "com.nexo.player/video_engine/methods"
        private const val EVENT_CHANNEL = "com.nexo.player/video_engine/events"
        private const val DEFAULT_USER_AGENT = "NEXO"
        // Mismo identificador de red que el perfil IJK estable de referencia.
        // Algunos paneles Xtream cambian su entrega de TS según el user-agent.
        private const val LIVE_USER_AGENT = "NEXO"
        // Congelamiento IJK: reproduciendo sin buffering y sin avanzar la
        // posicion este tiempo => decoder trabado, se reconstruye.
        private const val IJK_FREEZE_TIMEOUT_MS = 8_000L
        // El reloj de IJK puede continuar avanzando con el audio aunque
        // MediaCodec deje clavado el ultimo cuadro. Se toma una mini muestra
        // de la Surface para vigilar el video de forma independiente.
        private const val FRAME_PROBE_WIDTH = 64
        private const val FRAME_PROBE_HEIGHT = 36
        private const val FRAME_PROBE_INTERVAL_MS = 2_000L
        private const val NATIVE_RELEASE_DRAIN_TIMEOUT_MS = 1_500L
        private const val NATIVE_RELEASE_REPORT_TIMEOUT_MS = 8_000L
        private const val LIVE_INPUT_PROGRESS_EXTENSION_MS = 3_000L
        // SurfaceView se crea de forma asincrona respecto al arbol Flutter.
        // Smarters conserva la solicitud y abre desde surfaceCreated; este
        // limite solo reporta un fallo si Android realmente no entrega render.
        private const val SURFACE_WAIT_TIMEOUT_MS = 12_000L
        // Algunos RK35xx reinician currentPosition cerca de cero despues de
        // un seek; otros televisores mantienen una linea absoluta y solo
        // muestran fugazmente el cuadro anterior. Un valor absoluto situado
        // 30 s antes del destino nunca debe confundirse con el reloj relativo.
        private const val SEEK_ABSOLUTE_TOLERANCE_MS = 10_000L
        private const val SEEK_RELATIVE_CLOCK_MAX_MS = 15_000L
        private const val TRACK_SELECT_DEBOUNCE_MS = 500L
        private const val DEFAULT_AUDIO_GAIN = 1.0f
        private const val SPANISH_AUDIO_GAIN = 1.18f

        fun registerWith(
            messenger: BinaryMessenger,
            context: Context,
            textureEntry: TextureRegistry.SurfaceTextureEntry,
        ) {
            instance.appContext = context.applicationContext
            instance.attachTexture(textureEntry)
            MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(instance)
            EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(instance)
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val releaseExecutor = Executors.newCachedThreadPool { task ->
        Thread(task, "NexoVideoRelease").apply { isDaemon = true }
    }
    private val generation = AtomicInteger(0)
    private val streamSocketGuard = StreamSocketGuard()
    private val afterReleaseActions = mutableListOf<ReleaseDrainAction>()
    private val nativeReleaseGate = NativeReleaseGate()
    private val nativeReleases = linkedMapOf<Long, NativeReleaseTask>()
    private var appContext: Context? = null
    private var events: EventChannel.EventSink? = null
    private var surface: Surface? = null
    private var platformSurface: Surface? = null
    private var platformSurfaceHolder: SurfaceHolder? = null
    private val displayOwner = DisplayOwner<SurfaceHolder>()
    private val resumeState = PlaybackResumeState()
    private var platformSurfaceTexture: SurfaceTexture? = null
    private var platformVideoLayoutListener: ((Int, Int, Int, Int, String) -> Unit)? = null
    private var platformResumeCoverListener: ((Boolean) -> Unit)? = null
    private var resumePresentationBlocked = false
    private var exactResumeSeekGate: ExactResumeSeekGate? = null
    private var exactResumeSeekPoll: Runnable? = null
    private val resumeDecoderPriming = ResumeDecoderPriming()
    private var resumeSurfaceProofInFlight = false
    private var resumeSurfaceProofSerial = 0L
    private var resumeSurfaceProofLastAtMs = 0L
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var player: IjkMediaPlayer? = null
    private var request: OpenRequest? = null
    private var pendingSurfaceOpen: PendingSurfaceOpen? = null
    private var pendingSurfaceOpenSequence = 0L
    private var requestWaitingForSurface = false
    private var requestSurfaceWaitSequence = 0L
    private var candidateCursor = 0
    private var decoderMode = "auto"
    private var liveBufferMode = "low_latency"
    private val liveLatencyPolicy = IjkLiveLatencyPolicy()
    private var liveLatencyRequestedSpeed = IjkLiveLatencyPolicy.NORMAL_SPEED
    private var liveLatencyKnownSource: Boolean? = null
    private var liveLatencyTickGeneration = -1
    private var liveCatchUpAllowedForPlayer = false
    private val playbackRateHealth = PlaybackRateHealth()
    private var normalRateRecoveryUsed = false
    private var rateHealthSkipUntilMs = 0L
    private val liveLatencyExcludedDevice by lazy {
        val identity = buildString {
            append(Build.MANUFACTURER)
            append(' ')
            append(Build.HARDWARE)
            append(' ')
            append(Build.BOARD)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                append(' ')
                append(Build.SOC_MANUFACTURER)
                append(' ')
                append(Build.SOC_MODEL)
            }
        }.lowercase(Locale.US)
        "unisoc" in identity || "spreadtrum" in identity || "ums9230" in identity ||
            runCatching {
                MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.any { info ->
                    !info.isEncoder && (info.name.startsWith("c2.unisoc.", true) ||
                        info.name.startsWith("OMX.sprd.", true))
                }
            }.getOrDefault(true)
    }
    private var forceSoftwareDecoder = false
    private val softwareCompatibility = SoftwareCompatibilityCache()
    private var actualVideoDecoder = IjkMediaPlayer.FFP_PROPV_DECODER_UNKNOWN
    private var actualVideoCodec = ""
    private var sameDecoderRetryUsed = false
    private var softwareRetryUsed = false
    // Una vez que MediaCodec ya entrego video para la solicitud actual, el
    // codec y el stream demostraron ser compatibles. Un error transitorio de
    // red horas despues no debe degradar silenciosamente a software: en TV
    // eso satura el CPU, calienta el SoC y termina produciendo tirones.
    private var hardwarePlaybackProvenForRequest = false
    private val recoveryBudget = RecoveryBudget()
    private var firstFrameRendered = false
    private var prepared = false
    private var openResultDelivered = false
    private var resizeMode = "fit"
    private var currentUrl: String? = null
    private var durationMs = 0L
    // En algunos RK35xx IJK ejecuta el seek correctamente (audio/video saltan
    // al PTS solicitado), pero currentPosition vuelve a contar desde cero.
    // Conservamos una correccion de linea de tiempo solo cuando el reloj nativo
    // no adopta el destino durante los primeros segundos posteriores al seek.
    private var seekTimelineTargetMs = -1L
    private var seekTimelineRawAtRequestMs = 0L
    private var seekTimelineOffsetMs = 0L
    private var seekTimelineDecisionUntilMs = 0L
    private var seekTimelineResetDetected = false
    private var seekTimelineObservedAbsolute = false
    private var seekRenderSerial = 0L
    private var videoWidth = 0
    private var videoHeight = 0
    private var videoSarNum = 1
    private var videoSarDen = 1
    private var surfaceBufferWidth = 1920
    private var surfaceBufferHeight = 1080
    private var lastError: String? = null
    private var operationSerial = 0L
    private var trackSelectionSerial = 0L
    private val subtitlePreference = SubtitlePreference()
    private val releasesInFlight: Int get() = nativeReleaseGate.runningCount
    private var releaseSequence = 0L
    private var openStartedAtMs = 0L
    private var preparedAtMs = 0L
    private val lastHttpStatus = AtomicInteger(0)
    // Per user request, including SW playback and intentional native reopens.
    private var killPlaybackProvenSerial = -1L
    private var killHttpGeneration = -1
    private var killEffectiveHttpUrl: String? = null
    private var killSawHlsRequest = false
    private val liveOpeningProgress = LiveOpeningProgress()
    private var hlsBufferingBurstCount = 0
    private var hlsBufferingWindowStartedAtMs = 0L
    private var recoveryPositionMs: Long? = null
    // Watchdog de congelamiento (mismo criterio conservador que el motor exo):
    // si reproduciendo (no en buffering) la posicion no avanza durante este
    // tiempo, el decoder se trabo -> reconstruir. Solo el caso freeze real; un
    // buffering normal lo cubre bufferingWatchdog.
    private var ijkStallLastPosMs = -1L
    private var ijkStallLastAtMs = 0L
    private var ijkBuffering = false
    private var ijkLastReopenAtMs = 0L
    private var frameProbeBitmap: Bitmap? = null
    private val staleVideoCounters = StaleVideoCountersMonitor()
    private var videoCountersStale = false
    private val frameProbePixels = IntArray(FRAME_PROBE_WIDTH * FRAME_PROBE_HEIGHT)
    private var frameProbeInFlight = false
    private var frameProbeSerial = 0L
    private var frameProbeLastRequestedAtMs = 0L
    private var frameProbeLastHash: Long? = null
    private var frameProbeLastChangedAtMs = 0L
    private var frameProbeLastPositionMs = -1L
    private var frameProbeLastSuccessAtMs = 0L
    private var frameProbeFailures = 0
    private var videoOutputFps = 0f
    private var videoOutputStatsObserved = false
    private val videoOutputHealth = VideoOutputHealthMonitor()
    private val videoFrameProbeGate = VideoFrameProbeGate()
    private var videoDecodeFps = 0f
    private var videoCachedDurationMs = 0L
    private var lastHealthLogAtMs = 0L
    private var bufferingStartedAtMs = 0L
    private var bufferingCount = 0
    private var bufferedTimeMs = 0L

    // Campo conservado para compatibilidad con el canal Flutter anterior.
    // Android abre siempre con el unico motor IJK.
    private var preferredEngine = "ijk"
    private var exoDelegate: ExoEngineDelegate? = null
    private var pendingMedia3Resume: PendingMedia3Resume? = null

    private fun exoActive(): Boolean = exoDelegate?.isActive() == true

    /**
     * En Unisoc, Media3 se conserva para cine/series porque permite cambiar
     * pistas de audio y subtitulos sin reconstruir la linea de tiempo.
     *
     * TV en vivo usa siempre IJK/MediaCodec. En la A30Pro, Media3/C2 congelo
     * de forma reproducible el video (audio aun activo) al cruzar una
     * discontinuidad TS alrededor del minuto 13. El mismo TS con
     * IJK/MediaCodec supero la prueba larga, abrio en ~1.1 s y mantuvo menor
     * memoria. Esta es tambien la separacion de motores usada por la
     * referencia: IJK para live y Exo/Media3 para VOD.
     */
    private fun shouldPreferMedia3Hardware(isLive: Boolean): Boolean {
        if (isLive) return false
        if (decoderMode == "software") {
            return false
        }
        // "Hardware" explicito conserva la ruta IJK/MediaCodec tradicional,
        // igual que la opcion HW de la referencia. En VOD, Auto puede usar
        // Media3; esta salida respeta la eleccion manual del usuario.
        if (decoderMode == "hardware") {
            return false
        }
        val buildIdentity = buildString {
            append(Build.MANUFACTURER)
            append(' ')
            append(Build.BRAND)
            append(' ')
            append(Build.HARDWARE)
            append(' ')
            append(Build.BOARD)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                append(' ')
                append(Build.SOC_MANUFACTURER)
                append(' ')
                append(Build.SOC_MODEL)
            }
        }.lowercase(Locale.US)
        if ("unisoc" in buildIdentity || "spreadtrum" in buildIdentity) {
            return true
        }
        return runCatching {
            MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.any { info ->
                !info.isEncoder &&
                    (info.name.startsWith("c2.unisoc.", ignoreCase = true) ||
                        info.name.startsWith("OMX.sprd.", ignoreCase = true))
            }
        }.getOrDefault(false)
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun ensureExoDelegate(): ExoEngineDelegate? {
        val context = appContext ?: return null
        val existing = exoDelegate
        if (existing != null) return existing
        val created = ExoEngineDelegate(context) { event, values ->
            if (event == "video_size") {
                val width = (values["width"] as? Number)?.toInt() ?: 0
                val height = (values["height"] as? Number)?.toInt() ?: 0
                val displayWidth =
                    (values["displayWidth"] as? Number)?.toInt()?.takeIf { it > 0 }
                        ?: width
                if (width > 0 && height > 0) {
                    videoWidth = width
                    videoHeight = height
                    // Media3 ya aplica pixelWidthHeightRatio. Representarlo
                    // como SAR displayWidth:width permite que la SurfaceView
                    // nativa conserve 4:3/16:9 sin estirar en tablets 16:10.
                    videoSarNum = displayWidth.coerceAtLeast(1)
                    videoSarDen = width.coerceAtLeast(1)
                    notifyPlatformVideoLayout()
                }
            }
            emitMap(event, values)
        }
        exoDelegate = created
        return created
    }

    private val firstFrameWatchdog: Runnable = object : Runnable {
        override fun run() {
            if (!firstFrameRendered && player != null) {
                val inputBytes = runCatching { player?.trafficStatisticByteCount ?: -1L }.getOrDefault(-1L)
                if (request?.isLive == true && liveOpeningProgress.shouldExtend(prepared, inputBytes)) {
                    emit("diagnostic", "kind" to "live_open_input_progress", "receivedBytes" to inputBytes)
                    main.postDelayed(this, LIVE_INPUT_PROGRESS_EXTENSION_MS)
                } else {
                    recover("first_frame_timeout")
                }
            }
        }
    }
    private val bufferingWatchdog = Runnable {
        if (player != null) recover("buffering_timeout")
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "textureId" -> result.success(textureEntry?.id() ?: -1L)
            "setPreferredEngine" -> {
                preferredEngine = "ijk"
                SafePlaybackLog.i(TAG, "preferredEngine=$preferredEngine")
                result.success(true)
            }
            "getLogDir" -> {
                // Carpeta Android/media/<pkg>: la crea el sistema con los
                // permisos correctos y es visible para adb y exploradores
                // (Android/data esta oculto desde Android 11). Aqui vive el
                // registro persistente de diagnostico (nexo_log.txt).
                val dir = runCatching {
                    @Suppress("DEPRECATION")
                    appContext?.externalMediaDirs?.firstOrNull()?.also { it.mkdirs() }?.absolutePath
                }.getOrNull()
                result.success(dir)
            }
            "open" -> {
                openWhenSurfaceReady(call, result)
            }
            "stop" -> {
                retryFailedNativeReleases()
                cancelPendingSurfaceOpen("Sesion anterior cerrada")
                streamSocketGuard.capture("explicit_stop")
                streamSocketGuard.shutdownTracked()
                val exoReleased = exoDelegate?.release() != false
                operationSerial++
                stopInternal(clearRequest = true)
                if (!exoReleased) {
                    result.error("native_release_failed", releaseFailureMessage("native_release_failed"), null)
                    return
                }
                runAfterReleaseDrain(onFailure = { code ->
                    result.error(code, releaseFailureMessage(code), null)
                }) {
                    result.success(true)
                }
            }
            "play" -> {
                if (exoActive()) {
                    exoDelegate?.play()
                } else {
                    val reopenAt = resumeState.resume(SystemClock.elapsedRealtime())
                    if (pendingMedia3Resume != null) {
                        startPendingMedia3Resume()
                    } else if (reopenAt != null && request != null) {
                        hardReopenCurrent("resume_invalidated", reopenAt)
                    } else if (prepared && player != null) {
                        restoreNormalPlaybackRate(player!!)
                        liveLatencyPolicy.onPlayerRecreated()
                        playbackRateHealth.reset()
                        rateHealthSkipUntilMs = SystemClock.uptimeMillis() + 3000L
                        runCatching { player!!.start() }
                            .onSuccess {
                                resetVideoFrameProbe()
                                ijkStallLastAtMs = 0L
                                if (!firstFrameRendered) {
                                    scheduleFirstFrameWatchdog(request?.isLive == true)
                                }
                                // pause removes this timer. Re-arm it if the read
                                // was already starved, otherwise it can spin forever.
                                if (ijkBuffering) scheduleBufferingWatchdog(request?.isLive == true)
                                emit("playing_state", "value" to true)
                            }
                            .onFailure { hardReopenCurrent("resume_start_failed") }
                    }
                }
                result.success(true)
            }
            "pause" -> {
                if (exoActive()) {
                    exoDelegate?.pause()
                } else {
                    resumeState.pause(SystemClock.elapsedRealtime(), safePosition())
                    playbackRateHealth.reset()
                    exactResumeSeekGate?.let { gate ->
                        resumeState.invalidate(gate.targetMs)
                        gate.suspend()
                        exactResumeSeekPoll?.let(main::removeCallbacks)
                    }
                    runCatching { player?.pause() }
                    main.removeCallbacks(firstFrameWatchdog)
                    main.removeCallbacks(bufferingWatchdog)
                    resetVideoFrameProbe()
                    ijkStallLastAtMs = 0L
                    emit("playing_state", "value" to false)
                }
                result.success(true)
            }
            "seek" -> {
                val position =
                    (call.argument<Number>("position") ?: 0).toLong().coerceAtLeast(0L)
                if (exoActive()) {
                    exoDelegate?.seekTo(position)
                } else if (pendingMedia3Resume != null) {
                    pendingMedia3Resume = pendingMedia3Resume?.copy(targetMs = position)
                    recoveryPositionMs = position
                    emit("position", "position" to position, "duration" to safeDuration())
                } else {
                    // An explicit user seek supersedes an implicit resume. Do
                    // not keep verifying the old bookmark or leave it muted.
                    if (exactResumeSeekGate != null) {
                        resumeDecoderPriming.cancelPending()
                        clearExactResumeSeek()
                        player?.let { active ->
                            val audioIndex = runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) }.getOrDefault(-1)
                            applyAudioGain(active, audioIndex)
                        }
                    }
                    resumeState.seek(position)
                    playbackRateHealth.reset()
                    rateHealthSkipUntilMs = SystemClock.uptimeMillis() + 3000L
                    if (!prepared) {
                        // Continue Watching shows its saved timeline before
                        // preparation finishes. Do not seek an unprepared IJK:
                        // retain the latest user target for onPrepared instead.
                        if (request != null) recoveryPositionMs = position
                        emit("position", "position" to position, "duration" to safeDuration())
                        SafePlaybackLog.i(TAG, "seek queued until prepared target=${position}ms")
                        result.success(true)
                        return
                    }
                    resetVideoFrameProbe()
                    ijkStallLastAtMs = 0L
                    val rawPosition = rawIjkPosition()
                    prepareSeekTimeline(position, rawPosition)
                    val seekSerial = ++seekRenderSerial
                    emit("buffering", "buffering" to true)
                    SafePlaybackLog.i(
                        TAG,
                        "seek request target=${position}ms raw=${rawPosition}ms " +
                            "offset=${seekTimelineOffsetMs}ms serial=$seekSerial",
                    )
                    runCatching { player?.seekTo(position) }
                        .onFailure {
                            seekRenderSerial++
                            emit("buffering", "buffering" to false)
                        }
                    // Algunos builds no emiten VIDEO_SEEK_RENDERING_START. El
                    // velo de carga nunca debe quedarse bloqueado por ello.
                    main.postDelayed(
                        {
                            if (seekSerial == seekRenderSerial) {
                                seekRenderSerial++
                                emit("buffering", "buffering" to false)
                            }
                        },
                        3_000L,
                    )
                }
                result.success(true)
            }
            "position" -> result.success(
                if (exoActive()) exoDelegate?.position() ?: 0L else safePosition(),
            )
            "duration" -> result.success(
                if (exoActive()) exoDelegate?.duration() ?: 0L else safeDuration(),
            )
            "getAudioTracks" -> result.success(
                if (exoActive()) {
                    exoDelegate?.audioTracks() ?: emptyList<Map<String, Any?>>()
                } else {
                    trackMaps(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO)
                },
            )
            "getSubtitleTracks" -> result.success(
                if (exoActive()) {
                    exoDelegate?.subtitleTracks() ?: emptyList<Map<String, Any?>>()
                } else {
                    subtitleTrackMaps()
                },
            )
            "selectAudioTrack" -> {
                runCatching {
                    if (exoActive()) {
                        exoDelegate?.selectTrack(
                            androidx.media3.common.C.TRACK_TYPE_AUDIO,
                            call.argument<String>("trackId"),
                        )
                    } else {
                        selectAudioTrack(call.argument<String>("trackId"))
                    }
                }.fold(
                    onSuccess = { result.success(true) },
                    onFailure = { result.error("audio_selection", "No se pudo seleccionar el audio", null) },
                )
            }
            "selectSubtitleTrack" -> {
                runCatching {
                    if (exoActive()) {
                        exoDelegate?.selectTrack(
                            androidx.media3.common.C.TRACK_TYPE_TEXT,
                            call.argument<String>("trackId"),
                        )
                    } else {
                        selectSubtitleTrack(call.argument<String>("trackId"))
                    }
                }.fold(
                    onSuccess = { result.success(true) },
                    onFailure = { result.error("subtitle_selection", "No se pudo seleccionar el subtítulo", null) },
                )
            }
            "setResizeMode" -> {
                resizeMode = normalizeResizeMode(call.argument<String>("mode"))
                notifyPlatformVideoLayout()
                emit("resize_mode", "mode" to resizeMode)
                result.success(true)
            }
            "getResizeMode" -> result.success(resizeMode)
            "getPlaybackAnalytics" -> result.success(diagnostics())
            "getPersistentDecoderState" -> result.success(
                mapOf(
                    "forceSoftwareDecoder" to forceSoftwareDecoder,
                    "decoderMode" to decoderMode,
                    "engine" to "NEXOVIDEO",
                ),
            )
            "getDecoderMode" -> result.success(decoderMode)
            "setDecoderMode" -> {
                decoderMode = normalizeDecoderMode(call.argument<String>("mode"))
                // MediaCodec/FFmpeg se selecciona al construir IJK. No falsear
                // el estado de un player activo; la preferencia nueva se usa
                // en el siguiente open, tras liberar la sesión actual.
                if (player == null && request == null) {
                    forceSoftwareDecoder = decoderMode == "software"
                }
                result.success(true)
            }
            "getLiveBufferMode" -> result.success(liveBufferMode)
            "setLiveBufferMode" -> {
                liveBufferMode = normalizeLiveBufferMode(call.argument<String>("mode"))
                result.success(true)
            }
            "setForceSoftwareDecoder" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                decoderMode = if (enabled) "software" else "auto"
                forceSoftwareDecoder = enabled
                result.success(true)
            }
            "setPerformanceMode" -> result.success(true)
            "clearPersistentDecoderBlacklists" -> {
                decoderMode = "auto"
                forceSoftwareDecoder = false
                result.success(true)
            }
            "dumpDiagnosticsLog" -> {
                SafePlaybackLog.i(TAG, "diagnostics=${diagnostics()}")
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Respaldo nativo del cierre por ciclo de vida. Flutter tambien detiene el
     * player al recibir paused/hidden, pero algunos firmwares de TV no entregan
     * esos estados a tiempo. onStop de la Activity llama siempre a este metodo
     * para que una app enviada al fondo no conserve una sesion XUI.
     */
    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    fun onAppBackgrounded() {
        val closeAction = Runnable {
            SafePlaybackLog.i(TAG, "app backgrounded: force closing active stream")
            streamSocketGuard.capture("activity_on_stop")
            streamSocketGuard.shutdownTracked()
            exoDelegate?.release()
            operationSerial++
            stopInternal(clearRequest = true)
        }
        // Activity.onStop se ejecuta en el hilo principal. Cerrar en ese mismo
        // instante conserva valida la Surface hasta que Flutter desmonte la
        // PlatformView; postergarlo un ciclo producia en Unisoc
        // "rendering to obsolete surface" durante el release.
        if (Looper.myLooper() == Looper.getMainLooper()) {
            closeAction.run()
        } else {
            main.post(closeAction)
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    private fun attachTexture(entry: TextureRegistry.SurfaceTextureEntry) {
        stopInternal(clearRequest = true)
        if (platformSurface == null) {
            runCatching { surface?.release() }
                .onFailure { SafePlaybackLog.w(TAG, "old render surface release failed", it) }
        }
        platformSurface = null
        platformSurfaceHolder = null
        // El singleton puede sobrevivir a MainActivity. Si Android destruyo el
        // FlutterEngine anterior, su TextureEntry conserva un FlutterJNI ya
        // desconectado y release() lanza RuntimeException al volver a abrir la
        // app. La nueva entrada reemplaza siempre a la vieja; una liberacion
        // tardia no debe tumbar el proceso.
        runCatching { textureEntry?.release() }
            .onFailure { SafePlaybackLog.w(TAG, "stale Flutter texture ignored", it) }
        textureEntry = entry
        platformSurfaceTexture = null
        entry.surfaceTexture().setDefaultBufferSize(
            surfaceBufferWidth,
            surfaceBufferHeight,
        )
        surface = Surface(entry.surfaceTexture())
    }

    fun attachPlatformSurface(surfaceTexture: SurfaceTexture, width: Int, height: Int) {
        main.post {
            if (platformSurfaceTexture === surfaceTexture) return@post
            // Surface objects created from a SurfaceTexture belong to this engine.
            // A Surface supplied by SurfaceView belongs to its holder and must not
            // be released here when Android swaps platform-view implementations.
            if (platformSurface == null) {
                surface?.release()
            }
            platformSurface = null
            platformSurfaceHolder = null
            platformSurfaceTexture = surfaceTexture
            if (width > 0 && height > 0) {
                surfaceTexture.setDefaultBufferSize(width, height)
                surfaceBufferWidth = width
                surfaceBufferHeight = height
            }
            surface = Surface(surfaceTexture)
            runCatching { player?.setSurface(surface) }
            SafePlaybackLog.i(TAG, "platform surface attached ${width}x$height")
            onRenderSurfaceReady()
        }
    }

    fun attachPlatformSurface(renderSurface: Surface, width: Int, height: Int) {
        main.post {
            if (platformSurface === renderSurface) {
                if (width > 0 && height > 0) {
                    surfaceBufferWidth = width
                    surfaceBufferHeight = height
                }
                return@post
            }
            // Release only the fallback/Texture surface owned by this engine.
            // Never release a SurfaceView holder surface supplied by Android.
            if (platformSurface == null) surface?.release()
            platformSurfaceTexture = null
            platformSurfaceHolder = null
            platformSurface = renderSurface
            surface = renderSurface
            if (width > 0 && height > 0) {
                surfaceBufferWidth = width
                surfaceBufferHeight = height
            }
            runCatching { player?.setSurface(surface) }
            exoDelegate?.setSurface(surface)
            SafePlaybackLog.i(TAG, "platform surfaceview attached ${width}x$height")
            onRenderSurfaceReady()
        }
    }

    fun claimPlatformDisplay(holder: SurfaceHolder) {
        main.post { displayOwner.claim(holder) }
    }

    fun releasePlatformDisplay(holder: SurfaceHolder) {
        detachPlatformDisplay(holder)
        main.post { displayOwner.release(holder) }
    }

    fun attachPlatformDisplay(holder: SurfaceHolder, width: Int, height: Int, created: Boolean = false) {
        main.post {
            if (!displayOwner.owns(holder)) return@post
            val renderSurface = holder.surface
            if (!renderSurface.isValid) {
                SafePlaybackLog.w(TAG, "platform display ignorado: Surface invalida")
                return@post
            }
            val displayChanged = created || platformSurfaceHolder !== holder ||
                platformSurface !== renderSurface
            if (displayChanged && prepared && player != null) {
                resumeState.invalidate(safePosition())
            }
            if (platformSurfaceHolder !== holder) {
                // El Surface del holder pertenece a Android. Solo se libera la
                // Surface de Texture creada por este motor.
                if (platformSurface == null) surface?.release()
                platformSurfaceTexture = null
                platformSurfaceHolder = holder
                platformSurface = renderSurface
                surface = renderSurface
            }
            if (width > 0 && height > 0) {
                surfaceBufferWidth = width
                surfaceBufferHeight = height
            }
            // MGO conecta IJK con setDisplay(holder). El holder conserva la
            // sincronizacion del buffer y de su ciclo de vida en Android TV,
            // Unisoc y MediaTek.
            // A size-only layout callback does not create a new Surface.
            // Rebinding it while MediaCodec is rendering can trigger an
            // unnecessary reconfiguration at each resolution/content change.
            if (displayChanged) {
                platformSurface = renderSurface
                surface = renderSurface
                // A running MediaCodec may continue consuming frames into its
                // obsolete native window after setDisplay. Recreate it instead.
                if (resumeState.reopenPositionMs == null) {
                    runCatching { player?.setDisplay(holder) }
                        .onFailure { SafePlaybackLog.w(TAG, "setDisplay(holder) fallo", it) }
                }
                exoDelegate?.setSurface(renderSurface)
            }
            SafePlaybackLog.i(TAG, "platform display attached ${width}x$height")
            val resumeAt = resumeState.reopenPositionMs
            if (resumeAt != null && resumeState.playWhenReady && player != null) {
                hardReopenCurrent("surface_recreated", resumeAt)
            }
            onRenderSurfaceReady()
        }
    }

    private fun hasValidRenderSurface(): Boolean {
        val holderSurface = platformSurfaceHolder?.surface
        if (holderSurface?.isValid == true &&
            platformSurfaceHolder?.let(displayOwner::owns) == true) {
            val frame = platformSurfaceHolder?.surfaceFrame
            return VideoSurfaceReadiness.ready(true, frame?.width() ?: 0, frame?.height() ?: 0)
        }
        if (platformSurfaceHolder != null) return false
        // La SurfaceTexture registrada al iniciar Flutter es un respaldo
        // historico y no se muestra en la UI actual. Abrir contra ella antes
        // de que nazca el SurfaceView reproduce audio sin imagen y luego obliga
        // a reconstruir MediaCodec. Solo cuenta un render de plataforma real.
        if (platformSurface?.isValid == true) return true
        return platformSurfaceTexture != null && surface?.isValid == true
    }

    /**
     * Conserva exactamente una apertura hasta que SurfaceView confirme su
     * SurfaceHolder. Asi no se prepara MediaCodec contra null ni se muestra al
     * usuario un falso error de red al regresar rapidamente al reproductor.
     */
    private fun openWhenSurfaceReady(call: MethodCall, result: MethodChannel.Result) {
        retryFailedNativeReleases()
        nativeReleaseGate.blockedReason?.let { code ->
            result.success(openResult(false, null, code, releaseFailureMessage(code)))
            reportReleaseFailure(code)
            return
        }
        if (hasValidRenderSurface()) {
            dispatchOpen(call, result)
            return
        }

        cancelPendingSurfaceOpen("Apertura reemplazada")
        val sequence = ++pendingSurfaceOpenSequence
        pendingSurfaceOpen = PendingSurfaceOpen(call, result, sequence)
        emit("loading", "buffering" to true)
        SafePlaybackLog.i(TAG, "open queued until surfaceCreated sequence=$sequence")
        main.postDelayed(
            {
                val pending = pendingSurfaceOpen
                if (pending == null || pending.sequence != sequence) return@postDelayed
                pendingSurfaceOpen = null
                pending.result.success(
                    openResult(false, null, "surface_missing", "No hay superficie de video"),
                )
                emit("loading", "buffering" to false)
                SafePlaybackLog.w(TAG, "surface wait timeout sequence=$sequence")
            },
            SURFACE_WAIT_TIMEOUT_MS,
        )
    }

    private fun dispatchOpen(call: MethodCall, result: MethodChannel.Result) {
        // IJK/MediaCodec mantiene el directo. Una reanudación remota en TV
        // puede intentar primero el seek exacto de Media3.
        val isLive = call.argument<Boolean>("isLive") == true
        val targetMs = (call.argument<Number>("startPositionMs") ?: 0L).toLong()
        val exactResumeFirst = !isLive && targetMs > 1_000L && decoderMode == "auto" &&
            ExactResumeSeek.preferMedia3(
                television = isAndroidTelevision(),
                live = isLive,
                decoderMode = decoderMode,
                contentType = call.argument<String>("contentType") ?: "vod",
                targetMs = targetMs,
                url = orderedPlaybackUrls(call).firstOrNull().orEmpty(),
            )
        if (exactResumeFirst) {
            SafePlaybackLog.i(TAG, "engine route=media3_exact_resume targetMs=$targetMs")
            openWithExo(call, result, exactResumeFirst = true)
        } else if (shouldPreferMedia3Hardware(isLive)) {
            SafePlaybackLog.i(
                TAG,
                "engine route=media3_hardware reason=unisoc_codec decoderMode=$decoderMode",
            )
            openWithExo(call, result)
        } else {
            if (exoDelegate?.release() == false) {
                result.success(openResult(false, null, "native_release_failed", releaseFailureMessage("native_release_failed")))
                return
            }
            open(call, result)
        }
    }

    private fun isAndroidTelevision(): Boolean {
        val context = appContext ?: return false
        val uiMode = context.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
        return uiMode == Configuration.UI_MODE_TYPE_TELEVISION ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
    }

    private fun cancelPendingSurfaceOpen(message: String) {
        val pending = pendingSurfaceOpen ?: return
        pendingSurfaceOpen = null
        pendingSurfaceOpenSequence++
        pending.result.success(openResult(false, null, "cancelled", message))
    }

    private fun onRenderSurfaceReady() {
        if (!hasValidRenderSurface()) return

        val pending = pendingSurfaceOpen
        if (pending != null) {
            pendingSurfaceOpen = null
            pendingSurfaceOpenSequence++
            SafePlaybackLog.i(TAG, "surface ready; dispatching queued open sequence=${pending.sequence}")
            dispatchOpen(pending.call, pending.result)
            return
        }

        if (pendingMedia3Resume != null) {
            startPendingMedia3Resume()
            return
        }

        if (requestWaitingForSurface && request != null && player == null) {
            requestWaitingForSurface = false
            requestSurfaceWaitSequence++
            SafePlaybackLog.i(TAG, "surface ready; resuming queued IJK candidate")
            openCandidate()
        }
    }

    fun attachPlatformVideoLayoutListener(
        listener: (Int, Int, Int, Int, String) -> Unit,
    ) {
        main.post {
            platformVideoLayoutListener = listener
            notifyPlatformVideoLayout()
        }
    }

    fun detachPlatformVideoLayoutListener(
        listener: (Int, Int, Int, Int, String) -> Unit,
    ) {
        main.post {
            if (platformVideoLayoutListener === listener) {
                platformVideoLayoutListener = null
            }
        }
    }

    fun attachPlatformResumeCoverListener(listener: (Boolean) -> Unit) {
        main.post {
            platformResumeCoverListener = listener
            listener(resumePresentationBlocked)
        }
    }

    fun detachPlatformResumeCoverListener(listener: (Boolean) -> Unit) {
        main.post {
            if (platformResumeCoverListener === listener) platformResumeCoverListener = null
        }
    }

    private fun setResumePresentationBlocked(blocked: Boolean) {
        resumePresentationBlocked = blocked
        platformResumeCoverListener?.invoke(blocked)
    }

    fun detachPlatformSurface(surfaceTexture: SurfaceTexture) {
        main.post {
            if (platformSurfaceTexture !== surfaceTexture) return@post
            runCatching { player?.setSurface(null) }
            surface?.release()
            surface = null
            platformSurfaceTexture = null
            SafePlaybackLog.i(TAG, "platform surface detached")
        }
    }

    fun detachPlatformSurface(renderSurface: Surface) {
        main.post {
            if (platformSurface !== renderSurface) return@post
            runCatching { player?.setDisplay(null) }
            runCatching { player?.setSurface(null) }
            exoDelegate?.setSurface(null)
            platformSurfaceHolder = null
            platformSurface = null
            surface = null
            SafePlaybackLog.i(TAG, "platform surfaceview detached")
        }
    }

    fun detachPlatformDisplay(holder: SurfaceHolder) {
        main.post {
            if (platformSurfaceHolder !== holder) return@post
            if (player != null) {
                resumeState.invalidate(safePosition())
                runCatching { player?.pause() }
                exactResumeSeekGate?.suspend()
                exactResumeSeekPoll?.let(main::removeCallbacks)
                resumeSurfaceProofSerial++
                resumeSurfaceProofInFlight = false
                resumeDecoderPriming.detach()
                playbackRateHealth.reset()
                main.removeCallbacks(firstFrameWatchdog)
                main.removeCallbacks(bufferingWatchdog)
            }
            runCatching { player?.setDisplay(null) }
            runCatching { player?.setSurface(null) }
            exoDelegate?.setSurface(null)
            platformSurfaceHolder = null
            platformSurface = null
            surface = null
            SafePlaybackLog.i(TAG, "platform display detached")
        }
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun openWithExo(
        call: MethodCall,
        result: MethodChannel.Result,
        exactResumeFirst: Boolean = false,
    ) {
        val ordered = orderedPlaybackUrls(call)
        if (ordered.isEmpty()) {
            result.success(openResult(false, null, "empty_url", "No hay URL valida"))
            return
        }
        val headers = call.argument<Map<String, String>>("headers").orEmpty()
        val live = call.argument<Boolean>("isLive") == true
        val startPositionMs = if (live) 0L else
            (call.argument<Number>("startPositionMs") ?: 0L).toLong().coerceAtLeast(0L)
        val delegate = ensureExoDelegate()
        if (delegate == null) {
            result.success(openResult(false, null, "no_context", "Engine sin contexto"))
            return
        }
        // Cerrar el socket de la fuente anterior antes de abrir la nueva. El
        // shutdown despierta tanto lectores IJK como Media3 sin esperar a que
        // XUI agote su timeout de 10-20 s.
        streamSocketGuard.capture("exo_replace")
        streamSocketGuard.shutdownTracked()
        // Apagar cualquier sesion IJK anterior antes de abrir con Exo.
        operationSerial++
        val openSerial = operationSerial
        stopInternal(clearRequest = true)
        if (exactResumeFirst) setResumePresentationBlocked(true)
        delegate.setSurface(surface)
        emit("loading", "buffering" to true)
        // Igual que el motor IJK: recorrer TODOS los candidatos (.ts, .m3u8,
        // URL original...) nativamente antes de reportar fallo.
        val userAgent = if (live) LIVE_USER_AGENT else DEFAULT_USER_AGENT
        // El MethodChannel debe responderse EXACTAMENTE una vez (responder dos
        // veces crashea; no responder deja a Dart colgado para siempre).
        var replied = false
        fun reply(map: Map<String, Any?>) {
            if (replied) return
            replied = true
            if (exactResumeFirst && openSerial == operationSerial) setResumePresentationBlocked(false)
            result.success(map)
        }
        fun replyCancelled() = reply(
            mapOf(
                "success" to false,
                "openedUrl" to null,
                "engine" to "exo",
                "reasonCode" to "cancelled",
                "reasonMessage" to "Apertura reemplazada",
                "fallbackRecommended" to false,
                "diagnostics" to mapOf("engine" to "exo"),
            ),
        )
        fun fallbackToIjkHardware(reason: String?) {
            if (replied) return
            // Failure of Media3 (including network errors) does not prove that
            // IJK/MediaCodec cannot render, and must not disable HW device-wide.
            SafePlaybackLog.w(TAG, "Media3 -> IJK hardware-first reason=$reason")
            streamSocketGuard.capture("exo_fallback")
            streamSocketGuard.shutdownTracked()
            // Capture the latest user seek (including zero) before closing Media3.
            val intent = if (exactResumeFirst) delegate.exactOpeningIntent() else null
            replied = true
            if (exoDelegate?.release() == false) {
                if (exactResumeFirst) setResumePresentationBlocked(false)
                result.success(openResult(false, null, "native_release_failed", releaseFailureMessage("native_release_failed")))
                return
            }
            open(call, result, allowMedia3ResumeFallback = false, resumeIntent = intent)
        }
        fun tryCandidate(index: Int, lastReason: String?) {
            // Zapping rapido: si otra apertura ya reemplazo a esta, NO tocar el
            // player (se pisaria el canal nuevo); responder cancelled y salir.
            if (openSerial != operationSerial) {
                replyCancelled()
                return
            }
            if (index >= ordered.size || (exactResumeFirst && index > 0)) {
                // Media3 no logro abrir NINGUN candidato de este stream. Se cae
                // a IJK para ESTE stream, unicamente en la apertura (jamas a
                // mitad de reproduccion). Si Media3 hubiera abierto cualquiera,
                // IJK no se ejecuta.
                SafePlaybackLog.w(
                    TAG,
                    "Media3 open exhausted reason=$lastReason exactResume=$exactResumeFirst; fallback to IJK",
                )
                fallbackToIjkHardware(lastReason)
                return
            }
            val candidate = ordered[index]
            currentUrl = candidate
            SafePlaybackLog.i(TAG, "exo candidate ${index + 1}/${ordered.size}: $candidate")
            // Media3 owns its DataSources. Port/IP/FD deltas cannot identify
            // playback sockets without risking API or artwork connections.
            streamSocketGuard.clear()
            val onResult: (Boolean, String?) -> Unit = { ok, reason ->
                if (openSerial != operationSerial) {
                    // Este resultado pertenece a una apertura ya reemplazada.
                    replyCancelled()
                } else if (ok) {
                    streamSocketGuard.capture("exo_first_frame")
                    reply(
                        mapOf(
                            "success" to true,
                            "openedUrl" to candidate,
                            "engine" to "NEXOVIDEO",
                            "reasonCode" to null,
                            "reasonMessage" to null,
                            "fallbackRecommended" to false,
                            "diagnostics" to mapOf(
                                "engine" to "NEXOVIDEO",
                                "decoder" to "mediacodec_media3",
                            ),
                        ),
                    )
                } else if (reason == "cancelled" || reason == "superseded") {
                    // Un stop del usuario o una apertura nueva anulo esta: no
                    // iterar candidatos (reabriria el canal que se dejo atras).
                    replyCancelled()
                } else if (reason == "http_401" || reason == "http_403" || reason == "http_410" ||
                    reason == "native_release_failed" || reason == "native_release_pending") {
                    val message = when (reason) {
                        "http_401", "http_403" -> "El servidor rechazó la reproducción."
                        "http_410" -> "El servidor cerró la señal."
                        else -> releaseFailureMessage(reason)
                    }
                    reply(openResult(false, null, reason, message))
                } else {
                    tryCandidate(index + 1, reason)
                }
            }
            runCatching {
                delegate.open(
                    url = candidate,
                    headers = headers,
                    userAgent = userAgent,
                    live = live,
                    startPositionMs = startPositionMs,
                    exactResumeTimeoutMs = ExactResumeSeek.MEDIA3_FIRST_OPEN_TIMEOUT_MS.takeIf { exactResumeFirst },
                    initialPlayWhenReady = !exactResumeFirst || resumeState.playWhenReady,
                    onResult = onResult,
                )
            }.onFailure { error ->
                SafePlaybackLog.w(TAG, "Media3 candidate could not start", error)
                // The delegate may already own a partial open. Let the same
                // release path drain it before entering IJK.
                if (openSerial == operationSerial) fallbackToIjkHardware("open_exception")
                else replyCancelled()
            }
            main.postDelayed(
                {
                    if (openSerial == operationSerial && !replied) {
                        streamSocketGuard.capture("exo_open_250ms")
                    }
                },
                250L,
            )
        }
        runAfterReleaseDrain(onFailure = { code ->
            reply(openResult(false, null, code, releaseFailureMessage(code)))
            reportReleaseFailure(code)
        }) {
            if (openSerial == operationSerial) {
                tryCandidate(0, null)
            } else {
                replyCancelled()
            }
        }
    }

    private fun open(
        call: MethodCall,
        result: MethodChannel.Result,
        allowMedia3ResumeFallback: Boolean = true,
        resumeIntent: Media3OpeningIntent? = null,
    ) {
        val orderedUrls = orderedPlaybackUrls(call)
        if (orderedUrls.isEmpty()) {
            result.success(openResult(false, null, "empty_url", "No hay URL valida"))
            return
        }
        val next = OpenRequest(
            urls = orderedUrls,
            headers = call.argument<Map<String, String>>("headers").orEmpty(),
            isLive = call.argument<Boolean>("isLive") == true,
            contentType = call.argument<String>("contentType") ?: "vod",
            startPositionMs = if (call.argument<Boolean>("isLive") == true) {
                0L
            } else {
                resumeIntent?.positionMs ?: (call.argument<Number>("startPositionMs") ?: 0L)
                    .toLong()
                    .coerceAtLeast(0L)
            },
            allowLiveCatchUp = call.argument<Boolean>("allowLiveCatchUp") == true,
            allowMedia3ResumeFallback = allowMedia3ResumeFallback,
            result = result,
        )
        startRequest(next, resumeIntent?.playWhenReady ?: true)
    }

    private fun orderedPlaybackUrls(call: MethodCall): List<String> {
        val urls = call.argument<List<String>>("urls").orEmpty()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        if (urls.isEmpty()) return urls
        val preferred = (call.argument<Number>("preferredIndex") ?: 0)
            .toInt()
            .coerceIn(0, urls.lastIndex)
        return urls.drop(preferred) + urls.take(preferred)
    }

    private fun startRequest(next: OpenRequest, initialPlayWhenReady: Boolean = true) {
        val serial = ++operationSerial
        SafePlaybackLog.i(TAG, "open request serial=$serial live=${next.isLive}")
        stopInternal(clearRequest = false)
        runAfterReleaseDrain(onFailure = { code ->
            if (!next.resultCompleted) {
                next.resultCompleted = true
                next.result.success(openResult(false, null, code, releaseFailureMessage(code)))
            }
            reportReleaseFailure(code)
        }) {
            if (serial != operationSerial) {
                if (!next.resultCompleted) {
                    next.resultCompleted = true
                    next.result.success(
                        openResult(false, null, "cancelled", "Apertura reemplazada"),
                    )
                }
                return@runAfterReleaseDrain
            }
            request = next
            liveLatencyPolicy.reset(SystemClock.uptimeMillis())
            normalRateRecoveryUsed = false
            resumeDecoderPriming.reset()
            playbackRateHealth.reset()
            streamSocketGuard.resetPeak()
            lastError = null
            resumeState.reset()
            subtitlePreference.reset()
            candidateCursor = 0
            forceSoftwareDecoder = prefersSoftwareDecoder(next)
            sameDecoderRetryUsed = false
            softwareRetryUsed = false
            hardwarePlaybackProvenForRequest = false
            recoveryBudget.reset()
            // useCompatUserAgent NO se reinicia aqui a proposito: si un canal
            // anterior de esta misma sesion ya demostro que el panel necesita
            // el user-agent de compatibilidad, se mantiene para el resto de
            // canales y se evita repetir un intento fallido en cada apertura.
            openResultDelivered = false
            SafePlaybackLog.i(TAG, "open release gate passed serial=$serial pending=$releasesInFlight " +
                "wait=${SystemClock.uptimeMillis() - next.requestedAtMs}ms")
            emit("loading", "buffering" to true)
            if (initialPlayWhenReady) {
                openCandidate()
            } else {
                // A paused fallback owns a bookmark, no new provider connection.
                resumeState.pause(SystemClock.elapsedRealtime(), next.startPositionMs)
                resumeState.invalidate(next.startPositionMs)
                emit("position", "position" to next.startPositionMs, "duration" to 0L)
            }
        }
    }

    private fun openCandidate() {
        val activeRequest = request ?: return
        // Every entry point (including candidate exhaustion/recovery) must
        // drain the old decoder before another producer attaches to Surface.
        if (player != null || !nativeReleaseGate.isDrained) {
            releasePlayer(advanceGeneration = true)
            val serial = operationSerial
            runAfterReleaseDrain {
                if (serial == operationSerial && request === activeRequest) openCandidate()
            }
            return
        }
        val renderHolder = platformSurfaceHolder?.takeIf {
            displayOwner.owns(it) && it.surface.isValid
        }
        val renderSurface = if (hasValidRenderSurface()) {
            (renderHolder?.surface ?: platformSurface ?: surface)?.takeIf { it.isValid }
        } else null
        val context = appContext
        if (context == null) {
            finishOpenFailure("no_context", "Engine sin contexto")
            return
        }
        if (renderSurface == null) {
            if (!requestWaitingForSurface) {
                requestWaitingForSurface = true
                val waitSequence = ++requestSurfaceWaitSequence
                val requestSerial = operationSerial
                SafePlaybackLog.i(TAG, "IJK candidate queued until surface sequence=$waitSequence")
                main.postDelayed(
                    {
                        if (waitSequence != requestSurfaceWaitSequence ||
                            requestSerial != operationSerial ||
                            !requestWaitingForSurface
                        ) {
                            return@postDelayed
                        }
                        requestWaitingForSurface = false
                        finishOpenFailure("surface_missing", "No hay superficie de video")
                    },
                    SURFACE_WAIT_TIMEOUT_MS,
                )
            }
            return
        }
        requestWaitingForSurface = false
        requestSurfaceWaitSequence++
        if (candidateCursor !in activeRequest.urls.indices) {
            finishOpenFailure(
                "ijk_open_failed",
                lastError ?: "IJK no pudo abrir el stream",
            )
            return
        }

        releasePlayer(advanceGeneration = true)
        firstFrameRendered = false
        actualVideoDecoder = IjkMediaPlayer.FFP_PROPV_DECODER_UNKNOWN
        actualVideoCodec = ""
        videoOutputStatsObserved = false
        lastHealthLogAtMs = 0L
        bufferingStartedAtMs = 0L
        bufferingCount = 0
        bufferedTimeMs = 0L
        prepared = false
        resetVideoFrameProbe()
        openStartedAtMs = SystemClock.uptimeMillis()
        preparedAtMs = 0L
        lastHttpStatus.set(0)
        liveOpeningProgress.reset()
        hlsBufferingBurstCount = 0
        hlsBufferingWindowStartedAtMs = 0L
        durationMs = 0L
        resetSeekTimelineCorrection()
        videoWidth = 0
        videoHeight = 0
        videoSarNum = 1
        videoSarDen = 1
        val sourceUrl = activeRequest.urls[candidateCursor]
        currentUrl = sourceUrl
        val playUrl = sourceUrl
        val openGeneration = generation.get()
        val resumeTargetMs = recoveryPositionMs ?: activeRequest.startPositionMs
        exactResumeSeekGate = if (ExactResumeSeek.requiresVerification(activeRequest.isLive, resumeTargetMs)) {
            ExactResumeSeekGate(resumeTargetMs, requireSurfaceProof = true)
        } else null
        setResumePresentationBlocked(exactResumeSeekGate != null)

        try {
            IjkMediaPlayer.loadLibrariesOnce(null)
            // Native FFmpeg logs may include /user/password URLs and cannot be
            // filtered by Java. Keep the structured, redacted engine diagnostics.
            IjkMediaPlayer.native_setLogLevel(IjkMediaPlayer.IJK_LOG_SILENT)
            val mediaPlayer = IjkMediaPlayer()
            // A new native instance starts at 1x; failure remains sticky for this intent.
            liveLatencyPolicy.onPlayerRecreated()
            liveLatencyRequestedSpeed = IjkLiveLatencyPolicy.NORMAL_SPEED
            liveLatencyKnownSource = null
            liveCatchUpAllowedForPlayer = false
            configure(mediaPlayer, activeRequest)
            restoreNormalPlaybackRate(mediaPlayer)
            playbackRateHealth.reset()
            resumeState.rendererRecreated()
            if (renderHolder != null) {
                mediaPlayer.setDisplay(renderHolder)
            } else {
                mediaPlayer.setSurface(renderSurface)
            }
            mediaPlayer.setAudioStreamType(AudioManager.STREAM_MUSIC)
            val initialGain = if (exactResumeSeekGate != null) 0f else 1f
            mediaPlayer.setVolume(initialGain, initialGain)
            mediaPlayer.setScreenOnWhilePlaying(true)

            mediaPlayer.setOnPreparedListener { mp ->
                if (!isCurrent(openGeneration, mp)) return@setOnPreparedListener
                if (activeRequest.isLive) streamSocketGuard.capture("prepared")
                prepared = true
                preparedAtMs = SystemClock.uptimeMillis()
                durationMs = runCatching { mp.duration }.getOrDefault(0L)
                SafePlaybackLog.i(
                    TAG,
                    "prepared elapsed=${preparedAtMs - openStartedAtMs}ms " +
                        "live=${activeRequest.isLive} buffer=$liveBufferMode " +
                        "decoder=${activeDecoderLabel()}",
                )
                (mp as? IjkMediaPlayer)?.let(::applyPreferredTracks)
                // A user may have rewound since opening. The current position
                // wins over the original Continue Watching bookmark, even at 0.
                val resumeAfterRecovery = recoveryPositionMs ?: activeRequest.startPositionMs
                recoveryPositionMs = null
                emit("ready", "duration" to durationMs)
                // Do not flash 0:00 during a native resume/recovery. The new
                // decoder has not processed its seek yet at onPrepared.
                emit("position", "position" to resumeAfterRecovery, "duration" to durationMs)
                emitTracksChanged()
                rateHealthSkipUntilMs = SystemClock.uptimeMillis() + 3000L
                if (!activeRequest.isLive && resumeAfterRecovery > 1_000L) {
                    val priming = resumeDecoderPriming.prepared(resumeAfterRecovery, SystemClock.uptimeMillis())
                    emit("subtitle_text", "text" to "")
                    if (priming) {
                        SafePlaybackLog.i(TAG, "resume decoder priming hidden targetMs=$resumeAfterRecovery")
                    } else if (!beginExactResumeSeek(mediaPlayer, resumeAfterRecovery)) {
                        return@setOnPreparedListener
                    }
                }
                if (resumeState.playWhenReady) runCatching { mp.start() }
                emit("playing_state", "value" to (resumeState.playWhenReady && exactResumeSeekGate == null))
                if (exactResumeSeekGate == null) deliverOpenSuccess(sourceUrl)
                else if (resumeState.playWhenReady) startExactResumeSeekPoll(openGeneration, mediaPlayer, activeRequest)
                if (resumeState.playWhenReady) scheduleFirstFrameWatchdog(activeRequest.isLive)
                schedulePositionTicks(openGeneration)
            }
            mediaPlayer.setOnVideoSizeChangedListener { mp, width, height, sarNum, sarDen ->
                if (!isCurrent(openGeneration, mp)) return@setOnVideoSizeChangedListener
                videoWidth = width
                videoHeight = height
                videoSarNum = sarNum.takeIf { it > 0 } ?: 1
                videoSarDen = sarDen.takeIf { it > 0 } ?: 1
                notifyPlatformVideoLayout()
                val displayWidth =
                    if (videoSarNum > 0 && videoSarDen > 0) {
                        (width.toLong() * videoSarNum / videoSarDen).toInt()
                    } else {
                        width
                    }
                if (displayWidth > 0 && height > 0) {
                    configureSurfaceBuffer(displayWidth, height)
                }
                emit(
                    "video_size",
                    "width" to width,
                    "height" to height,
                    "displayWidth" to displayWidth,
                    "sarNum" to videoSarNum,
                    "sarDen" to videoSarDen,
                    "diagnostics" to diagnostics(),
                )
                SafePlaybackLog.i(
                    TAG,
                    "video size=${width}x$height display=${displayWidth}x$height " +
                        "sar=$videoSarNum:$videoSarDen",
                )
            }
            mediaPlayer.setOnTimedTextListener { mp, text ->
                if (!isCurrent(openGeneration, mp)) return@setOnTimedTextListener
                emit("subtitle_text", "text" to if (exactResumeSeekGate == null) sanitizeSubtitle(text?.text) else "")
            }
            mediaPlayer.setOnInfoListener { mp, what, extra ->
                if (!isCurrent(openGeneration, mp)) return@setOnInfoListener true
                when (what) {
                    IMediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START -> {
                        if (resumeDecoderPriming.active) {
                            requestResumeSurfaceProof(openGeneration, mediaPlayer, activeRequest, priming = true)
                        } else if (exactResumeSeekGate != null) {
                            exactResumeSeekGate?.frameRendered()
                            completeExactResumeSeekIfReady(openGeneration, mediaPlayer, activeRequest)
                        } else publishFirstVideoFrame(mediaPlayer, activeRequest)
                    }
                    IMediaPlayer.MEDIA_INFO_BUFFERING_START -> {
                        if (bufferingStartedAtMs == 0L) {
                            bufferingStartedAtMs = SystemClock.uptimeMillis()
                            bufferingCount++
                        }
                        logBufferTransition(true, mediaPlayer)
                        if (shouldFallbackFromHlsBufferingBurst(activeRequest)) {
                            advanceCandidateOrFail("hls_buffering_burst")
                            return@setOnInfoListener true
                        }
                        ijkBuffering = true
                        resetVideoFrameProbe()
                        emit("buffering", "buffering" to true)
                        if (resumeState.playWhenReady) scheduleBufferingWatchdog(activeRequest.isLive)
                    }
                    IMediaPlayer.MEDIA_INFO_BUFFERING_END -> {
                        logBufferTransition(false, mediaPlayer)
                        if (bufferingStartedAtMs > 0L) {
                            bufferedTimeMs += SystemClock.uptimeMillis() - bufferingStartedAtMs
                            bufferingStartedAtMs = 0L
                        }
                        main.removeCallbacks(bufferingWatchdog)
                        ijkBuffering = false
                        ijkStallLastAtMs = 0L
                        resetVideoFrameProbe()
                        emit("buffering", "buffering" to (exactResumeSeekGate != null))
                    }
                    IMediaPlayer.MEDIA_INFO_AUDIO_RENDERING_START -> {
                        emit("diagnostic", "kind" to "audio_rendering_start")
                    }
                    10008 -> { // MEDIA_INFO_VIDEO_SEEK_RENDERING_START
                        seekRenderSerial++
                        resetVideoFrameProbe()
                        exactResumeSeekGate?.frameRendered(afterSeek = true)
                        completeExactResumeSeekIfReady(openGeneration, mediaPlayer, activeRequest)
                        emit("buffering", "buffering" to (exactResumeSeekGate != null))
                        emit("diagnostic", "kind" to "video_seek_rendering_start")
                    }
                    10100 -> { // MEDIA_INFO_MEDIA_ACCURATE_SEEK_COMPLETE (also sent on timeout)
                        val startUs = runCatching { mediaPlayer.mediaInfo?.mMeta?.mStartUS ?: 0L }.getOrDefault(0L)
                        exactResumeSeekGate?.accurateSeekCompleted(extra.toLong(), startUs, SystemClock.uptimeMillis())
                        completeExactResumeSeekIfReady(openGeneration, mediaPlayer, activeRequest)
                    }
                    10009 -> { // MEDIA_INFO_AUDIO_SEEK_RENDERING_START
                        emit("diagnostic", "kind" to "audio_seek_rendering_start")
                    }
                    else -> SafePlaybackLog.d(TAG, "info what=$what extra=$extra")
                }
                true
            }
            mediaPlayer.setOnSeekCompleteListener { mp ->
                if (!isCurrent(openGeneration, mp)) return@setOnSeekCompleteListener
                emit("position", "position" to safePosition(), "duration" to safeDuration())
            }
            mediaPlayer.setOnCompletionListener { mp ->
                if (!isCurrent(openGeneration, mp)) return@setOnCompletionListener
                if (exactResumeSeekGate != null) {
                    failExactResumeSeek("resume_seek_unverified")
                    return@setOnCompletionListener
                }
                if (activeRequest.isLive) {
                    lastError = "El servidor cerró la señal. Pulsa Recargar para volver a intentarlo."
                    finishRuntimeFailure("live_stream_ended")
                } else {
                    emit("ended", "completed" to true)
                    emit("playing_state", "value" to false)
                }
            }
            mediaPlayer.setOnErrorListener { mp, what, extra ->
                if (!isCurrent(openGeneration, mp)) return@setOnErrorListener true
                if (handleTerminalPlaybackErrorForKillPolicy(what, extra)) return@setOnErrorListener true
                lastError = "IJK $what/$extra"
                recover("ijk_error_$what/$extra")
                true
            }

            val headers =
                activeRequest.headers.takeIf { it.isNotEmpty() }?.let { HashMap(it) }
            player = mediaPlayer
            val sourceProfile = sourceProfile(sourceUrl)
            SafePlaybackLog.i(
                TAG,
                "open candidate=$candidateCursor live=${activeRequest.isLive} " +
                    "profile=$sourceProfile " +
                    "decoder=${activeDecoderLabel()}",
            )
            val socketSession = if (activeRequest.isLive) streamSocketGuard.begin(
                observeRemoteClosure = true,
                onRemoteClose = { token -> main.post {
                    if (isCurrent(openGeneration, mediaPlayer) && streamSocketGuard.isRemoteCloseCurrent(token)) {
                        stopForTerminalStreamClose("live_stream_ended")
                    }
                } },
            ) else {
                streamSocketGuard.clear()
                -1L
            }
            mediaPlayer.setOnNativeInvokeListener { what, args ->
                if (openGeneration == generation.get()) {
                    if (activeRequest.isLive && what == IjkMediaPlayer.OnNativeInvokeListener.CTRL_DID_TCP_OPEN &&
                        args.getInt(IjkMediaPlayer.OnNativeInvokeListener.ARG_ERROR, 0) == 0
                    ) {
                        streamSocketGuard.recordNativeSocket(
                            args.getInt(IjkMediaPlayer.OnNativeInvokeListener.ARG_FD, -1),
                            socketSession,
                        )
                    }
                    if (what == IjkMediaPlayer.OnNativeInvokeListener.EVENT_DID_HTTP_OPEN ||
                        what == IjkMediaPlayer.OnNativeInvokeListener.EVENT_DID_HTTP_SEEK) {
                        val effectiveUrl = args.getString("url")
                        val status = args.getInt(IjkMediaPlayer.OnNativeInvokeListener.ARG_HTTP_CODE, 0)
                        main.post {
                            // Native HTTP callbacks can outlive their Java player.
                            // All shared metadata/status changes belong to this
                            // exact player on main, never generation.get() on an old thread.
                            if (!isCurrent(openGeneration, mediaPlayer)) return@post
                            noteHttpSourceForKillPolicy(effectiveUrl)
                            if (status > 0) lastHttpStatus.set(status)
                            if (status == 410) stopForTerminalStreamClose("http_410")
                            else if (PlaybackFailurePolicy.authorizationDenied(status)) {
                                rejectAuthorization(status)
                            }
                        }
                    }
                }
                false
            }
            mediaPlayer.setDataSource(context, Uri.parse(playUrl), headers)
            mediaPlayer.prepareAsync()
            if (activeRequest.isLive) {
                main.postDelayed(
                    {
                        if (isCurrent(openGeneration, mediaPlayer)) {
                            streamSocketGuard.capture("open_250ms")
                        }
                    },
                    250L,
                )
            }
            main.removeCallbacks(firstFrameWatchdog)
            main.postDelayed(
                firstFrameWatchdog,
                if (activeRequest.isLive) 7_000L else 30_000L,
            )
        } catch (error: Throwable) {
            lastError = PlaybackDiagnostics.redact(error.message ?: error.javaClass.simpleName)
            SafePlaybackLog.e(TAG, "open failed", error)
            advanceCandidateOrFail("ijk_exception")
        }
    }

    private fun selectBestCodec(mimeType: String?): String? {
        if (mimeType.isNullOrBlank() || mimeType.startsWith("image/")) return null
        return runCatching {
            val candidates =
                MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos
                    .asSequence()
                    .filter { !it.isEncoder }
                    .filter { codec ->
                        codec.supportedTypes.any { it.equals(mimeType, ignoreCase = true) }
                    }
                    .map { it.name }
                    .toList()
            if (candidates.isEmpty()) {
                SafePlaybackLog.w(TAG, "codec selector sin candidatos mime=$mimeType")
                return@runCatching null
            }
            // MGO prioriza MediaTek por nombre y, para el resto de fabricantes,
            // el primer codec que no sea la implementación software de Android.
            val preferred =
                when {
                    mimeType.equals("video/avc", ignoreCase = true) ->
                        listOf(
                            // El componente C2 de Unisoc puede quedar
                            // bloqueado en release() tras un CSD incompleto;
                            // su OMX de fabricante es la ruta hardware segura.
                            "OMX.sprd.h264.decoder",
                            "c2.mtk.avc.decoder",
                            "OMX.MTK.VIDEO.DECODER.AVC",
                            "c2.mtk.video.decoder.avc",
                        )
                    mimeType.equals("video/hevc", ignoreCase = true) ->
                        listOf(
                            "OMX.sprd.hevc.decoder",
                            "c2.mtk.hevc.decoder",
                            "OMX.MTK.VIDEO.DECODER.HEVC",
                            "c2.mtk.video.decoder.hevc",
                        )
                    else -> emptyList()
                }
            val selected =
                preferred.firstNotNullOfOrNull { preferredName ->
                    candidates.firstOrNull { it.equals(preferredName, ignoreCase = true) }
                } ?: candidates.firstOrNull {
                    !it.contains("google", ignoreCase = true) &&
                        !it.contains("android", ignoreCase = true)
                } ?: candidates.first()
            SafePlaybackLog.i(
                TAG,
                "codec selector mime=$mimeType selected=$selected candidates=$candidates",
            )
            selected
        }.onFailure {
            SafePlaybackLog.w(TAG, "codec selector fallo mime=$mimeType", it)
        }.getOrNull()
    }

    private fun configure(mediaPlayer: IjkMediaPlayer, activeRequest: OpenRequest) {
        val hardware = !forceSoftwareDecoder
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "mediacodec", if (hardware) 1 else 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "mediacodec-avc", if (hardware) 1 else 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "mediacodec-hevc", if (hardware) 1 else 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "mediacodec-auto-rotate", 0)
        set(
            mediaPlayer,
            IjkMediaPlayer.OPT_CATEGORY_PLAYER,
            "mediacodec-handle-resolution-change",
            0,
        )
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "subtitle", 1)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "opensles", 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "soundtouch", 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "overlay-format",
            IjkVideoOutputPolicy.overlay(activeRequest.isLive))
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "framedrop", 1)
        // We choose Spanish before playback (the reference keeps the default
        // track). Auto-start lets IJK fill the video queue with the old audio,
        // then selectTrack discards that audio queue: observed 15 s video vs
        // 0 s audio on HBO. Hold the read loop until tracks/resume are applied;
        // onPrepared calls start() once, after that configuration.
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "start-on-prepared", 0)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "user_agent", LIVE_USER_AGENT)
        if (!activeRequest.isLive) {
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "request_channel_layout", 3)
            // Forzar salida estéreo evita que pistas 5.1/AC3 queden con diálogo
            // bajo al cambiar de idioma. En algunos builds IJK esta opción
            // aplica desde CODEC, así que se fija en ambas categorías.
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "request_channel_layout", 3)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "threads",
                IjkVideoOutputPolicy.softwareThreads(Runtime.getRuntime().availableProcessors()))
        }
        // Valor usado por el mismo perfil IJK de MGO para descargar trabajo
        // del decodificador en hardware limitado.
        // IPTV_INSP también fija la clave numérica que entiende su build
        // FFmpeg/IJK. Mantener ambas formas cubre las dos ABI incluidas.
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "0", 0x30)
        if (!activeRequest.isLive) {
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "skip_loop_filter", 48)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "skip_frame", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "skip_idct", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "lowres", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "fast", 0)
        }
        if (activeRequest.isLive) {
            val openedProfile = sourceProfile(currentUrl ?: "")
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "http-detect-range-support", 0)
            // La reapertura vive en este motor. Desactivar la reconexion de
            // FFmpeg evita que un canal abandonado vuelva a abrir su socket
            // mientras el siguiente ya esta reproduciendo.
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "reconnect", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "reconnect_at_eof", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "reconnect_streamed", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "timeout", 15_000_000)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "rw_timeout", 15_000_000)
            configureLiveBuffer(mediaPlayer)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_CODEC, "skip_loop_filter", 48)
            SafePlaybackLog.i(
                TAG,
                "live profile=NEXOVIDEO decoder=${activeDecoderLabel()} " +
                    "ua=$LIVE_USER_AGENT openedProfile=$openedProfile " +
                    "profile=mgo_ijk_hardware_first framedrop=1 opensles=0 " +
                    "startOnPrepared=0 codec0=48",
            )
        } else {
            val lowEndVod = isLowEndDevice()
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "reconnect", 0)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "user_agent", LIVE_USER_AGENT)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "http-detect-range-support", 1)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "timeout", 30_000_000)
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_FORMAT, "rw_timeout", 30_000_000)
            // The shipped IJK 0.8.8 library has no max_cached_duration option.
            // Its default first watermark is only 100 ms, so a slow source
            // can start and immediately starve. These are supported options;
            // the byte limit bounds compressed packets, not decoded frames.
            val bufferPolicy = IjkBufferPolicy.vod(lowEndVod)
            bufferPolicy.options().forEach { (name, value) ->
                set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, name, value)
            }
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "framedrop", 1)
            set(
                mediaPlayer,
                IjkMediaPlayer.OPT_CATEGORY_PLAYER,
                "enable-accurate-seek",
                if (ExactResumeSeek.nativeAccurateSeek(false, lowEndVod,
                        recoveryPositionMs ?: activeRequest.startPositionMs)) 1 else 0,
            )
            if (exactResumeSeekGate != null) {
                set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "accurate-seek-timeout", ExactResumeSeek.NATIVE_TIMEOUT_MS)
            }
            SafePlaybackLog.i(
                TAG,
                "vod profile=${if (lowEndVod) "low_end" else "standard"} " +
                    "maxPacketBytes=${bufferPolicy.maxPacketBytes} watermarksMs=1500/3000/5000 infbuf=0",
            )
        }
    }

    private fun isLowEndDevice(): Boolean {
        val context = appContext ?: return false
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: return false
        val memoryInfo = ActivityManager.MemoryInfo()
        manager.getMemoryInfo(memoryInfo)
        return manager.isLowRamDevice || memoryInfo.totalMem <= 2_560L * 1024L * 1024L
    }

    private fun configureLiveBuffer(mediaPlayer: IjkMediaPlayer) {
        val conservativeDevice = isProblematicTv()
        // Bundled IJK 0.8.8 supports SoundTouch; only the live catch-up profile
        // enables it. At 1x its audio transformation remains bypassed.
        liveCatchUpAllowedForPlayer = liveBufferMode == "low_latency" &&
            request?.allowLiveCatchUp == true && !normalRateRecoveryUsed &&
            PlaybackRatePolicy.allowCatchUp(
                true, isLowEndDevice(),
                Runtime.getRuntime().availableProcessors(), liveLatencyExcludedDevice,
                decoderMode == "software" || forceSoftwareDecoder)
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "soundtouch",
            if (liveCatchUpAllowedForPlayer) 1 else 0)
        val bufferPolicy = IjkBufferPolicy.live(liveBufferMode, isLowEndDevice())
        bufferPolicy.options().forEach { (name, value) ->
            set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, name, value)
        }
        // max_cached_duration is absent from our native library. Watermarks
        // control recovery from starvation; the byte cap bounds RAM, not delay.
        SafePlaybackLog.i(TAG, "live buffer mode=$liveBufferMode options=${bufferPolicy.options()}")
        // MGO sondea 512 KiB/1 s normalmente y 1 MiB/1.5 s en TV. No usar
        // fflags=nobuffer+discardcorrupt: si el HTTP comienza a mitad del GOP,
        // ese perfil puede descartar SPS/PPS y MediaCodec queda con "csd-0:
        // naked", pantalla negra o imagen congelada con audio.
        set(
            mediaPlayer,
            IjkMediaPlayer.OPT_CATEGORY_FORMAT,
            "probesize",
            if (conservativeDevice) 1_048_576 else 524_288,
        )
        set(
            mediaPlayer,
            IjkMediaPlayer.OPT_CATEGORY_FORMAT,
            "analyzeduration",
            if (conservativeDevice) 1_500_000 else 1_000_000,
        )
        set(mediaPlayer, IjkMediaPlayer.OPT_CATEGORY_PLAYER, "enable-accurate-seek", 0)
    }

    private fun configureSurfaceBuffer(sourceWidth: Int, sourceHeight: Int) {
        if (platformSurfaceTexture != null || platformSurface != null) {
            SafePlaybackLog.i(
                TAG,
                "surface buffer kept platform-native=${surfaceBufferWidth}x$surfaceBufferHeight " +
                    "source=${sourceWidth}x$sourceHeight",
            )
            return
        }
        val targetWidth = sourceWidth.coerceAtLeast(1)
        val targetHeight = sourceHeight.coerceAtLeast(1)
        if (targetWidth == surfaceBufferWidth &&
            targetHeight == surfaceBufferHeight) {
            return
        }
        runCatching {
            val targetTexture = platformSurfaceTexture ?: textureEntry?.surfaceTexture()
            targetTexture?.setDefaultBufferSize(targetWidth, targetHeight)
            surfaceBufferWidth = targetWidth
            surfaceBufferHeight = targetHeight
            SafePlaybackLog.i(
                TAG,
                "surface buffer=${targetWidth}x$targetHeight source-native",
            )
        }.onFailure {
            SafePlaybackLog.w(TAG, "surface buffer resize failed", it)
        }
    }

    private fun notifyPlatformVideoLayout() {
        val listener = platformVideoLayoutListener ?: return
        val dispatch = {
            if (platformVideoLayoutListener === listener) {
                listener(videoWidth, videoHeight, videoSarNum, videoSarDen, resizeMode)
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            dispatch()
        } else {
            main.post(dispatch)
        }
    }

    private fun shouldFallbackFromHlsBufferingBurst(activeRequest: OpenRequest): Boolean {
        if (!activeRequest.isLive || !firstFrameRendered) return false
        if (sourceProfile(currentUrl ?: "") != "hls") return false
        val now = SystemClock.uptimeMillis()
        if (hlsBufferingWindowStartedAtMs == 0L ||
            now - hlsBufferingWindowStartedAtMs > 6_000L) {
            hlsBufferingWindowStartedAtMs = now
            hlsBufferingBurstCount = 0
        }
        hlsBufferingBurstCount++
        if (hlsBufferingBurstCount < 10) return false
        SafePlaybackLog.w(
            TAG,
            "hls buffering burst count=$hlsBufferingBurstCount -> fallback candidate",
        )
        return true
    }

    private fun noteHttpSourceForKillPolicy(url: String?) {
        if (killHttpGeneration != generation.get()) {
            killHttpGeneration = generation.get()
            killEffectiveHttpUrl = null
            killSawHlsRequest = RemoteTransportClosePolicy.hlsUrl(currentUrl)
        }
        if (!url.isNullOrBlank()) {
            killEffectiveHttpUrl = url
            if (RemoteTransportClosePolicy.hlsUrl(url)) {
                killSawHlsRequest = true
                streamSocketGuard.disarmRemoteCloseObservation()
            }
        }
    }

    private fun notePlaybackFrameForKillPolicy(mediaPlayer: IjkMediaPlayer) {
        killPlaybackProvenSerial = operationSerial
        val format = runCatching { mediaPlayer.mediaInfo?.mMeta?.mFormat }.getOrNull()
        val effective = killEffectiveHttpUrl.takeIf { killHttpGeneration == generation.get() }
        val eligible = RemoteTransportClosePolicy.mayObserveContinuousTs(
            request?.isLive == true, format, effective, killSawHlsRequest,
        )
        if (eligible) streamSocketGuard.armRemoteCloseObservation()
        else streamSocketGuard.disarmRemoteCloseObservation()
        SafePlaybackLog.i(TAG, "transport observer enabled=$eligible format=$format " +
            "httpKnown=${effective != null} hlsObserved=$killSawHlsRequest " +
            "dupDescriptors=${streamSocketGuard.observationDescriptorCount()}")
        emit("diagnostic", "kind" to "transport_close_observer", "enabled" to eligible,
            "nativeFormat" to format, "observerDescriptors" to streamSocketGuard.observationDescriptorCount())
    }

    private fun handleTerminalPlaybackErrorForKillPolicy(what: Int, extra: Int): Boolean {
        val activeRequest = request ?: return false
        if (lastHttpStatus.get() == 410) {
            stopForTerminalStreamClose("http_410")
            return true
        }
        if (activeRequest.isLive && streamSocketGuard.inspectRemoteClose() != null) {
            stopForTerminalStreamClose("live_stream_ended")
            return true
        }
        if (!activeRequest.isLive && killPlaybackProvenSerial == operationSerial) {
            // The library exposes opaque fatal errors, not administrative intent.
            // After playback was proven, leave abnormal VOD interruption manual;
            // intentional seek/resume still owns its explicit reopen path.
            emit("diagnostic", "kind" to "vod_interrupted", "what" to what, "extra" to extra)
            stopForTerminalStreamClose("stream_interrupted")
            return true
        }
        return false
    }

    private fun stopForTerminalStreamClose(reason: String) {
        lastError = if (reason == "http_410") "El servidor ya no ofrece esta señal. Pulsa Recargar para volver a intentarlo."
            else "La señal se cerró o se interrumpió. Pulsa Recargar para volver a intentarlo."
        finishRuntimeFailure(reason)
    }

    private fun recover(reason: String) {
        val activeRequest = request ?: return
        if (PlaybackFailurePolicy.authorizationDenied(lastHttpStatus.get())) {
            rejectAuthorization(lastHttpStatus.get())
            return
        }
        if (!resumeState.playWhenReady) {
            resumeState.invalidate(safePosition())
            main.removeCallbacks(firstFrameWatchdog)
            main.removeCallbacks(bufferingWatchdog)
            emit("buffering", "buffering" to false)
            SafePlaybackLog.i(TAG, "deferred recovery while paused reason=$reason")
            return
        }
        if (!recoveryBudget.tryAcquire(SystemClock.uptimeMillis())) {
            lastError = "No se pudo estabilizar la reproduccion. Intenta recargar."
            SafePlaybackLog.w(TAG, "recovery limit reached reason=$reason; releasing decoder")
            releasePlayer(advanceGeneration = true)
            finishRuntimeFailure("recovery_limit")
            return
        }
        val receivedBytes = runCatching { player?.trafficStatisticByteCount ?: -1L }.getOrDefault(-1L)
        if (PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(
                activeRequest.isLive, firstFrameRendered, prepared, receivedBytes)) {
            emit("diagnostic", "kind" to "live_empty_candidate", "reason" to reason)
            advanceCandidateOrFail("live_no_data")
            return
        }
        // A decoder that already rendered this movie/episode is compatible.
        // A later I/O error must not turn hours of VOD playback into software
        // decoding on a low-end TV box. This used to protect live TV only.
        val keepHardwareForPlayback = DecoderRecoveryPolicy.keepHardware(
            decoderMode,
            hardwarePlaybackProvenForRequest,
        )
        if (!activeRequest.isLive) {
            recoveryPositionMs = recoveryPositionMs ?: safePosition()
        }
        main.removeCallbacks(firstFrameWatchdog)
        main.removeCallbacks(bufferingWatchdog)
        SafePlaybackLog.w(TAG, "recover reason=$reason candidate=$candidateCursor software=$forceSoftwareDecoder")
        emit(
            "diagnostic",
            "kind" to "native_recovery_start",
            "reason" to reason,
            "diagnostics" to diagnostics(),
        )
        val allowSoftwareFallback = DecoderRecoveryPolicy.allowSoftwareFallback(
            decoderMode,
            hardwarePlaybackProvenForRequest,
            reason,
            prepared,
            videoWidth > 0 && videoHeight > 0,
            videoDataAvailable = runCatching {
                (player?.videoCachedPackets ?: 0L) > 0L ||
                    (player?.videoCachedBytes ?: 0L) > 0L ||
                    (player?.videoDecodeFramesPerSecond ?: 0f) > 0f
            }.getOrDefault(false),
        )
        // Retry a fresh HW decoder on every brand. A network delay or a stale
        // Surface is not proof of incompatibility, even on low-end televisions.
        if (!sameDecoderRetryUsed) {
            sameDecoderRetryUsed = true
            if (keepHardwareForPlayback) forceSoftwareDecoder = false
            releasePlayer(advanceGeneration = true)
            val serial = operationSerial
            runAfterReleaseDrain {
                if (serial == operationSerial && request === activeRequest) {
                    openCandidate()
                }
            }
            return
        }
        sameDecoderRetryUsed = true
        if (allowSoftwareFallback && !forceSoftwareDecoder && !softwareRetryUsed) {
            softwareRetryUsed = true
            forceSoftwareDecoder = true
            releasePlayer(advanceGeneration = true)
            val serial = operationSerial
            runAfterReleaseDrain {
                if (serial == operationSerial && request === activeRequest) {
                    openCandidate()
                }
            }
            return
        }
        forceSoftwareDecoder =
            if (keepHardwareForPlayback) false else prefersSoftwareDecoder(activeRequest)
        sameDecoderRetryUsed = false
        softwareRetryUsed = false
        releasePlayer(advanceGeneration = true)
        candidateCursor++
        if (candidateCursor < activeRequest.urls.size) {
            val serial = operationSerial
            runAfterReleaseDrain {
                if (serial == operationSerial && request === activeRequest) {
                    openCandidate()
                }
            }
        } else {
            finishRuntimeFailure(reason)
        }
    }

    private fun advanceCandidateOrFail(reason: String) {
        val activeRequest = request ?: return
        if (!activeRequest.isLive) {
            recoveryPositionMs = recoveryPositionMs ?: safePosition()
        }
        releasePlayer(advanceGeneration = true)
        candidateCursor++
        forceSoftwareDecoder = prefersSoftwareDecoder(activeRequest)
        sameDecoderRetryUsed = false
        softwareRetryUsed = false
        if (candidateCursor < activeRequest.urls.size) {
            val serial = operationSerial
            runAfterReleaseDrain {
                if (serial == operationSerial && request === activeRequest) {
                    openCandidate()
                }
            }
        } else {
            finishRuntimeFailure(reason)
        }
    }

    private fun rejectAuthorization(status: Int) {
        lastError = "El servidor rechazo la reproduccion ($status)"
        finishRuntimeFailure("http_$status")
    }

    private fun finishRuntimeFailure(reason: String) {
        releasePlayer(advanceGeneration = true)
        emit("buffering", "buffering" to false)
        emit("playing_state", "value" to false)
        val message = lastError ?: "No se pudo estabilizar la reproduccion"
        if (!openResultDelivered) {
            finishOpenFailure(reason, message)
        } else {
            emit(
                "error",
                "code" to reason,
                "message" to message,
                "fallbackRecommended" to false,
                "diagnostics" to diagnostics(),
            )
        }
    }

    private fun deliverOpenSuccess(openedUrl: String) {
        if (openResultDelivered) return
        openResultDelivered = true
        request?.resultCompleted = true
        request?.result?.success(openResult(true, openedUrl, null, null))
    }

    private fun finishOpenFailure(code: String, message: String) {
        releasePlayer(advanceGeneration = true)
        emit("buffering", "buffering" to false)
        emit("playing_state", "value" to false)
        if (!openResultDelivered) {
            openResultDelivered = true
            request?.resultCompleted = true
            request?.result?.success(openResult(false, null, code, message))
        }
        emit(
            "error",
            "code" to code,
            "message" to message,
            "fallbackRecommended" to false,
            "diagnostics" to diagnostics(),
        )
    }

    private fun scheduleFirstFrameWatchdog(live: Boolean) {
        main.removeCallbacks(firstFrameWatchdog)
        main.postDelayed(firstFrameWatchdog, if (live) 7_000L else 20_000L)
    }

    private fun scheduleBufferingWatchdog(live: Boolean) {
        main.removeCallbacks(bufferingWatchdog)
        main.postDelayed(bufferingWatchdog, if (live) 15_000L else 30_000L)
    }

    private fun schedulePositionTicks(openGeneration: Int) {
        scheduleLiveLatencyTicks(openGeneration)
        main.postDelayed(object : Runnable {
            override fun run() {
                if (openGeneration != generation.get() || player == null) return
                emit(
                    "position",
                    "position" to safePosition(),
                    "duration" to safeDuration(),
                )
                logPlaybackHealth()
                maybeRepairPlaybackRate()
                maybeDetectIjkStall()
                maybeProbeIjkVideoOutput()
                main.postDelayed(this, 1000L)
            }
        }, 1000L)
    }

    private fun restoreNormalPlaybackRate(active: IjkMediaPlayer) {
        liveLatencyRequestedSpeed = PlaybackRatePolicy.NORMAL
        runCatching { active.setSpeed(PlaybackRatePolicy.NORMAL) }
            .onFailure {
                liveLatencyPolicy.onSpeedFailure()
                SafePlaybackLog.w(TAG, "normal playback rate could not be applied", it)
            }
    }

    private fun maybeRepairPlaybackRate() {
        val active = player ?: return
        val now = SystemClock.uptimeMillis()
        val slow = playbackRateHealth.sample(
            now, safePosition(), prepared && firstFrameRendered &&
                resumeState.playWhenReady && runCatching { active.isPlaying }.getOrDefault(false),
            ijkBuffering, exactResumeSeekGate != null || now < rateHealthSkipUntilMs,
            runCatching { active.videoCachedDuration }.getOrDefault(-1L),
            runCatching { active.audioCachedDuration }.getOrDefault(-1L))
        if (!slow || active !== player) return
        if (normalRateRecoveryUsed) {
            lastError = "No se pudo mantener la velocidad normal. Pulsa Recargar para volver a intentarlo."
            finishRuntimeFailure("playback_rate_unstable")
            return
        }
        normalRateRecoveryUsed = true
        liveCatchUpAllowedForPlayer = false
        liveLatencyPolicy.onSpeedFailure()
        restoreNormalPlaybackRate(active)
        val checkpoint = safePosition()
        SafePlaybackLog.w(TAG, "slow media clock ratio=${playbackRateHealth.measuredRatio}; normal-rate recovery checkpointMs=$checkpoint")
        emit("diagnostic", "kind" to "native_recovery_start", "reason" to "slow_playback_clock",
            "clockRatio" to playbackRateHealth.measuredRatio, "positionMs" to checkpoint)
        hardReopenCurrent("slow_playback_clock", checkpoint)
    }

    private fun scheduleLiveLatencyTicks(openGeneration: Int) {
        if (request?.isLive != true || !liveCatchUpAllowedForPlayer || liveLatencyExcludedDevice ||
            liveLatencyTickGeneration == openGeneration) return
        liveLatencyTickGeneration = openGeneration
        main.postDelayed(object : Runnable {
            override fun run() {
                if (openGeneration != generation.get()) return
                val active = player ?: return
                if (request?.isLive != true || !liveCatchUpAllowedForPlayer || liveLatencyPolicy.disabledForIntent) return
                maybeAdjustIjkLiveLatency(active)
                if (!liveLatencyPolicy.disabledForIntent) main.postDelayed(this, 500L)
            }
        }, 500L)
    }

    private fun maybeAdjustIjkLiveLatency(active: IjkMediaPlayer) {
        if (active !== player || request?.isLive != true || !liveCatchUpAllowedForPlayer || liveLatencyPolicy.disabledForIntent) return
        if (liveLatencyKnownSource == null && prepared && firstFrameRendered) {
            // Inspect the detected container once, rather than guessing from an
            // extension that can redirect to a different format.
            val format = runCatching { active.mediaInfo?.mMeta?.mFormat }
                .getOrNull().orEmpty().lowercase(Locale.US)
            liveLatencyKnownSource = format.split(',').any {
                it.trim() in setOf("mpegts", "hls", "applehttp")
            }
        }
        val hardware = runCatching { active.videoDecoder }
            .getOrDefault(IjkMediaPlayer.FFP_PROPV_DECODER_UNKNOWN) ==
            IjkMediaPlayer.FFP_PROPV_DECODER_MEDIACODEC
        val playing = resumeState.playWhenReady &&
            runCatching { active.isPlaying }.getOrDefault(false)
        val readHealth = prepared && firstFrameRendered && playing && !ijkBuffering && !videoCountersStale &&
            hardware && liveBufferMode == "low_latency" && liveLatencyKnownSource == true
        val target = liveLatencyPolicy.desiredSpeed(IjkLiveLatencyPolicy.Sample(
            nowMs = SystemClock.uptimeMillis(),
            isLive = true,
            knownLiveSource = liveLatencyKnownSource == true,
            bufferMode = liveBufferMode,
            firstFrame = firstFrameRendered,
            isPlaying = playing,
            isBuffering = ijkBuffering,
            hardwareDecoder = hardware,
            isUnisoc = liveLatencyExcludedDevice,
            videoCacheMs = if (readHealth) runCatching { active.videoCachedDuration }.getOrNull() else null,
            audioCacheMs = if (readHealth) runCatching { active.audioCachedDuration }.getOrNull() else null,
            outputFps = if (readHealth) runCatching { active.videoOutputFramesPerSecond }.getOrNull() else null,
            decodeFps = if (readHealth) runCatching { active.videoDecodeFramesPerSecond }.getOrNull() else null,
        ))
        if (target == liveLatencyRequestedSpeed) return
        // Record an attempt before JNI; a rejected restore must not retry every tick.
        liveLatencyRequestedSpeed = target
        runCatching {
            active.setSpeed(target)
            val observed = active.getSpeed(IjkLiveLatencyPolicy.NORMAL_SPEED)
            check(observed.isFinite() && kotlin.math.abs(observed - target) < 0.005f)
        }.onSuccess {
            SafePlaybackLog.i(TAG, "live latency speed=$target localQueueControl=true")
        }.onFailure {
            liveLatencyPolicy.onSpeedFailure()
            liveLatencyRequestedSpeed = IjkLiveLatencyPolicy.NORMAL_SPEED
            // Exactly one best-effort fallback, even if this call also fails.
            runCatching { active.setSpeed(IjkLiveLatencyPolicy.NORMAL_SPEED) }
            SafePlaybackLog.w(TAG, "live latency disabled for intent: speed not applied")
        }
    }

    // Congelamiento en IJK: reproduciendo y SIN buffering, la posicion no
    // avanza durante FREEZE_TIMEOUT -> el decoder se trabo (imagen pasmada sin
    // audio ni video). Se reconstruye el reproductor (decoder nuevo), como
    // cambiar de canal a mano. Conservador: si la posicion avanza, no toca
    // nada; el buffering normal lo maneja bufferingWatchdog aparte.
    private fun maybeDetectIjkStall() {
        val active = player ?: return
        if (!firstFrameRendered || ijkBuffering) { ijkStallLastAtMs = 0L; return }
        val playing = runCatching { active.isPlaying }.getOrDefault(false)
        if (!playing) { ijkStallLastAtMs = 0L; return }
        val pos = safePosition()
        val now = SystemClock.uptimeMillis()
        if (ijkStallLastAtMs == 0L) { ijkStallLastPosMs = pos; ijkStallLastAtMs = now; return }
        if (pos > ijkStallLastPosMs + 100) { ijkStallLastPosMs = pos; ijkStallLastAtMs = now; return }
        if (now - ijkStallLastAtMs >= IJK_FREEZE_TIMEOUT_MS &&
            now - ijkLastReopenAtMs >= IJK_FREEZE_TIMEOUT_MS
        ) {
            SafePlaybackLog.w(TAG, "ijk freeze detectado (posicion sin avanzar ${now - ijkStallLastAtMs}ms); reconstruyendo")
            ijkLastReopenAtMs = now
            ijkStallLastAtMs = 0L
            hardReopenCurrent("stall_frozen")
        }
    }

    // IJK usa el reloj maestro de audio para currentPosition. Por eso el
    // watchdog anterior no ve el fallo "imagen congelada + audio continuo".
    // PixelCopy can detile the entire source surface even for a 64x36 result
    // (observed on Mali/Indurama). Read cheap native counters first; only copy
    // a frame after sustained missing output with queued video, never normally.
    private fun maybeProbeIjkVideoOutput() {
        val active = player ?: return
        val activeRequest = request ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N ||
            !firstFrameRendered ||
            !prepared ||
            ijkBuffering
        ) {
            return
        }
        if (!runCatching { active.isPlaying }.getOrDefault(false)) return
        val now = SystemClock.uptimeMillis()
        if (preparedAtMs <= 0L || now - preparedAtMs < IJK_FREEZE_TIMEOUT_MS) return
        if (frameProbeInFlight ||
            now - frameProbeLastRequestedAtMs < FRAME_PROBE_INTERVAL_MS
        ) {
            return
        }
        val renderSurface = platformSurface ?: surface ?: return
        if (!renderSurface.isValid) return

        videoOutputFps =
            runCatching { active.videoOutputFramesPerSecond }.getOrDefault(0f)
        if (videoOutputFps.isFinite() && videoOutputFps > 0.5f) {
            videoOutputStatsObserved = true
        }
        videoDecodeFps =
            runCatching { active.videoDecodeFramesPerSecond }.getOrDefault(0f)
        videoCachedDurationMs =
            runCatching { active.videoCachedDuration }.getOrDefault(0L).coerceAtLeast(0L)
        videoCountersStale = staleVideoCounters.sample(
            now, safePosition(), videoOutputFps, videoDecodeFps, videoCachedDurationMs,
        )
        val effectiveOutputFps = if (videoCountersStale) 0f else videoOutputFps

        frameProbeLastRequestedAtMs = now
        if (!videoFrameProbeGate.shouldProbe(
                now, videoOutputStatsObserved, effectiveOutputFps, videoCachedDurationMs,
            )) {
            // A later suspected freeze needs new evidence, not an old still.
            videoOutputHealth.reset()
            frameProbeLastHash = null
            frameProbeLastChangedAtMs = 0L
            frameProbeLastPositionMs = -1L
            return
        }

        val bitmap =
            frameProbeBitmap ?: Bitmap.createBitmap(
                FRAME_PROBE_WIDTH,
                FRAME_PROBE_HEIGHT,
                Bitmap.Config.ARGB_8888,
            ).also { frameProbeBitmap = it }
        val probeGeneration = generation.get()
        val probeSerial = frameProbeSerial
        frameProbeInFlight = true
        frameProbeLastRequestedAtMs = now
        try {
            PixelCopy.request(
                renderSurface,
                bitmap,
                { result ->
                    frameProbeInFlight = false
                    if (probeSerial != frameProbeSerial) return@request
                    if (probeGeneration != generation.get() ||
                        active !== player ||
                        request !== activeRequest
                    ) {
                        return@request
                    }
                    if (result == PixelCopy.SUCCESS) {
                        frameProbeFailures = 0
                        evaluateVideoFrameProbe(active, bitmap)
                    } else {
                        frameProbeFailures++
                        if (frameProbeFailures == 1 || frameProbeFailures % 10 == 0) {
                            SafePlaybackLog.w(TAG, "video frame probe fallo=$result count=$frameProbeFailures")
                        }
                    }
                },
                main,
            )
        } catch (error: Throwable) {
            frameProbeInFlight = false
            frameProbeFailures++
            if (frameProbeFailures == 1 || frameProbeFailures % 10 == 0) {
                SafePlaybackLog.w(TAG, "video frame probe exception count=$frameProbeFailures", error)
            }
        }
    }

    private fun evaluateVideoFrameProbe(active: IjkMediaPlayer, bitmap: Bitmap) {
        bitmap.getPixels(
            frameProbePixels,
            0,
            FRAME_PROBE_WIDTH,
            0,
            0,
            FRAME_PROBE_WIDTH,
            FRAME_PROBE_HEIGHT,
        )
        // FNV-1a: compara el cuadro sin retener la imagen ni crear arreglos.
        var hash = -3750763034362895579L
        for (pixel in frameProbePixels) {
            hash = hash xor pixel.toLong()
            hash *= 1099511628211L
        }

        val now = SystemClock.uptimeMillis()
        val position = safePosition()
        val previousHash = frameProbeLastHash
        val previousPosition = frameProbeLastPositionMs
        frameProbeLastSuccessAtMs = now
        frameProbeLastPositionMs = position
        if (previousHash == null || previousHash != hash) {
            videoOutputHealth.reset()
            frameProbeLastHash = hash
            frameProbeLastChangedAtMs = now
            return
        }
        if (previousPosition < 0L || position <= previousPosition + 250L) return

        val unchangedMs = now - frameProbeLastChangedAtMs
        if (!videoOutputStatsObserved || !videoOutputHealth.sample(
                now, unchangedMs, if (videoCountersStale) 0f else videoOutputFps, videoCachedDurationMs,
            ) ||
            now - ijkLastReopenAtMs < IJK_FREEZE_TIMEOUT_MS ||
            active !== player
        ) {
            return
        }

        SafePlaybackLog.w(
            TAG,
            "video output congelado unchanged=${unchangedMs}ms pos=$position " +
                "outputFps=$videoOutputFps decodeFps=$videoDecodeFps countersStale=$videoCountersStale " +
                "videoCache=${videoCachedDurationMs}ms; reconstruyendo",
        )
        emit(
            "diagnostic",
            "kind" to "video_output_stall",
            "unchangedMs" to unchangedMs,
            "videoOutputFps" to videoOutputFps,
            "videoDecodeFps" to videoDecodeFps,
            "videoCachedDurationMs" to videoCachedDurationMs,
        )
        ijkLastReopenAtMs = now
        resetVideoFrameProbe()
        hardReopenCurrent("video_output_frozen")
    }

    private fun resetVideoFrameProbe() {
        staleVideoCounters.reset()
        videoCountersStale = false
        videoOutputHealth.reset()
        videoFrameProbeGate.reset()
        frameProbeSerial++
        // Do not reuse this bitmap while PixelCopy is still writing to it.
        // Its callback clears the in-flight flag even when this sample is stale.
        // La muestra es fija (64x36). Reutilizar el bitmap evita asignaciones y
        // presion de GC en cada cambio de canal o microcorte, especialmente en
        // televisores con 1 GB de RAM.
        frameProbeLastRequestedAtMs = 0L
        frameProbeLastHash = null
        frameProbeLastChangedAtMs = 0L
        frameProbeLastPositionMs = -1L
        frameProbeLastSuccessAtMs = 0L
        frameProbeFailures = 0
        videoOutputFps = 0f
        videoDecodeFps = 0f
        videoCachedDurationMs = 0L
    }

    private fun logBufferTransition(started: Boolean, active: IjkMediaPlayer) {
        val elapsed = if (bufferingStartedAtMs > 0L) {
            SystemClock.uptimeMillis() - bufferingStartedAtMs
        } else 0L
        val videoCache = runCatching { active.videoCachedDuration }.getOrDefault(0L)
        val audioCache = runCatching { active.audioCachedDuration }.getOrDefault(0L)
        SafePlaybackLog.i(TAG, "buffer ${if (started) "start" else "end"} live=${request?.isLive} " +
            "positionMs=${safePosition()} videoCacheMs=$videoCache audioCacheMs=$audioCache " +
            "elapsedMs=$elapsed count=$bufferingCount")
        // Keep fault evidence after Android's small logcat ring has rolled over.
        emit("diagnostic", "kind" to "buffer_transition", "started" to started,
            "elapsedMs" to elapsed, "videoCacheMs" to videoCache,
            "audioCacheMs" to audioCache, "positionMs" to safePosition())
    }

    private fun logPlaybackHealth() {
        // Test builds only; no periodic file writes/channel traffic in production.
        if (appContext?.packageName?.endsWith(".dev") != true) return
        val active = player ?: return
        val now = SystemClock.uptimeMillis()
        if (now - lastHealthLogAtMs < 15_000L) return
        lastHealthLogAtMs = now
        val videoCache = runCatching { active.videoCachedDuration }.getOrDefault(0L)
        val audioCache = runCatching { active.audioCachedDuration }.getOrDefault(0L)
        val outputFps = runCatching { active.videoOutputFramesPerSecond }.getOrDefault(-1f)
        val decodedFps = runCatching { active.videoDecodeFramesPerSecond }.getOrDefault(-1f)
        val playbackSpeed = runCatching { active.getSpeed(IjkLiveLatencyPolicy.NORMAL_SPEED) }.getOrDefault(-1f)
        val tcpSpeed = runCatching { active.tcpSpeed }.getOrDefault(0L)
        SafePlaybackLog.i(TAG, "health positionMs=${safePosition()} live=${request?.isLive} " +
            "decoder=${activeDecoderLabel()} playing=${runCatching { active.isPlaying }.getOrDefault(false)} outputFps=$outputFps " +
            "decodeFps=$decodedFps speed=$playbackSpeed requestedSpeed=$liveLatencyRequestedSpeed latencyDisabled=${liveLatencyPolicy.disabledForIntent} " +
            "videoCacheMs=$videoCache audioCacheMs=$audioCache tcpBytesPerSec=$tcpSpeed " +
            "buffering=$ijkBuffering bufferCount=$bufferingCount bufferedMs=$bufferedTimeMs " +
            "probeCopies=${frameProbeLastSuccessAtMs > 0L} resumeSeekPending=${exactResumeSeekGate != null} " +
            "resumeSeekRawPositionMs=${if (exactResumeSeekGate != null) rawIjkPosition() else -1L}")
    }

    // Reconstruye el reproductor con el MISMO candidato (nuevo IjkMediaPlayer =
    // decoder nuevo), reanudando VOD en la posicion previa. No escala decoder
    // (no es un fallo de apertura sino un freeze); si el candidato estuviera
    // muerto, onError -> recover() lo maneja con su escalado normal.
    private fun startExactResumeSeekPoll(openGeneration: Int, mediaPlayer: IjkMediaPlayer, activeRequest: OpenRequest) {
        exactResumeSeekPoll?.let(main::removeCallbacks)
        val gate = exactResumeSeekGate ?: return
        val poll = object : Runnable {
            override fun run() {
                if (!isCurrent(openGeneration, mediaPlayer) || exactResumeSeekGate !== gate) return
                if (resumeDecoderPriming.expired(SystemClock.uptimeMillis())) {
                    failExactResumeSeek("resume_seek_unverified")
                    return
                }
                if (resumeDecoderPriming.active) {
                    requestResumeSurfaceProof(openGeneration, mediaPlayer, activeRequest, priming = true)
                } else {
                    completeExactResumeSeekIfReady(openGeneration, mediaPlayer, activeRequest)
                }
                if (exactResumeSeekGate === gate) main.postDelayed(this, 50L)
            }
        }
        exactResumeSeekPoll = poll
        emit("buffering", "buffering" to true)
        main.post(poll)
    }

    private fun completeExactResumeSeekIfReady(openGeneration: Int, mediaPlayer: IjkMediaPlayer, activeRequest: OpenRequest) {
        if (!isCurrent(openGeneration, mediaPlayer)) return
        val gate = exactResumeSeekGate ?: return
        when (gate.decide(SystemClock.uptimeMillis())) {
            ResumeSeekDecision.WAITING -> if (gate.needsSurfaceProof()) {
                requestResumeSurfaceProof(openGeneration, mediaPlayer, activeRequest, priming = false)
            }
            ResumeSeekDecision.TIMED_OUT -> failExactResumeSeek("resume_seek_unverified")
            ResumeSeekDecision.VERIFIED -> {
                SafePlaybackLog.i(TAG, "resume seek verified targetMs=${gate.targetMs} actualMs=${gate.completionPositionMs}")
                clearExactResumeSeek()
                val audioIndex = runCatching { mediaPlayer.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) }.getOrDefault(-1)
                applyAudioGain(mediaPlayer, audioIndex)
                publishFirstVideoFrame(mediaPlayer, activeRequest)
                currentUrl?.let(::deliverOpenSuccess)
            }
        }
    }

    private fun beginExactResumeSeek(active: IjkMediaPlayer, targetMs: Long): Boolean {
        exactResumeSeekGate?.start(SystemClock.uptimeMillis())
        resumeSurfaceProofLastAtMs = 0L
        prepareSeekTimeline(targetMs)
        return runCatching { active.seekTo(targetMs) }.fold(
            onSuccess = {
                SafePlaybackLog.i(TAG, "vod resume seek targetMs=$targetMs primed=${resumeDecoderPriming.retryUsed}")
                true
            },
            onFailure = {
                SafePlaybackLog.w(TAG, "vod recovery seek failed", it)
                failExactResumeSeek("resume_seek_rejected")
                false
            })
    }

    /** One-off Surface proof while muted/covered, never a periodic GPU probe. */
    private fun requestResumeSurfaceProof(openGeneration: Int, active: IjkMediaPlayer,
                                         activeRequest: OpenRequest, priming: Boolean) {
        val gate = exactResumeSeekGate ?: return
        val now = SystemClock.uptimeMillis()
        if (resumeSurfaceProofInFlight || !resumeState.playWhenReady ||
            !hasValidRenderSurface() || now - resumeSurfaceProofLastAtMs < 150L) return
        if (priming && (!resumeDecoderPriming.active ||
                runCatching { active.videoOutputFramesPerSecond }.getOrDefault(0f) <= 0.5f)) return
        val targetSurface = platformSurface ?: surface ?: return
        val proofSerial = resumeSurfaceProofSerial
        resumeSurfaceProofInFlight = true
        resumeSurfaceProofLastAtMs = now
        // A detached old copy can still finish after a new decoder starts.
        // Its own small bitmap avoids sharing writable storage across copies.
        val bitmap = runCatching {
            Bitmap.createBitmap(FRAME_PROBE_WIDTH, FRAME_PROBE_HEIGHT, Bitmap.Config.ARGB_8888)
        }.getOrElse {
            resumeSurfaceProofInFlight = false
            SafePlaybackLog.w(TAG, "resume Surface proof allocation unavailable", it)
            return
        }
        try {
            PixelCopy.request(targetSurface, bitmap, { result ->
                try {
                    if (proofSerial != resumeSurfaceProofSerial) return@request
                    resumeSurfaceProofInFlight = false
                    if (!isCurrent(openGeneration, active) || exactResumeSeekGate !== gate ||
                        (platformSurface ?: surface) !== targetSurface ||
                        !hasValidRenderSurface() || !resumeState.playWhenReady) return@request
                    if (result != PixelCopy.SUCCESS) return@request
                    if (priming) {
                        val targetMs = resumeDecoderPriming.framePresented() ?: return@request
                        SafePlaybackLog.i(TAG, "resume decoder primed on current Surface targetMs=$targetMs")
                        beginExactResumeSeek(active, targetMs)
                    } else {
                        gate.surfacePresented()
                        completeExactResumeSeekIfReady(openGeneration, active, activeRequest)
                    }
                } finally {
                    bitmap.recycle()
                }
            }, main)
        } catch (error: Throwable) {
            bitmap.recycle()
            if (proofSerial == resumeSurfaceProofSerial) resumeSurfaceProofInFlight = false
            SafePlaybackLog.w(TAG, "resume Surface proof unavailable", error)
        }
    }

    private fun failExactResumeSeek(reason: String) {
        val gate = exactResumeSeekGate ?: return
        recoveryPositionMs = gate.targetMs
        SafePlaybackLog.w(TAG, "resume seek not verified reason=$reason targetMs=${gate.targetMs} actualMs=${gate.completionPositionMs}")
        if (request?.isLive == false && resumeState.playWhenReady && resumeDecoderPriming.tryRetry()) {
            emit("diagnostic", "kind" to "native_recovery_start", "reason" to "resume_decoder_priming",
                "positionMs" to gate.targetMs)
            hardReopenCurrent("resume_decoder_priming", gate.targetMs)
            setResumePresentationBlocked(true)
            return
        }
        val activeRequest = request
        val url = currentUrl
        if (!openResultDelivered && activeRequest?.allowMedia3ResumeFallback == true &&
            !activeRequest.isLive && url != null && resumeState.playWhenReady) {
            pendingMedia3Resume = PendingMedia3Resume(operationSerial, url, gate.targetMs)
            releasePlayer(advanceGeneration = true)
            setResumePresentationBlocked(true)
            val serial = operationSerial
            runAfterReleaseDrain(onFailure = { code ->
                if (serial == operationSerial) {
                    pendingMedia3Resume = null
                    reportReleaseFailure(code)
                }
            }, action = ::startPendingMedia3Resume)
            return
        }
        runCatching { player?.pause() }
        finishOpenFailure(reason, "No se pudo reanudar en la posición guardada. Intenta recargar.")
        setResumePresentationBlocked(true)
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun startPendingMedia3Resume() {
        val pending = pendingMedia3Resume ?: return
        val activeRequest = request ?: return
        if (pending.serial != operationSerial || !nativeReleaseGate.isDrained ||
            nativeReleaseGate.blockedReason != null || !hasValidRenderSurface() ||
            !resumeState.playWhenReady) return
        pendingMedia3Resume = null
        val delegate = ensureExoDelegate()
        fun fail(reason: String?) {
            if (pending.serial != operationSerial || request !== activeRequest ||
                reason == "cancelled" || reason == "superseded") return
            SafePlaybackLog.w(TAG, "Media3 resume fallback failed reason=$reason targetMs=${pending.targetMs}")
            val released = delegate?.release() != false
            val failure = when {
                !released -> "native_release_failed"
                reason == "http_401" || reason == "http_403" || reason == "http_410" -> reason
                else -> "resume_seek_unverified"
            }
            val message = when (failure) {
                "native_release_failed" -> releaseFailureMessage(failure)
                "http_401", "http_403" -> "El servidor rechazó la reproducción."
                "http_410" -> "El servidor cerró la señal."
                else -> "No se pudo reanudar en la posición guardada. Intenta recargar."
            }
            finishOpenFailure(failure, message)
            setResumePresentationBlocked(true)
        }
        if (delegate == null) {
            fail("no_context")
            return
        }
        SafePlaybackLog.i(TAG, "Media3 resume fallback serial=${pending.serial} targetMs=${pending.targetMs}")
        delegate.setSurface(platformSurface ?: surface)
        runCatching {
            delegate.open(
                url = pending.url,
                headers = activeRequest.headers,
                userAgent = activeRequest.headers.entries.firstOrNull { it.key.equals("User-Agent", true) }?.value
                    ?: LIVE_USER_AGENT,
                live = false,
                startPositionMs = pending.targetMs,
                exactResumeTimeoutMs = ExactResumeSeek.MEDIA3_RECOVERY_TIMEOUT_MS,
            ) { success, reason ->
                if (pending.serial != operationSerial || request !== activeRequest) return@open
                if (success) {
                    setResumePresentationBlocked(false)
                    deliverOpenSuccess(pending.url)
                } else fail(reason)
            }
        }.onFailure { error ->
            SafePlaybackLog.w(TAG, "Media3 resume fallback could not start", error)
            fail("open_exception")
        }
    }

    private fun clearExactResumeSeek() {
        exactResumeSeekPoll?.let(main::removeCallbacks)
        exactResumeSeekPoll = null
        exactResumeSeekGate = null
        resumeDecoderPriming.detach()
        resumeSurfaceProofSerial++
        resumeSurfaceProofInFlight = false
        resumeSurfaceProofLastAtMs = 0L
        setResumePresentationBlocked(false)
    }

    private fun publishFirstVideoFrame(mediaPlayer: IjkMediaPlayer, activeRequest: OpenRequest) {
        if (firstFrameRendered) return
        if (activeRequest.isLive) streamSocketGuard.capture("first_frame")
        firstFrameRendered = true
        notePlaybackFrameForKillPolicy(mediaPlayer)
        actualVideoDecoder = runCatching { mediaPlayer.videoDecoder }
            .getOrDefault(IjkMediaPlayer.FFP_PROPV_DECODER_UNKNOWN)
        actualVideoCodec = runCatching { mediaPlayer.mediaInfo?.mVideoDecoderImpl }.getOrNull().orEmpty()
        if (actualVideoDecoder == IjkMediaPlayer.FFP_PROPV_DECODER_MEDIACODEC) {
            hardwarePlaybackProvenForRequest = true
            sameDecoderRetryUsed = false
            softwareRetryUsed = false
        } else if (decoderMode == "auto" && softwareRetryUsed &&
            actualVideoDecoder == IjkMediaPlayer.FFP_PROPV_DECODER_AVCODEC) {
            currentUrl?.let { softwareCompatibility.recordRendered(streamCompatibilityKey(it), SystemClock.uptimeMillis()) }
        }
        val now = SystemClock.uptimeMillis()
        val afterPreparedMs = if (preparedAtMs > 0L) now - preparedAtMs else -1L
        SafePlaybackLog.i(TAG, "first frame elapsed=${now - openStartedAtMs}ms " +
            "requestElapsed=${now - activeRequest.requestedAtMs}ms afterPrepared=${afterPreparedMs}ms " +
            "live=${activeRequest.isLive} buffer=$liveBufferMode decoder=${activeDecoderLabel()} codec=$actualVideoCodec")
        main.removeCallbacks(firstFrameWatchdog)
        main.removeCallbacks(bufferingWatchdog)
        ijkBuffering = false
        ijkStallLastAtMs = 0L
        resetVideoFrameProbe()
        setResumePresentationBlocked(false)
        emit("first_frame", "diagnostics" to diagnostics())
        emit("buffering", "buffering" to false)
        emit("playing_state", "value" to resumeState.playWhenReady)
    }

    private fun hardReopenCurrent(reason: String, resumeAtMs: Long? = null) {
        val activeRequest = request ?: return
        if (!recoveryBudget.tryAcquire(SystemClock.uptimeMillis())) {
            lastError = "No se pudo estabilizar la reproduccion. Intenta recargar."
            finishRuntimeFailure("recovery_limit")
            return
        }
        recoveryPositionMs = if (!activeRequest.isLive) {
            resumeAtMs ?: recoveryPositionMs ?: safePosition()
        } else 0L
        SafePlaybackLog.w(TAG, "ijk hard-reopen ($reason) candidate=$candidateCursor resume=$recoveryPositionMs")
        main.removeCallbacks(firstFrameWatchdog)
        main.removeCallbacks(bufferingWatchdog)
        releasePlayer(advanceGeneration = true)
        val serial = operationSerial
        runAfterReleaseDrain {
            if (serial == operationSerial && request === activeRequest) {
                openCandidate()
            }
        }
    }

    private fun trackMaps(type: Int): List<Map<String, Any?>> {
        val active = player ?: return emptyList()
        val tracks = runCatching { active.trackInfo }.getOrNull() ?: return emptyList()
        val selected = runCatching { active.getSelectedTrack(type) }.getOrDefault(-1)
        return tracks.mapIndexedNotNull { index, track ->
            if (track.trackType != type) return@mapIndexedNotNull null
            val metadata = trackMetadata(track)
            mapOf(
                "id" to index.toString(),
                "label" to (metadata["title"] ?: cleanTrackLabel(track.infoInline, track.language, index)),
                "language" to (track.language ?: ""),
                "selected" to (index == selected),
            ) + metadata
        }
    }

    private fun applyPreferredTracks(active: IjkMediaPlayer) {
        val tracks = runCatching { active.trackInfo }.getOrNull() ?: return
        val currentAudio =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) }
                .getOrDefault(-1)
        val spanishAudio = tracks.indices.firstOrNull { index ->
            val track = tracks[index]
            if (track.trackType != ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) return@firstOrNull false
            val haystack =
                "${track.language.orEmpty()} ${track.infoInline.orEmpty()}".lowercase(Locale.US)
            haystack.contains("spa") ||
                haystack.contains("esp") ||
                haystack.contains("spanish") ||
                haystack.contains("español") ||
                haystack.contains("latino") ||
                haystack.contains("castellano") ||
                Regex("""(^|[^a-z])es([^a-z]|$)""").containsMatchIn(haystack)
        }
        if (spanishAudio != null && spanishAudio != currentAudio) {
            runCatching { active.selectTrack(spanishAudio) }
            SafePlaybackLog.i(TAG, "preferred audio selected before start from=$currentAudio to=$spanishAudio")
        }
        applyAudioGain(active, spanishAudio ?: currentAudio)

        val selectedTimedText =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_TIMEDTEXT) }
                .getOrDefault(-1)
        val selectedSubtitle =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_SUBTITLE) }
                .getOrDefault(-1)
        if (selectedTimedText >= 0) runCatching { active.deselectTrack(selectedTimedText) }
        if (selectedSubtitle >= 0) runCatching { active.deselectTrack(selectedSubtitle) }
        subtitlePreference.resolve(subtitleChoices())?.let { track ->
            runCatching { active.selectTrack(track.id.toInt()) }
                .onFailure { SafePlaybackLog.w(TAG, "preferred subtitle failed", it) }
        }
        emit("subtitle_text", "text" to "")
    }

    private fun subtitleChoices(): List<SubtitleChoice> = subtitleTrackMaps().map { track ->
        SubtitleChoice(
            id = track["id"].toString(),
            language = track["language"]?.toString().orEmpty(),
            label = track["label"]?.toString().orEmpty(),
            forced = track["forced"] == true,
            hearingImpaired = track["hearingImpaired"] == true,
        )
    }

    private fun subtitleTrackMaps(): List<Map<String, Any?>> {
        val active = player ?: return emptyList()
        val tracks = runCatching { active.trackInfo }.getOrNull() ?: return emptyList()
        val selectedTimedText =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_TIMEDTEXT) }
                .getOrDefault(-1)
        val selectedSubtitle =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_SUBTITLE) }
                .getOrDefault(-1)
        return tracks.mapIndexedNotNull { index, track ->
            if (track.trackType != ITrackInfo.MEDIA_TRACK_TYPE_TIMEDTEXT &&
                track.trackType != ITrackInfo.MEDIA_TRACK_TYPE_SUBTITLE
            ) {
                return@mapIndexedNotNull null
            }
            val metadata = trackMetadata(track)
            mapOf(
                "id" to index.toString(),
                "label" to (metadata["title"] ?: cleanTrackLabel(track.infoInline, track.language, index)),
                "language" to (track.language ?: ""),
                "selected" to (index == selectedTimedText || index == selectedSubtitle),
                "type" to track.trackType,
            ) + metadata
        }
    }

    private fun trackMetadata(track: ITrackInfo): Map<String, Any?> {
        val format = runCatching { track.format }.getOrNull()
        val stream = (format as? IjkMediaFormat)?.mMediaFormat
        val out = linkedMapOf<String, Any?>()
        val codec = stream?.mCodecName.orEmpty()
        if (codec.isNotBlank()) out["codec"] = codec
        runCatching { format?.getString("mime") }.getOrNull()?.takeIf { it.isNotBlank() }
            ?.let { out["mimeType"] = it }
        stream?.getString("title")?.takeIf { it.isNotBlank() }?.let { out["title"] = it }
        val explicitChannels = stream?.getInt("channels", 0) ?: 0
        val channelLayout = stream?.mChannelLayout ?: 0L
        val channels = if (explicitChannels > 0) explicitChannels
            else if (channelLayout > 0L) java.lang.Long.bitCount(channelLayout) else 0
        if (channels > 0) out["channelCount"] = channels
        // Stock IJK does not expose these dispositions on every container.
        // Omit unknown flags rather than claiming they are false.
        val flags = mapOf("forced" to "disposition_forced",
            "hearingImpaired" to "disposition_hearing_impaired", "commentary" to "disposition_comment")
        flags.forEach { (name, key) ->
            if (stream?.mMeta?.containsKey(key) == true) out[name] = stream.getInt(key, 0) != 0
        }
        return out
    }

    private fun cleanTrackLabel(info: String?, language: String?, index: Int): String {
        val cleanInfo = info?.substringAfter(":", info)?.trim().orEmpty()
        if (cleanInfo.isNotEmpty()) return cleanInfo
        if (!language.isNullOrBlank() && language != "und") return language.uppercase(Locale.US)
        return "Pista ${index + 1}"
    }

    private fun selectTrack(trackId: String?, type: Int) {
        val active = player ?: return
        val previous = runCatching { active.getSelectedTrack(type) }.getOrDefault(-1)
        val index = trackId?.toIntOrNull()
        if (index == previous) return
        val serial = ++trackSelectionSerial
        if (type != ITrackInfo.MEDIA_TRACK_TYPE_AUDIO && previous >= 0) {
            runCatching { active.deselectTrack(previous) }
        }
        if (index != null) runCatching { active.selectTrack(index) }
        val refreshDelay = if (type == ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) 0L else TRACK_SELECT_DEBOUNCE_MS
        main.postDelayed({
            if (serial != trackSelectionSerial || active !== player) return@postDelayed
            emitTracksChanged()
            SafePlaybackLog.i(TAG, "track selected type=$type index=${index ?: -1}")
        }, refreshDelay)
    }

    private fun selectAudioTrack(trackId: String?) {
        val active = player ?: return
        val previous = runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) }
            .getOrDefault(-1)
        val index = requireNotNull(trackId?.toIntOrNull()) { "Audio track is unavailable" }
        require(active.trackInfo?.getOrNull(index)?.trackType == ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) {
            "Audio track is unavailable"
        }
        if (index == previous) return

        val serial = ++trackSelectionSerial
        val shouldPreservePosition = request?.isLive != true
        val anchorPosition = if (shouldPreservePosition) {
            safePosition()
        } else {
            0L
        }
        val wasPlaying = runCatching { active.isPlaying }.getOrDefault(false)

        // Para VOD/series: capturar posicion -> seleccionar pista de audio
        // directamente -> volver a esa misma posicion con seek. Esto evita que
        // IJK deje avanzar el nuevo audio de forma independiente al video.
        active.selectTrack(index)
        applyAudioGain(active, index)
        if (shouldPreservePosition && anchorPosition > 0L) {
            runCatching {
                prepareSeekTimeline(anchorPosition)
                active.seekTo(anchorPosition)
            }
                .onFailure { SafePlaybackLog.w(TAG, "audio sync seek failed position=$anchorPosition", it) }
        }
        if (wasPlaying) {
            runCatching { active.start() }
        }

        main.postDelayed({
            if (serial != trackSelectionSerial || active !== player) return@postDelayed
            emitTracksChanged()
            SafePlaybackLog.i(
                TAG,
                "audio track selected index=$index preserved=$shouldPreservePosition " +
                    "position=$anchorPosition",
            )
        }, 150L)
    }

    private fun applyAudioGain(active: IjkMediaPlayer, trackIndex: Int) {
        val gain = if (isSpanishAudioTrack(active, trackIndex)) {
            SPANISH_AUDIO_GAIN
        } else {
            DEFAULT_AUDIO_GAIN
        }
        val effectiveGain = if (exactResumeSeekGate != null) 0f else gain
        runCatching { active.setVolume(effectiveGain, effectiveGain) }
            .onFailure { SafePlaybackLog.w(TAG, "audio gain failed index=$trackIndex gain=$gain", it) }
        SafePlaybackLog.i(TAG, "audio gain applied index=$trackIndex gain=$effectiveGain resumeMuted=${exactResumeSeekGate != null}")
    }

    private fun isSpanishAudioTrack(active: IjkMediaPlayer, trackIndex: Int): Boolean {
        if (trackIndex < 0) return false
        val tracks = runCatching { active.trackInfo }.getOrNull() ?: return false
        val track = tracks.getOrNull(trackIndex) ?: return false
        if (track.trackType != ITrackInfo.MEDIA_TRACK_TYPE_AUDIO) return false
        val haystack =
            "${track.language.orEmpty()} ${track.infoInline.orEmpty()}".lowercase(Locale.US)
        return isSpanishAudioHaystack(haystack)
    }

    private fun isSpanishAudioHaystack(haystack: String): Boolean =
        haystack.contains("spa") ||
            haystack.contains("esp") ||
            haystack.contains("spanish") ||
            haystack.contains("espanol") ||
            haystack.contains("espaÃ±ol") ||
            haystack.contains("latino") ||
            haystack.contains("latam") ||
            haystack.contains("castellano") ||
            Regex("""(^|[^a-z])es([^a-z]|$)""").containsMatchIn(haystack)

    private fun selectSubtitleTrack(trackId: String?) {
        val active = player ?: return
        // Remember Off as an explicit choice, and reject stale/invalid indexes
        // before deselecting a working track.
        subtitlePreference.select(trackId, subtitleChoices())
        val selected = subtitleTrackMaps().filter { it["selected"] == true }.map { it["id"].toString() }
        if (SubtitleSelectionState.alreadyExclusive(selected, trackId)) return
        val shouldPreservePosition = request?.isLive != true
        val anchorPosition = if (shouldPreservePosition) {
            safePosition()
        } else {
            0L
        }
        val wasPlaying = runCatching { active.isPlaying }.getOrDefault(false)
        val previousTimedText =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_TIMEDTEXT) }
                .getOrDefault(-1)
        val previousSubtitle =
            runCatching { active.getSelectedTrack(ITrackInfo.MEDIA_TRACK_TYPE_SUBTITLE) }
                .getOrDefault(-1)
        if (previousTimedText >= 0) runCatching { active.deselectTrack(previousTimedText) }
        if (previousSubtitle >= 0) runCatching { active.deselectTrack(previousSubtitle) }

        val index = trackId?.toIntOrNull()
        emit("subtitle_text", "text" to "")
        if (index != null) {
            active.selectTrack(index)
            if (shouldPreservePosition && anchorPosition > 0L) {
                runCatching {
                    prepareSeekTimeline(anchorPosition)
                    active.seekTo(anchorPosition)
                }
                    .onFailure {
                        SafePlaybackLog.w(TAG, "subtitle sync seek failed position=$anchorPosition", it)
                    }
            }
            if (wasPlaying) {
                runCatching { active.start() }
            }
        } else {
            emit("subtitle_text", "text" to "")
        }
        val serial = ++trackSelectionSerial
        main.postDelayed({
            if (serial != trackSelectionSerial || active !== player) return@postDelayed
            emitTracksChanged()
            SafePlaybackLog.i(
                TAG,
                "subtitle selected index=${index ?: -1} preserved=$shouldPreservePosition " +
                    "position=$anchorPosition",
            )
        }, 150L)
    }

    private fun emitTracksChanged() {
        val audioTracks = trackMaps(ITrackInfo.MEDIA_TRACK_TYPE_AUDIO)
        val subtitleTracks = subtitleTrackMaps()
        emit(
            "tracks_changed",
            "audioTracks" to audioTracks,
            "subtitleTracks" to subtitleTracks,
            "diagnostics" to diagnostics(),
        )
        SafePlaybackLog.i(
            TAG,
            "tracks audio=${trackSummary(audioTracks)} " +
                "subtitles=${trackSummary(subtitleTracks)}",
        )
    }

    private fun trackSummary(tracks: List<Map<String, Any?>>): String =
        tracks.joinToString(prefix = "[", postfix = "]") { track ->
            val selected = if (track["selected"] == true) "*" else ""
            "${track["id"]}:${track["language"]}$selected"
        }

    private fun rawIjkPosition(): Long =
        runCatching { player?.currentPosition ?: 0L }
            .getOrDefault(0L)
            .coerceAtLeast(0L)

    private fun prepareSeekTimeline(position: Long, rawPosition: Long = rawIjkPosition()) {
        // Public seeks and track changes must use the same absolute media
        // position. Some RK devices expose a clock relative to the last seek.
        seekTimelineTargetMs = position
        seekTimelineRawAtRequestMs = rawPosition
        seekTimelineOffsetMs = position - rawPosition
        seekTimelineDecisionUntilMs = SystemClock.uptimeMillis() + 5_000L
        seekTimelineResetDetected = false
        seekTimelineObservedAbsolute = false
    }

    private fun safePosition(): Long {
        // Retain the user checkpoint while covered/muted, without claiming it
        // has rendered. Diagnostics expose the uncorrected clock separately.
        exactResumeSeekGate?.let { return it.targetMs }
        val rawPosition = rawIjkPosition()
        if (!prepared && request != null) {
            // PREPARING has no valid native clock yet. A timeout, pause or
            // Surface loss here must retain Continue Watching, not save zero.
            return PlaybackCheckpoint.resolve(
                prepared = false,
                measuredMs = rawPosition,
                queuedMs = recoveryPositionMs ?: resumeState.reopenPositionMs,
                bookmarkMs = request?.startPositionMs ?: 0L,
            )
        }
        val target = seekTimelineTargetMs
        if (target < 0L) return rawPosition

        val now = SystemClock.uptimeMillis()
        val clearlyRelative =
            target > SEEK_RELATIVE_CLOCK_MAX_MS * 2L &&
                rawPosition <= SEEK_RELATIVE_CLOCK_MAX_MS &&
                rawPosition + SEEK_RELATIVE_CLOCK_MAX_MS < target
        // RK35xx puede mantener el destino absoluto varios segundos y despues
        // reiniciar el reloj a cero. No se elimina la traduccion durante esta
        // pelicula: se decide dinamicamente entre reloj absoluto y relativo.
        if (!seekTimelineResetDetected &&
            now <= seekTimelineDecisionUntilMs &&
            kotlin.math.abs(rawPosition - target) <= SEEK_ABSOLUTE_TOLERANCE_MS
        ) {
            seekTimelineObservedAbsolute = true
        }
        if (seekTimelineObservedAbsolute) {
            if (!clearlyRelative) {
                // En una linea absoluta IJK puede devolver durante una muestra
                // el PTS previo al seek. Eso no es un reinicio: conservar raw
                // evita sumar target+raw y duplicar la posicion (14 -> 28 min).
                return rawPosition
            }
            // El reloj llego al destino y luego volvio a una linea de tiempo
            // relativa. Desde aqui el modo relativo queda fijado para evitar
            // confundirlo con el destino cuando vuelva a alcanzar ese numero.
            seekTimelineObservedAbsolute = false
            seekTimelineOffsetMs = target
            seekTimelineResetDetected = true
            SafePlaybackLog.i(
                TAG,
                "seek clock switched to relative raw=${rawPosition}ms target=${target}ms",
            )
        }

        if (!seekTimelineResetDetected && now > seekTimelineDecisionUntilMs) {
            if (clearlyRelative) {
                // Nunca se observo el destino y el contador esta cerca de
                // cero: este build usa una linea relativa desde el seek.
                seekTimelineOffsetMs = target
                seekTimelineResetDetected = true
                SafePlaybackLog.i(
                    TAG,
                    "seek clock locked relative raw=${rawPosition}ms " +
                        "target=${target}ms offset=${seekTimelineOffsetMs}ms",
                )
            } else {
                // Si el contador sigue en la zona absoluta, no inventar una
                // traduccion. Esto tambien cubre un seek rechazado por la
                // fuente sin provocar saltos de varios minutos en Flutter.
                seekTimelineObservedAbsolute = true
                seekTimelineOffsetMs = 0L
                SafePlaybackLog.i(
                    TAG,
                    "seek clock locked absolute raw=${rawPosition}ms target=${target}ms",
                )
                return rawPosition
            }
        } else if (!seekTimelineResetDetected &&
            clearlyRelative &&
            rawPosition + 2_000L < seekTimelineRawAtRequestMs
        ) {
            // Un seek hacia atras puede reiniciar a cero antes de alcanzar una
            // muestra cercana al destino. En ese caso la base es el destino.
            seekTimelineOffsetMs = target
            seekTimelineResetDetected = true
        }
        return (rawPosition + seekTimelineOffsetMs).coerceAtLeast(0L)
    }

    private fun resetSeekTimelineCorrection() {
        seekTimelineTargetMs = -1L
        seekTimelineRawAtRequestMs = 0L
        seekTimelineOffsetMs = 0L
        seekTimelineDecisionUntilMs = 0L
        seekTimelineResetDetected = false
        seekTimelineObservedAbsolute = false
    }

    private fun safeDuration(): Long =
        runCatching { player?.duration ?: durationMs }.getOrDefault(durationMs).coerceAtLeast(0L)

    private fun isCurrent(openGeneration: Int, mediaPlayer: IMediaPlayer): Boolean =
        openGeneration == generation.get() && mediaPlayer === player

    private fun stopInternal(clearRequest: Boolean) {
        main.removeCallbacks(firstFrameWatchdog)
        main.removeCallbacks(bufferingWatchdog)
        trackSelectionSerial++
        seekRenderSerial++
        requestWaitingForSurface = false
        pendingMedia3Resume = null
        requestSurfaceWaitSequence++
        val activeRequest = request
        if (!openResultDelivered && activeRequest != null) {
            openResultDelivered = true
            activeRequest.resultCompleted = true
            activeRequest.result.success(
                openResult(
                    success = false,
                    openedUrl = null,
                    reasonCode = "cancelled",
                    reasonMessage = "Sesion anterior cerrada",
                ),
            )
        }
        releasePlayer(
            advanceGeneration = true,
            replacement = !clearRequest,
        )
        request = null
        recoveryPositionMs = null
        resumeState.reset()
        if (clearRequest) {
            currentUrl = null
        }
        emit("buffering", "buffering" to false)
        emit("playing_state", "value" to false)
    }

    private fun releasePlayer(
        advanceGeneration: Boolean,
        replacement: Boolean = true,
    ): Boolean {
        clearExactResumeSeek()
        if (advanceGeneration) generation.incrementAndGet()
        main.removeCallbacks(firstFrameWatchdog)
        main.removeCallbacks(bufferingWatchdog)
        val old = player
        val oldHadStarted = prepared || firstFrameRendered
        player = null
        prepared = false
        firstFrameRendered = false
        resetVideoFrameProbe()
        runCatching { old?.setOnPreparedListener(null) }
        runCatching { old?.setOnInfoListener(null) }
        runCatching { old?.setOnErrorListener(null) }
        runCatching { old?.setOnCompletionListener(null) }
        runCatching { old?.setOnVideoSizeChangedListener(null) }
        runCatching { old?.setOnSeekCompleteListener(null) }
        runCatching { old?.setOnTimedTextListener(null) }
        runCatching { old?.setOnNativeInvokeListener(null) }
        // setDisplay toca el SurfaceHolder de Android: desvincularlo en el
        // hilo principal evita bloqueos entre SurfaceView y el hilo de
        // liberación en algunos firmwares Unisoc.
        runCatching { old?.setDisplay(null) }
        runCatching { old?.setSurface(null) }
        val oldWasLive = request?.isLive == true
        if (oldWasLive) {
            val shutdownCount = streamSocketGuard.shutdownTracked()
            SafePlaybackLog.i(TAG, "stream socket shutdown before release count=$shutdownCount")
        } else {
            streamSocketGuard.clear()
        }
        if (old != null) {
            val releaseId = ++releaseSequence
            val task = NativeReleaseTask(releaseId, old, oldHadStarted, replacement)
            nativeReleases[releaseId] = task
            executeNativeRelease(task)
        }
        return old != null
    }

    private fun executeNativeRelease(task: NativeReleaseTask) {
        nativeReleaseGate.begin(task.id)
        val attempt = ++task.attempt
        val startedAt = SystemClock.uptimeMillis()
        SafePlaybackLog.i(TAG, "session native release scheduled id=${task.id} replacement=${task.replacement}")
        main.postDelayed({
            if (task.attempt == attempt && nativeReleaseGate.isRunning(task.id)) {
                SafePlaybackLog.w(TAG, "session release still pending id=${task.id}; waiting for native close")
                emit("diagnostic", "kind" to "native_release_wait", "releaseId" to task.id)
            }
        }, NATIVE_RELEASE_DRAIN_TIMEOUT_MS)
        main.postDelayed({
            if (task.attempt == attempt && nativeReleaseGate.isRunning(task.id)) {
                // Fail the UI operation, not the safety gate. The worker still
                // owns this decoder; never open a replacement based on a timer.
                nativeReleaseGate.markPending(task.id)
                reportReleaseFailure("native_release_pending")
                drainAfterReleaseActionsIfReady()
            }
        }, NATIVE_RELEASE_REPORT_TIMEOUT_MS)
        releaseExecutor.execute {
            SafePlaybackLog.i(TAG, "release id=${task.id} step=volume_begin")
            runCatching { task.player.setVolume(0f, 0f) }
            SafePlaybackLog.i(TAG, "release id=${task.id} step=volume_end")
            if (task.hadStarted && !task.replacement) {
                SafePlaybackLog.i(TAG, "release id=${task.id} step=stop_begin")
                runCatching { task.player.stop() }
                SafePlaybackLog.i(TAG, "release id=${task.id} step=stop_end")
            }
            SafePlaybackLog.i(TAG, "release id=${task.id} step=release_begin")
            val result = runCatching { task.player.release() }
            result.exceptionOrNull()?.let { SafePlaybackLog.e(TAG, "native release failed id=${task.id}", it) }
            main.post {
                nativeReleaseGate.complete(task.id, if (result.isFailure) "native_release_failed" else null)
                if (result.isSuccess) nativeReleases.remove(task.id)
                val elapsed = SystemClock.uptimeMillis() - startedAt
                SafePlaybackLog.i(TAG, "session release completed id=${task.id} success=${result.isSuccess} elapsed=${elapsed}ms pending=$releasesInFlight")
                emit("diagnostic", "kind" to "native_release_result", "releaseId" to task.id,
                    "success" to result.isSuccess, "elapsedMs" to elapsed)
                if (result.isFailure) reportReleaseFailure("native_release_failed")
                drainAfterReleaseActionsIfReady()
            }
        }
    }

    /** A new user action may retry a failed release, never a still-running one. */
    private fun retryFailedNativeReleases() {
        nativeReleases.values.filter { nativeReleaseGate.canRetry(it.id) }
            .toList().forEach(::executeNativeRelease)
    }

    private fun releaseFailureMessage(code: String): String =
        if (code == "native_release_pending") "El cierre sigue en curso. Intenta de nuevo en unos segundos."
        else "No se pudo cerrar la reproduccion anterior. Intenta de nuevo."

    private fun reportReleaseFailure(code: String) {
        pendingSurfaceOpen?.let { pending ->
            pendingSurfaceOpen = null
            pendingSurfaceOpenSequence++
            pending.result.success(openResult(false, null, code, releaseFailureMessage(code)))
        }
        val activeRequest = request
        if (!openResultDelivered && activeRequest != null && !activeRequest.resultCompleted) {
            activeRequest.resultCompleted = true
            openResultDelivered = true
            activeRequest.result.success(openResult(false, null, code, releaseFailureMessage(code)))
        }
        emit("loading", "buffering" to false)
        emit("buffering", "buffering" to false)
        emit("playing_state", "value" to false)
        emit("error", "code" to code, "message" to releaseFailureMessage(code),
            "fallbackRecommended" to false, "retryable" to true, "diagnostics" to diagnostics())
    }

    private fun runAfterReleaseDrain(
        onFailure: (String) -> Unit = ::reportReleaseFailure,
        action: () -> Unit,
    ) {
        // Wait for the actual native release, not an estimated server-panel
        // refresh. A fixed sleep neither proves closure nor prevents stale XUI
        // counters; it only delays a player whose previous socket is closed.
        val failure = nativeReleaseGate.blockedReason
        if (failure != null) {
            onFailure(failure)
        } else if (nativeReleaseGate.isDrained) {
            action()
        } else {
            afterReleaseActions.add(ReleaseDrainAction(action, onFailure))
            drainAfterReleaseActionsIfReady()
        }
    }

    private fun drainAfterReleaseActionsIfReady() {
        if (afterReleaseActions.isEmpty()) return
        val failure = nativeReleaseGate.blockedReason
        if (failure == null && !nativeReleaseGate.isDrained) return
        val actions = afterReleaseActions.toList()
        afterReleaseActions.clear()
        actions.forEach { pending ->
            runCatching {
                if (failure != null) pending.onFailure(failure) else pending.action()
            }.onFailure {
                SafePlaybackLog.e(TAG, "post-release action failed", it)
            }
        }
    }

    private data class NativeReleaseTask(
        val id: Long,
        val player: IjkMediaPlayer,
        val hadStarted: Boolean,
        val replacement: Boolean,
        var attempt: Int = 0,
    )

    private data class ReleaseDrainAction(val action: () -> Unit, val onFailure: (String) -> Unit)

    private fun normalizeResizeMode(mode: String?): String = when (mode) {
        "fill", "match_parent" -> "match_parent"
        "aspect_fill" -> "aspect_fill"
        "16:9", "16_9" -> "16_9"
        "4:3", "4_3" -> "4_3"
        else -> "fit"
    }

    private fun prefersSoftwareDecoder(
        activeRequest: OpenRequest,
    ): Boolean {
        if (decoderMode == "software") return true
        if (decoderMode == "hardware") return false
        // Automático replica la prioridad de IPTV_INSP: MediaCodec primero.
        // Solo el stream que ya demostro no entregar cuadros se abre mediante
        // FFmpeg; los demas vuelven a intentar hardware.
        return activeRequest.urls.any {
            softwareCompatibility.contains(streamCompatibilityKey(it), SystemClock.uptimeMillis())
        }
    }

    private fun activeDecoderLabel(): String = when {
        exoActive() -> "mediacodec_media3"
        actualVideoDecoder == IjkMediaPlayer.FFP_PROPV_DECODER_MEDIACODEC -> "mediacodec"
        actualVideoDecoder == IjkMediaPlayer.FFP_PROPV_DECODER_AVCODEC -> "software"
        else -> if (forceSoftwareDecoder) "software_pending" else "hardware_pending"
    }

    private fun normalizeDecoderMode(mode: String?): String = when (mode) {
        "hardware" -> "hardware"
        "software" -> "software"
        else -> "auto"
    }

    private fun normalizeLiveBufferMode(mode: String?): String = when (mode) {
        "low_latency" -> "low_latency"
        "stable" -> "stable"
        else -> "balanced"
    }

    private fun sanitizeSubtitle(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        return raw
            .replace(Regex("""\{[^\}]*\}"""), "")
            .replace("\\N", "\n")
            .replace("\\n", "\n")
            .replace(Regex("""<[^>]+>"""), "")
            .trim()
    }

    private fun sourceProfile(source: String): String {
        val path = runCatching { Uri.parse(source).path.orEmpty().lowercase(Locale.US) }
            .getOrDefault(source.lowercase(Locale.US))
        return when {
            path.endsWith(".ts") -> "ts"
            path.endsWith(".m3u8") -> "hls"
            else -> "direct"
        }
    }

    private fun streamCompatibilityKey(source: String): String {
        val uri = runCatching { Uri.parse(source.trim()) }.getOrNull()
        val host = uri?.host.orEmpty().lowercase(Locale.US)
        val port = uri?.port?.takeIf { it > 0 } ?: -1
        val path = uri?.path.orEmpty()
            .replace(Regex("""\.(ts|m3u8)$""", RegexOption.IGNORE_CASE), "")
        return "$host:$port$path"
    }

    private fun isProblematicTv(): Boolean {
        val context = appContext ?: return false
        val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
        val values = listOf(
            Build.MANUFACTURER,
            Build.MODEL,
            Build.BOARD,
            Build.HARDWARE,
            Build.DEVICE,
            Build.BRAND,
        ).joinToString(" ").lowercase(Locale.US)
        val knownLowEnd = listOf(
            "tcl",
            "realtek",
            "rtk",
            "mediatek",
            "mtk",
            "amlogic",
            "mali",
            "changhong",
            "beyondtv",
            "smart tv",
        ).any(values::contains)
        return knownLowEnd ||
            mode == Configuration.UI_MODE_TYPE_TELEVISION ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    private fun set(player: IjkMediaPlayer, category: Int, name: String, value: Long) {
        runCatching { player.setOption(category, name, value) }
            .onFailure { SafePlaybackLog.w(TAG, "option $name=$value failed", it) }
    }

    private fun set(player: IjkMediaPlayer, category: Int, name: String, value: Int) =
        set(player, category, name, value.toLong())

    private fun set(player: IjkMediaPlayer, category: Int, name: String, value: String) {
        runCatching { player.setOption(category, name, value) }
            .onFailure { SafePlaybackLog.w(TAG, "option $name failed", it) }
    }

    private fun diagnostics(): Map<String, Any?> = mapOf(
        "engine" to "NEXOVIDEO",
        "url" to PlaybackDiagnostics.source(currentUrl),
        "streamIdentity" to PlaybackDiagnostics.streamIdentity(currentUrl),
        "operationSerial" to operationSerial,
        "generation" to generation.get(),
        "live" to (request?.isLive == true),
        "contentType" to (request?.contentType ?: ""),
        "candidateIndex" to candidateCursor,
        "sourceProfile" to sourceProfile(currentUrl ?: ""),
        "decoder" to activeDecoderLabel(),
        "videoCodec" to actualVideoCodec,
        "manufacturer" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "androidSdk" to Build.VERSION.SDK_INT,
        "surfaceValid" to hasValidRenderSurface(),
        "decoderMode" to decoderMode,
        "liveBufferMode" to liveBufferMode,
        "prepared" to prepared,
        "firstFrame" to firstFrameRendered,
        "resumeSeekPending" to (exactResumeSeekGate != null),
        "resumeSeekTargetMs" to exactResumeSeekGate?.targetMs,
        "resumeSeekCompletionPositionMs" to exactResumeSeekGate?.completionPositionMs,
        "resumeSeekRawClockMs" to if (exactResumeSeekGate != null) rawIjkPosition() else null,
        "resumePresentationBlocked" to resumePresentationBlocked,
        "resumePrimeRetryUsed" to resumeDecoderPriming.retryUsed,
        "resumePrimeActive" to resumeDecoderPriming.active,
        "adaptiveLiveSpeedEnabled" to liveCatchUpAllowedForPlayer,
        "requestedPlaybackSpeed" to liveLatencyRequestedSpeed,
        "playbackClockRatio" to playbackRateHealth.measuredRatio,
        "normalRateRecoveryUsed" to normalRateRecoveryUsed,
        "openElapsedMs" to
            if (openStartedAtMs > 0L) SystemClock.uptimeMillis() - openStartedAtMs else 0L,
        "preparedElapsedMs" to
            if (preparedAtMs > 0L && openStartedAtMs > 0L) preparedAtMs - openStartedAtMs else 0L,
        "videoWidth" to videoWidth,
        "videoHeight" to videoHeight,
        "videoSarNum" to videoSarNum,
        "videoSarDen" to videoSarDen,
        "surfaceBufferWidth" to surfaceBufferWidth,
        "surfaceBufferHeight" to surfaceBufferHeight,
        "resizeMode" to resizeMode,
        "videoOutputFps" to videoOutputFps,
        "videoDecodeFps" to videoDecodeFps,
        "videoCachedDurationMs" to videoCachedDurationMs,
        "activeTrackedStreamConnections" to streamSocketGuard.activeTrackedCount(),
        "maxTrackedStreamConnections" to streamSocketGuard.maxTrackedCount(),
        "streamConnectionsTracked" to streamSocketGuard.isTrackingNativeSockets(),
        "releasesInFlight" to releasesInFlight,
        "releaseBlockedReason" to nativeReleaseGate.blockedReason,
        "videoFrameProbeAgeMs" to
            if (frameProbeLastSuccessAtMs > 0L) {
                SystemClock.uptimeMillis() - frameProbeLastSuccessAtMs
            } else {
                -1L
            },
        "lastError" to lastError,
    )

    private fun emit(event: String, vararg values: Pair<String, Any?>) {
        val payload = linkedMapOf<String, Any?>("event" to event)
        values.forEach { payload[it.first] = it.second }
        addEventIdentity(payload)
        main.post { events?.success(payload) }
    }

    // Variante para el delegado Exo (recibe el mapa ya armado).
    internal fun emitMap(event: String, values: Map<String, Any?>) {
        val payload = linkedMapOf<String, Any?>("event" to event)
        payload.putAll(values)
        addEventIdentity(payload)
        main.post { events?.success(payload) }
    }

    private fun addEventIdentity(payload: MutableMap<String, Any?>) {
        // Snapshot at emission, not when the posted delivery eventually runs.
        payload["operationSerial"] = operationSerial
        payload["generation"] = generation.get()
        payload["streamIdentity"] = PlaybackDiagnostics.streamIdentity(currentUrl)
    }

    private fun openResult(
        success: Boolean,
        openedUrl: String?,
        reasonCode: String?,
        reasonMessage: String?,
    ): Map<String, Any?> = mapOf(
        "success" to success,
        "openedUrl" to openedUrl,
        "engine" to "NEXOVIDEO",
        "reasonCode" to reasonCode,
        "reasonMessage" to reasonMessage?.let(PlaybackDiagnostics::redact),
        "fallbackRecommended" to false,
        "diagnostics" to diagnostics(),
    )

    private data class OpenRequest(
        val urls: List<String>,
        val headers: Map<String, String>,
        val isLive: Boolean,
        val contentType: String,
        val startPositionMs: Long,
        val allowLiveCatchUp: Boolean = false,
        val allowMedia3ResumeFallback: Boolean = true,
        val result: MethodChannel.Result,
        val requestedAtMs: Long = SystemClock.uptimeMillis(),
        var resultCompleted: Boolean = false,
    )

    private data class PendingMedia3Resume(val serial: Long, val url: String, val targetMs: Long)

    private data class PendingSurfaceOpen(
        val call: MethodCall,
        val result: MethodChannel.Result,
        val sequence: Long,
    )
}
