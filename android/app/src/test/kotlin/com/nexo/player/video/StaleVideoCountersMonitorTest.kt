package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class StaleVideoCountersMonitorTest {
    @Test fun frozenDecoderCanReportHealthyButStaleFps() {
        val monitor = StaleVideoCountersMonitor()
        for (i in 0L..8L step 2) {
            assertFalse(monitor.sample(i * 1000, i * 1000, 24f, 24f, 4000))
        }
        assertTrue(monitor.sample(10_000, 10_000, 24f, 24f, 4000))
    }

    @Test fun consumedVideoQueueIsHealthyEvenWithConstantFpsAndStaticPicture() {
        val monitor = StaleVideoCountersMonitor()
        for (i in 0L..60L step 2) {
            assertFalse(monitor.sample(i * 1000, i * 1000, 24f, 24f, 4000 + i * 41))
        }
    }

    @Test fun pausedClockAndNetworkStarvationAreNotDecoderFailures() {
        val monitor = StaleVideoCountersMonitor()
        for (i in 0L..60L step 2) {
            assertFalse(monitor.sample(i * 1000, 5000, 24f, 24f, 4000))
            assertFalse(monitor.sample(i * 1000, i * 1000, 24f, 24f, 0))
        }
    }

    @Test fun recoveryOrSeekClearsEvidence() {
        val monitor = StaleVideoCountersMonitor()
        monitor.sample(0, 0, 24f, 24f, 4000)
        assertTrue(monitor.sample(12_000, 12_000, 24f, 24f, 4000))
        monitor.reset()
        assertFalse(monitor.sample(14_000, 14_000, 24f, 24f, 4000))
    }
}
