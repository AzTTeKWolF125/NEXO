package com.nexo.player.video

internal object PlaybackCheckpoint {
    fun resolve(prepared: Boolean, measuredMs: Long, queuedMs: Long?, bookmarkMs: Long): Long =
        (queuedMs ?: if (prepared) measuredMs else bookmarkMs).coerceAtLeast(0L)
}

/** User intent survives asynchronous prepare, socket errors and Surface recreation. */
internal class PlaybackResumeState {
    var playWhenReady = true
        private set
    private var pausedPositionMs = 0L
    var reopenPositionMs: Long? = null
        private set

    fun reset() {
        playWhenReady = true
        pausedPositionMs = 0L
        reopenPositionMs = null
    }

    fun pause(@Suppress("UNUSED_PARAMETER") nowMs: Long, positionMs: Long) {
        playWhenReady = false
        pausedPositionMs = positionMs.coerceAtLeast(0L)
    }

    fun invalidate(positionMs: Long) {
        // Do not replace the saved position with zero after native release.
        if (reopenPositionMs == null) reopenPositionMs = positionMs.coerceAtLeast(0L)
    }

    fun seek(positionMs: Long) {
        pausedPositionMs = positionMs.coerceAtLeast(0L)
        if (reopenPositionMs != null) reopenPositionMs = pausedPositionMs
    }

    fun resume(@Suppress("UNUSED_PARAMETER") nowMs: Long): Long? {
        // Age alone is not an invalidation. Keep a healthy paused decoder and
        // its exact position; errors/Surface loss explicitly request a reopen.
        playWhenReady = true
        return reopenPositionMs
    }

    fun rendererRecreated() { reopenPositionMs = null }
}

/** Late callbacks from a disposed PlatformView must never reclaim video output. */
internal class DisplayOwner<T : Any> {
    private var owner: T? = null
    fun claim(next: T) { owner = next }
    fun owns(candidate: T): Boolean = owner === candidate
    fun release(candidate: T) { if (owns(candidate)) owner = null }
}
