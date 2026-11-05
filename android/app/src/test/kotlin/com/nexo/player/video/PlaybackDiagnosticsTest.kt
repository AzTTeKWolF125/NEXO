package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class PlaybackDiagnosticsTest {
    @Test fun urlsInMessagesAndCauseChainsNeverKeepPlaybackCredentials() {
        val source = "https://name:private@sample.test:2086/live/account/secret/123.ts?token=private"
        val failure = IllegalStateException("Failed $source", Exception("password=secret"))
        val diagnostic = PlaybackDiagnostics.failure(failure)
        for (secret in listOf("account", "secret", "private", "name:")) {
            assertFalse(diagnostic.contains(secret))
        }
        assertTrue(diagnostic.contains("sample.test:2086"))
        assertEquals("https://sample.test:2086/[redacted]", PlaybackDiagnostics.source(source))
    }

    @Test fun pathOnlyErrorsAndQueryCredentialsAreAlsoRedacted() {
        val value = PlaybackDiagnostics.redact("GET /movie/account/secret/5.mkv password=secret&token=key")
        assertFalse(value.contains("account"))
        assertFalse(value.contains("secret"))
        assertFalse(value.contains("=key"))
    }

    @Test fun opaqueIdentityIsStableAndDistinguishesAccountsAndChannels() {
        val source = "http://sample.test/live/account/secret/1.ts"
        assertEquals(24, PlaybackDiagnostics.streamIdentity(source).length)
        assertEquals(PlaybackDiagnostics.streamIdentity(source), PlaybackDiagnostics.streamIdentity(source))
        assertNotEquals(PlaybackDiagnostics.streamIdentity(source), PlaybackDiagnostics.streamIdentity("${source}2"))
        assertEquals("", PlaybackDiagnostics.streamIdentity(null))
        assertFalse(PlaybackDiagnostics.source("not-a-url/secret").contains("secret"))
    }
}
