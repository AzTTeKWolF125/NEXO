package com.nexo.player.video

/** A media clock is not a wall clock. Never infer its rate during seek/starvation. */
internal class PlaybackRateHealth {
    private var startAtMs: Long? = null
    private var startPositionMs = 0L
    private var lastAtMs = 0L
    private var lastPositionMs = 0L
    var measuredRatio: Double? = null
        private set

    fun reset() {
        startAtMs = null
        lastAtMs = 0L
        measuredRatio = null
    }

    fun sample(nowMs: Long, positionMs: Long, playing: Boolean, buffering: Boolean,
               seeking: Boolean, videoCacheMs: Long, audioCacheMs: Long): Boolean {
        if (!playing || buffering || seeking || positionMs < 0L ||
            videoCacheMs < 1000L || audioCacheMs < 1000L) {
            reset()
            return false
        }
        val start = startAtMs
        if (start == null || nowMs <= lastAtMs || nowMs - lastAtMs > 2500L ||
            positionMs < lastPositionMs || positionMs - lastPositionMs > (nowMs - lastAtMs) * 2L) {
            startAtMs = nowMs
            startPositionMs = positionMs
            lastAtMs = nowMs
            lastPositionMs = positionMs
            measuredRatio = null
            return false
        }
        lastAtMs = nowMs
        lastPositionMs = positionMs
        val elapsed = nowMs - start
        if (elapsed < 8000L) return false
        val ratio = (positionMs - startPositionMs).toDouble() / elapsed
        measuredRatio = ratio
        // A stopped clock belongs to the existing stall detector. Require
        // sustained actual movement; neither one dropped frame nor network
        // buffering proves half-speed playback.
        val slow = ratio >= 0.2 && ratio < 0.8
        startAtMs = nowMs
        startPositionMs = positionMs
        return slow
    }
}

/** Optional catch-up is an explicit opt-in, never the default audio path. */
internal object PlaybackRatePolicy {
    const val NORMAL = 1.0f
    fun allowCatchUp(optedIn: Boolean, lowResource: Boolean, processors: Int,
                     unisoc: Boolean, software: Boolean): Boolean =
        optedIn && !lowResource && processors > 2 && !unisoc && !software
}

/** Surface.isValid does not imply that its native window has a renderable size. */
internal object VideoSurfaceReadiness {
    fun ready(valid: Boolean, width: Int, height: Int): Boolean = valid && width > 0 && height > 0
}

internal object VideoOpenReadiness {
    fun playable(ready: Boolean, hasVideo: Boolean, firstFrame: Boolean): Boolean =
        ready && (!hasVideo || firstFrame)

    fun atResumePosition(targetMs: Long, actualMs: Long): Boolean =
        actualMs >= targetMs - ExactResumeSeek.POSITION_TOLERANCE_MS &&
            actualMs - targetMs <= ExactResumeSeek.POSITION_TOLERANCE_MS
}

/** A single hidden decoder-prime retry survives instance/Surface replacement. */
internal class ResumeDecoderPriming {
    var retryUsed = false
        private set
    var active = false
        private set
    private var startedAtMs = 0L
    private var targetMs = 0L
    private var pendingRetry = false

    fun reset() { retryUsed = false; pendingRetry = false; detach() }
    fun detach() { active = false; startedAtMs = 0L }
    fun cancelPending() { pendingRetry = false; detach() }
    fun tryRetry(): Boolean {
        if (retryUsed) return false
        retryUsed = true
        pendingRetry = true
        return true
    }
    fun prepared(targetMs: Long, nowMs: Long): Boolean {
        this.targetMs = targetMs
        active = pendingRetry && targetMs > 1000L
        pendingRetry = false
        startedAtMs = nowMs
        return active
    }
    fun framePresented(): Long? {
        if (!active) return null
        active = false
        return targetMs
    }
    fun expired(nowMs: Long): Boolean = active && nowMs - startedAtMs >= 6000L
}
