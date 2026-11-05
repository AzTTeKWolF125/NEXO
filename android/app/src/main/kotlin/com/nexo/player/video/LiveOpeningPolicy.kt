package com.nexo.player.video

internal object PlaybackFailurePolicy {
    fun authorizationDenied(httpStatus: Int): Boolean = httpStatus == 401 || httpStatus == 403

    // An opaque I/O error or a TCP EOF is not proof of administrative revocation.
    fun shouldAdvanceEmptyLiveCandidate(live: Boolean, firstFrame: Boolean,
                                        prepared: Boolean, receivedBytes: Long): Boolean =
        live && !firstFrame && !prepared && receivedBytes == 0L
}

/** A bounded extension requires observed input progress, not just an open socket. */
internal class LiveOpeningProgress {
    private var extended = false

    fun reset() { extended = false }

    fun shouldExtend(prepared: Boolean, receivedBytes: Long): Boolean {
        if (prepared || receivedBytes <= 0L || extended) return false
        extended = true
        return true
    }
}
