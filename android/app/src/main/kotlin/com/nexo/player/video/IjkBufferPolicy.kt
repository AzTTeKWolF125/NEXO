package com.nexo.player.video

/** Options present in the bundled IJK 0.8.8, not a duration limit from a fork. */
internal data class IjkBufferPolicy(
    val maxPacketBytes: Int,
    val firstWatermarkMs: Int,
    val nextWatermarkMs: Int,
    val lastWatermarkMs: Int,
) {
    fun options(): Map<String, Int> = mapOf(
        "packet-buffering" to 1,
        "infbuf" to 0,
        "max-buffer-size" to maxPacketBytes,
        // IJK's native default, also left unchanged by IPTV_INSP. Setting 10
        // made the read thread stop after ~0.3 s and prematurely end buffering.
        "min-frames" to 50_000,
        "first-high-water-mark-ms" to firstWatermarkMs,
        "next-high-water-mark-ms" to nextWatermarkMs,
        "last-high-water-mark-ms" to lastWatermarkMs,
    )

    companion object {
        fun live(mode: String, lowRam: Boolean): IjkBufferPolicy {
            val bytes = (if (lowRam) 8 else 15) * 1024 * 1024
            return when (mode) {
                "stable" -> IjkBufferPolicy(bytes, 1_000, 2_500, 5_000)
                "balanced" -> IjkBufferPolicy(bytes, 750, 2_000, 4_000)
                else -> IjkBufferPolicy(bytes, 500, 1_000, 2_500)
            }
        }

        fun vod(lowRam: Boolean) = IjkBufferPolicy(
            (if (lowRam) 8 else 15) * 1024 * 1024, 1_500, 3_000, 5_000,
        )
    }
}
