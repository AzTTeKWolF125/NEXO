package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class PlaybackRateHealthTest {
    private fun feed(ratio: Double, healthy: Boolean = true): Pair<Boolean, Double?> {
        val monitor = PlaybackRateHealth()
        var slow = false
        for (i in 0..8) slow = monitor.sample(i * 1000L, 200000L + (i * 1000 * ratio).toLong(),
            true, !healthy, false, 5000L, 5000L) || slow
        return slow to monitor.measuredRatio
    }

    @Test fun halfSpeedRequiresEightSecondsOfMovingClockAndHealthyQueues() {
        val monitor = PlaybackRateHealth()
        for (i in 0..7) assertFalse(monitor.sample(i * 1000L, i * 500L,
            true, false, false, 4000, 4000))
        assertTrue(monitor.sample(8000, 4000, true, false, false, 4000, 4000))
        assertEquals(0.5, monitor.measuredRatio!!, 0.0001)
    }

    @Test fun normalCatchUpAndSingleOutlierAreNotHalfSpeed() {
        assertFalse(feed(1.0).first)
        assertFalse(feed(1.03).first)
        assertFalse(feed(0.85).first)
        val monitor = PlaybackRateHealth()
        for (i in 0..8) {
            val position = i * 1000L - if (i >= 4) 500L else 0L
            assertFalse(monitor.sample(i * 1000L, position, true, false, false, 5000, 5000))
        }
    }

    @Test fun pausedBufferingSeekingStarvationAndFrozenClockDoNotProveSlowRate() {
        assertFalse(feed(0.5, healthy = false).first)
        assertFalse(feed(0.0).first)
        for (kind in 0..3) {
            val monitor = PlaybackRateHealth()
            for (i in 0..20) assertFalse(monitor.sample(i * 1000L, i * 500L,
                kind != 0, kind == 1, kind == 2, if (kind == 3) 0 else 5000, 5000))
        }
    }

    @Test fun seekAndLifecycleGapDiscardOldWindowRatherThanBlameTheNextScene() {
        val monitor = PlaybackRateHealth()
        for (i in 0..5) assertFalse(monitor.sample(i * 1000L, i * 500L,
            true, false, false, 5000, 5000))
        assertFalse(monitor.sample(6000, 900000, true, false, false, 5000, 5000))
        assertFalse(monitor.sample(10000, 901000, true, false, false, 5000, 5000))
        for (i in 1..8) assertFalse(monitor.sample(10000 + i * 1000L, 901000 + i * 1000L,
            true, false, false, 5000, 5000))
    }

    @Test fun catchUpIsOptInAndUnavailableOnConstrainedSoftwareOrUnisocProfiles() {
        assertFalse(PlaybackRatePolicy.allowCatchUp(false, false, 8, false, false))
        assertFalse(PlaybackRatePolicy.allowCatchUp(true, true, 4, false, false))
        assertFalse(PlaybackRatePolicy.allowCatchUp(true, false, 2, false, false))
        assertFalse(PlaybackRatePolicy.allowCatchUp(true, false, 8, true, false))
        assertFalse(PlaybackRatePolicy.allowCatchUp(true, false, 8, false, true))
        assertTrue(PlaybackRatePolicy.allowCatchUp(true, false, 8, false, false))
    }

    @Test fun validSurfaceAlsoRequiresANonzeroNativeWindow() {
        assertFalse(VideoSurfaceReadiness.ready(true, 0, 1080))
        assertFalse(VideoSurfaceReadiness.ready(true, 1920, 0))
        assertFalse(VideoSurfaceReadiness.ready(false, 1920, 1080))
        assertTrue(VideoSurfaceReadiness.ready(true, 1920, 1080))
    }

    @Test fun readyAudioAloneCannotCompleteAnOpenThatHasVideoTracks() {
        assertFalse(VideoOpenReadiness.playable(true, true, false))
        assertFalse(VideoOpenReadiness.playable(false, true, true))
        assertTrue(VideoOpenReadiness.playable(true, true, true))
        assertTrue(VideoOpenReadiness.playable(true, false, false))
    }

    @Test fun fallbackRejectsTheObservedRollbackAndAcceptsTheExactBookmark() {
        val target = 3_582_000L
        assertFalse(VideoOpenReadiness.atResumePosition(target, 3_577_824L))
        assertFalse(VideoOpenReadiness.atResumePosition(target, 0L))
        assertTrue(VideoOpenReadiness.atResumePosition(target, target))
        assertTrue(VideoOpenReadiness.atResumePosition(target, target + 500L))
        assertFalse(VideoOpenReadiness.atResumePosition(target, target + 501L))
    }

    @Test fun hiddenPrimingPreservesTargetAndDoesNotResetRetryOnDecoderDetach() {
        val state = ResumeDecoderPriming()
        assertFalse(state.prepared(2104000, 0))
        assertTrue(state.tryRetry())
        assertTrue(state.prepared(2104000, 100))
        assertFalse(state.expired(6099))
        assertEquals(2104000L, state.framePresented())
        assertNull(state.framePresented())
        state.detach()
        assertFalse(state.tryRetry())
        assertFalse(state.prepared(2104000, 10000))
        state.reset()
        assertTrue(state.tryRetry())
        assertTrue(state.prepared(2104000, 10000))
        assertTrue(state.expired(16000))
        assertFalse(state.tryRetry())
        state.reset()
        assertTrue(state.tryRetry())
    }
}
