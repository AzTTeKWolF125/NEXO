package com.nexo.player.video

import java.util.ArrayDeque

internal object DecoderRecoveryPolicy {
    fun keepHardware(mode: String, hasRenderedHardware: Boolean): Boolean =
        mode == "hardware" || (mode != "software" && hasRenderedHardware)

    // A timeout before receiving video is not evidence of an incompatible GPU.
    fun allowSoftwareFallback(
        mode: String,
        hasRenderedHardware: Boolean,
        reason: String,
        prepared: Boolean,
        hasVideo: Boolean,
        videoDataAvailable: Boolean = true,
    ): Boolean = mode == "auto" && !hasRenderedHardware && prepared && hasVideo &&
        ((reason == "first_frame_timeout" && videoDataAvailable) || isConfirmedDecoderFailure(reason))

    private fun isConfirmedDecoderFailure(reason: String): Boolean {
        if (!reason.startsWith("ijk_error_")) return false
        val codes = reason.removePrefix("ijk_error_").split('/')
        val what = codes.getOrNull(0)?.toIntOrNull()
        val extra = codes.getOrNull(1)?.toIntOrNull()
        // MEDIA_ERROR_UNSUPPORTED or FFmpeg AVERROR_DECODER_NOT_FOUND.
        // Generic IJK, EOF, socket and timeout errors say nothing about HW.
        return what == -1010 || extra == -1128613112
    }
}

internal object VideoOutputHealthPolicy {
    // Static scenes, HDR/protected screenshots and black frames are not faults.
    // Require both absent output and queued video, independently of the brand.
    fun isStalled(unchangedMs: Long, outputFps: Float, cachedVideoMs: Long): Boolean =
        unchangedMs >= 8_000L && hasQueuedVideoWithoutOutput(outputFps, cachedVideoMs)

    fun hasQueuedVideoWithoutOutput(outputFps: Float, cachedVideoMs: Long): Boolean =
        outputFps.isFinite() && outputFps >= 0f && outputFps <= 0.5f && cachedVideoMs >= 1_500L
}

/** Never read GPU surfaces during healthy playback or ordinary network starvation. */
internal class VideoFrameProbeGate {
    private var suspectSinceMs: Long? = null

    fun reset() { suspectSinceMs = null }

    fun shouldProbe(nowMs: Long, statsObserved: Boolean, outputFps: Float, cachedVideoMs: Long): Boolean {
        if (!statsObserved || !VideoOutputHealthPolicy.hasQueuedVideoWithoutOutput(outputFps, cachedVideoMs)) {
            reset()
            return false
        }
        val since = suspectSinceMs ?: nowMs.also { suspectSinceMs = it }
        return nowMs - since >= 4_000L
    }
}

/** IJK updates its FPS property only on a frame: after a freeze it can still say 24.
 * Require the compressed video queue AND both FPS samples to remain identical
 * while the audio clock advances before asking for an expensive PixelCopy.
 * This is suspicion only; repeated identical actual frames must still confirm it.
 */
internal class StaleVideoCountersMonitor {
    private var lastSample: Triple<Float, Float, Long>? = null
    private var lastPositionMs = -1L
    private var unchangedSinceMs = 0L

    fun reset() {
        lastSample = null
        lastPositionMs = -1L
        unchangedSinceMs = 0L
    }

    fun sample(nowMs: Long, positionMs: Long, outputFps: Float,
               decodeFps: Float, cachedVideoMs: Long): Boolean {
        if (!outputFps.isFinite() || !decodeFps.isFinite() ||
            outputFps <= 0.5f || decodeFps < 0f || cachedVideoMs < 1500L) {
            reset()
            return false
        }
        val current = Triple(outputFps, decodeFps, cachedVideoMs)
        if (current != lastSample || positionMs <= lastPositionMs + 250L) {
            unchangedSinceMs = nowMs
        }
        lastSample = current
        lastPositionMs = positionMs
        return nowMs - unchangedSinceMs >= 10_000L
    }
}

/** A long static shot must not turn one bad FPS sample into a decoder reset. */
internal class VideoOutputHealthMonitor {
    private var noOutputSinceMs: Long? = null

    fun reset() { noOutputSinceMs = null }

    fun sample(nowMs: Long, unchangedMs: Long, outputFps: Float, cachedVideoMs: Long): Boolean {
        if (!VideoOutputHealthPolicy.hasQueuedVideoWithoutOutput(outputFps, cachedVideoMs)) {
            reset()
            return false
        }
        val since = noOutputSinceMs ?: nowMs.also { noOutputSinceMs = it }
        return unchangedMs >= 8_000L &&
            VideoOutputHealthPolicy.isStalled(nowMs - since, outputFps, cachedVideoMs)
    }
}

/** Remember successful software recovery, never a network failure or an attempt. */
internal class SoftwareCompatibilityCache {
    private val entries = LinkedHashMap<String, Long>()

    fun recordRendered(key: String, nowMs: Long) {
        entries.remove(key)
        entries[key] = nowMs
        while (entries.size > 32) entries.remove(entries.keys.first())
    }

    fun contains(key: String, nowMs: Long): Boolean {
        val learnedAt = entries[key] ?: return false
        if (nowMs - learnedAt >= 30 * 60_000L) {
            entries.remove(key)
            return false
        }
        return true
    }
}

/** Bound even failures that briefly render a frame between two retries. */
internal class RecoveryBudget {
    private val attempts = ArrayDeque<Long>()

    fun reset() = attempts.clear()

    fun tryAcquire(nowMs: Long): Boolean {
        while (attempts.isNotEmpty() && nowMs - attempts.first >= 60_000L) {
            attempts.removeFirst()
        }
        if (attempts.size >= 3) return false
        attempts.addLast(nowMs)
        return true
    }
}
