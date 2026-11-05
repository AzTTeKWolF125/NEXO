package com.nexo.player.video

/** Native rendering only: does not disable MediaCodec or lower video resolution. */
internal object IjkVideoOutputPolicy {
    // Keep the validated live path. For VOD, GLES converts YUV to RGB in the
    // renderer instead of doing a full-frame RGB conversion on the CPU.
    // MediaCodec's opaque frames bypass this software overlay in IJK.
    fun overlay(isLive: Boolean): String = if (isLive) "fcc-rv32" else "fcc-_es2"

    // IJK can fall back internally (e.g. H.264 High 10) even when MediaCodec
    // was requested. A preselected hardware mode must not force FFmpeg to
    // one thread. Bound workers rather than using all cores on small TVs.
    fun softwareThreads(availableProcessors: Int): Int =
        availableProcessors.coerceIn(1, 2)
}
