package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class SubtitleSelectionStateTest {
    @Test fun selectingAnAlreadySelectedTrackStillClearsASecondSubtitleType() {
        assertFalse(SubtitleSelectionState.alreadyExclusive(listOf("2", "5"), "2"))
        assertFalse(SubtitleSelectionState.alreadyExclusive(listOf("2", "5"), "5"))
        assertTrue(SubtitleSelectionState.alreadyExclusive(listOf("2"), "2"))
        assertFalse(SubtitleSelectionState.alreadyExclusive(listOf("2"), "5"))
        assertFalse(SubtitleSelectionState.alreadyExclusive(listOf("2", "5"), null))
        assertTrue(SubtitleSelectionState.alreadyExclusive(emptyList(), null))
    }
}
