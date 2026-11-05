package com.nexo.player.video

import org.junit.Assert.assertEquals
import org.junit.Test

class IjkVideoOutputPolicyTest {
    @Test fun liveOverlayRemainsUnchangedAndVodUsesYuvRenderer() {
        assertEquals("fcc-rv32", IjkVideoOutputPolicy.overlay(true))
        assertEquals("fcc-_es2", IjkVideoOutputPolicy.overlay(false))
    }

    @Test fun implicitSoftwareFallbackGetsBoundedWorkers() {
        assertEquals(1, IjkVideoOutputPolicy.softwareThreads(0))
        assertEquals(1, IjkVideoOutputPolicy.softwareThreads(1))
        assertEquals(2, IjkVideoOutputPolicy.softwareThreads(2))
        assertEquals(2, IjkVideoOutputPolicy.softwareThreads(4))
        assertEquals(2, IjkVideoOutputPolicy.softwareThreads(16))
    }
}
