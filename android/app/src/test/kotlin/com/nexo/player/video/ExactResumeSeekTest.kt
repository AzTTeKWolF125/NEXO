package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class ExactResumeSeekTest {
    @Test fun bookmarkedRemoteTvMoviesAndEpisodesPreferMedia3InAutoMode() {
        val url = "https://example.invalid/movie.mp4"
        assertTrue(ExactResumeSeek.preferMedia3(true, false, "auto", "vod", 1_001L, url))
        assertTrue(ExactResumeSeek.preferMedia3(true, false, "auto", "series", 50_000L, url))
        assertTrue(ExactResumeSeek.preferMedia3(true, false, "auto", "episode", 50_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(false, false, "auto", "vod", 50_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(true, true, "auto", "vod", 50_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(true, false, "auto", "vod", 1_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(true, false, "hardware", "vod", 50_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(true, false, "software", "vod", 50_000L, url))
        assertFalse(ExactResumeSeek.preferMedia3(true, false, "auto", "vod", 50_000L, "file:///movie.mp4"))
        assertFalse(ExactResumeSeek.preferMedia3(true, false, "auto", "local", 50_000L, url))
    }

    @Test fun exactMedia3ResumeDoesNotRetryDeniedOrGoneSources() {
        assertTrue(ExactResumeSeek.terminalMedia3HttpStatus(401, false))
        assertTrue(ExactResumeSeek.terminalMedia3HttpStatus(403, true))
        assertTrue(ExactResumeSeek.terminalMedia3HttpStatus(410, true))
        assertFalse(ExactResumeSeek.terminalMedia3HttpStatus(410, false))
        assertFalse(ExactResumeSeek.terminalMedia3HttpStatus(503, true))
    }

    @Test fun fasterPrerollOnlyAppliesBeforeInitialProofAndNeverToARebuffer() {
        assertFalse(ExactResumeSeek.initialPrerollReady(true, false, 749_999L, 1.0f))
        assertTrue(ExactResumeSeek.initialPrerollReady(true, false, 750_000L, 1.0f))
        assertFalse(ExactResumeSeek.initialPrerollReady(true, true, 750_000L, 1.0f))
        assertFalse(ExactResumeSeek.initialPrerollReady(false, false, 750_000L, 1.0f))
    }

    @Test fun nativeSeekProofStillWaitsForTheCurrentSurfaceBuffer() {
        val gate = ExactResumeSeekGate(2104000L, requireSurfaceProof = true)
        gate.start(0)
        gate.frameRendered(afterSeek = true)
        gate.accurateSeekCompleted(2104019L, 0, 1200)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(1300))
        assertTrue(gate.needsSurfaceProof())
        assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6500))
        gate.surfacePresented()
        assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6600))
    }

    @Test fun anOldSurfaceCopyCannotVerifyTheLaterRestoredFrame() {
        val gate = ExactResumeSeekGate(2104000L, requireSurfaceProof = true)
        gate.start(0)
        gate.surfacePresented()
        gate.frameRendered(afterSeek = true)
        gate.accurateSeekCompleted(2104019L, 0, 1200)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(1300))
        gate.surfacePresented()
        assertEquals(ResumeSeekDecision.VERIFIED, gate.decide(1400))
    }
    @Test fun precisionIsScopedToVodCheckpointsWithoutChangingNormalProfiles() {
        assertFalse(ExactResumeSeek.requiresVerification(true, 1_995_045))
        assertFalse(ExactResumeSeek.requiresVerification(false, 0))
        assertFalse(ExactResumeSeek.requiresVerification(false, 1_000))
        assertTrue(ExactResumeSeek.requiresVerification(false, 1_001))
        assertFalse(ExactResumeSeek.nativeAccurateSeek(true, false, 1_995_045))
        assertFalse(ExactResumeSeek.nativeAccurateSeek(false, true, 0))
        assertTrue(ExactResumeSeek.nativeAccurateSeek(false, true, 1_995_045))
        assertTrue(ExactResumeSeek.nativeAccurateSeek(false, false, 0))
    }

    @Test fun theObservedNineSecondRollbackCannotBePublishedEvenWhenAFrameRenders() {
        val gate = ExactResumeSeekGate(1_995_045)
        gate.start(100)
        gate.accurateSeekCompleted(1_986_037, 0, 150)
        gate.frameRendered()
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(1_000))
        assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6_600))
    }

    @Test fun demuxOrAudioClockCannotUnlockWithoutAccurateCompletionAndVideo() {
        val gate = ExactResumeSeekGate(1_995_045)
        gate.start(100)
        gate.frameRendered()
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(200))
        gate.accurateSeekCompleted(1_995_070, 0, 250)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(251))
        gate.frameRendered(afterSeek = true)
        assertEquals(ResumeSeekDecision.VERIFIED, gate.decide(252))
    }

    @Test fun accurateCompletionBeforeFirstFrameWaitsForActualVideo() {
        val gate = ExactResumeSeekGate(60_000)
        gate.start(0)
        gate.accurateSeekCompleted(60_030, 0, 150)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(160))
        gate.frameRendered()
        assertEquals(ResumeSeekDecision.VERIFIED, gate.decide(200))
    }

    @Test fun seekSerialFrameMayArriveBeforeAccurateCompletionWithoutFalseTimeout() {
        val gate = ExactResumeSeekGate(1_995_045)
        gate.start(0)
        gate.frameRendered(afterSeek = true)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(100))
        gate.accurateSeekCompleted(1_995_070, 0, 150)
        assertEquals(ResumeSeekDecision.VERIFIED, gate.decide(200))
    }

    @Test fun containerStartTimeIsRemovedWithoutInventingAClockOffset() {
        val gate = ExactResumeSeekGate(60_000)
        gate.start(0)
        gate.accurateSeekCompleted(74_020, 14_000_000, 150)
        gate.frameRendered()
        assertEquals(60_020L, gate.completionPositionMs)
        assertEquals(ResumeSeekDecision.VERIFIED, gate.decide(200))
        assertNull(ExactResumeSeek.mediaPosition(-1, 0))
        assertNull(ExactResumeSeek.mediaPosition(1_000, 14_000_000))
        assertEquals(60_000L, ExactResumeSeek.mediaPosition(60_000, Long.MIN_VALUE))
    }

    @Test fun nativeTimeoutMayReportCompleteButFarOrUnknownPtsIsNotSuccess() {
        for (pts in listOf(-1L, 0L, 30_000L, 90_000L)) {
            val gate = ExactResumeSeekGate(60_000)
            gate.start(0)
            gate.accurateSeekCompleted(pts, 0, 150)
            gate.frameRendered()
            assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6_500))
            gate.accurateSeekCompleted(60_000, 0, 6_501)
            assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6_501))
        }
    }

    @Test fun audioCompletionAfterVideoTimeoutCannotReleaseAnOldSeekSerialFrame() {
        for (arrival in listOf(4_900L, 5_000L, 5_100L)) {
            val gate = ExactResumeSeekGate(60_000)
            gate.start(0)
            gate.frameRendered(afterSeek = true)
            gate.accurateSeekCompleted(60_020, 0, arrival)
            assertEquals(ResumeSeekDecision.WAITING, gate.decide(5_200))
            assertEquals(ResumeSeekDecision.TIMED_OUT, gate.decide(6_500))
        }
    }

    @Test fun pausedPrerollCannotTimeoutOrPublishAndNewAttemptDoesNotKeepOldEvidence() {
        val gate = ExactResumeSeekGate(60_000)
        gate.start(0)
        gate.suspend()
        gate.accurateSeekCompleted(60_000, 0, 150)
        gate.frameRendered()
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(1_000_000))
        gate.start(1_000_001)
        assertEquals(ResumeSeekDecision.WAITING, gate.decide(1_000_002))
    }
}
