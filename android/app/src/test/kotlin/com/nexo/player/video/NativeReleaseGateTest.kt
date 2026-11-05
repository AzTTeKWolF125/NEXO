package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class NativeReleaseGateTest {
    @Test fun failedReleaseNeverAllowsTheNextDecoderUntilAnActualSuccessfulRetry() {
        val gate = NativeReleaseGate()
        gate.begin(1L)
        gate.complete(1L, "native_release_failed")
        assertFalse(gate.isDrained)
        assertEquals("native_release_failed", gate.blockedReason)
        assertTrue(gate.canRetry(1L))
        gate.begin(1L)
        assertFalse(gate.isDrained)
        assertFalse(gate.canRetry(1L))
        gate.complete(1L)
        assertTrue(gate.isDrained)
        assertNull(gate.blockedReason)
    }

    @Test fun timeoutReportsBlockedStateButCannotStartConcurrentReleaseOrOpen() {
        val gate = NativeReleaseGate()
        gate.begin(2L)
        gate.markPending(2L)
        assertFalse(gate.isDrained)
        assertFalse(gate.canRetry(2L))
        assertEquals("native_release_pending", gate.blockedReason)
        gate.complete(2L)
        assertTrue(gate.isDrained)
    }

    @Test fun completionOfAnotherReleaseDoesNotEraseAReleaseFailure() {
        val gate = NativeReleaseGate()
        gate.begin(1L)
        gate.begin(2L)
        gate.complete(1L, "native_release_failed")
        gate.complete(2L)
        assertFalse(gate.isDrained)
        assertTrue(gate.canRetry(1L))
        assertFalse(gate.canRetry(2L))
    }
}
