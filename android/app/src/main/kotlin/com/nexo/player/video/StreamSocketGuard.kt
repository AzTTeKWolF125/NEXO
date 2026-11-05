package com.nexo.player.video

import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * IJK reports the exact socket through CTRL_DID_TCP_OPEN. Track its inode, not
 * every new app descriptor: modern Android denies /proc/net/tcp and a blind
 * fd-delta can include image, API or even Unix-domain sockets.
 *
 * Media3 owns/closes its DataSources. Never infer its sockets from a port,
 * address or descriptor delta: API and artwork may share all three.
 * No original fd is adopted or closed; shutdown uses a verified temporary dup.
 */
internal class StreamSocketGuard {
    companion object {
        private const val TAG = "NexoStreamSocket"
        private val SOCKET_INODE = Regex("""socket:\[(\d+)]""")
    }
    private var session = 0L
    private var active = false
    private val trackedInodes = linkedSetOf<Long>()
    private var nativeSocketObserved = false
    private var peakTrackedCount = 0
    private data class NativeSocket(val fd: Int, val inode: Long)
    private var latestNativeSocket: NativeSocket? = null
    private var observeRemoteClosure = false
    private var observationArmed = false
    private var observationDescriptor: ParcelFileDescriptor? = null
    private var observationInode = -1L
    private var closeObservation: RemoteTransportCloseObservation? = null
    private var closeCallback: ((Long) -> Unit)? = null
    private var closeCallbackDelivered = false
    private var observerExecutor: ScheduledExecutorService? = null
    private var observerTask: ScheduledFuture<*>? = null

    @Synchronized
    fun begin(
        observeRemoteClosure: Boolean = false,
        onRemoteClose: ((Long) -> Unit)? = null,
    ): Long {
        clear()
        active = true
        this.observeRemoteClosure = observeRemoteClosure
        closeCallback = onRemoteClose
        SafePlaybackLog.i(TAG, "begin session=$session mode=native_fd")
        return session
    }

    @Synchronized
    fun recordNativeSocket(fd: Int, token: Long) {
        if (!active || token != session || fd < 0) return
        runCatching {
            ParcelFileDescriptor.fromFd(fd).use { copy ->
                // Ignore unsuccessful connects and non-IP descriptors.
                if (Os.getpeername(copy.fileDescriptor) !is InetSocketAddress) return@use
                val inode = Os.fstat(copy.fileDescriptor).st_ino
                nativeSocketObserved = true
                if (latestNativeSocket?.inode != inode) {
                    // Redirect/CONNECT sockets must never remain held by an
                    // observer once a newer data connection is reported.
                    closeObservationDescriptor()
                    latestNativeSocket = NativeSocket(fd, inode)
                    if (observationArmed) armRemoteCloseObservation()
                }
                trackedInodes.retainAll(ownSocketDescriptors().values.toSet())
                if (trackedInodes.add(inode)) {
                    peakTrackedCount = maxOf(peakTrackedCount, trackedInodes.size)
                    SafePlaybackLog.i(TAG, "native socket session=$session fd=$fd tracked=${trackedInodes.size}")
                }
            }
        }.onFailure { SafePlaybackLog.w(TAG, "native socket unavailable: ${it.javaClass.simpleName}") }
    }

    @Synchronized
    fun capture(reason: String) {
        if (!active) return
        val descriptors = ownSocketDescriptors()
        trackedInodes.retainAll(descriptors.values.toSet())
        if (reason == "release") SafePlaybackLog.i(TAG, "capture release tracked=${trackedInodes.size} exact=true")
    }

    @Synchronized
    fun shutdownTracked(): Int {
        if (!active) return 0
        capture("release")
        val expectedInodes = trackedInodes.toSet()
        val descriptors = ownSocketDescriptors()
        // Disarm/invalidate callbacks and close our own DUP before any local
        // shutdown, otherwise the observer could mistake our stop for a peer.
        clear()
        var shutdown = 0
        val signalledInodes = HashSet<Long>()
        descriptors.forEach { (fd, inode) ->
            if (inode !in expectedInodes || inode in signalledInodes) return@forEach
            runCatching {
                ParcelFileDescriptor.fromFd(fd).use { copy ->
                    // The native thread could close/reuse fd between readlink
                    // and dup. Never shut down a different socket in that race.
                    if (Os.fstat(copy.fileDescriptor).st_ino != inode) return@use
                    Os.shutdown(copy.fileDescriptor, OsConstants.SHUT_RDWR)
                    signalledInodes.add(inode)
                    shutdown++
                }
            }.onFailure { SafePlaybackLog.i(TAG, "shutdown skipped fd=$fd reason=${it.javaClass.simpleName}") }
        }
        SafePlaybackLog.i(TAG, "shutdown signalled=$shutdown tracked=${expectedInodes.size} exact=true")
        return shutdown
    }

    @Synchronized
    fun clear() {
        session++
        active = false
        observeRemoteClosure = false
        observationArmed = false
        closeCallback = null
        closeCallbackDelivered = false
        closeObservation = null
        latestNativeSocket = null
        observerTask?.cancel(false)
        observerTask = null
        observerExecutor?.shutdownNow()
        observerExecutor = null
        closeObservationDescriptor()
        trackedInodes.clear()
        nativeSocketObserved = false
    }

    @Synchronized
    fun resetPeak() { peakTrackedCount = 0 }

    @Synchronized
    fun maxTrackedCount(): Int = peakTrackedCount

    @Synchronized
    fun isTrackingNativeSockets(): Boolean = active && nativeSocketObserved

    /** Only a verified frame arms the latest continuous-TS data socket. */
    @Synchronized
    fun armRemoteCloseObservation() {
        if (!active || !observeRemoteClosure || closeObservation != null) return
        observationArmed = true
        captureLatestObservationDescriptor()
        if (observationDescriptor == null || observerTask != null) return
        val executor = Executors.newSingleThreadScheduledExecutor { work ->
            Thread(work, "nexo-live-transport").apply { isDaemon = true }
        }
        observerExecutor = executor
        observerTask = executor.scheduleWithFixedDelay({
            runCatching { inspectRemoteClose(dispatchCallback = true) }
        }, 0L, 100L, TimeUnit.MILLISECONDS)
    }

    @Synchronized
    fun isRemoteCloseCurrent(token: Long): Boolean =
        active && observationArmed && observeRemoteClosure && session == token && closeObservation != null

    @Synchronized
    fun observationDescriptorCount(): Int = if (observationDescriptor == null) 0 else 1

    /** Zero-time poll; never reads bytes, recv(MSG_PEEK), or SO_ERROR. */
    fun inspectRemoteClose(dispatchCallback: Boolean = false): RemoteTransportCloseObservation? {
        val captured = synchronized(this) {
            if (!active || !observeRemoteClosure || !observationArmed) return null
            closeObservation?.let { return deliverObservation(it, dispatchCallback) }
            val descriptor = observationDescriptor ?: return null
            val copy = runCatching { ParcelFileDescriptor.fromFd(descriptor.fd) }.getOrNull() ?: return null
            if (runCatching { Os.fstat(copy.fileDescriptor).st_ino }.getOrNull() != observationInode) {
                copy.close()
                return null
            }
            Triple(copy, session, observationInode)
        }
        val events = captured.first.use { descriptor ->
            val poll = StructPollfd().apply {
                fd = descriptor.fileDescriptor
                this.events = (RemoteTransportClosePolicy.READ_HALF_CLOSED or OsConstants.POLLIN or
                    OsConstants.POLLHUP or OsConstants.POLLERR).toShort()
            }
            if (runCatching { Os.poll(arrayOf(poll), 0) }.getOrDefault(0) <= 0) return null
            poll.revents.toInt()
        }
        if (!RemoteTransportClosePolicy.transportClosed(events)) return null
        val observed = synchronized(this) {
            if (!active || !observationArmed || !observeRemoteClosure ||
                session != captured.second || observationInode != captured.third) return null
            closeObservation ?: RemoteTransportCloseObservation(
                session, captured.third, events, SystemClock.elapsedRealtime(),
            ).also {
                closeObservation = it
                SafePlaybackLog.i(TAG, "data transport closed session=$session inode=${it.socketInode} poll=$events exact=true")
            }
        }
        return deliverObservation(observed, dispatchCallback)
    }

    private fun deliverObservation(observed: RemoteTransportCloseObservation,
                                   dispatchCallback: Boolean): RemoteTransportCloseObservation {
        var callback: ((Long) -> Unit)? = null
        synchronized(this) {
            if (dispatchCallback && isRemoteCloseCurrent(observed.sessionToken) && !closeCallbackDelivered) {
                closeCallbackDelivered = true
                callback = closeCallback
            }
        }
        callback?.invoke(observed.sessionToken)
        return observed
    }

    @Synchronized
    fun disarmRemoteCloseObservation() {
        observeRemoteClosure = false
        observationArmed = false
        closeCallback = null
        closeObservation = null
        observerTask?.cancel(false)
        observerTask = null
        observerExecutor?.shutdownNow()
        observerExecutor = null
        closeObservationDescriptor()
    }

    private fun captureLatestObservationDescriptor() {
        if (!observationArmed || !observeRemoteClosure || observationDescriptor != null) return
        val socket = latestNativeSocket ?: return
        val copy = runCatching { ParcelFileDescriptor.fromFd(socket.fd) }.getOrNull() ?: return
        if (runCatching { Os.fstat(copy.fileDescriptor).st_ino }.getOrNull() != socket.inode) {
            copy.close()
            return
        }
        observationDescriptor = copy
        observationInode = socket.inode
    }

    private fun closeObservationDescriptor() {
        runCatching { observationDescriptor?.close() }
        observationDescriptor = null
        observationInode = -1L
    }

    @Synchronized
    fun activeTrackedCount(): Int {
        if (!active) return 0
        val current = ownSocketDescriptors().values.toSet()
        return trackedInodes.count { it in current }
    }

    private fun ownSocketDescriptors(): Map<Int, Long> {
        val result = LinkedHashMap<Int, Long>()
        File("/proc/self/fd").listFiles()?.forEach { file ->
            val fd = file.name.toIntOrNull() ?: return@forEach
            val target = runCatching { Os.readlink(file.absolutePath) }.getOrNull() ?: return@forEach
            val inode = SOCKET_INODE.matchEntire(target)?.groupValues?.get(1)?.toLongOrNull()
                ?: return@forEach
            result[fd] = inode
        }
        return result
    }
}
