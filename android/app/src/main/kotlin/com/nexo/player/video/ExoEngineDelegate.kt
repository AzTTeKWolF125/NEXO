package com.nexo.player.video

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.PlayerId
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.DefaultAllocator
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.extractor.DefaultExtractorsFactory
import java.util.concurrent.atomic.AtomicBoolean

/// Motor de video Media3/ExoPlayer con configuracion profesional para IPTV.
///
/// Objetivos de diseno:
///  - Apertura rapida (< 2 s): el reproductor arranca en cuanto tiene un
///    pequeño colchon (bufferForPlayback bajo), sin sondear el contenedor
///    mas de lo necesario.
///  - Baja latencia en vivo: buffers pequeños + recorte del colchon de
///    reproduccion, y ajuste fino de velocidad (+2%) cuando el buffer crece,
///    para acercarse al borde en vivo sin cortes (mismo principio que usan
///    los reproductores IPTV comerciales sobre MPEG-TS progresivo).
///  - VOD fluido: buffers amplios para seek y estabilidad.
///  - Cierre inmediato al cambiar de canal: release() es sincrono.
///  - Tolerancia a streams inestables: decoder fallback + renderers de
///    extension (ffmpeg audio AC3/EAC3/DTS) + politica de reintentos corta.
@UnstableApi
class ExoEngineDelegate(
    private val context: Context,
    private val emit: (String, Map<String, Any?>) -> Unit,
) {
    companion object {
        private const val TAG = "NexoExoEngine"

        // --- LoadControl VIVO: colchon minimo, arranque agresivo ---
        // Media3 EXIGE minBuffer >= bufferForPlayback y minBuffer >=
        // bufferForPlaybackAfterRebuffer. Un colchon de 4-12 s sigue siendo de
        // baja latencia, pero evita los rebuffers de 0.5-1 s observados por
        // Wi-Fi en tablets Unisoc. El arranque conserva 1.2 s y no hace mas
        // lento el primer cuadro; tras un corte exige 3 s para no recortar.
        private const val LIVE_MIN_BUFFER_MS = 4_000
        private const val LIVE_MAX_BUFFER_MS = 12_000
        // Colchon de arranque 1.2s: con 600ms el box debil hacia un
        // micro-rebuffer inmediato ("pasmado" 2-3s al abrir) porque empezaba
        // sin margen; 1.2s arranca suave sin frenar el zapping (el primer
        // frame se pinta igual en cuanto llega el keyframe). Tras corte, 2s.
        private const val LIVE_BUFFER_FOR_PLAYBACK_MS = 1_200
        private const val LIVE_BUFFER_AFTER_REBUFFER_MS = 3_000

        // Si el buffer en vivo (TS progresivo) se aleja del borde, se acelera
        // en dos niveles para volver al vivo sin que se note; cerca del borde,
        // 1x. El nivel alto (5%) drena rapido el burst inicial del panel (el
        // culpable del retraso de 20-30s frente al reloj) y Media3 corrige el
        // tono del audio sin forzar al decoder de una tablet de gama baja.
        private const val LIVE_CATCHUP_TIER1_MS = 5_000L
        private const val LIVE_CATCHUP_TIER1_SPEED = 1.03f
        private const val LIVE_CATCHUP_TIER2_MS = 10_000L
        // 1.10x puede forzar descartes visibles en decoders Unisoc modestos.
        // 1.05x conserva el acercamiento al vivo sin producir microtirones.
        private const val LIVE_CATCHUP_TIER2_SPEED = 1.05f
        private const val LIVE_CATCHUP_RELEASE_MS = 3_000L
        private const val MICRO_STALL_SAMPLES = 2
        private const val CATCHUP_SUPPRESSION_AFTER_MICRO_STALL_MS = 30_000L

        // HLS en vivo (canales que caen a .m3u8 cuando su .ts esta caido):
        // sin esto Media3 arranca a 3 segmentos del borde (~30s con segmentos
        // de 10s). Se fija el objetivo a 12s y se deja que Media3 ajuste la
        // velocidad solo (catchup automatico de HLS).
        private const val HLS_LIVE_TARGET_OFFSET_MS = 12_000L
        // Catch-up de HLS SUAVE: max 1.03x. Con 1.08x, tras un rebuffer el
        // reproductor aceleraba de golpe para alcanzar el borde y se sentia el
        // "salto de 20s adelante" (rubber-banding). 1.03 recupera sin que se
        // note; el salto atras lo mata la recuperacion suave (salto al borde).
        private const val HLS_LIVE_MIN_SPEED = 0.98f
        private const val HLS_LIVE_MAX_SPEED = 1.03f

        // Reintentos de carga (segmento/manifiesto/chunk) que ExoPlayer hace
        // INTERNAMENTE antes de lanzar un error fatal. En vivo, la fuente del
        // panel tiene micro-cortes; con 1 solo reintento (antes) cualquier hipo
        // se volvia error fatal -> reconstruccion -> conexion nueva (fantasma)
        // + rebote. Con 6 reintentos y backoff corto, ExoPlayer absorbe el
        // hipo y sigue reproduciendo sin cortar ni reconectar.
        private const val LIVE_LOAD_RETRY_COUNT = 4
        private const val VOD_LOAD_RETRY_COUNT = 3

        // Recuperacion SUAVE en vivo: ante un error de red (IO) o un stall en
        // HLS, primero se re-prepara el MISMO reproductor y se salta al borde
        // en vivo (sin destruir el player ni abrir una conexion nueva). Solo
        // si la via suave falla se escala a reconstruccion completa. Esto
        // elimina las conexiones fantasma y el rebote.
        private const val MAX_SOFT_LIVE_RETRIES = 3
        // Tras una recuperacion, la reproduccion debe mantenerse sana este
        // tiempo para "ganarse" el reinicio del cupo de reintentos. Sin esto,
        // una fuente intermitente que alcanza READY un instante y vuelve a
        // fallar reiniciaria el contador cada vez y reintentaria por siempre.
        private const val HEALTHY_RESET_MS = 15_000L

        // Buffers para HLS en vivo: el maxBuffer debe superar el tamano de
        // segmento (8-11s tipicos en XUI) o el loader entra en ciclos de
        // carga/pausa que congelan el arranque.
        private const val HLS_MIN_BUFFER_MS = 5_000
        private const val HLS_MAX_BUFFER_MS = 24_000
        // Arranque HLS agil (paridad con Smarters, 1-2s): basta 1.2s de
        // colchon para empezar; tras un corte, 3s para no re-cortar.
        private const val HLS_BUFFER_FOR_PLAYBACK_MS = 1_200
        private const val HLS_BUFFER_AFTER_REBUFFER_MS = 3_000

        // Zapping por reutilizacion: tras muchas reutilizaciones seguidas
        // algunos AudioTrack de TV boxes quedan mudos; se refresca el player
        // completo cada tantas reutilizaciones como salvaguarda.
        private const val MAX_REUSES_BEFORE_REFRESH = 12

        // --- LoadControl VOD: amplio para seek y estabilidad ---
        private const val VOD_MIN_BUFFER_MS = 15_000
        private const val VOD_MAX_BUFFER_MS = 50_000
        private const val VOD_BUFFER_FOR_PLAYBACK_MS = 2_000
        private const val VOD_BUFFER_AFTER_REBUFFER_MS = 4_000
        private const val MAX_RESUME_RANGE_DIAGNOSTICS = 8

        // Watchdog de stall (vivo Y VOD). SOLO actua cuando la reproduccion
        // esta REALMENTE congelada (ni reloj ni frames avanzan); durante
        // reproduccion sana los frames avanzan siempre, asi que NUNCA corta sin
        // motivo. Dos umbrales para no interrumpir un buffering breve normal:
        //  - READY pero nada avanza => el decoder cree estar listo pero no
        //    pinta: decoder HW trabado (el "imagen pasmada sin audio ni video
        //    tras un rato" en TV boxes). Se recupera pronto (8 s).
        //  - BUFFERING y nada llega => el servidor/red dejo de entregar datos.
        //    Se espera mas (16 s) para no cortar un rebuffer breve que se
        //    recupera solo; pasado ese tiempo es un corte real de servidor/red.
        private const val READY_STALL_TIMEOUT_MS = 8_000L
        private const val BUFFERING_STALL_TIMEOUT_MS = 16_000L
        // Caso distinto: el reloj/audio siguen avanzando pero MediaCodec deja
        // de entregar cuadros. Fue el fallo observado tras 10-15 minutos en
        // Unisoc. Una escena estatica sigue generando buffers renderizados, por
        // lo que 3.5 s sin ningun cuadro es un decoder realmente trabado.
        private const val VIDEO_ONLY_STALL_TIMEOUT_MS = 3_500L
        private const val VIDEO_PIPELINE_RESET_TIMEOUT_MS = 5_000L

        // --- Recuperacion en vivo ACOTADA (anti-runaway) ---
        // Si un canal en vivo se cae (el servidor devuelve la "X" de XUI,
        // agota conexiones o la fuente queda offline), re-preparar el MISMO
        // stream muerto en bucle sin freno martilla al servidor: un panel
        // Xtream limita conexiones por cuenta y un lazo de reconexion continuo
        // (p. ej. tras dejar un canal caido un par de horas) puede agotar el
        // slot o bloquear la IP, y entonces NINGUN canal abre (todo en negro).
        // Por eso se limita el numero de reintentos y se separan con backoff;
        // al agotarlos se cierra la conexion (stop) y se reporta el error en
        // vez de seguir reintentando indefinidamente.
        private const val MAX_LIVE_RECOVERY_ATTEMPTS = 5
        private const val LIVE_RECOVERY_BASE_DELAY_MS = 1_000L
        private const val LIVE_RECOVERY_MAX_DELAY_MS = 8_000L

        // Timeout de apertura (conexion que no entrega NADA): en vivo se pasa
        // rapido al siguiente candidato (.m3u8 suele funcionar cuando el .ts
        // esta caido); en VOD se da mas margen (archivos grandes). Si al
        // vencer SI hay datos llegando (canal pesado decodificando), se
        // extiende en vez de fallar; solo el silencio total avanza candidato.
        private const val OPEN_TIMEOUT_LIVE_TS_MS = 3_000L
        private const val OPEN_TIMEOUT_LIVE_HLS_MS = 6_000L
        private const val OPEN_TIMEOUT_VOD_MS = 20_000L
        private const val OPEN_TIMEOUT_VOD_MAX_EXTENSIONS = 2

        // TS es una conexion continua y puede fallar rapido. HLS, en cambio,
        // descarga manifiestos y segmentos de hasta ~10 s: aplicarle el mismo
        // read-timeout de 3 s y Connection: close a CADA peticion provoca los
        // cortes periodicos observados en Animal Planet. Smarters mantiene la
        // sesion HTTP HLS reutilizable y tolera la duracion real del segmento.
        private const val TS_HTTP_CONNECT_TIMEOUT_MS = 3_000
        private const val TS_HTTP_READ_TIMEOUT_MS = 8_000
        private const val HLS_HTTP_CONNECT_TIMEOUT_MS = 5_000
        private const val HLS_HTTP_READ_TIMEOUT_MS = 15_000
        private const val VOD_HTTP_CONNECT_TIMEOUT_MS = 8_000
        private const val VOD_HTTP_READ_TIMEOUT_MS = 30_000
    }

    private val main = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private val subtitlePreference = SubtitlePreference()
    private var surface: Surface? = null
    private var isLive = false
    private var firstFrameEmitted = false
    private var openStartedAtMs = 0L
    private var openResult: ((Boolean, String?) -> Unit)? = null
    private val openResultDone = AtomicBoolean(true)
    private var catchUpActive = false
    private var liveRecoveryAttempts = 0
    private var softLiveRetries = 0
    private var lastRecoveryAtMs = 0L
    private var pendingRecovery: Runnable? = null
    private var videoPipelineResetWatchdog: Runnable? = null
    private var videoPipelineResetInProgress = false
    private var videoPipelineResetStartedAtMs = 0L
    private var openTimeout: Runnable? = null
    private var videoPresentationTimeout: Runnable? = null
    private var pendingStartPositionMs = 0L
    private var exactResumeOpenTimeoutMs: Long? = null
    private val verifiesResumePosition: Boolean get() = exactResumeOpenTimeoutMs != null
    private var lastProgressPositionMs = 0L
    private var lastProgressAtMs = 0L
    // Frames de video efectivamente renderizados (para detectar decoder trabado
    // con reloj corriendo). -1 = aun sin dato.
    private var lastRenderedFrames = -1L
    private var lastFramesAtMs = 0L
    private var microProbeLastFrames = -1L
    private var microProbeLastPositionMs = -1L
    private var consecutiveMicroStallSamples = 0
    private var catchUpSuppressedUntilMs = 0L
    private var bufferingStartedAtMs = 0L
    // UA/headers/URL del stream actual: para el zapping-reuse y para la
    // recuperacion dura (reconstruir el player con la misma URL, decoder nuevo).
    private var currentUserAgent = ""
    private var currentHeaders: Map<String, String> = emptyMap()
    private var currentUrl = ""
    private var failedReleasePlayer: ExoPlayer? = null
    // Cuantas veces se reutilizo el player sin reconstruirlo (salvaguarda de
    // audio) y si el player actual se construyo con perfil HLS (los buffers
    // de HLS y TS difieren; si el formato cambia, no se reutiliza).
    private var reuseCount = 0
    private var builtForHls = false

    // Algunos MediaCodec C2 de Unisoc se bloquean despues de varios minutos
    // si la velocidad cambia repetidamente entre 1.00x/1.03x/1.05x. Smarters
    // mantiene el reloj del decoder a 1.00x; conservar esa misma politica en
    // estos chips evita el patron observado de audio vivo + imagen congelada.
    private val requiresStableOneXPlayback: Boolean by lazy {
        buildString {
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
        }.lowercase().let {
            "unisoc" in it || "spreadtrum" in it || "ums9230" in it
        }
    }

    private fun isHlsUrl(url: String): Boolean =
        url.substringBefore('?').lowercase().endsWith(".m3u8")

    // Espejo de los logs nativos hacia Dart -> registro persistente
    // (nexo_log.txt). El logcat de los TV boxes rota en minutos y los
    // eventos del motor se perdian justo cuando el usuario reportaba un fallo.
    private fun diag(kind: String, detail: String) {
        emit("diagnostic", mapOf("kind" to kind, "reason" to PlaybackDiagnostics.redact(detail)))
    }

    private val ticker = object : Runnable {
        override fun run() {
            val current = player ?: return
            emit(
                "position",
                mapOf(
                    "position" to position(),
                    "duration" to (current.duration.takeIf { it > 0 } ?: 0L),
                ),
            )
            maybeAdjustLiveSpeed(current)
            maybeDetectStall(current)
            main.postDelayed(this, 500L)
        }
    }

    // Watchdog de stall (vivo y VOD). Se dispara cuando el reproductor deberia
    // estar reproduciendo pero NO avanza: ni el reloj (posicion) ni el video
    // (frames renderizados). Detecta tanto el "colgado sin error" del servidor
    // como el decoder HW trabado tras horas (frames congelados con el reloj
    // corriendo). En ambos casos se hace recuperacion dura (reconstruir el
    // player -> decoder nuevo), como cambiar de canal a mano.
    private fun maybeDetectStall(exo: ExoPlayer) {
        if (pendingRecovery != null) return // ya hay una recuperacion en curso
        // Apertura aun sin resolver: esa fase tiene su propio timeout (flujo de
        // apertura + timeout del lado Dart); el watchdog solo vigila streams
        // que YA estaban reproduciendo.
        if (!openResultDone.get()) return
        if (!exo.playWhenReady) { // pausa manual: no es un stall
            resetStallTracking()
            return
        }
        val state = exo.playbackState
        if (state != Player.STATE_READY && state != Player.STATE_BUFFERING) return
        val now = SystemClock.uptimeMillis()
        val pos = exo.currentPosition.coerceAtLeast(0L)
        val frames = runCatching {
            exo.videoDecoderCounters?.renderedOutputBufferCount?.toLong() ?: -1L
        }.getOrDefault(-1L)
        val hasVideo = frames >= 0L

        if (lastProgressAtMs == 0L) { // primera muestra: inicializar
            lastProgressPositionMs = pos
            lastRenderedFrames = frames
            lastProgressAtMs = now
            lastFramesAtMs = now
            microProbeLastFrames = frames
            microProbeLastPositionMs = pos
            return
        }
        // El audio/reloj puede continuar mientras el decoder deja clavada la
        // imagen durante 0.5-1 s. Dos muestras consecutivas con posicion
        // avanzando y cero cuadros nuevos identifican ese microcongelamiento
        // sin confundirlo con una escena estatica.
        if (state == Player.STATE_READY &&
            exo.isPlaying &&
            hasVideo &&
            microProbeLastFrames >= 0L &&
            microProbeLastPositionMs >= 0L
        ) {
            val clockAdvanced = pos > microProbeLastPositionMs + 100L
            val framesAdvanced = frames > microProbeLastFrames
            if (clockAdvanced && !framesAdvanced) {
                consecutiveMicroStallSamples++
            } else if (framesAdvanced) {
                consecutiveMicroStallSamples = 0
            }
            if (consecutiveMicroStallSamples >= MICRO_STALL_SAMPLES) {
                catchUpSuppressedUntilMs =
                    now + CATCHUP_SUPPRESSION_AFTER_MICRO_STALL_MS
                consecutiveMicroStallSamples = 0
                runCatching {
                    exo.playbackParameters = PlaybackParameters(1.0f)
                }
                catchUpActive = false
                SafePlaybackLog.w(
                    TAG,
                    "micro-stall video detected pos=$pos frames=$frames; " +
                        "catchup disabled for ${CATCHUP_SUPPRESSION_AFTER_MICRO_STALL_MS}ms",
                )
                diag(
                    "exo_micro_stall",
                    "pos=$pos frames=$frames catchupSuppressedMs=" +
                        CATCHUP_SUPPRESSION_AFTER_MICRO_STALL_MS,
                )
            }
        }
        microProbeLastFrames = frames
        microProbeLastPositionMs = pos
        if (pos > lastProgressPositionMs + 100) {
            lastProgressPositionMs = pos
            lastProgressAtMs = now
        }
        if (hasVideo && frames > lastRenderedFrames) {
            lastRenderedFrames = frames
            lastFramesAtMs = now
        }
        // Congelado solo si NADA avanza: el reloj Y (si hay video) los frames.
        // Si cualquiera avanza, la reproduccion esta viva y no se toca.
        val clockStuckMs = now - lastProgressAtMs
        val framesStuckMs = if (hasVideo) now - lastFramesAtMs else clockStuckMs
        val videoOnlyStall =
            state == Player.STATE_READY &&
                exo.isPlaying &&
                hasVideo &&
                clockStuckMs < 1_500L &&
                framesStuckMs >= VIDEO_ONLY_STALL_TIMEOUT_MS
        if (videoOnlyStall) {
            val code = "STALL_DECODER_VIDEO"
            SafePlaybackLog.w(
                TAG,
                "exo video-only stall clockStuck=${clockStuckMs}ms " +
                    "framesStuck=${framesStuckMs}ms live=$isLive",
            )
            resetStallTracking()
            diag(
                "exo_video_stall",
                "clockStuck=${clockStuckMs}ms framesStuck=${framesStuckMs}ms " +
                    "live=$isLive code=$code",
            )
            // El cambio manual de canal arreglaba este fallo porque Media3
            // hacia stop + setMediaItem + prepare sobre la misma instancia.
            // Repetir esa operacion primero es mucho mas rapido que release(),
            // que puede bloquearse en el firmware Unisoc y forzar software.
            scheduleVideoPipelineReset(code, "Reconectando video...")
            return
        }
        val frozenMs = minOf(clockStuckMs, framesStuckMs)
        val timeout = if (state == Player.STATE_READY) {
            READY_STALL_TIMEOUT_MS
        } else {
            BUFFERING_STALL_TIMEOUT_MS
        }
        if (frozenMs >= timeout) {
            // READY pero congelado = el decoder cree estar listo y no pinta =
            // codec HW trabado -> necesita player nuevo (DURA). BUFFERING
            // congelado = la fuente dejo de entregar -> basta re-prepare al
            // borde en vivo (SUAVE, sin conexion fantasma ni rebote).
            val decoderWedge = state == Player.STATE_READY && hasVideo
            val code = if (decoderWedge) "STALL_DECODER" else "STALL_NET"
            SafePlaybackLog.w(
                TAG,
                "exo stall (state=$state clockStuck=${clockStuckMs}ms framesStuck=${framesStuckMs}ms " +
                    "live=$isLive code=$code)",
            )
            resetStallTracking() // evita re-disparo inmediato
            diag(
                "exo_stall",
                "state=$state clockStuck=${clockStuckMs}ms framesStuck=${framesStuckMs}ms live=$isLive code=$code",
            )
            scheduleRecovery(code, "Reconectando...")
        }
    }

    private fun resetStallTracking() {
        lastProgressPositionMs = 0L
        lastProgressAtMs = 0L
        lastRenderedFrames = -1L
        lastFramesAtMs = 0L
        microProbeLastFrames = -1L
        microProbeLastPositionMs = -1L
        consecutiveMicroStallSamples = 0
    }

    fun isActive(): Boolean = player != null

    fun setSurface(renderSurface: Surface?) {
        if (verifiesResumePosition && !openResultDone.get() && surface !== renderSurface) {
            firstFrameEmitted = false
        }
        surface = renderSurface
        runCatching { player?.setVideoSurface(renderSurface) }
    }

    // Extractores por defecto de Media3: su deteccion de MPEG-TS es la que
    // usan los reproductores IPTV comerciales y abre de forma fiable los
    // streams de los proveedores (probar a recortar el sondeo de timestamps
    // rompia la apertura de algunos canales como Ecuavisa). La velocidad de
    // arranque se logra por el LoadControl (bufferForPlayback bajo), no por
    // recortar el analisis del contenedor.
    private fun buildExtractorsFactory(): DefaultExtractorsFactory =
        DefaultExtractorsFactory()

    private fun buildLoadControl(live: Boolean, hls: Boolean, fastResumePreroll: Boolean): LoadControl {
        val minBuf: Int
        val maxBuf: Int
        val playBuf: Int
        val rebufBuf: Int
        when {
            live && hls -> {
                minBuf = HLS_MIN_BUFFER_MS; maxBuf = HLS_MAX_BUFFER_MS
                playBuf = HLS_BUFFER_FOR_PLAYBACK_MS; rebufBuf = HLS_BUFFER_AFTER_REBUFFER_MS
            }
            live -> {
                minBuf = LIVE_MIN_BUFFER_MS; maxBuf = LIVE_MAX_BUFFER_MS
                playBuf = LIVE_BUFFER_FOR_PLAYBACK_MS; rebufBuf = LIVE_BUFFER_AFTER_REBUFFER_MS
            }
            else -> {
                minBuf = VOD_MIN_BUFFER_MS; maxBuf = VOD_MAX_BUFFER_MS
                playBuf = VOD_BUFFER_FOR_PLAYBACK_MS; rebufBuf = VOD_BUFFER_AFTER_REBUFFER_MS
            }
        }
        if (!fastResumePreroll) {
            return DefaultLoadControl.Builder()
                .setBufferDurationsMs(minBuf, maxBuf, playBuf, rebufBuf)
                .setPrioritizeTimeOverSizeThresholds(true)
                .setTargetBufferBytes(C.LENGTH_UNSET)
                .build()
        }
        // Inherit Media3's player-specific methods, including its back buffer.
        // Match the builder settings for streaming and local playback.
        return object : DefaultLoadControl(
            DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE),
            minBuf, minBuf,
            maxBuf, maxBuf,
            playBuf, playBuf,
            rebufBuf, rebufBuf,
            C.LENGTH_UNSET,
            true, true,
            DefaultLoadControl.DEFAULT_BACK_BUFFER_DURATION_MS,
            DefaultLoadControl.DEFAULT_RETAIN_BACK_BUFFER_FROM_KEYFRAME,
            mapOf(PlayerId.PRELOAD.name to DefaultLoadControl.DEFAULT_TARGET_BUFFER_BYTES_FOR_PRELOAD),
        ) {
            override fun shouldStartPlayback(parameters: LoadControl.Parameters): Boolean =
                ExactResumeSeek.initialPrerollReady(
                    openPending = !openResultDone.get(),
                    rebuffering = parameters.rebuffering,
                    bufferedDurationUs = parameters.bufferedDurationUs,
                    playbackSpeed = parameters.playbackSpeed,
                ) || super.shouldStartPlayback(parameters)
        }
    }

    private fun initialResumeRangeTiming(openAtMs: Long): TransferListener = object : TransferListener {
        private var requestCount = 0
        private var requestStartedAtMs = 0L
        private var firstBytePending = false

        override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {
            firstBytePending = false
            requestStartedAtMs = 0L
            if (!isNetwork || openResultDone.get() || requestCount >= MAX_RESUME_RANGE_DIAGNOSTICS) return
            requestCount++
            requestStartedAtMs = SystemClock.uptimeMillis()
            SafePlaybackLog.i(TAG, "resume range request=$requestCount offset=${dataSpec.position} elapsedMs=${requestStartedAtMs - openAtMs}")
        }

        override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {
            if (requestStartedAtMs == 0L || openResultDone.get()) return
            firstBytePending = true
            val now = SystemClock.uptimeMillis()
            val status = (source as? HttpDataSource)?.responseCode ?: -1
            SafePlaybackLog.i(TAG, "resume range response=$requestCount offset=${dataSpec.position} status=$status elapsedMs=${now - openAtMs} requestMs=${now - requestStartedAtMs}")
        }

        override fun onBytesTransferred(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean, bytesTransferred: Int) {
            if (!firstBytePending || bytesTransferred <= 0) return
            firstBytePending = false
            if (openResultDone.get()) return
            val now = SystemClock.uptimeMillis()
            SafePlaybackLog.i(TAG, "resume range firstBytes=$requestCount offset=${dataSpec.position} elapsedMs=${now - openAtMs}")
        }

        override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {
            firstBytePending = false
        }
    }

    // MediaItem con configuracion de vivo para HLS: objetivo cerca del borde
    // (12s) y catchup automatico de Media3; sin esto un canal HLS arranca a
    // ~3 segmentos (30s+) del vivo.
    private fun buildMediaItem(url: String, live: Boolean): MediaItem {
        val builder = MediaItem.Builder().setUri(url)
        if (live && isHlsUrl(url)) {
            val minSpeed =
                if (requiresStableOneXPlayback) 1.0f else HLS_LIVE_MIN_SPEED
            val maxSpeed =
                if (requiresStableOneXPlayback) 1.0f else HLS_LIVE_MAX_SPEED
            builder.setLiveConfiguration(
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(HLS_LIVE_TARGET_OFFSET_MS)
                    .setMinPlaybackSpeed(minSpeed)
                    .setMaxPlaybackSpeed(maxSpeed)
                    .build(),
            )
        }
        return builder.build()
    }

    fun open(
        url: String,
        headers: Map<String, String>,
        userAgent: String,
        live: Boolean,
        startPositionMs: Long = 0L,
        exactResumeTimeoutMs: Long? = null,
        initialPlayWhenReady: Boolean = true,
        onResult: (Boolean, String?) -> Unit,
    ) {
        // RUTA RAPIDA: zapping en vivo sobre el mismo proveedor. Reutiliza la
        // instancia (decoder, renderers, hilos y conexion keep-alive quedan
        // calientes) haciendo solo un setMediaItem+prepare. Evita el coste de
        // destruir/reconstruir el player en cada cambio de canal, que es lo
        // que hace lento el zapping. Solo aplica live->live con mismos UA y
        // headers; cualquier otro caso va por la ruta completa de abajo.
        // Si habia una apertura anterior sin resolver (zapping rapido), se le
        // responde "superseded" ANTES de reemplazarla para que su Future en
        // Dart termine (jamas dejar respuestas colgadas).
        subtitlePreference.reset()
        completePendingOpen(false, "superseded")
        val existing = player
        if (existing != null && isLive && live &&
            userAgent == currentUserAgent && headers == currentHeaders &&
            // Mismo perfil (TS<->TS o HLS<->HLS): los buffers difieren. Y tras
            // muchas reutilizaciones se reconstruye como salvaguarda del audio
            // (AudioTrack mudo en algunos boxes tras zapping muy largo).
            isHlsUrl(url) == builtForHls &&
            reuseCount < MAX_REUSES_BEFORE_REFRESH
        ) {
            if (reuseLive(existing, url, onResult)) return
        }
        // Apertura iniciada por el usuario: se reinicia el cupo de reintentos.
        liveRecoveryAttempts = 0
        softLiveRetries = 0
        lastRecoveryAtMs = 0L
        fullOpen(
            url,
            headers,
            userAgent,
            live,
            if (live) 0L else startPositionMs.coerceAtLeast(0L),
            exactResumeTimeoutMs,
            initialPlayWhenReady,
            fastResumePreroll = exactResumeTimeoutMs == ExactResumeSeek.MEDIA3_FIRST_OPEN_TIMEOUT_MS,
            onResult = onResult,
        )
    }

    // Construccion completa de un ExoPlayer nuevo (decoder/renderers/hilos
    // frescos). La usa open() y tambien la recuperacion dura tras un stall
    // (reconstruir arregla el decoder HW trabado; un simple re-prepare no).
    // seekMs > 0 reanuda VOD en la posicion previa; en vivo se ignora (borde).
    private fun fullOpen(
        url: String,
        headers: Map<String, String>,
        userAgent: String,
        live: Boolean,
        seekMs: Long,
        exactResumeTimeoutMs: Long? = null,
        initialPlayWhenReady: Boolean = true,
        fastResumePreroll: Boolean = false,
        onResult: (Boolean, String?) -> Unit,
    ) {
        if (!release()) {
            onResult(false, "native_release_failed")
            return
        }
        isLive = live
        exactResumeOpenTimeoutMs = exactResumeTimeoutMs
        pendingStartPositionMs = if (live) 0L else seekMs.coerceAtLeast(0L)
        if (!initialPlayWhenReady) resumeState.pause(SystemClock.elapsedRealtime(), pendingStartPositionMs)
        firstFrameEmitted = false
        catchUpActive = false
        cancelPendingRecovery()
        resetStallTracking()
        openStartedAtMs = SystemClock.uptimeMillis()
        openResult = onResult
        openResultDone.set(false)
        currentUserAgent = userAgent
        currentHeaders = headers
        currentUrl = url

        val isHls = isHlsUrl(url)
        builtForHls = isHls
        reuseCount = 0

        val connectTimeoutMs = when {
            live && isHls -> HLS_HTTP_CONNECT_TIMEOUT_MS
            live -> TS_HTTP_CONNECT_TIMEOUT_MS
            else -> VOD_HTTP_CONNECT_TIMEOUT_MS
        }
        val readTimeoutMs = when {
            live && isHls -> HLS_HTTP_READ_TIMEOUT_MS
            live -> TS_HTTP_READ_TIMEOUT_MS
            else -> VOD_HTTP_READ_TIMEOUT_MS
        }
        val httpFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setConnectTimeoutMs(connectTimeoutMs)
            .setReadTimeoutMs(readTimeoutMs)
            .setAllowCrossProtocolRedirects(true)
            .setKeepPostFor302Redirects(true)
        if (fastResumePreroll && !isHls) httpFactory.setTransferListener(initialResumeRangeTiming(openStartedAtMs))
        val requestProps = HashMap(headers)
        if (live && !isHls) {
            // TS usa una sola respuesta continua: cerrarla al cambiar libera
            // el slot inmediatamente. En HLS NO se fuerza close: cada playlist
            // y segmento debe poder reutilizar la conexion HTTP. release()
            // cancela el loader y cierra el pool al salir/cambiar de formato.
            requestProps["Connection"] = "close"
        }
        if (requestProps.isNotEmpty()) {
            httpFactory.setDefaultRequestProperties(requestProps)
        }
        val dataFactory = DefaultDataSource.Factory(context, httpFactory)

        val renderers = DefaultRenderersFactory(context)
            // Decoders de plataforma (HW) primero; extension (ffmpeg audio)
            // solo cuando la plataforma no puede (AC3/EAC3/DTS en cajas sin
            // licencia Dolby por hardware).
            .setExtensionRendererMode(
                DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON,
            )
            .setEnableDecoderFallback(true)

        val mediaSourceFactory = DefaultMediaSourceFactory(
            dataFactory,
            buildExtractorsFactory(),
        ).setLoadErrorHandlingPolicy(
            // En vivo, muchos reintentos por carga para que ExoPlayer absorba
            // los micro-cortes de la fuente del panel SIN lanzar error fatal
            // (que provocaria reconstruccion + conexion fantasma + rebote).
            object : DefaultLoadErrorHandlingPolicy(
                if (live) LIVE_LOAD_RETRY_COUNT else VOD_LOAD_RETRY_COUNT,
            ) {
                override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long =
                    if (terminalHttpStatus(loadErrorInfo.exception) != null) C.TIME_UNSET
                    else super.getRetryDelayMsFor(loadErrorInfo)
            },
        )

        val trackSelector = DefaultTrackSelector(context).apply {
            parameters = buildUponParameters()
                // Text starts disabled until the real track list is available;
                // only an available Spanish track is automatically enabled.
                .setPreferredAudioLanguages("spa", "es", "lat")
                .setPreferredTextLanguages("es-419", "es", "spa", "esp")
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .build()
        }

        val exo = ExoPlayer.Builder(context, renderers)
            .setMediaSourceFactory(mediaSourceFactory)
            .setLoadControl(buildLoadControl(live, isHls, fastResumePreroll))
            .setTrackSelector(trackSelector)
            // El valor predeterminado de Media3 permite esperar hasta 2 s
            // solamente para despegar un Surface atascado. En boxes lentos
            // esa espera se sumaba completa al fallback a IJK aunque el
            // socket anterior ya estuviera cerrado. Un margen de 500 ms
            // conserva el cierre ordenado sin congelar el zapping.
            .setDetachSurfaceTimeoutMs(500L)
            // Wake lock: mantiene CPU/red vivos si la pantalla se atenua.
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        player = exo
        // Atributos de audio + foco: sin esto, en algunos TV boxes el
        // AudioTrack queda mudo tras perder el foco (otra app/aviso del
        // sistema) y el usuario tenia que reiniciar la app para oir de nuevo.
        runCatching {
            exo.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                true,
            )
        }
        exo.setPlaybackParameters(PlaybackParameters(PlaybackRatePolicy.NORMAL))
        // Audio must not mask a failed video restore while open is pending.
        exo.volume = 0f
        exo.setVideoSurface(surface)
        exo.addListener(playerListener(exo))
        val mediaItem = buildMediaItem(url, live)
        if (seekMs > 0L) {
            exo.setSeekParameters(SeekParameters.EXACT)
            exo.setMediaItem(mediaItem, seekMs)
        } else {
            exo.setMediaItem(mediaItem)
        }
        // Media3 renders a preroll frame in READY while paused. Keep the clock
        // at the requested position until this surface and position are proven.
        exo.playWhenReady = initialPlayWhenReady && !verifiesResumePosition
        exo.prepare()
        SafePlaybackLog.i(TAG, "open url=$url live=$live seek=$seekMs ua=$userAgent engine=exo")
        diag(
            "exo_open",
            "url=$url live=$live seek=$seekMs hls=$isHls " +
                "http=${connectTimeoutMs}/${readTimeoutMs}ms keepAlive=${isHls || !live}",
        )
        scheduleOpenTimeout(live)
        main.removeCallbacks(ticker)
        main.postDelayed(ticker, 500L)
    }

    // Reutiliza el ExoPlayer vivo para el canal nuevo (setMediaItem+prepare).
    // Devuelve true si el swap se hizo; false si fallo (el llamador cae a la
    // ruta completa de open()). No re-agrega listener (ya esta atado a esta
    // instancia) ni reconstruye LoadControl/renderers.
    private fun reuseLive(exo: ExoPlayer, url: String, onResult: (Boolean, String?) -> Unit): Boolean {
        pendingStartPositionMs = 0L
        cancelPendingRecovery()
        firstFrameEmitted = false
        catchUpActive = false
        liveRecoveryAttempts = 0
        softLiveRetries = 0
        lastRecoveryAtMs = 0L
        resetStallTracking()
        openStartedAtMs = SystemClock.uptimeMillis()
        openResult = onResult
        openResultDone.set(false)
        currentUrl = url
        reuseCount++
        val ok = runCatching {
            // Cancelar y cerrar el DataSource anterior antes de asociar la URL
            // nueva. Se conservan renderers/decoder calientes para zapping
            // rápido, pero nunca dos streams vivos a la vez.
            exo.stop()
            exo.clearMediaItems()
            exo.setPlaybackParameters(PlaybackParameters(1.0f))
            exo.volume = 0f
            exo.setVideoSurface(surface)
            exo.setMediaItem(buildMediaItem(url, true))
            exo.playWhenReady = true
            exo.prepare()
        }.isSuccess
        if (!ok) return false
        SafePlaybackLog.i(TAG, "open url=$url live=true engine=exo REUSE")
        diag("exo_reuse", "url=$url reuse=$reuseCount")
        scheduleOpenTimeout(true)
        main.removeCallbacks(ticker)
        main.postDelayed(ticker, 500L)
        return true
    }

    private fun playerListener(exo: ExoPlayer) = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (player !== exo) return
            when (playbackState) {
                Player.STATE_BUFFERING -> {
                    if (firstFrameEmitted && bufferingStartedAtMs == 0L) {
                        bufferingStartedAtMs = SystemClock.uptimeMillis()
                        SafePlaybackLog.w(TAG, "rebuffer started live=$isLive url=$currentUrl")
                        diag("exo_rebuffer_start", "live=$isLive url=$currentUrl")
                    }
                    emit("buffering", mapOf("buffering" to true))
                }
                Player.STATE_READY -> {
                    if (bufferingStartedAtMs > 0L) {
                        val elapsed =
                            SystemClock.uptimeMillis() - bufferingStartedAtMs
                        bufferingStartedAtMs = 0L
                        SafePlaybackLog.i(TAG, "rebuffer ended elapsed=${elapsed}ms")
                        diag("exo_rebuffer_end", "elapsed=${elapsed}ms")
                    }
                    // Reproduccion sana: se limpia el contador de reintentos en
                    // vivo para que un corte futuro vuelva a disponer del cupo
                    // completo de recuperaciones, y se reinicia el watchdog de
                    // stall desde el instante en que arranca.
                    resetStallTracking()
                    // Solo se reinicia el cupo de reintentos si la reproduccion
                    // se mantuvo sana un tiempo desde la ultima recuperacion; si
                    // vuelve a READY justo tras recuperar (fuente intermitente),
                    // se conserva el conteo para poder rendirse y no ciclar.
                    val now = SystemClock.uptimeMillis()
                    if (lastRecoveryAtMs == 0L || now - lastRecoveryAtMs > HEALTHY_RESET_MS) {
                        liveRecoveryAttempts = 0
                        softLiveRetries = 0
                    }
                    completeVideoOpenIfReady(exo)
                    SafePlaybackLog.i(
                        TAG,
                        "ready elapsed=${SystemClock.uptimeMillis() - openStartedAtMs}ms live=$isLive",
                    )
                }
                Player.STATE_ENDED -> {
                    if (!openResultDone.get()) completePendingOpen(false, "resume_seek_unverified")
                    else emit("ended", mapOf("completed" to true))
                }
                else -> Unit
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (player !== exo) return
            emit("playing_state", mapOf("value" to (isPlaying &&
                VideoOpenReadiness.playable(exo.playbackState == Player.STATE_READY,
                    exo.currentTracks.groups.any { it.type == C.TRACK_TYPE_VIDEO }, firstFrameEmitted))))
        }

        override fun onRenderedFirstFrame() {
            if (player !== exo) return
            if (!firstFrameEmitted) {
                firstFrameEmitted = true
                if (verifiesResumePosition && !openResultDone.get()) {
                    val elapsed = SystemClock.uptimeMillis() - openStartedAtMs
                    SafePlaybackLog.i(TAG, "Media3 resume surface frame elapsedMs=$elapsed bufferedMs=${exo.totalBufferedDuration} ready=${exo.playbackState == Player.STATE_READY}")
                }
                completeVideoOpenIfReady(exo)
                if (videoPipelineResetInProgress) {
                    val elapsed =
                        SystemClock.uptimeMillis() - videoPipelineResetStartedAtMs
                    videoPipelineResetWatchdog?.let { main.removeCallbacks(it) }
                    videoPipelineResetWatchdog = null
                    videoPipelineResetInProgress = false
                    liveRecoveryAttempts = 0
                    softLiveRetries = 0
                    SafePlaybackLog.i(TAG, "video pipeline recovered elapsed=${elapsed}ms")
                    diag("exo_video_recovered", "elapsed=${elapsed}ms")
                }
                if (!verifiesResumePosition) emitFirstFrame()
            }
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (player !== exo) return
            if (videoSize.width <= 0 || videoSize.height <= 0) return
            val displayWidth =
                (videoSize.width * videoSize.pixelWidthHeightRatio).toInt()
            emit(
                "video_size",
                mapOf(
                    "width" to videoSize.width,
                    "height" to videoSize.height,
                    "displayWidth" to displayWidth,
                    "sarNum" to 1,
                    "sarDen" to 1,
                ),
            )
            SafePlaybackLog.i(TAG, "video size=${videoSize.width}x${videoSize.height}")
        }

        override fun onPlayerError(error: PlaybackException) {
            if (player !== exo) return
            SafePlaybackLog.w(TAG, "exo error ${error.errorCodeName}", error)
            cancelOpenTimeout()
            val terminalStatus = terminalHttpStatus(error)
            if (terminalStatus != null) {
                val callback = openResult
                openResult = null
                openResultDone.set(true)
                val released = release()
                val reason = if (released) "http_$terminalStatus" else "native_release_failed"
                callback?.invoke(false, reason)
                emitError(reason, if (released) "El servidor cerró o rechazó la reproducción ($terminalStatus)"
                    else "No se pudo cerrar la reproduccion anterior. Intenta de nuevo.")
                return
            }
            if (openResultDone.compareAndSet(false, true)) {
                val callback = openResult
                openResult = null
                callback?.invoke(false, error.errorCodeName)
                return
            }
            if (verifiesResumePosition) {
                val released = release()
                emitError(if (released) "stream_interrupted" else "native_release_failed",
                    if (released) "La señal se cerró o se interrumpió." else "No se pudo cerrar la reproducción anterior.")
                return
            }
            // Error despues de haber abierto: recuperacion ACOTADA con backoff
            // (vivo y VOD). Nunca en bucle infinito (ver MAX_LIVE_RECOVERY_*):
            // un stream caido no debe martillar al servidor ni dejar todos los
            // demas canales en negro por agotar conexiones.
            if (player != null) {
                scheduleRecovery(
                    error.errorCodeName,
                    error.message ?: "Error de reproduccion",
                )
                return
            }
            emitError(error.errorCodeName, error.message ?: "Error de reproduccion")
        }

        override fun onTracksChanged(tracks: Tracks) {
            if (player !== exo) return
            applySubtitlePreference()
            emit("tracks_changed", emptyMap())
        }

        override fun onCues(cueGroup: CueGroup) {
            if (player !== exo) return
            if (verifiesResumePosition && !openResultDone.get()) return
            val text = cueGroup.cues.mapNotNull { it.text?.toString()?.trim() }
                .filter { it.isNotEmpty() }.distinct().joinToString("\n")
            emit("subtitle_text", mapOf("text" to text))
        }
    }

    // Recuperacion suave de latencia en vivo: si el colchon crece por encima
    // del umbral, acelerar 2% para volver al borde; al normalizarse, 1x. No
    // hace seeks (el TS progresivo no los soporta bien); solo ajusta el ritmo.
    private fun maybeAdjustLiveSpeed(exo: ExoPlayer) {
        if (!isLive) return
        // HLS en vivo: el catchup lo gobierna Media3 via LiveConfiguration
        // (targetOffset + min/max speed); no interferir.
        if (builtForHls) return
        if (requiresStableOneXPlayback) {
            val current =
                runCatching { exo.playbackParameters.speed }.getOrDefault(1.0f)
            if (current != 1.0f) {
                runCatching {
                    exo.playbackParameters = PlaybackParameters(1.0f)
                }
            }
            catchUpActive = false
            return
        }
        if (SystemClock.uptimeMillis() < catchUpSuppressedUntilMs) {
            val current =
                runCatching { exo.playbackParameters.speed }.getOrDefault(1.0f)
            if (current != 1.0f) {
                runCatching {
                    exo.playbackParameters = PlaybackParameters(1.0f)
                }
            }
            catchUpActive = false
            return
        }
        val ahead = exo.totalBufferedDuration
        val target = when {
            ahead > LIVE_CATCHUP_TIER2_MS -> LIVE_CATCHUP_TIER2_SPEED
            ahead > LIVE_CATCHUP_TIER1_MS -> LIVE_CATCHUP_TIER1_SPEED
            ahead < LIVE_CATCHUP_RELEASE_MS -> 1.0f
            else -> return // zona intermedia: mantener velocidad actual
        }
        val current = runCatching { exo.playbackParameters.speed }.getOrDefault(1.0f)
        if (current != target) {
            catchUpActive = target != 1.0f
            runCatching { exo.playbackParameters = PlaybackParameters(target) }
        }
    }

    fun play() {
        val resumeAt = resumeState.resume(SystemClock.elapsedRealtime())
        if (verifiesResumePosition && !openResultDone.get()) return
        if (!isLive && resumeAt != null && currentUrl.isNotEmpty()) {
            val exactTimeout = exactResumeOpenTimeoutMs?.takeIf { ExactResumeSeek.requiresVerification(false, resumeAt) }
            fullOpen(currentUrl, currentHeaders, currentUserAgent, false, resumeAt, exactTimeout) { ok, reason ->
                if (!ok && reason != "cancelled" && reason != "superseded") {
                    if (exactTimeout != null) closeFailedExactReopen(reason)
                    else emitError(reason ?: "resume_failed", "No se pudo reanudar el contenido")
                }
            }
        } else {
            if (!isLive) player?.setPlaybackParameters(PlaybackParameters(PlaybackRatePolicy.NORMAL))
            player?.play()
        }
    }

    private val resumeState = PlaybackResumeState()

    fun pause() {
        resumeState.pause(SystemClock.elapsedRealtime(), position())
        // A scheduled recovery may already have stopped the loader. Remember
        // to prepare again; play() on that idle player alone cannot resume it.
        if (pendingRecovery != null) resumeState.invalidate(position())
        cancelPendingRecovery()
        player?.pause()
    }

    fun seekTo(positionMs: Long) {
        resumeState.seek(positionMs)
        if (verifiesResumePosition && !openResultDone.get()) {
            pendingStartPositionMs = positionMs.coerceAtLeast(0L)
            firstFrameEmitted = false
        }
        player?.seekTo(positionMs.coerceAtLeast(0L))
    }

    internal fun exactOpeningIntent(): Media3OpeningIntent? =
        if (verifiesResumePosition) Media3OpeningIntent(pendingStartPositionMs, resumeState.playWhenReady) else null

    fun position(): Long = if (!openResultDone.get()) pendingStartPositionMs
        else player?.currentPosition?.coerceAtLeast(0L) ?: 0L

    fun duration(): Long = player?.duration?.takeIf { it > 0 } ?: 0L

    fun audioTracks(): List<Map<String, Any?>> = trackList(C.TRACK_TYPE_AUDIO)

    fun subtitleTracks(): List<Map<String, Any?>> = trackList(C.TRACK_TYPE_TEXT)

    private fun trackList(type: Int): List<Map<String, Any?>> {
        val current = player ?: return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        current.currentTracks.groups.forEachIndexed { groupIndex, group ->
            if (group.type != type) return@forEachIndexed
            for (trackIndex in 0 until group.length) {
                val format = group.getTrackFormat(trackIndex)
                out.add(
                    mapOf(
                        "id" to "$groupIndex:$trackIndex",
                        "language" to (format.language ?: ""),
                        "label" to (format.label ?: (format.codecs ?: "")),
                        "forced" to (format.selectionFlags and C.SELECTION_FLAG_FORCED != 0),
                        "hearingImpaired" to (format.roleFlags and C.ROLE_FLAG_CAPTION != 0),
                        "commentary" to (format.roleFlags and C.ROLE_FLAG_COMMENTARY != 0),
                        "channelCount" to format.channelCount,
                        "codec" to (format.codecs ?: format.sampleMimeType ?: ""),
                        "mimeType" to (format.sampleMimeType ?: ""),
                        "selected" to group.isTrackSelected(trackIndex),
                        "supported" to group.isTrackSupported(trackIndex),
                    ),
                )
            }
        }
        return out
    }

    fun selectTrack(type: Int, trackId: String?) {
        val current = player ?: return
        if (type == C.TRACK_TYPE_TEXT) {
            subtitlePreference.select(trackId?.takeUnless { it.isEmpty() || it == "-1" }, subtitleChoices())
            applySubtitlePreference()
            return
        }
        if (trackId == null || trackId.isEmpty() || trackId == "-1") {
            if (type == C.TRACK_TYPE_TEXT) {
                current.trackSelectionParameters = current.trackSelectionParameters
                    .buildUpon()
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                    .build()
            }
            return
        }
        val parts = trackId.split(":")
        if (parts.size != 2) return
        val groupIndex = parts[0].toIntOrNull() ?: return
        val trackIndex = parts[1].toIntOrNull() ?: return
        val groups = current.currentTracks.groups
        if (groupIndex !in groups.indices) return
        val group = groups[groupIndex]
        if (trackIndex < 0 || trackIndex >= group.length) return
        require(group.type == type && group.isTrackSupported(trackIndex)) { "Track is unavailable" }
        current.trackSelectionParameters = current.trackSelectionParameters
            .buildUpon()
            .setTrackTypeDisabled(type, false)
            .setOverrideForType(
                TrackSelectionOverride(group.mediaTrackGroup, trackIndex),
            )
            .build()
    }

    private fun subtitleChoices(): List<SubtitleChoice> = subtitleTracks().map { track ->
        SubtitleChoice(
            id = track["id"].toString(),
            language = track["language"]?.toString().orEmpty(),
            label = track["label"]?.toString().orEmpty(),
            supported = track["supported"] != false,
            forced = track["forced"] == true,
            hearingImpaired = track["hearingImpaired"] == true,
        )
    }

    private fun applySubtitlePreference() {
        val current = player ?: return
        val desired = subtitlePreference.resolve(subtitleChoices())
        val disabled = current.trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)
        if (desired == null) {
            if (!disabled) {
                current.trackSelectionParameters = current.trackSelectionParameters.buildUpon()
                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
            }
            return
        }
        if (!disabled && subtitleTracks().any { it["id"] == desired.id && it["selected"] == true }) return
        val parts = desired.id.split(":")
        val group = current.currentTracks.groups.getOrNull(parts[0].toInt()) ?: return
        current.trackSelectionParameters = current.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, parts[1].toInt()))
            .build()
    }

    // Recuperacion compartida por onPlayerError y el watchdog de stall.
    //
    // DOS niveles:
    //  1) SUAVE (solo vivo, errores de red/stall): re-prepara el MISMO
    //     reproductor y salta al borde en vivo. No destruye el player ni abre
    //     una conexion nueva, asi que NO genera conexiones fantasma ni rebote
    //     (va directo al vivo en vez de resumir 10s atras). Es lo que hace un
    //     reproductor IPTV profesional ante un hipo de red.
    //  2) DURA (fullOpen): reconstruye el player entero (decoder nuevo). Se usa
    //     para errores de DECODER (un re-prepare no saca de un codec trabado),
    //     para VOD, y si la via suave se agota.
    // Ambos niveles comparten el tope global (MAX_LIVE_RECOVERY_ATTEMPTS) con
    // backoff para no martillar al servidor.
    private fun scheduleVideoPipelineReset(code: String, message: String) {
        cancelPendingRecovery()
        val target = player
        val url = currentUrl
        if (!isLive || target == null || url.isEmpty()) {
            scheduleRecovery("$code-HARD", message)
            return
        }
        if (liveRecoveryAttempts >= MAX_LIVE_RECOVERY_ATTEMPTS) {
            scheduleRecovery("$code-HARD", message)
            return
        }

        liveRecoveryAttempts++
        lastRecoveryAtMs = SystemClock.uptimeMillis()
        videoPipelineResetStartedAtMs = lastRecoveryAtMs
        videoPipelineResetInProgress = true
        firstFrameEmitted = false
        catchUpActive = false
        catchUpSuppressedUntilMs =
            lastRecoveryAtMs + CATCHUP_SUPPRESSION_AFTER_MICRO_STALL_MS
        cancelOpenTimeout()
        resetStallTracking()

        val ok = runCatching {
            // stop() libera loaders/renderers sin destruir el ExoPlayer. En
            // este firmware release() puede esperar al MediaCodec bloqueado y
            // fallar; esta es exactamente la ruta estable del zapping live.
            target.stop()
            target.clearMediaItems()
            target.setPlaybackParameters(PlaybackParameters(1.0f))
            target.volume = 1f
            target.setVideoSurface(surface)
            target.setMediaItem(buildMediaItem(url, true))
            target.playWhenReady = true
            target.prepare()
        }.isSuccess
        if (!ok) {
            videoPipelineResetInProgress = false
            scheduleRecovery("$code-HARD", message)
            return
        }

        SafePlaybackLog.i(
            TAG,
            "video pipeline reset attempt=$liveRecoveryAttempts reason=$code",
        )
        diag(
            "exo_video_pipeline_reset",
            "attempt=$liveRecoveryAttempts reason=$code",
        )
        val watchdog = Runnable {
            videoPipelineResetWatchdog = null
            if (player !== target || !videoPipelineResetInProgress) {
                return@Runnable
            }
            videoPipelineResetInProgress = false
            SafePlaybackLog.w(
                TAG,
                "video pipeline reset timeout " +
                    "${VIDEO_PIPELINE_RESET_TIMEOUT_MS}ms; escalating",
            )
            diag(
                "exo_video_pipeline_reset_timeout",
                "timeout=${VIDEO_PIPELINE_RESET_TIMEOUT_MS}ms reason=$code",
            )
            scheduleRecovery("$code-HARD", message)
        }
        videoPipelineResetWatchdog = watchdog
        main.postDelayed(watchdog, VIDEO_PIPELINE_RESET_TIMEOUT_MS)
    }

    private fun scheduleRecovery(code: String, message: String) {
        cancelPendingRecovery()
        if (code == "native_release_failed" || code == "http_401" || code == "http_403") {
            emitError(code, message)
            return
        }
        if (!resumeState.playWhenReady) {
            resumeState.invalidate(position())
            return
        }
        if (liveRecoveryAttempts >= MAX_LIVE_RECOVERY_ATTEMPTS) {
            SafePlaybackLog.w(TAG, "exo recover: se rinde tras $liveRecoveryAttempts intentos ($code)")
            diag("exo_recover_giveup", "attempts=$liveRecoveryAttempts code=$code")
            liveRecoveryAttempts = 0
            softLiveRetries = 0
            runCatching { player?.stop() }
            emitError(code, message.ifEmpty { "Contenido no disponible" })
            return
        }
        liveRecoveryAttempts++
        lastRecoveryAtMs = SystemClock.uptimeMillis()

        val cur = player
        val isDecoderError = code.contains("DECOD", ignoreCase = true)
        val canSoft = isLive && cur != null && !isDecoderError &&
            softLiveRetries < MAX_SOFT_LIVE_RETRIES
        if (canSoft) {
            softLiveRetries++
            val delay = 400L * softLiveRetries
            val target = cur
            SafePlaybackLog.i(TAG, "exo soft-recover $softLiveRetries en ${delay}ms (motivo=$code)")
            diag("exo_soft_recover", "n=$softLiveRetries delay=${delay}ms code=$code")
            val runnable = Runnable {
                pendingRecovery = null
                if (player !== target) return@Runnable // canal cambiado
                resetStallTracking()
                val ok = runCatching {
                    target.prepare()               // re-fetch playlist/stream
                    target.seekToDefaultPosition() // salto al borde en vivo
                    target.playWhenReady = true
                }.isSuccess
                if (!ok) {
                    // La via suave fallo: escalar a reconstruccion completa.
                    softLiveRetries = MAX_SOFT_LIVE_RETRIES
                    scheduleRecovery(code, message)
                }
            }
            pendingRecovery = runnable
            main.postDelayed(runnable, delay)
            return
        }

        // --- Recuperacion DURA (fullOpen) ---
        softLiveRetries = MAX_SOFT_LIVE_RETRIES // no volver a intentar suave este ciclo
        val resumeMs = if (!isLive && cur != null) {
            cur.currentPosition.coerceAtLeast(0L)
        } else 0L
        // Cerrar de inmediato el stream/decoder trabado (libera el slot).
        runCatching { cur?.stop() }
        val delay = (LIVE_RECOVERY_BASE_DELAY_MS * liveRecoveryAttempts)
            .coerceAtMost(LIVE_RECOVERY_MAX_DELAY_MS)
        val url = currentUrl
        val headers = currentHeaders
        val ua = currentUserAgent
        val live = isLive
        val exactTimeout = exactResumeOpenTimeoutMs?.takeIf { ExactResumeSeek.requiresVerification(live, resumeMs) }
        SafePlaybackLog.i(TAG, "exo hard-recover $liveRecoveryAttempts en ${delay}ms (motivo=$code live=$live resume=$resumeMs)")
        diag("exo_recover", "attempt=$liveRecoveryAttempts delay=${delay}ms code=$code resume=$resumeMs")
        val runnable = Runnable {
            pendingRecovery = null
            if (url.isEmpty()) return@Runnable
            fullOpen(url, headers, ua, live, resumeMs, exactTimeout) { ok, reason ->
                if (!ok && reason != "cancelled" && reason != "superseded") {
                    if (exactTimeout != null) closeFailedExactReopen(reason)
                    else scheduleRecovery(reason ?: code, message)
                }
            }
        }
        pendingRecovery = runnable
        main.postDelayed(runnable, delay)
    }

    private fun closeFailedExactReopen(reason: String?) {
        val closed = release()
        val code = when {
            !closed || reason == "native_release_failed" -> "native_release_failed"
            reason == "http_401" || reason == "http_403" || reason == "http_410" -> reason
            else -> "resume_seek_unverified"
        }
        emitError(code, "No se pudo reanudar el contenido en la posición guardada.")
    }

    private fun emitError(code: String, message: String) {
        emit(
            "error",
            mapOf(
                "code" to code,
                "message" to PlaybackDiagnostics.redact(message),
                "fallbackRecommended" to false,
                "diagnostics" to mapOf("engine" to "exo"),
            ),
        )
    }

    private fun cancelPendingRecovery() {
        pendingRecovery?.let { main.removeCallbacks(it) }
        pendingRecovery = null
        videoPipelineResetWatchdog?.let { main.removeCallbacks(it) }
        videoPipelineResetWatchdog = null
        videoPipelineResetInProgress = false
    }

    // Completa el callback de apertura pendiente. CRITICO para el zapping
    // rapido: antes, una apertura reemplazada por otra podia descartarse sin
    // responder; el lado Dart quedaba esperando la respuesta del MethodChannel
    // para siempre y el reproductor quedaba inutilizable hasta matar la app
    // (el cuelgue que se reproducia bajando por la lista de canales). Regla:
    // si hay callback guardado se invoca SIEMPRE, pase lo que pase con el
    // estado; los receptores son idempotentes (guardas replied/serial), asi
    // que un doble aviso es inofensivo pero un aviso perdido es fatal.
    private fun completePendingOpen(success: Boolean, reason: String?) {
        cancelOpenTimeout()
        val callback = openResult
        openResult = null
        openResultDone.set(true)
        callback?.invoke(success, reason)
    }

    private fun completeVideoOpenIfReady(target: ExoPlayer) {
        if (player !== target) return
        val tracks = target.currentTracks
        val hasVideo = tracks.groups.any { it.type == C.TRACK_TYPE_VIDEO }
        val ready = target.playbackState == Player.STATE_READY
        val verifying = verifiesResumePosition && !openResultDone.get()
        if (ready && verifying) {
            val hasAudio = tracks.groups.any { it.type == C.TRACK_TYPE_AUDIO }
            if (!tracks.isTypeSelected(C.TRACK_TYPE_VIDEO) ||
                (hasAudio && !tracks.isTypeSelected(C.TRACK_TYPE_AUDIO))) {
                completePendingOpen(false, "resume_tracks_unsupported")
                return
            }
            if (firstFrameEmitted && surface?.isValid == true) {
                val actual = target.currentPosition
                if (!VideoOpenReadiness.atResumePosition(pendingStartPositionMs, actual)) {
                    SafePlaybackLog.w(TAG, "Media3 resume position mismatch targetMs=$pendingStartPositionMs actualMs=$actual")
                    completePendingOpen(false, "resume_seek_unverified")
                    return
                }
                SafePlaybackLog.i(TAG, "Media3 resume seek verified targetMs=$pendingStartPositionMs actualMs=$actual bufferedMs=${target.totalBufferedDuration}")
                emitFirstFrame()
                target.playWhenReady = resumeState.playWhenReady
            } else if (firstFrameEmitted) {
                return
            }
        }
        if (!VideoOpenReadiness.playable(ready, hasVideo, firstFrameEmitted)) {
            if (ready && hasVideo && videoPresentationTimeout == null) {
                emit("buffering", mapOf("buffering" to true))
                val watchdog = Runnable {
                    videoPresentationTimeout = null
                    if (player !== target || firstFrameEmitted || openResultDone.get()) return@Runnable
                    runCatching { target.stop() }
                    completePendingOpen(false, "decoder_no_frame")
                }
                videoPresentationTimeout = watchdog
                main.postDelayed(watchdog, 8000L)
            }
            return
        }
        target.volume = 1f
        videoPresentationTimeout?.let(main::removeCallbacks)
        videoPresentationTimeout = null
        emit("buffering", mapOf("buffering" to false))
        emit("ready", mapOf("duration" to (target.duration.takeIf { it > 0 } ?: 0L)))
        emit("playing_state", mapOf("value" to target.isPlaying))
        if (!openResultDone.get()) completePendingOpen(true, null)
    }

    private fun emitFirstFrame() {
        val elapsed = SystemClock.uptimeMillis() - openStartedAtMs
        SafePlaybackLog.i(TAG, "first frame elapsed=${elapsed}ms live=$isLive decoder=mediacodec_media3")
        diag("exo_first_frame", "elapsed=${elapsed}ms live=$isLive")
        emit("first_frame", mapOf("diagnostics" to mapOf("engine" to "exo")))
    }

    // Timeout de apertura: un canal cuyo servidor conecta pero jamas entrega
    // datos (pasa con streams caidos del panel) dejaba la apertura en
    // BUFFERING infinito. Ahora falla limpio a los OPEN_TIMEOUT_*, se cierra
    // la conexion y openWithExo pasa al siguiente candidato (.m3u8 suele
    // funcionar cuando el .ts esta muerto).
    private fun scheduleOpenTimeout(live: Boolean) {
        cancelOpenTimeout()
        val target = player
        val timeoutMs = exactResumeOpenTimeoutMs ?: when {
            !live -> OPEN_TIMEOUT_VOD_MS
            isHlsUrl(currentUrl) -> OPEN_TIMEOUT_LIVE_HLS_MS
            else -> OPEN_TIMEOUT_LIVE_TS_MS
        }
        var extensions = 0
        lateinit var runnable: Runnable
        runnable = Runnable {
            openTimeout = null
            if (player !== target) return@Runnable
            if (openResultDone.get()) return@Runnable
            // Si SI estan llegando datos (canal pesado que decodifica lento),
            // extender la espera: solo el silencio total avanza de candidato.
            val buffered = runCatching { target?.totalBufferedDuration ?: 0L }
                .getOrDefault(0L)
            val hasTracks = runCatching {
                target?.currentTracks?.groups?.isNotEmpty() == true
            }.getOrDefault(false)
            // En vivo no se extiende: tener tracks/buffer sin primer frame no
            // demuestra que el canal vaya a abrir y retenía el zapping hasta
            // 16 s. TS/HLS ya tienen un margen propio. VOD sí conserva margen.
            if (!live && !verifiesResumePosition &&
                (buffered > 0L || hasTracks) &&
                extensions < OPEN_TIMEOUT_VOD_MAX_EXTENSIONS
            ) {
                extensions++
                openTimeout = runnable
                main.postDelayed(runnable, timeoutMs)
                return@Runnable
            }
            val reason = if (live && hasTracks) "decoder_no_frame" else "open_timeout"
            SafePlaybackLog.w(
                TAG,
                "exo open timeout (live=$live url=$currentUrl reason=$reason); candidato siguiente",
            )
            diag(
                "exo_open_timeout",
                "url=$currentUrl live=$live ext=$extensions reason=$reason",
            )
            runCatching { target?.stop() }
            completePendingOpen(false, reason)
        }
        openTimeout = runnable
        main.postDelayed(runnable, timeoutMs)
    }

    private fun cancelOpenTimeout() {
        openTimeout?.let { main.removeCallbacks(it) }
        openTimeout = null
        videoPresentationTimeout?.let(main::removeCallbacks)
        videoPresentationTimeout = null
    }

    fun release(): Boolean {
        emit("subtitle_text", mapOf("text" to ""))
        resumeState.reset()
        main.removeCallbacks(ticker)
        cancelPendingRecovery()
        completePendingOpen(false, "cancelled")
        exactResumeOpenTimeoutMs = null
        catchUpActive = false
        bufferingStartedAtMs = 0L
        // liveRecoveryAttempts NO se resetea aqui: release() tambien lo llama
        // fullOpen() durante la recuperacion; resetear el contador en cada
        // intento volvia la recuperacion INFINITA (reconexiones sin fin cada
        // ~1s que agotaban las conexiones del servidor). El contador se limpia
        // solo en aperturas del usuario (open/reuseLive) y al llegar READY.
        val old = player ?: failedReleasePlayer ?: return true
        player = null
        runCatching {
            // release() ya desacopla y libera el Surface. Hacer antes
            // setVideoSurface(null) provocaba una espera adicional de hasta
            // el timeout de detach en ciertos MediaCodec/firmwares Unisoc.
            old.stop()
        }
        // stop() can throw after a codec/stream error. Always release anyway,
        // otherwise autoplay accumulates decoders across subsequent movies.
        val released = runCatching { old.release() }
        if (released.isFailure) {
            // Retain ownership so a user retry can attempt the same close.
            // Never permit fullOpen() to silently replace an unreleased player.
            failedReleasePlayer = old
            SafePlaybackLog.e(TAG, "Media3 release failed", released.exceptionOrNull())
            emitError("native_release_failed", "No se pudo cerrar la reproduccion anterior. Intenta de nuevo.")
            return false
        }
        failedReleasePlayer = null
        SafePlaybackLog.i(TAG, "released")
        return true
    }

    private fun terminalHttpStatus(error: Throwable): Int? = generateSequence(error) { it.cause }
        .take(8).filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
        .map { it.responseCode }.firstOrNull { ExactResumeSeek.terminalMedia3HttpStatus(it, verifiesResumePosition) }
}

internal data class Media3OpeningIntent(val positionMs: Long, val playWhenReady: Boolean)
