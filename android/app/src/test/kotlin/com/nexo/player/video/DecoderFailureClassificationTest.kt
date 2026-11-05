package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class DecoderFailureClassificationTest {
    @Test fun networkOrOpaqueFailureBeforeFirstFrameNeverDeclaresHardwareIncompatible() {
        for (reason in listOf("ijk_error_-10000/-5", "ijk_error_-1004/0", "ijk_error_-110/0",
            "ijk_error_-10000/-104", "ijk_error_-10000/0", "live_eof")) {
            assertFalse(reason, DecoderRecoveryPolicy.allowSoftwareFallback("auto", false, reason, true, true))
        }
    }

    @Test fun confirmedDecoderFailureMayTrySoftwareOnlyInUnprovenAutoMode() {
        for (reason in listOf("ijk_error_-1010/0", "ijk_error_-10000/-1128613112")) {
            assertTrue(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false, reason, true, true))
            assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("hardware", false, reason, true, true))
            assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", true, reason, true, true))
        }
    }

    @Test fun firstFrameTimeoutWithHeadersButNoVideoPacketsKeepsHardware() {
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "first_frame_timeout", true, true, videoDataAvailable = false))
        assertTrue(DecoderRecoveryPolicy.allowSoftwareFallback("auto", false,
            "first_frame_timeout", true, true, videoDataAvailable = true))
        assertFalse(DecoderRecoveryPolicy.allowSoftwareFallback("hardware", false,
            "first_frame_timeout", true, true, videoDataAvailable = true))
    }
}
