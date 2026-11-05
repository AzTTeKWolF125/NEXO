package com.nexo.player.video

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DecoderRecoveryPolicyTest {
    @Test fun healthyPlaybackNeverCopiesVideoSurfaceEvenAfterHours() {
        val gate = VideoFrameProbeGate()
        for (now in 0L..3_600_000L step 2_000L) {
            assertFalse(gate.shouldProbe(now, true, 25f, 4_000L))
        }
    }

    @Test fun onlySustainedMissingOutputCanProbeAndHealthyOutputResetsIt() {
        val gate = VideoFrameProbeGate()
        assertFalse(gate.shouldProbe(0, true, 0f, 4_000))
        assertFalse(gate.shouldProbe(2_000, true, 0f, 4_000))
        assertTrue(gate.shouldProbe(4_000, true, 0f, 4_000))
        assertFalse(gate.shouldProbe(6_000, true, 25f, 4_000))
        assertFalse(gate.shouldProbe(8_000, true, 0f, 4_000))
        gate.reset()
        assertFalse(gate.shouldProbe(12_000, true, 0f, 4_000))
    }

    @Test fun unknownCountersAndNetworkStarvationDoNotCopySurfaces() {
        val gate = VideoFrameProbeGate()
        for (now in 0L..60_000L step 2_000L) {
            assertFalse(gate.shouldProbe(now, false, 0f, 4_000L))
            assertFalse(gate.shouldProbe(now, true, Float.NaN, 4_000L))
            assertFalse(gate.shouldProbe(now, true, 0f, 0L))
        }
    }

    @Test fun provenVodHardwareSurvivesLaterNetworkError() {
        assertTrue(DecoderRecoveryPolicy.keepHardware("auto", true))
    }

    @Test fun explicitHardwareNeverSilentlyChangesToSoftware() {
        assertTrue(DecoderRecoveryPolicy.keepHardware("hardware", false))
        assertTrue(DecoderRecoveryPolicy.keepHardware("hardware", true))
    }

    @Test fun unprovenAutoStillAllowsCompatibilityFallback() {
        assertFalse(DecoderRecoveryPolicy.keepHardware("auto", false))
    }

    @Test fun explicitSoftwareIsRespected() {
        assertFalse(DecoderRecoveryPolicy.keepHardware("software", true))
    }

    @Test fun recurringFailuresCannotOpenAnUnboundedLoop() {
        val budget = RecoveryBudget()
        assertTrue(budget.tryAcquire(1000))
        assertTrue(budget.tryAcquire(2000))
        assertTrue(budget.tryAcquire(3000))
        assertFalse(budget.tryAcquire(4000))
        assertFalse(budget.tryAcquire(60999))
        assertTrue(budget.tryAcquire(61000))
        budget.reset()
        assertTrue(budget.tryAcquire(61001))
    }

    @Test fun networkFailureDoesNotDeclareHardwareIncompatible() {
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "buffering_timeout", true, true))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "first_frame_timeout", false, false))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "ijk_error_-10000/0", false, false))
    }

    @Test fun noVideoAfterPrepareMayUseSoftwareInAutoOnly() {
        assertTrue(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "first_frame_timeout", true, true))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("hardware", false,
            "first_frame_timeout", true, true))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", true,
            "first_frame_timeout", true, true))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("software", false,
            "first_frame_timeout", true, true))
    }

    @Test fun audioOnlyInputIsNotEvidenceOfVideoDecoderFailure() {
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "first_frame_timeout", true, false))
    }

    @Test fun unchangedImageWithHealthyOutputNeverForcesReload() {
        // Includes long news stills, black scenes and black HDR screenshots.
        assertFalse(VideoOutputHealthPolicy.isStalled(600_000L, 25f, 4000L))
        assertFalse(VideoOutputHealthPolicy.isStalled(600_000L, 60f, 0L))
    }

    @Test fun shortOutputPauseOrNetworkStarvationDoesNotForceReload() {
        assertFalse(VideoOutputHealthPolicy.isStalled(7_999L, 0f, 4000L))
        assertFalse(VideoOutputHealthPolicy.isStalled(20_000L, 0f, 0L))
        assertFalse(VideoOutputHealthPolicy.isStalled(20_000L, Float.NaN, 4000L))
        assertFalse(VideoOutputHealthPolicy.isStalled(20_000L, -1f, 4000L))
    }

    @Test fun sustainedAbsentOutputWithQueuedVideoRecovers() {
        assertTrue(VideoOutputHealthPolicy.isStalled(8_000L, 0f, 1500L))
    }

    @Test fun longStaticShotNeedsSustainedBadStatsNotOneBadSample() {
        val monitor = VideoOutputHealthMonitor()
        assertFalse(monitor.sample(60_000L, 60_000L, 25f, 4000L))
        assertFalse(monitor.sample(62_000L, 62_000L, 0f, 4000L))
        assertFalse(monitor.sample(64_000L, 64_000L, 25f, 4000L))
        assertFalse(monitor.sample(66_000L, 66_000L, 0f, 4000L))
        assertFalse(monitor.sample(72_000L, 72_000L, 0f, 4000L))
        assertTrue(monitor.sample(74_000L, 74_000L, 0f, 4000L))
        monitor.reset()
        assertFalse(monitor.sample(76_000L, 76_000L, 0f, 4000L))
    }

    @Test fun softwareCompatibilityIsPerStreamBoundedAndExpires() {
        val cache = SoftwareCompatibilityCache()
        assertFalse(cache.contains("movie-a", 0L))
        cache.recordRendered("movie-a", 1000L)
        assertTrue(cache.contains("movie-a", 1001L))
        assertFalse(cache.contains("movie-b", 1001L))
        assertFalse(cache.contains("movie-a", 1_801_000L))
        for (i in 0..32) cache.recordRendered("channel-$i", 2000L)
        assertFalse(cache.contains("channel-0", 2001L))
        assertTrue(cache.contains("channel-32", 2001L))
    }
}
