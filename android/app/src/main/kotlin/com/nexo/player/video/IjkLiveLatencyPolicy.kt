package com.nexo.player.video

/**
 * Gradually drains an observed local live queue; it cannot measure broadcast delay.
 * Own one instance per engine and call [reset] for every new playback intent.
 * This policy never seeks, reopens a source, changes packet limits or retries I/O.
 */
internal class IjkLiveLatencyPolicy {
    data class Sample(
        val nowMs: Long,
        val isLive: Boolean,
        val knownLiveSource: Boolean,
        val bufferMode: String,
        val firstFrame: Boolean,
        val isPlaying: Boolean,
        val isBuffering: Boolean,
        val hardwareDecoder: Boolean,
        val isUnisoc: Boolean,
        val videoCacheMs: Long?,
        val audioCacheMs: Long?,
        val outputFps: Float?,
        val decodeFps: Float?,
    )

    companion object {
        const val NORMAL_SPEED = 1.0f
        const val CATCH_UP_SPEED = 1.03f
        private const val STARTUP_GRACE_MS = 15_000L
        private const val HIGH_QUEUE_HOLD_MS = 10_000L
        private const val HIGH_QUEUE_MS = 6_000L
        private const val RELEASE_QUEUE_MS = 3_000L
        private const val UNDERRUN_COOLDOWN_MS = 60_000L
        // A suspended/missed ticker cannot prove that its last queue stayed high.
        private const val MAX_SAMPLE_GAP_MS = 2_000L
        private const val MIN_HEALTHY_FPS = 15f
        private const val MIN_OUTPUT_DECODE_RATIO = 0.8f
    }

    private var intentStartedAtMs: Long? = null
    private var lastSampleAtMs: Long? = null
    private var highQueueSinceMs: Long? = null
    private var lastUnderrunAtMs: Long? = null

    var isCatchingUp = false
        private set
    var disabledForIntent = false
        private set

    fun reset(nowMs: Long) {
        intentStartedAtMs = nowMs.takeIf { it >= 0L }
        lastSampleAtMs = intentStartedAtMs
        highQueueSinceMs = null
        lastUnderrunAtMs = null
        isCatchingUp = false
        disabledForIntent = false
    }

    /** The runtime attempts 1x once, then makes no further speed calls this intent. */
    fun onSpeedFailure() {
        disabledForIntent = true
        stop()
    }

    /** Fresh queues invalidate evidence, but never forgive this intent's failure/cooldown. */
    fun onPlayerRecreated() {
        stop()
    }

    fun desiredSpeed(sample: Sample): Float {
        val start = intentStartedAtMs ?: return stop()
        if (sample.nowMs < 0L || disabledForIntent) return stop()
        val previous = lastSampleAtMs
        lastSampleAtMs = sample.nowMs
        if (sample.nowMs < start || (previous != null && sample.nowMs < previous)) {
            // Clock rollback is not an intent reset: preserve failure/cooldown safety.
            intentStartedAtMs = sample.nowMs
            if (lastUnderrunAtMs != null) lastUnderrunAtMs = sample.nowMs
            return stop()
        }
        if (previous != null && sample.nowMs - previous > MAX_SAMPLE_GAP_MS) stop()

        if (!sample.isLive || !sample.knownLiveSource ||
            sample.bufferMode != "low_latency" || !sample.firstFrame ||
            !sample.hardwareDecoder || sample.isUnisoc
        ) return stop()

        val video = sample.videoCacheMs
        val audio = sample.audioCacheMs
        if (sample.isBuffering) {
            lastUnderrunAtMs = sample.nowMs
            return stop()
        }
        // Missing/invalid duration is unknown, never evidence of excess latency.
        if (video == null || audio == null || video < 0L || audio < 0L) return stop()
        if (sample.isPlaying && (video == 0L || audio == 0L)) {
            lastUnderrunAtMs = sample.nowMs
            return stop()
        }
        if (!sample.isPlaying || !healthyFps(sample)) return stop()
        val underrun = lastUnderrunAtMs
        if (underrun != null && sample.nowMs - underrun < UNDERRUN_COOLDOWN_MS) {
            return stop()
        }
        if (sample.nowMs - start < STARTUP_GRACE_MS) return stop()
        if (video < RELEASE_QUEUE_MS || audio < RELEASE_QUEUE_MS) return stop()
        if (isCatchingUp) return CATCH_UP_SPEED

        if (video <= HIGH_QUEUE_MS || audio <= HIGH_QUEUE_MS) return stop()
        val highSince = highQueueSinceMs
        if (highSince == null) {
            highQueueSinceMs = sample.nowMs
            return NORMAL_SPEED
        }
        if (sample.nowMs - highSince < HIGH_QUEUE_HOLD_MS) return NORMAL_SPEED
        isCatchingUp = true
        return CATCH_UP_SPEED
    }

    private fun healthyFps(sample: Sample): Boolean {
        val output = sample.outputFps ?: return false
        val decoded = sample.decodeFps ?: return false
        return output.isFinite() && decoded.isFinite() &&
            output >= MIN_HEALTHY_FPS && decoded >= MIN_HEALTHY_FPS &&
            output >= decoded * MIN_OUTPUT_DECODE_RATIO
    }

    private fun stop(): Float {
        highQueueSinceMs = null
        isCatchingUp = false
        return NORMAL_SPEED
    }
}
