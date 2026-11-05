package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class PlaybackResumeStateTest {
    @Test fun preparationFailureRetainsContinueWatchingBookmark() {
        assertEquals(600_000L, PlaybackCheckpoint.resolve(false, 0, null, 600_000))
    }

    @Test fun pendingSeekOverridesBookmarkIncludingZero() {
        assertEquals(0L, PlaybackCheckpoint.resolve(false, 0, 0, 600_000))
        assertEquals(570_000L, PlaybackCheckpoint.resolve(false, 0, 570_000, 600_000))
    }

    @Test fun preparedRewindDoesNotJumpBackToInitialBookmark() {
        assertEquals(30_000L, PlaybackCheckpoint.resolve(true, 30_000, null, 600_000))
    }

    @Test fun shortPauseKeepsDecoder() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_000)
        assertFalse(state.playWhenReady)
        assertNull(state.resume(2_000))
        assertTrue(state.playWhenReady)
    }

    @Test fun longPauseKeepsHealthyDecoderAtItsExistingPosition() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_123)
        assertNull(state.resume(241_000))
        assertNull(state.resume(250_000))
    }

    @Test fun repeatedPauseDoesNotInvalidateHealthyDecoder() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_000)
        state.pause(240_000, 45_000)
        assertNull(state.resume(241_000))
    }

    @Test fun aRealInvalidationAfterLongPauseStillReopensAtSavedCheckpoint() {
        val state = PlaybackResumeState()
        state.pause(1_000, 1_995_045)
        state.invalidate(1_995_045)
        assertEquals(1_995_045L, state.resume(301_000))
    }

    @Test fun socketFailureAndSurfaceLossDoNotUnpause() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_000)
        state.invalidate(45_000)
        assertFalse(state.playWhenReady)
        state.invalidate(0)
        assertEquals(45_000L, state.resume(2_000))
    }

    @Test fun rewindDuringInvalidPauseIsRespectedIncludingZero() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_000)
        state.invalidate(45_000)
        state.seek(0)
        assertEquals(0L, state.resume(241_000))
    }

    @Test fun newSourceClearsPreviousPause() {
        val state = PlaybackResumeState()
        state.pause(1_000, 45_000)
        state.invalidate(45_000)
        state.reset()
        assertTrue(state.playWhenReady)
        assertNull(state.resume(250_000))
    }

    @Test fun oldDisplayCannotAttachOrDetachNewOwner() {
        val owner = DisplayOwner<Any>()
        val old = Any()
        val current = Any()
        owner.claim(old)
        owner.claim(current)
        owner.release(old)
        assertFalse(owner.owns(old))
        assertTrue(owner.owns(current))
        owner.release(current)
        assertFalse(owner.owns(current))
    }
}
