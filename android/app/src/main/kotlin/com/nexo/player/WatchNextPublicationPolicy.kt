package com.nexo.player

import java.net.URI
import java.net.URLDecoder

internal data class WatchNextIdentity(
    val accountId: String,
    val type: String,
    val id: String,
    val parentId: String = "",
) {
    val valid: Boolean get() = accountId.isNotBlank() && id.isNotBlank() &&
        (type == "vod" || type == "series")
    val groupKey: String get() = when (type) {
        "series" -> "$accountId|series|${if (parentId.isNotBlank()) "parent:$parentId" else "episode:$id"}"
        else -> "$accountId|$type|$id"
    }

    companion object {
        fun fromIntentUri(value: String?): WatchNextIdentity? {
            return runCatching {
            val uri = URI(value ?: return null)
            if (uri.scheme != "nexo" || uri.rawAuthority != "watch") return null
            val parts = uri.rawQuery.orEmpty().split('&').map { part ->
                val pair = part.split('=', limit = 2)
                URLDecoder.decode(pair[0], "UTF-8") to
                    URLDecoder.decode(pair.getOrElse(1) { "" }, "UTF-8")
            }
            if (parts.map { it.first }.toSet().size != parts.size) return null
            val query = parts.toMap()
            WatchNextIdentity(
                query["account"].orEmpty(), query["type"].orEmpty(),
                query["id"].orEmpty(), query["parentId"].orEmpty(),
            ).takeIf { it.valid }
            }.getOrNull()
        }
    }
}

internal data class StoredWatchNextProgram(
    val rowId: Long,
    val ownerPackage: String,
    val identity: WatchNextIdentity?,
    val engagedAtMillis: Long,
    val progressMillis: Long,
    val durationMillis: Long,
    val isContinue: Boolean = true,
)

internal data class WatchNextUpdate(
    val identity: WatchNextIdentity,
    val title: String,
    val imageUrl: String,
    val parentTitle: String,
    val progressMillis: Long,
    val durationMillis: Long,
    val engagedAtMillis: Long,
)

internal interface WatchNextProgramStore {
    fun programs(): List<StoredWatchNextProgram>
    /** Must verify ownership again when updating an existing provider row. */
    fun write(existingRowId: Long?, update: WatchNextUpdate): Long?
    /** Must recheck ownership; TvProvider also enforces the calling package. */
    fun delete(rowId: Long): Boolean
}

/** Only the TV launcher projection is bounded; application history is untouched. */
internal class WatchNextPublicationPolicy(
    private val ownerPackage: String,
    private val store: WatchNextProgramStore,
    private val nowMillis: () -> Long = System::currentTimeMillis,
) {
    companion object {
        const val MAX_PROGRAMS = 12
        const val MAX_AGE_MILLIS = 30L * 24 * 60 * 60 * 1000
        const val MIN_PROGRESS_MILLIS = 60_000L

        fun completed(progress: Long, duration: Long): Boolean =
            duration >= 60_000L && progress.toDouble() / duration >= 0.95
    }

    fun upsert(update: WatchNextUpdate): Boolean {
        if (!update.identity.valid || update.title.isBlank()) return false
        if (completed(update.progressMillis, update.durationMillis)) {
            remove(update.identity)
            return true
        }
        if (update.progressMillis < MIN_PROGRESS_MILLIS) {
            reconcile()
            return false
        }
        val existing = owned(store.programs()).filter {
            it.identity?.groupKey == update.identity.groupKey
        }.maxWithOrNull(compareBy<StoredWatchNextProgram> { it.engagedAtMillis }.thenBy { it.rowId })
        // Never use a stale preference ID: the provider's owned rows are authoritative.
        if (store.write(existing?.rowId, update) == null) return false
        reconcile()
        return true
    }

    fun remove(identity: WatchNextIdentity): Boolean {
        if (!identity.valid) return false
        val rows = owned(store.programs())
        val matches = rows.filter { it.identity?.let { found ->
            found.accountId == identity.accountId && found.type == identity.type && found.id == identity.id
        } == true }
        val targets = rows.filter { candidate -> matches.any { match ->
            candidate.identity?.groupKey == match.identity?.groupKey &&
                candidate.engagedAtMillis <= match.engagedAtMillis
        } }
        var deleted = false
        for (target in targets) deleted = store.delete(target.rowId) || deleted
        // A completion of an old episode must not remove a newer episode in progress.
        reconcile()
        return deleted
    }

    fun reconcile(allowedAccountIds: Set<String>? = null): Int {
        val now = nowMillis()
        val rows = owned(store.programs()).sortedWith(
            compareByDescending<StoredWatchNextProgram> { minOf(it.engagedAtMillis, now) }
                .thenByDescending { it.rowId },
        )
        val groups = HashSet<String>()
        var kept = 0
        var removed = 0
        for (row in rows) {
            val identity = row.identity
            val duplicate = identity != null && !groups.add(identity.groupKey)
            val expired = row.engagedAtMillis <= 0L || now - row.engagedAtMillis > MAX_AGE_MILLIS
            val orphanedProfile = identity != null && allowedAccountIds != null &&
                identity.accountId !in allowedAccountIds
            val remove = identity?.valid != true || duplicate || expired || orphanedProfile ||
                completed(row.progressMillis, row.durationMillis) ||
                row.progressMillis < MIN_PROGRESS_MILLIS || kept >= MAX_PROGRAMS
            // Register the most recent completed episode before filtering it, so its
            // older duplicate episodes cannot reappear as launcher recommendations.
            if (remove) {
                if (store.delete(row.rowId)) removed++
            } else {
                kept++
            }
        }
        return removed
    }

    private fun owned(rows: List<StoredWatchNextProgram>) = rows.filter {
        it.ownerPackage == ownerPackage && it.isContinue
    }
}
