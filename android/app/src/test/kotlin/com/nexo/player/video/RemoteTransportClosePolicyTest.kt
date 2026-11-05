package com.nexo.player.video

import org.junit.Assert.*
import org.junit.Test

class RemoteTransportClosePolicyTest {
    @Test fun readHalfCloseAndHangupAreTerminalButPollErrorAloneIsUnknown() {
        assertTrue(RemoteTransportClosePolicy.transportClosed(0x2000))
        assertTrue(RemoteTransportClosePolicy.transportClosed(0x0010 or 0x0008))
        assertFalse(RemoteTransportClosePolicy.transportClosed(0x0008))
        assertFalse(RemoteTransportClosePolicy.transportClosed(0))
        assertFalse(RemoteTransportClosePolicy.transportClosed(0x0020 or 0x2000))
    }
    @Test fun continuousLiveTsRequiresBothNativeContainerAndEffectiveHttpSource() {
        assertTrue(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"mpegts","http://fixture.test/live",false))
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,null,"http://fixture.test/live.ts",false))
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"mpegts",null,false))
    }
    @Test fun tsLookingUrlRedirectedToHlsCannotArmObserver() {
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"hls,applehttp","http://fixture.test/live.ts",false))
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"hls","http://fixture.test/segment.ts",false))
    }
    @Test fun observedPlaylistInRedirectChainSuppressesEvenMpegtsSegmentMetadata() {
        assertTrue(RemoteTransportClosePolicy.hlsUrl("https://fixture.test/live.m3u8?token=synthetic"))
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"mpegts","http://fixture.test/segment.ts",true))
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(true,"mpegts","http://fixture.test/live.m3u8",false))
    }
    @Test fun finiteVodRangeClosuresAreNeverObservedByLivePolicy() {
        assertFalse(RemoteTransportClosePolicy.mayObserveContinuousTs(false,"mpegts","http://fixture.test/movie.ts",false))
    }
}
