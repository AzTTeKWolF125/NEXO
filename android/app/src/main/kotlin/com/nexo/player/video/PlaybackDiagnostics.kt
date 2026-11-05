package com.nexo.player.video

import java.net.URI
import java.security.MessageDigest

/** The real playback URL is transport data; it must never be diagnostic data. */
internal object PlaybackDiagnostics {
    private val url = Regex("(?i)https?://[^\\s<>\"']+")
    private val credentialPath = Regex("(?i)/(live|movie|series)/[^/\\s]+/[^/\\s]+")
    private val credentialQuery = Regex("(?i)(username|password|passwd|token|authorization)=([^&\\s]+)")

    fun streamIdentity(source: String?): String {
        if (source.isNullOrEmpty()) return ""
        return MessageDigest.getInstance("SHA-256").digest(source.toByteArray(Charsets.UTF_8))
            .take(12).joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    fun source(source: String?): String {
        if (source.isNullOrBlank()) return ""
        val parsed = runCatching { URI(source) }.getOrNull()
        val host = parsed?.host ?: return "[source:${streamIdentity(source)}]"
        val scheme = parsed.scheme?.lowercase()?.takeIf { it == "http" || it == "https" }
            ?: return "[source:${streamIdentity(source)}]"
        val printableHost = if (':' in host && !host.startsWith('[')) "[$host]" else host
        val port = parsed.port.takeIf { it > 0 }?.let { ":$it" }.orEmpty()
        return "$scheme://$printableHost$port/[redacted]"
    }

    fun redact(value: String?): String {
        if (value == null) return ""
        return credentialQuery.replace(
            credentialPath.replace(url.replace(value) { source(it.value) }) {
                "/${it.groupValues[1]}/[redacted]/[redacted]"
            },
        ) { "${it.groupValues[1]}=[redacted]" }
    }

    fun failure(error: Throwable): String = generateSequence(error) { it.cause }
        .take(4).joinToString(" <- ") { "${it.javaClass.simpleName}: ${redact(it.message)}" }
}
