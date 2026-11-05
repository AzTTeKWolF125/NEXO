# Android OTT Hardening QA 2026

## Scope

This checklist covers the native Android playback stack used by:

- Android mobile
- Android TV
- Google TV
- Fire TV Stick
- Fire TV Cube
- low RAM Android TV boxes

Target playback path:

```text
Flutter UI
  -> MethodChannel / EventChannel
  -> NativePlayerView
  -> ExoPlayerManager
  -> Media3 ExoPlayer
  -> SurfaceView
```

## Hardening added in this pass

- content-type aware retry policies for `live`, `vod`, and `series`
- advanced playback analytics heartbeat via native event channel
- decoder blacklist learned at runtime after codec/decoder failures
- software-decoder fallback escalation for unstable video decoders
- surface lifecycle callbacks for `surfaceCreated` / `surfaceChanged` / `surfaceDestroyed`
- silent-freeze detection using playback progress plus frame-processing activity
- dead-stream detection during long buffering and stalled buffered position
- buffering duration accounting and buffering timeout counters
- audio/subtitle track recovery after native pipeline rebuilds
- recovery of VOD/series playback position after native player recreation
- trim-memory analytics and aggressive conservative-track mode under pressure
- session restore metrics for host lifecycle recovery

Primary implementation references:

- [ExoPlayerManager.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/ExoPlayerManager.kt)
- [NativePlayerView.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/NativePlayerView.kt)
- [AndroidVideoEngine.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/AndroidVideoEngine.kt)
- [player_manager.dart](/home/darlinton/Documentos/nexo_player_next/lib/services/player_manager.dart)

## Runtime metrics

The native player now exposes a `playback_analytics` event plus pull-based analytics through `getPlaybackAnalytics`.

Track at minimum:

- `startupTimeMs`
- `zappingLatencyMs`
- `bufferingCount`
- `bufferingDurationMs`
- `reconnectCount`
- `runtimeRecoveryCount`
- `freezeEvents`
- `deadStreamEvents`
- `bufferingTimeouts`
- `surfaceRecoveries`
- `decoderFallbacks`
- `decoderResets`
- `playerRecreates`
- `trimMemoryEvents`
- `sessionRestores`
- `droppedFramesWindow`
- `audioUnderrunsWindow`
- `bandwidthEstimate`
- `videoDecoder`
- `audioDecoder`
- `videoCodec`
- `audioCodec`
- `usingSoftwareVideoDecoder`
- `sessionVideoDecoderBlacklist`

## QA matrix

Required devices:

- Fire TV Stick Lite
- Fire TV Stick 4K
- Fire TV Cube
- Chromecast with Google TV
- Xiaomi TV Box
- onn Android TV
- one low-RAM generic Android TV device
- one Android phone or tablet

Required stream families:

- stable HLS live
- broken HLS live
- MPEG-TS live with missing/irregular keyframes
- VOD HLS
- VOD MP4 / progressive
- multi-audio stream
- multi-subtitle stream
- stream with resolution switches
- stream with unsupported/odd codec declarations

## Smoke tests

1. Launch app directly into playback and verify first frame appears.
2. Start live TV and confirm:
   - no black screen
   - audio and video both present
   - native controls still respond to Flutter overlay
3. Start VOD and confirm:
   - pause/resume
   - seek forward/back
   - subtitle toggle
   - audio-track switch
4. Background app with HOME and return.
5. Put screen to sleep and wake it.
6. Disconnect and reconnect HDMI if device supports it.

Pass criteria:

- playback resumes without Activity recreation
- no leaked audio in background
- no frozen `SurfaceView`
- no stuck infinite spinner

## Zapping stress

Live TV:

1. Rapidly switch 30 channels with 1-2 seconds dwell.
2. Rapidly switch 100 channels with 250-600 ms dwell.
3. Repeat on Fire TV Stick Lite and Chromecast Google TV.

Collect:

- median and p95 `zappingLatencyMs`
- failed opens
- native recoveries
- decoder fallbacks
- black-screen incidents

Pass criteria:

- no crash
- no ANR
- no cumulative slowdown after repeated switches
- no audio-only black screen loops

## Lifecycle and memory

1. Start live playback.
2. Press HOME.
3. Re-enter within 2 seconds.
4. Re-enter after 30 seconds.
5. Trigger recents/app switch repeatedly.
6. Use `adb shell am send-trim-memory <package> RUNNING_LOW`.
7. Use `adb shell am send-trim-memory <package> COMPLETE`.

Validate:

- `host_restore` succeeds
- `trimMemoryEvents` increases
- conservative bitrate mode engages on pressure
- session and playback state restore cleanly

## Malformed stream tests

Test each of these against live and VOD where applicable:

- HLS manifest with intermittent segment 404
- HLS manifest with codec tags not matching actual media
- TS stream with audio first and delayed video
- TS stream with missing IDR / irregular access units
- playlist that never reaches first frame
- stream with infinite buffering after a few minutes
- stream that drops subtitles after a track switch

Expected behavior:

- native recovery before fatal failure when possible
- decoder blacklist grows after repeated decoder faults
- analytics clearly show timeout/freeze/dead-stream reason

## Audio and subtitle recovery

1. Select a non-default audio track.
2. Force a network interruption or background/foreground cycle.
3. Verify track selection is restored when the stream recovers.
4. Repeat with subtitles enabled.

Pass criteria:

- `audioTrackRecoveries` / `subtitleTrackRecoveries` increment only on real restore
- selected tracks remain applied after recovery

## ADB collection

Useful commands during field QA:

```bash
adb logcat | rg "ExoPlayerManager|NativePlayerView|AndroidVideoEngine|MediaCodec|AudioTrack|Surface"
adb shell dumpsys media_session
adb shell dumpsys meminfo com.nexo.player
adb shell dumpsys gfxinfo com.nexo.player
adb shell am send-trim-memory com.nexo.player RUNNING_LOW
adb shell am send-trim-memory com.nexo.player COMPLETE
```

## Release gate

Do not mark Android TV / Fire TV playback as fully hardened until all are true:

- zero reproducible black-screen loops on Fire TV Stick class devices
- no crashes in 100-channel zapping stress run
- lifecycle recovery works after HOME / resume on Fire TV
- no persistent audio-only or video-only failures on target provider streams
- no runaway reconnect loops under disconnected network conditions
- memory remains stable across 30+ minutes of live playback

## Deferred item

Media3 `DefaultPreloadManager` is still a controlled next step rather than enabled by default here.

Reason:

- the current stack deliberately favors one active playback pipeline on low-end TV hardware
- aggressive preloading can compete for decoder, memory, and network headroom on Fire TV Stick class devices
- field QA should first stabilize decoder blacklist, recovery rates, and memory behavior

Recommended next step after field QA:

- enable `DefaultPreloadManager` only for adjacent VOD/series items
- keep live TV on single-pipeline reuse unless telemetry proves headroom on target devices
