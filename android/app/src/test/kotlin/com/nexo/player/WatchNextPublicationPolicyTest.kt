package com.nexo.player

import org.junit.Assert.*
import org.junit.Test

class WatchNextPublicationPolicyTest {
    private val owner = "com.nexo.player.dev"
    private val now = 60L * 24 * 60 * 60 * 1000

    private class Store(initial: List<StoredWatchNextProgram>) : WatchNextProgramStore {
        val rows = initial.toMutableList()
        val deleted = mutableListOf<Long>()
        val written = mutableListOf<Pair<Long?, WatchNextUpdate>>()
        var writeFails = false
        override fun programs() = rows.toList()
        override fun delete(rowId: Long): Boolean {
            deleted += rowId
            return rows.removeAll { it.rowId == rowId }
        }
        override fun write(existingRowId: Long?, update: WatchNextUpdate): Long? {
            written += existingRowId to update
            if (writeFails) return null
            val id = existingRowId ?: ((rows.maxOfOrNull { it.rowId } ?: 0L) + 1L)
            rows.removeAll { it.rowId == id }
            rows += StoredWatchNextProgram(id, "com.nexo.player.dev", update.identity,
                update.engagedAtMillis, update.progressMillis, update.durationMillis)
            return id
        }
    }

    private fun row(id: Long, account: String = "account-a", type: String = "vod",
        content: String = "movie-$id", parent: String = "", progress: Long = 120_000,
        duration: Long = 3_600_000, engaged: Long = now - id * 1000,
        pkg: String = owner, isContinue: Boolean = true) = StoredWatchNextProgram(
        id, pkg, WatchNextIdentity(account, type, content, parent), engaged, progress, duration, isContinue)

    private fun update(content: String, type: String = "vod", parent: String = "",
        progress: Long = 120_000, duration: Long = 3_600_000) = WatchNextUpdate(
        WatchNextIdentity("account-a", type, content, parent), "Title", "", "Series",
        progress, duration, now)

    @Test fun existingLauncherRowsBecomeTwelveRecentItemsWithoutTouchingForeignRows() {
        val foreign = row(99, pkg = "another.player", progress = 3_600_000)
        val otherRecommendation = row(98, isContinue = false)
        val store = Store((1L..20L).map { row(it) } + foreign + otherRecommendation)
        val policy = WatchNextPublicationPolicy(owner, store) { now }
        assertEquals(8, policy.reconcile())
        assertEquals((1L..12L).toList(), store.rows.filter { it.rowId < 90 }.map { it.rowId })
        assertTrue(store.rows.contains(foreign))
        assertTrue(store.rows.contains(otherRecommendation))
        assertFalse(store.deleted.contains(99))
    }

    @Test fun legacyEpisodeUrisDeduplicateByAccountAndSeriesAndKeepLatestEpisodeDeepLink() {
        val oldIdentity = WatchNextIdentity.fromIntentUri(
            "nexo://watch?account=opaque&type=series&id=episode1&parentId=series7")!!
        val newIdentity = WatchNextIdentity.fromIntentUri(
            "nexo://watch?account=opaque&type=series&id=episode2&parentId=series7")!!
        val store = Store(listOf(row(1).copy(identity=oldIdentity, engagedAtMillis=now-2000),
            row(2).copy(identity=newIdentity, engagedAtMillis=now-1000)))
        WatchNextPublicationPolicy(owner, store) { now }.reconcile()
        assertEquals("episode2", store.rows.single().identity!!.id)
        assertEquals(listOf(1L), store.deleted)
    }

    @Test fun sameEpisodeOrSeriesIdsFromDifferentProvidersStaySeparate() {
        val store = Store(listOf(row(1, account="provider-a", type="series", parent="7"),
            row(2, account="provider-b", type="series", parent="7")))
        WatchNextPublicationPolicy(owner, store) { now }.reconcile()
        assertEquals(2, store.rows.size)
        assertTrue(store.deleted.isEmpty())
    }

    @Test fun oldestCompletedEpisodeCannotEraseNewerEpisodeInProgress() {
        val store = Store(listOf(row(1, type="series", content="ep1", parent="s", progress=3_600_000, engaged=now-2000),
            row(2, type="series", content="ep2", parent="s", engaged=now-1000)))
        WatchNextPublicationPolicy(owner, store) { now }.reconcile()
        assertEquals("ep2", store.rows.single().identity!!.id)
    }

    @Test fun completingOldEpisodeAfterNewEpisodeWasPublishedDoesNotDeleteNewEpisode() {
        val store = Store(listOf(row(1, type="series", content="ep1", parent="s", engaged=now-2000),
            row(2, type="series", content="ep2", parent="s", engaged=now-1000)))
        WatchNextPublicationPolicy(owner, store) { now }.upsert(update("ep1", "series", "s", progress=3_600_000))
        assertEquals("ep2", store.rows.single().identity!!.id)
        assertTrue(store.written.isEmpty())
    }

    @Test fun latestCompletedEpisodeAlsoRemovesItsOlderDuplicateEpisodes() {
        val store = Store(listOf(row(1, type="series", content="ep1", parent="s", engaged=now-2000),
            row(2, type="series", content="ep2", parent="s", progress=3_600_000, engaged=now-1000)))
        WatchNextPublicationPolicy(owner, store) { now }.reconcile()
        assertTrue(store.rows.isEmpty())
    }

    @Test fun upsertReusesExistingSeriesRowAndPreservesActualEpisodeIdentity() {
        val store = Store(listOf(row(1, type="series", content="ep1", parent="s")))
        assertTrue(WatchNextPublicationPolicy(owner, store) { now }.upsert(update("ep2", "series", "s")))
        assertEquals(1L, store.rows.single().rowId)
        assertEquals("ep2", store.rows.single().identity!!.id)
        assertEquals("account-a|series|parent:s", store.rows.single().identity!!.groupKey)
    }

    @Test fun newPublicationEvictsOldestAfterDeduplicatingWithoutDeletingOtherApps() {
        val store = Store((1L..12L).map { row(it) } + row(90, pkg="other.app"))
        WatchNextPublicationPolicy(owner, store) { now }.upsert(update("new"))
        assertEquals(12, store.rows.count { it.ownerPackage == owner })
        assertFalse(store.rows.any { it.rowId == 12L })
        assertTrue(store.rows.any { it.ownerPackage == "other.app" })
    }

    @Test fun ageAndCompletionAreRemovedButUnknownDurationRemainsResumable() {
        val store = Store(listOf(row(1, engaged=now-WatchNextPublicationPolicy.MAX_AGE_MILLIS-1),
            row(2, progress=950_000, duration=1_000_000), row(3, duration=0),
            row(4, progress=949_999, duration=1_000_000)))
        WatchNextPublicationPolicy(owner, store) { now }.reconcile()
        assertEquals(setOf(3L,4L), store.rows.map { it.rowId }.toSet())
    }

    @Test fun failedPublicationDoesNotDeletePreviousValidRecommendations() {
        val store = Store((1L..12L).map { row(it) }).also { it.writeFails=true }
        assertFalse(WatchNextPublicationPolicy(owner, store) { now }.upsert(update("new")))
        assertTrue(store.deleted.isEmpty())
        assertEquals(12, store.rows.size)
    }

    @Test fun foreignMatchingIdentityIsNeverChosenForUpdateOrDeletion() {
        val foreign = row(77, content="same", pkg="other.app")
        val store = Store(listOf(foreign))
        val policy = WatchNextPublicationPolicy(owner, store) { now }
        policy.upsert(update("same"))
        assertNull(store.written.single().first)
        policy.remove(WatchNextIdentity("account-a","vod","same"))
        assertEquals(listOf(foreign), store.rows)
    }

    @Test fun missingSeriesParentDoesNotCollapseUnrelatedEpisodesAndInvalidLinksAreRejected() {
        val store = Store(listOf(row(1,type="series",content="ep1"),row(2,type="series",content="ep2")))
        WatchNextPublicationPolicy(owner,store) { now }.reconcile()
        assertEquals(2,store.rows.size)
        assertNull(WatchNextIdentity.fromIntentUri("https://other.example/watch?account=x&type=vod&id=y"))
        assertNull(WatchNextIdentity.fromIntentUri("nexo://watch?type=vod&id=y"))
        assertNull(WatchNextIdentity.fromIntentUri("nexo://watch?account=a&account=b&type=vod&id=y"))
        assertEquals("opaque value",WatchNextIdentity.fromIntentUri(
            "nexo://watch?account=opaque%20value&type=vod&id=x")!!.accountId)
    }

    @Test fun suppliedAccountsRetireOldProfileIdsButNeverTouchAnotherPackage() {
        val foreign = row(3, account="old-profile", pkg="another.app")
        val store = Store(listOf(row(1,account="old-profile"),row(2,account="new-profile"),foreign))
        WatchNextPublicationPolicy(owner,store) { now }.reconcile(setOf("new-profile"))
        assertEquals(setOf(2L,3L),store.rows.map { it.rowId }.toSet())
        assertTrue(store.rows.contains(foreign))
    }

    @Test fun missingAccountListKeepsUnknownProfilesWhileExplicitEmptyListClearsOwnedProjection() {
        val store = Store(listOf(row(1,account="unknown"),row(2,pkg="another.app")))
        val policy = WatchNextPublicationPolicy(owner,store) { now }
        policy.reconcile()
        assertEquals(2,store.rows.size)
        policy.reconcile(emptySet())
        assertEquals("another.app",store.rows.single().ownerPackage)
    }

    @Test fun episodeWithoutParentCannotCollideWithKnownSeriesWithSameNumericId() {
        val store = Store(listOf(row(1,type="series",content="episode-a",parent="42"),
            row(2,type="series",content="42")))
        WatchNextPublicationPolicy(owner,store) { now }.reconcile()
        assertEquals(2,store.rows.size)
        assertEquals(2,store.rows.map { it.identity!!.groupKey }.toSet().size)
    }

    @Test fun lateCompletionOfPreviousEpisodeCannotDeleteReusedLatestSeriesRow() {
        val store = Store(listOf(row(1,type="series",content="ep1",parent="s")))
        val policy = WatchNextPublicationPolicy(owner,store) { now }
        policy.upsert(update("ep2","series","s"))
        policy.remove(WatchNextIdentity("account-a","series","ep1","s"))
        assertEquals("ep2",store.rows.single().identity!!.id)
        assertTrue(store.deleted.isEmpty())
    }
}
