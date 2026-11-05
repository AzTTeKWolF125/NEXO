package com.nexo.player.video

import android.util.Log

/** Do not pass a raw Throwable to logcat: its message/cause may contain credentials. */
internal object SafePlaybackLog {
    private fun message(value: String, error: Throwable?): String =
        PlaybackDiagnostics.redact(value) + (error?.let { " (${PlaybackDiagnostics.failure(it)})" } ?: "")

    fun d(tag: String, value: String, error: Throwable? = null): Int = Log.d(tag, message(value, error))
    fun i(tag: String, value: String, error: Throwable? = null): Int = Log.i(tag, message(value, error))
    fun w(tag: String, value: String, error: Throwable? = null): Int = Log.w(tag, message(value, error))
    fun e(tag: String, value: String, error: Throwable? = null): Int = Log.e(tag, message(value, error))
}
