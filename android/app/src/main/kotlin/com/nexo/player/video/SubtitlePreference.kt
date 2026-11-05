package com.nexo.player.video

import java.text.Normalizer
import java.util.Locale

data class SubtitleChoice(
    val id: String,
    val language: String = "",
    val label: String = "",
    val supported: Boolean = true,
    val forced: Boolean = false,
    val hearingImpaired: Boolean = false,
)

internal object SubtitleSelectionState {
    fun alreadyExclusive(selectedIds: List<String>, requested: String?): Boolean =
        if (requested == null) selectedIds.isEmpty()
        else selectedIds.size == 1 && selectedIds.single() == requested
}

/** A manual choice (including Off) wins until the user opens another item. */
class SubtitlePreference {
    private var manual = false
    private var choice: SubtitleChoice? = null

    fun reset() {
        manual = false
        choice = null
    }

    fun select(id: String?, tracks: List<SubtitleChoice>) {
        val selected = if (id == null) null else tracks.firstOrNull { it.id == id && it.supported }
        require(id == null || selected != null) { "Subtitle track is unavailable" }
        manual = true
        choice = selected
    }

    fun resolve(tracks: List<SubtitleChoice>): SubtitleChoice? {
        val usable = tracks.filter { it.supported }
        if (manual) {
            val previous = choice ?: return null
            // Group/index IDs can move after rebuilding a decoder. Never
            // select a different language merely because its index matches.
            return usable.firstOrNull { it.id == previous.id && sameTrack(it, previous) }
                ?: usable.firstOrNull { sameTrack(it, previous) }
        }
        return usable.filter(::isSpanish).maxByOrNull(::spanishScore)
    }

    private fun sameTrack(a: SubtitleChoice, b: SubtitleChoice): Boolean =
        normalize(a.language) == normalize(b.language) &&
            normalize(a.label) == normalize(b.label) &&
            a.forced == b.forced && a.hearingImpaired == b.hearingImpaired

    private fun isSpanish(track: SubtitleChoice): Boolean {
        val language = normalize(track.language).replace('_', '-').substringBefore('-')
        if (language in setOf("es", "spa", "esp", "lat")) return true
        return Regex("""\b(es|spa|esp|spanish|espanol|castellano|latino|latam)\b""")
            .containsMatchIn(normalize(track.label))
    }

    private fun spanishScore(track: SubtitleChoice): Int {
        val text = normalize("${track.language} ${track.label}")
        val forced = track.forced || Regex("""\b(forced|forzad[oa]s?)\b""").containsMatchIn(text)
        val sdh = track.hearingImpaired || Regex("""\b(sdh|cc|hearing|sordos)\b""").containsMatchIn(text)
        return 100 + (if (Regex("""latino|latam|es[-_](419|mx)""").containsMatchIn(text)) 5 else 0) -
            (if (forced) 30 else 0) - (if (sdh) 15 else 0)
    }

    private fun normalize(value: String): String =
        Normalizer.normalize(value, Normalizer.Form.NFD)
            .replace(Regex("\\p{M}+"), "").lowercase(Locale.ROOT).trim()
}
