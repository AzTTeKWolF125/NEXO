package com.nexo.player.video

import org.junit.Assert.assertEquals as junitAssertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class IjkLiveLatencyPolicyTest {
    private fun assertEquals(expected: Float, actual: Float) =
        junitAssertEquals(expected, actual, 0f)

    private fun sample(now: Long) = IjkLiveLatencyPolicy.Sample(
        nowMs = now,
        isLive = true,
        knownLiveSource = true,
        bufferMode = "low_latency",
        firstFrame = true,
        isPlaying = true,
        isBuffering = false,
        hardwareDecoder = true,
        isUnisoc = false,
        videoCacheMs = 8_000L,
        audioCacheMs = 8_000L,
        outputFps = 25f,
        decodeFps = 25f,
    )

    private fun observe(
        policy: IjkLiveLatencyPolicy,
        start: Long,
        end: Long,
        change: (IjkLiveLatencyPolicy.Sample) -> IjkLiveLatencyPolicy.Sample = { it },
    ): Float {
        var speed = IjkLiveLatencyPolicy.NORMAL_SPEED
        for (now in start..end step 500L) speed = policy.desiredSpeed(change(sample(now)))
        return speed
    }

    private fun running(): IjkLiveLatencyPolicy = IjkLiveLatencyPolicy().also {
        it.reset(0L)
        assertEquals(1.03f, observe(it, 0L, 25_000L))
    }

    @Test fun startupAndSustainedQueueAreBothRequiredBeforeAcceleration() {
        val policy = IjkLiveLatencyPolicy()
        policy.reset(0L)
        assertEquals(1f, observe(policy, 0L, 24_500L))
        assertFalse(policy.isCatchingUp)
        assertEquals(1.03f, policy.desiredSpeed(sample(25_000L)))
        assertTrue(policy.isCatchingUp)
    }

    @Test fun transientBurstAndOneLargeQueueDoNotStartCatchup() {
        val policy = IjkLiveLatencyPolicy()
        policy.reset(0L)
        observe(policy, 0L, 24_000L)
        assertEquals(1f, policy.desiredSpeed(sample(24_500L).copy(audioCacheMs = 6_000L)))
        assertEquals(1f, observe(policy, 25_000L, 34_500L))
        assertEquals(1.03f, policy.desiredSpeed(sample(35_000L)))

        val oneQueue = IjkLiveLatencyPolicy()
        oneQueue.reset(0L)
        assertEquals(1f, observe(oneQueue, 0L, 180_000L) {
            it.copy(videoCacheMs = 60_000L, audioCacheMs = 5_500L)
        })
    }

    @Test fun hysteresisDoesNotOscillateAroundEntryThresholdAndEitherLowQueueStops() {
        val policy = running()
        assertEquals(1.03f, policy.desiredSpeed(sample(25_500L).copy(
            videoCacheMs = 3_000L, audioCacheMs = 5_500L,
        )))
        assertEquals(1.03f, policy.desiredSpeed(sample(26_000L).copy(
            videoCacheMs = 5_500L, audioCacheMs = 3_000L,
        )))
        assertEquals(1f, policy.desiredSpeed(sample(26_500L).copy(audioCacheMs = 2_999L)))
        assertFalse(policy.isCatchingUp)
        assertEquals(1f, observe(policy, 27_000L, 36_500L))
        assertEquals(1.03f, policy.desiredSpeed(sample(37_000L)))

        val videoLow = running()
        assertEquals(1f, videoLow.desiredSpeed(sample(25_500L).copy(videoCacheMs = 2_999L)))
    }

    @Test fun bufferingOrEmptyQueueStopsAndRequiresCooldownPlusFreshObservation() {
        for (underrun in listOf<(IjkLiveLatencyPolicy.Sample) -> IjkLiveLatencyPolicy.Sample>(
            { it.copy(isBuffering = true) },
            { it.copy(isPlaying = false, isBuffering = true) },
            { it.copy(isBuffering = true, audioCacheMs = null) },
            { it.copy(videoCacheMs = 0L) },
            { it.copy(audioCacheMs = 0L) },
        )) {
            val policy = running()
            assertEquals(1f, policy.desiredSpeed(underrun(sample(25_500L))))
            assertEquals(1f, observe(policy, 26_000L, 95_000L))
            assertEquals(1.03f, policy.desiredSpeed(sample(95_500L)))
        }
    }

    @Test fun laterUnderrunRestartsFullCooldown() {
        val policy = running()
        policy.desiredSpeed(sample(25_500L).copy(isBuffering = true))
        observe(policy, 26_000L, 60_000L)
        policy.desiredSpeed(sample(60_500L).copy(isBuffering = true))
        assertEquals(1f, observe(policy, 61_000L, 130_000L))
        assertEquals(1.03f, policy.desiredSpeed(sample(130_500L)))
    }

    @Test fun pausedUnknownDurationAndUnhealthyFramesImmediatelyRestoreNormalSpeed() {
        val unsafeSamples = listOf<(IjkLiveLatencyPolicy.Sample) -> IjkLiveLatencyPolicy.Sample>(
            { it.copy(isPlaying = false) },
            { it.copy(firstFrame = false) },
            { it.copy(videoCacheMs = null) },
            { it.copy(audioCacheMs = -1L) },
            { it.copy(outputFps = null) },
            { it.copy(outputFps = Float.NaN) },
            { it.copy(decodeFps = Float.POSITIVE_INFINITY) },
            { it.copy(outputFps = 0f) },
            { it.copy(decodeFps = 10f) },
            { it.copy(outputFps = 18f, decodeFps = 30f) },
        )
        for (unsafe in unsafeSamples) {
            val policy = running()
            assertEquals(1f, policy.desiredSpeed(unsafe(sample(25_500L))))
            assertFalse(policy.isCatchingUp)
            assertEquals(1f, observe(policy, 26_000L, 35_500L))
            assertEquals(1.03f, policy.desiredSpeed(sample(36_000L)))
        }
    }

    @Test fun vodUnknownSourceOtherProfilesSoftwareAndUnisocNeverAccelerate() {
        val excluded = listOf<(IjkLiveLatencyPolicy.Sample) -> IjkLiveLatencyPolicy.Sample>(
            { it.copy(isLive = false) },
            { it.copy(knownLiveSource = false) },
            { it.copy(bufferMode = "stable") },
            { it.copy(bufferMode = "balanced") },
            { it.copy(bufferMode = "unknown") },
            { it.copy(hardwareDecoder = false) },
            { it.copy(isUnisoc = true) },
        )
        for (change in excluded) {
            val policy = IjkLiveLatencyPolicy()
            policy.reset(0L)
            assertEquals(1f, observe(policy, 0L, 300_000L, change))
            assertFalse(policy.isCatchingUp)
        }
    }

    @Test fun failureDisablesThisIntentUntilExplicitNewIntentReset() {
        val policy = running()
        policy.onSpeedFailure()
        assertTrue(policy.disabledForIntent)
        assertFalse(policy.isCatchingUp)
        assertEquals(1f, observe(policy, 25_500L, 300_000L))
        policy.reset(300_500L)
        assertFalse(policy.disabledForIntent)
        assertEquals(1f, observe(policy, 300_500L, 325_000L))
        assertEquals(1.03f, policy.desiredSpeed(sample(325_500L)))
    }

    @Test fun newIntentCannotInheritOldQueueOrAcceleration() {
        val policy = running()
        policy.reset(25_500L)
        assertFalse(policy.isCatchingUp)
        assertEquals(1f, observe(policy, 25_500L, 50_000L))
        assertEquals(1.03f, policy.desiredSpeed(sample(50_500L)))
    }

    @Test fun fastNativeRecreationNeedsFreshQueueEvidenceAndDoesNotForgiveFailure() {
        val policy = running()
        policy.onPlayerRecreated()
        assertFalse(policy.isCatchingUp)
        assertEquals(1f, observe(policy, 25_500L, 35_000L))
        assertEquals(1.03f, policy.desiredSpeed(sample(35_500L)))
        policy.onSpeedFailure()
        policy.onPlayerRecreated()
        assertTrue(policy.disabledForIntent)
        assertEquals(1f, observe(policy, 36_000L, 180_000L))
    }

    @Test fun suspendedTickerCannotTurnTwoHighSamplesIntoSustainedQueueEvidence() {
        val policy = IjkLiveLatencyPolicy()
        policy.reset(0L)
        observe(policy, 0L, 15_000L)
        assertEquals(1f, policy.desiredSpeed(sample(90_000L)))
        assertEquals(1f, observe(policy, 90_500L, 99_500L))
        assertEquals(1.03f, policy.desiredSpeed(sample(100_000L)))
    }

    @Test fun clockRollbackFailsClosedAndCannotBypassUnderrunCooldown() {
        val policy = running()
        policy.desiredSpeed(sample(25_500L).copy(isBuffering = true))
        assertEquals(1f, policy.desiredSpeed(sample(10_000L)))
        assertEquals(1f, observe(policy, 10_500L, 79_500L))
        assertEquals(1.03f, policy.desiredSpeed(sample(80_000L)))
    }

    @Test fun explicitResetIsRequiredAndNoSignalNeverTriggersCatchup() {
        val policy = IjkLiveLatencyPolicy()
        assertEquals(1f, observe(policy, 0L, 300_000L))
        policy.reset(300_500L)
        assertEquals(1f, observe(policy, 300_500L, 600_500L) {
            it.copy(firstFrame = false, outputFps = 0f, decodeFps = 0f,
                videoCacheMs = null, audioCacheMs = null)
        })
    }
}
