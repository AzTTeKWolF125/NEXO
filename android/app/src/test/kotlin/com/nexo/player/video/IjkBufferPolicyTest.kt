package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class IjkBufferPolicyTest {
    @Test fun bundledNativeOptionsAndBoundsAreUsedForEveryProfile() {
        val profiles = listOf("low_latency", "balanced", "stable", "unknown")
            .flatMap { mode -> listOf(true, false).map { IjkBufferPolicy.live(mode, it) } } +
            listOf(IjkBufferPolicy.vod(true), IjkBufferPolicy.vod(false))
        profiles.forEach { profile ->
            assertFalse(profile.options().containsKey("max_cached_duration"))
            assertEquals(50_000, profile.options()["min-frames"])
            assertEquals(0, profile.options()["infbuf"])
            assertTrue(profile.maxPacketBytes in 1..15 * 1024 * 1024)
            assertTrue(profile.firstWatermarkMs in 100..profile.nextWatermarkMs)
            assertTrue(profile.nextWatermarkMs <= profile.lastWatermarkMs)
            assertTrue(profile.lastWatermarkMs <= 5_000)
        }
    }

    @Test fun lowRamPacketCacheIsCappedAndStableDoesNotIncreaseRam() {
        assertEquals(8 * 1024 * 1024, IjkBufferPolicy.live("stable", true).maxPacketBytes)
        assertEquals(8 * 1024 * 1024, IjkBufferPolicy.vod(true).maxPacketBytes)
        assertEquals(IjkBufferPolicy.live("stable", true).maxPacketBytes,
            IjkBufferPolicy.live("low_latency", true).maxPacketBytes)
    }

    @Test fun lowLatencyStartsBeforeStableButDoesNotUseTenPacketPrefetch() {
        val fast = IjkBufferPolicy.live("low_latency", true)
        val stable = IjkBufferPolicy.live("stable", true)
        assertTrue(fast.firstWatermarkMs < stable.firstWatermarkMs)
        assertEquals(IjkBufferPolicy.live("unknown", true), fast)
        assertEquals(50_000, fast.options()["min-frames"])
    }
}
