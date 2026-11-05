package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class LiveOpeningPolicyTest {
    @Test fun emptyLiveCandidateAdvancesWithoutRepeatingTheDeadUrl() {
        assertTrue(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(true, false, false, 0L))
        assertFalse(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(true, false, false, -1L))
        assertFalse(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(true, false, false, 100L))
        assertFalse(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(true, false, true, 0L))
        assertFalse(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(true, true, false, 0L))
        assertFalse(PlaybackFailurePolicy.shouldAdvanceEmptyLiveCandidate(false, false, false, 0L))
    }

    @Test fun inputProgressCanExtendPreparationOnlyOnceAndNeverBySocketPresenceAlone() {
        val progress = LiveOpeningProgress()
        assertFalse(progress.shouldExtend(false, 0L))
        assertFalse(progress.shouldExtend(false, -1L))
        assertTrue(progress.shouldExtend(false, 1000L))
        assertFalse(progress.shouldExtend(false, 2000L))
        progress.reset()
        assertFalse(progress.shouldExtend(true, 3000L))
        assertTrue(progress.shouldExtend(false, 3000L))
    }

    @Test fun onlyDefiniteAuthorizationDenialStopsNetworkRecovery() {
        assertTrue(PlaybackFailurePolicy.authorizationDenied(401))
        assertTrue(PlaybackFailurePolicy.authorizationDenied(403))
        for (status in listOf(0, 200, 404, 429, 500, 503)) {
            assertFalse(PlaybackFailurePolicy.authorizationDenied(status))
        }
    }
}
