package com.nexo.player.video

/** IJK k0.8.8 supports these options in queue_picture, including MediaCodec. */
internal object ExactResumeSeek {
    const val NATIVE_TIMEOUT_MS = 5_000
    const val PRESENTATION_TIMEOUT_MS = 6_500L
    const val POSITION_TOLERANCE_MS = 500L
    const val COMPLETION_PROOF_DEADLINE_MS = NATIVE_TIMEOUT_MS - 100L
    const val MEDIA3_FIRST_OPEN_TIMEOUT_MS = 15_000L
    const val MEDIA3_RECOVERY_TIMEOUT_MS = 20_000L
    const val MEDIA3_INITIAL_PREROLL_US = 750_000L

    fun requiresVerification(live: Boolean, targetMs: Long): Boolean = !live && targetMs > 1_000L

    fun preferMedia3(television: Boolean, live: Boolean, decoderMode: String,
                     contentType: String, targetMs: Long, url: String): Boolean =
        television && decoderMode == "auto" && requiresVerification(live, targetMs) &&
            (contentType == "vod" || contentType == "series" || contentType == "episode") &&
            (url.startsWith("http://", ignoreCase = true) || url.startsWith("https://", ignoreCase = true))

    fun terminalMedia3HttpStatus(status: Int, verifyingResume: Boolean): Boolean =
        PlaybackFailurePolicy.authorizationDenied(status) || (verifyingResume && status == 410)

    fun initialPrerollReady(openPending: Boolean, rebuffering: Boolean,
                            bufferedDurationUs: Long, playbackSpeed: Float): Boolean =
        openPending && !rebuffering && bufferedDurationUs >= MEDIA3_INITIAL_PREROLL_US * playbackSpeed

    // Preserve the existing standard-VOD profile and live settings. Only the
    // low-end VOD profile gains accurate seek when restoring a real checkpoint.
    fun nativeAccurateSeek(live: Boolean, lowEndVod: Boolean, targetMs: Long): Boolean =
        !live && (!lowEndVod || requiresVerification(false, targetMs))

    // IJK reports the frame/audio PTS, whereas getCurrentPosition subtracts
    // positive container start_time. Match that conversion before verification.
    fun mediaPosition(ptsMs: Long, containerStartUs: Long): Long? {
        if (ptsMs < 0L) return null
        val position = ptsMs - if (containerStartUs > 0L) containerStartUs / 1_000L else 0L
        return position.takeIf { it >= 0L }
    }
}

internal enum class ResumeSeekDecision { WAITING, VERIFIED, TIMED_OUT }

/** Demux seek-complete and a moving audio clock alone never verify a frame. */
internal class ExactResumeSeekGate(val targetMs: Long, private val requireSurfaceProof: Boolean = false) {
    private var startedAtMs: Long? = null
    private var renderedFrame = false
    private var suspended = false
    private var timelyCompletion = false
    private var surfacePresented = false
    private var terminal: ResumeSeekDecision? = null
    var completionPositionMs: Long? = null
        private set

    fun start(nowMs: Long) {
        startedAtMs = nowMs
        renderedFrame = false
        suspended = false
        timelyCompletion = false
        surfacePresented = false
        completionPositionMs = null
        terminal = null
    }

    fun frameRendered(afterSeek: Boolean = false) {
        // VIDEO_RENDERING_START can precede the asynchronous seek. Only its
        // post-completion occurrence, or the seek-serial render event, proves
        // the covered frame belongs to this restored position.
        if (afterSeek || (timelyCompletion && positionMatches(completionPositionMs))) renderedFrame = true
    }

    fun accurateSeekCompleted(ptsMs: Long, containerStartUs: Long, nowMs: Long) {
        if (terminal != null) return
        val position = ExactResumeSeek.mediaPosition(ptsMs, containerStartUs)
        val start = startedAtMs ?: return
        // 10100 may carry audio PTS after video accurate-seek has timed out.
        // Such a fallback notification cannot establish a precise video seek.
        if (!timelyCompletion) {
            completionPositionMs = position
            timelyCompletion = nowMs >= start && nowMs - start < ExactResumeSeek.COMPLETION_PROOF_DEADLINE_MS &&
                positionMatches(position)
        }
    }

    // The engine invalidates this checkpoint and recreates on the next play.
    // A deliberate pause during seek must not become a timeout while paused.
    fun suspend() { suspended = true }

    fun needsSurfaceProof(): Boolean = requireSurfaceProof && !surfacePresented &&
        !suspended && terminal == null && renderedFrame && timelyCompletion &&
        positionMatches(completionPositionMs)

    fun surfacePresented() {
        if (needsSurfaceProof()) surfacePresented = true
    }

    fun decide(nowMs: Long): ResumeSeekDecision {
        terminal?.let { return it }
        val start = startedAtMs ?: return ResumeSeekDecision.WAITING
        if (suspended) return ResumeSeekDecision.WAITING
        if (nowMs - start >= ExactResumeSeek.PRESENTATION_TIMEOUT_MS) {
            terminal = ResumeSeekDecision.TIMED_OUT
        } else {
            val position = completionPositionMs
            if (renderedFrame && timelyCompletion && positionMatches(position) &&
                (!requireSurfaceProof || surfacePresented)) {
                terminal = ResumeSeekDecision.VERIFIED
            }
        }
        return terminal ?: ResumeSeekDecision.WAITING
    }

    private fun positionMatches(position: Long?): Boolean = position != null &&
        position >= targetMs - ExactResumeSeek.POSITION_TOLERANCE_MS &&
        position <= targetMs + ExactResumeSeek.POSITION_TOLERANCE_MS
}
