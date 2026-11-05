package com.nexo.player

import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram

/** Bounded Android/Google TV Home projection; never edits application history. */
class AndroidTvWatchNextManager(private val context: Context) {
    companion object { private const val TAG = "NexoWatchNext" }

    private fun supported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        (context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION))

    private val policy by lazy {
        WatchNextPublicationPolicy(context.packageName, object : WatchNextProgramStore {
            override fun programs(): List<StoredWatchNextProgram> = readOwnedPrograms()
            override fun write(existingRowId: Long?, update: WatchNextUpdate): Long? =
                writeProgram(existingRowId, update)
            override fun delete(rowId: Long): Boolean {
                if (!ownsRow(rowId)) return false
                // TvProvider rejects SQL selections from ordinary apps and adds
                // the calling package predicate itself, including on item URIs.
                return context.contentResolver.delete(
                    TvContractCompat.buildWatchNextProgramUri(rowId), null, null,
                ) > 0
            }
        })
    }

    @Synchronized
    fun upsert(args: Map<*, *>): Boolean = guarded("upsert") {
        policy.upsert(WatchNextUpdate(
            identity(args), args["title"]?.toString().orEmpty(),
            args["imageUrl"]?.toString()?.trim().orEmpty(),
            args["parentTitle"]?.toString()?.trim().orEmpty(),
            (args["progressMillis"] as? Number)?.toLong()?.coerceAtLeast(0L) ?: 0L,
            (args["durationMillis"] as? Number)?.toLong()?.coerceAtLeast(0L) ?: 0L,
            System.currentTimeMillis(),
        ))
    }

    @Synchronized
    fun remove(args: Map<*, *>): Boolean = guarded("remove") { policy.remove(identity(args)) }

    @Synchronized
    fun reconcile(args: Map<*, *> = emptyMap<String, Any?>()): Boolean = guarded("reconcile") {
        val supplied = args["allowedAccountIds"] as? List<*>
        // Null means unavailable, while an explicitly supplied empty list means
        // the account list is loaded and no launcher profiles remain.
        val allowed = supplied?.takeIf { values ->
            values.all { it is String && it.isNotBlank() }
        }?.map { it.toString() }?.toSet()
        policy.reconcile(allowed)
        true
    }

    private fun guarded(operation: String, action: () -> Boolean): Boolean {
        if (!supported()) return false
        return runCatching(action).onFailure {
            // Provider exceptions may contain URIs; log only their safe class name.
            Log.w(TAG, "Watch Next $operation unavailable (${it.javaClass.simpleName})")
        }.getOrDefault(false)
    }

    private fun identity(args: Map<*, *>) = WatchNextIdentity(
        args["accountId"]?.toString()?.trim().orEmpty(),
        args["type"]?.toString()?.trim().orEmpty(),
        args["id"]?.toString()?.trim().orEmpty(),
        args["parentId"]?.toString()?.trim().orEmpty(),
    )

    private fun readOwnedPrograms(): List<StoredWatchNextProgram> {
        val columns = arrayOf(
            TvContractCompat.WatchNextPrograms._ID,
            TvContractCompat.WatchNextPrograms.COLUMN_PACKAGE_NAME,
            TvContractCompat.WatchNextPrograms.COLUMN_INTENT_URI,
            TvContractCompat.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS,
            TvContractCompat.WatchNextPrograms.COLUMN_LAST_PLAYBACK_POSITION_MILLIS,
            TvContractCompat.WatchNextPrograms.COLUMN_DURATION_MILLIS,
            TvContractCompat.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE,
        )
        val rows = mutableListOf<StoredWatchNextProgram>()
        context.contentResolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI, columns, null, null, null,
        )?.use { cursor ->
            // Missing ownership columns fail closed before any update or deletion.
            val indexes = columns.map { cursor.getColumnIndexOrThrow(it) }
            while (cursor.moveToNext()) {
                val owner = cursor.getString(indexes[1]).orEmpty()
                if (owner != context.packageName) continue
                rows += StoredWatchNextProgram(
                    cursor.getLong(indexes[0]), owner,
                    WatchNextIdentity.fromIntentUri(cursor.getString(indexes[2])),
                    cursor.getLong(indexes[3]), cursor.getLong(indexes[4]), cursor.getLong(indexes[5]),
                    cursor.getInt(indexes[6]) == TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE,
                )
            }
        } ?: error("Watch Next provider query unavailable")
        return rows
    }

    private fun ownsRow(rowId: Long): Boolean = context.contentResolver.query(
        TvContractCompat.buildWatchNextProgramUri(rowId),
        arrayOf(TvContractCompat.WatchNextPrograms.COLUMN_PACKAGE_NAME), null, null, null,
    )?.use { cursor ->
        cursor.moveToFirst() && cursor.getString(
            cursor.getColumnIndexOrThrow(TvContractCompat.WatchNextPrograms.COLUMN_PACKAGE_NAME),
        ) == context.packageName
    } ?: false

    private fun writeProgram(existingRowId: Long?, update: WatchNextUpdate): Long? {
        val identity = update.identity
        val intent = Uri.Builder().scheme("nexo").authority("watch")
            .appendQueryParameter("account", identity.accountId)
            .appendQueryParameter("type", identity.type)
            .appendQueryParameter("id", identity.id)
            .apply { if (identity.parentId.isNotBlank()) appendQueryParameter("parentId", identity.parentId) }
            .build()
        val builder = WatchNextProgram.Builder()
            .setWatchNextType(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
            .setLastEngagementTimeUtcMillis(update.engagedAtMillis)
            .setType(if (identity.type == "series") TvContractCompat.PreviewPrograms.TYPE_TV_EPISODE
                else TvContractCompat.PreviewPrograms.TYPE_MOVIE)
            .setTitle(update.title)
            .setDescription(update.parentTitle.ifBlank { "Continuar viendo" })
            .setIntentUri(intent)
            .setInternalProviderId(identity.groupKey)
            .setContentId(identity.groupKey)
            .setLastPlaybackPositionMillis(update.progressMillis.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
            .setDurationMillis(update.durationMillis.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
        if (update.imageUrl.startsWith("http://") || update.imageUrl.startsWith("https://")) {
            builder.setPosterArtUri(Uri.parse(update.imageUrl))
        }
        val values = builder.build().toContentValues()
        if (existingRowId != null && ownsRow(existingRowId)) {
            val updated = context.contentResolver.update(
                TvContractCompat.buildWatchNextProgramUri(existingRowId), values,
                null, null,
            )
            if (updated > 0) return existingRowId
        }
        return context.contentResolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values)
            ?.lastPathSegment?.toLongOrNull()
    }
}
