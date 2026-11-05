package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class SubtitlePreferenceTest {
    @Test fun prefersCompleteSpanishBeforeForcedAndSdh() {
        val state = SubtitlePreference()
        assertEquals("full", state.resolve(listOf(
            SubtitleChoice("eng", "eng"),
            SubtitleChoice("forced", "es-419", forced = true),
            SubtitleChoice("sdh", "spa", hearingImpaired = true),
            SubtitleChoice("full", "spa"),
        ))?.id)
    }

    @Test fun supportsRegionalTagsAndUntaggedSpanishTitles() {
        for (track in listOf(SubtitleChoice("a", "es_MX"), SubtitleChoice("a", "esp"),
            SubtitleChoice("a", "", "Español latino"), SubtitleChoice("a", "", "Castellano"))) {
            assertEquals("a", SubtitlePreference().resolve(listOf(track))?.id)
        }
    }

    @Test fun doesNotGuessSpatialAsSpanishOrChooseUnsupportedTracks() {
        assertNull(SubtitlePreference().resolve(listOf(
            SubtitleChoice("eng", "eng", "Spatial"), SubtitleChoice("bad", "es", supported = false),
        )))
    }

    @Test fun waitsForSpanishWhenThereAreNoTracksYet() {
        val state = SubtitlePreference()
        assertNull(state.resolve(emptyList()))
        assertEquals("a", state.resolve(listOf(SubtitleChoice("a", "spa")))?.id)
    }

    @Test fun explicitOffSurvivesRediscoveryUntilNewItem() {
        val state = SubtitlePreference()
        val tracks = listOf(SubtitleChoice("a", "spa"))
        state.select(null, tracks)
        assertNull(state.resolve(tracks))
        state.reset()
        assertEquals("a", state.resolve(tracks)?.id)
    }

    @Test fun restoresManualEnglishAcrossDecoderRecreationAndChangedGroupIndexes() {
        val state = SubtitlePreference()
        state.select("1:0", listOf(SubtitleChoice("1:0", "en", "Full")))
        assertEquals("3:0", state.resolve(listOf(SubtitleChoice("1:0", "es", "Full"),
            SubtitleChoice("3:0", "en", "Full")))?.id)
    }

    @Test fun missingManualTrackNeverSelectsAnotherLanguageAtTheOldIndex() {
        val state = SubtitlePreference()
        state.select("1", listOf(SubtitleChoice("1", "en")))
        assertNull(state.resolve(listOf(SubtitleChoice("1", "es"))))
    }

    @Test fun invalidManualChoiceDoesNotLoseThePreviousSelection() {
        val state = SubtitlePreference()
        val tracks = listOf(SubtitleChoice("en", "eng"), SubtitleChoice("es", "spa"))
        state.select("en", tracks)
        try { state.select("missing", tracks); fail("must reject stale index") } catch (_: IllegalArgumentException) { }
        assertEquals("en", state.resolve(tracks)?.id)
    }
}
