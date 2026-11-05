package com.nexo.player.video

/** A timed out/failed release is still owned by the engine, never a free slot. */
internal class NativeReleaseGate {
    private val running = linkedSetOf<Long>()
    private val failures = linkedMapOf<Long, String>()

    val runningCount: Int get() = running.size
    val blockedReason: String? get() = failures.values.lastOrNull()
    val isDrained: Boolean get() = running.isEmpty() && failures.isEmpty()

    fun begin(id: Long) {
        check(running.add(id)) { "Native release already running" }
        failures.remove(id)
    }

    fun complete(id: Long, failure: String? = null) {
        if (!running.remove(id)) return
        if (failure == null) failures.remove(id) else failures[id] = failure
    }

    fun markPending(id: Long) {
        if (id in running) failures[id] = "native_release_pending"
    }

    fun canRetry(id: Long): Boolean = id in failures && id !in running
    fun isRunning(id: Long): Boolean = id in running
}
