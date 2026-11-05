package com.nexo.player.video

import java.net.URI

/** Android/Linux poll bits, including POLLRDHUP from the shipped NDK poll.h. */
internal object RemoteTransportClosePolicy {
    const val READ_HALF_CLOSED = 0x2000
    const val HANGUP = 0x0010
    const val INVALID_DESCRIPTOR = 0x0020

    fun transportClosed(pollEvents: Int): Boolean =
        pollEvents and INVALID_DESCRIPTOR == 0 &&
            pollEvents and (READ_HALF_CLOSED or HANGUP) != 0

    fun mayObserveContinuousTs(live: Boolean, nativeFormat: String?, effectiveHttpUrl: String?,
                              sawHlsRequest: Boolean): Boolean {
        if (!live || nativeFormat?.trim()?.lowercase() != "mpegts" || sawHlsRequest) return false
        val uri = runCatching { URI(effectiveHttpUrl ?: return false) }.getOrNull() ?: return false
        return uri.scheme in setOf("http", "https") && !uri.host.isNullOrBlank() &&
            !hlsUrl(effectiveHttpUrl)
    }

    fun hlsUrl(value: String?): Boolean {
        val path = runCatching { URI(value ?: return false).path.orEmpty().lowercase() }.getOrDefault("")
        return path.endsWith(".m3u8") || path.endsWith(".m3u")
    }
}

internal data class RemoteTransportCloseObservation(
    val sessionToken: Long,
    val socketInode: Long,
    val pollEvents: Int,
    val observedAtMillis: Long,
)
