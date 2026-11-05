# Native Android Playback Strategy 2026

## Goal

Keep Flutter as the application shell and move real Android playback to a native Kotlin module backed by Media3 ExoPlayer and a native `SurfaceView`.

This repo already has the right migration seed:

- Flutter orchestration: [lib/services/player_manager.dart](/home/darlinton/Documentos/nexo_player_next/lib/services/player_manager.dart)
- Flutter native bridge: [lib/video_engine/android_video_engine.dart](/home/darlinton/Documentos/nexo_player_next/lib/video_engine/android_video_engine.dart)
- Flutter video host widget: [lib/widgets/native_player_view.dart](/home/darlinton/Documentos/nexo_player_next/lib/widgets/native_player_view.dart)
- Android host activity: [android/app/src/main/kotlin/com/nexo/player/MainActivity.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/MainActivity.kt)
- Android platform view: [android/app/src/main/kotlin/com/nexo/player/video/NativePlayerView.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/NativePlayerView.kt)
- Android native engine bridge: [android/app/src/main/kotlin/com/nexo/player/video/AndroidVideoEngine.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/AndroidVideoEngine.kt)
- Android playback core: [android/app/src/main/kotlin/com/nexo/player/video/ExoPlayerManager.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/ExoPlayerManager.kt)

The correct strategy is not a Flutter rewrite. It is to turn the existing native bridge into a hardened OTT playback core.

## Final architecture

```text
Flutter UI / App State / Navigation / EPG / Favorites / Settings
        |
        +-- PlayerManager (Flutter orchestration + engine fallback policy)
        |
        +-- AndroidVideoEngine (MethodChannel + EventChannel contract)
        |
        +-- NativePlayerView (PlatformView host)
                |
                v
        Native Android playback module
                |
                +-- ExoPlayerManager
                +-- PlaybackSessionManager
                +-- PlayerView(SurfaceView)
                +-- Media3 ExoPlayer
                +-- MediaSession
```

## Hard rules

- Flutter owns UI, overlays, DPAD focus widgets, screens, settings, navigation, app state.
- Kotlin owns playback pipeline, surfaces, codecs, audio focus, session, buffering, recovery, decoder decisions, and lifecycle survival.
- Only one native player instance must exist at a time on Android TV / Fire TV.
- Android mobile, Android TV, Google TV, and Fire TV must render video only through the native Android `SurfaceView` host.
- `media_kit` must not render video on Android.
- Prefer `SurfaceView`. Do not use `TextureView` unless a specific device class forces it.
- Do not recreate players for every overlay or Flutter rebuild.
- Keep `media_kit` only as a fallback engine during migration, and optionally keep it for desktop long term.

## Why this direction is correct

### Native video surface

The official Media3 guidance prefers `SurfaceView` over `TextureView` for regular video playback, including better power use, smoother frame timing, HDR/security support, and full-resolution rendering on Android TV devices that upscale the UI layer. Flutter platform-view docs also warn that `SurfaceView` is problematic in texture-layer composition, so the Flutter side should host a native view rather than trying to render video as a Flutter texture.

### MediaSession

Android TV and Fire TV both expect playback to be driven by a media session so remote buttons, system transport controls, and external controllers can target the real player. This is mandatory for a commercial OTT feel and important for voice/transport interoperability.

### Lifecycle and Fire TV compliance

Fire TV officially requires activity-based video apps to restore state in `onResume()` and release playback resources in `onStop()`. That means the native module must snapshot state and reacquire decoders/surfaces cleanly when the user backgrounds and returns.

## Current repo status

The repo was already on the right path before this pass:

- native `PlatformView` already exists
- native singleton player manager already exists
- Flutter already routes Android TV/Fire TV toward native playback first
- Flutter `PlayerManager` already supports native-first with `media_kit` fallback

What was missing for a stronger OTT baseline:

- formal `MediaSession`
- host lifecycle hooks from `MainActivity`
- host memory pressure hooks
- native state restoration after `onStop()`
- official DASH support
- more resilient MPEG-TS extractor handling for broken IPTV streams

## Changes added in this pass

### Android dependencies

[android/app/build.gradle.kts](/home/darlinton/Documentos/nexo_player_next/android/app/build.gradle.kts)

- added `media3-exoplayer-dash`
- added `media3-session`

### MediaSession layer

[android/app/src/main/kotlin/com/nexo/player/video/PlaybackSessionManager.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/PlaybackSessionManager.kt)

Responsibilities:

- create and release `MediaSession`
- attach session activity back into the app
- keep session lifetime aligned with actual playback lifetime

### Activity lifecycle bridge

[android/app/src/main/kotlin/com/nexo/player/MainActivity.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/MainActivity.kt)

Responsibilities:

- forward `onStart`, `onResume`, `onPause`, `onStop`, `onDestroy`
- forward `onTrimMemory`
- keep Flutter ownership of UI while letting Kotlin own playback lifecycle

### ExoPlayer core hardening

[android/app/src/main/kotlin/com/nexo/player/video/ExoPlayerManager.kt](/home/darlinton/Documentos/nexo_player_next/android/app/src/main/kotlin/com/nexo/player/video/ExoPlayerManager.kt)

Added:

- `MediaSession` binding/release
- host resume snapshots and native restore path
- `onTrimMemory` conservative degradation path
- DASH stream detection and `DashMediaSource`
- MPEG-TS tolerant extractor flags for broken IPTV streams
- HLS extractor factory tuned for missing caption declarations and TS irregularities
- Fire TV / low-end preference to disable asynchronous codec queueing when stability matters more than throughput

## Recommended target package structure

You do not need to move everything now, but this is the end-state structure I recommend:

```text
android/app/src/main/kotlin/com/nexo/player/
  MainActivity.kt
  video/
    AndroidVideoEngine.kt          // channel bridge
    NativePlayerView.kt           // PlatformView + PlayerView host
    ExoPlayerManager.kt           // playback core singleton
    PlaybackSessionManager.kt     // MediaSession lifecycle
```

If the module grows further, split `video/` like this:

```text
video/
  bridge/
  core/
  session/
  metrics/
  model/
```

Do not split prematurely if that slows delivery.

## Flutter integration contract

### MethodChannel

Current channel:

- `com.nexo.player/video_engine/methods`

Current commands are correct for the architecture:

- `open`
- `stop`
- `play`
- `pause`
- `seek`
- `position`
- `duration`
- `getAudioTracks`
- `getSubtitleTracks`
- `selectAudioTrack`
- `selectSubtitleTrack`
- `setResizeMode`
- `getResizeMode`

Recommended next additions:

- `getPlaybackDiagnostics`
- `setPreferredAudioLanguages`
- `setPreferredSubtitleLanguages`
- `setMaxBitrateProfile`
- `setLowRamMode`
- `reloadCurrent`

### EventChannel

Current event stream:

- `com.nexo.player/video_engine/events`

Keep Flutter as a consumer only. The native layer must emit:

- `loading`
- `buffering`
- `ready`
- `playing`
- `playing_state`
- `first_frame`
- `position`
- `tracks_changed`
- `resize_mode`
- `diagnostic`
- `fallback_recommended`
- `error`
- `media_session`
- `host_lifecycle`
- `host_restore`

### PlatformView

Keep using:

- `nexo/native_player_view`

Rule:

- native Android renders the video frame
- Flutter draws overlays above it

## OTT runtime policy

### Player ownership

- singleton native player on Android
- zapping reuses player instance when possible
- release decoders only on real background or fatal recovery

### Buffering policy

- TV low RAM profile: smaller buffers, tighter bitrate caps, conservative live offsets
- normal TV profile: balanced buffers, 1080p ceiling unless validated otherwise
- live content must prefer fast stabilization over perfect ABR aggressiveness

### Recovery policy

Priority order:

1. recover inside the same native player
2. recreate player with decoder fallback
3. force conservative track selection
4. prefer software decoder when video codec init is unstable
5. escalate to Flutter engine fallback only if the native path still fails

### MPEG-TS and bad IPTV streams

For bad TS streams:

- enable `FLAG_DETECT_ACCESS_UNITS`
- enable `FLAG_ALLOW_NON_IDR_KEYFRAMES`
- accept that a few streams may show temporary corruption at start/seek in exchange for better playability

This is the right trade-off for commercial IPTV apps because “starts and keeps playing” beats “formally clean but stuck buffering.”

### Audio and subtitle policy

- native side exposes actual supported tracks from `onTracksChanged`
- Flutter should treat native track ids as opaque ids
- do not mirror codec assumptions in Flutter
- prefer native automatic first supported audio selection if stream metadata is poor

### Zapping policy

- debounce channel opens on Flutter side
- keep a single native player
- do not destroy `PlatformView` for every channel change
- preserve current surface and only swap media source
- rebuild player only after decoder/init class failures

## Android TV / Google TV / Fire TV specifics

### Keep

- `SurfaceView`
- `PlayerView.switchTargetView(...)` when reattaching
- `MediaSession`
- strict audio focus handling
- `onStop()` resource release
- diagnostics for dropped frames and underruns

### Avoid

- Flutter `Texture` video path for TV
- multiple simultaneous decoders
- relying on `onDestroy()`
- background playback without a deliberate service-based design
- assuming Fire TV behaves exactly like generic Android TV in codec behavior

### Fire TV note

Amazon officially recommends the Amazon port of ExoPlayer for Fire TV. That is worth evaluating later if you still see Fire-specific decoder regressions after this Media3 hardening. I would treat that as Phase 5, not Phase 1, because your current bridge and app architecture can stay identical either way.

## Migration plan for this repo

### Phase 1

Keep existing Flutter app and strengthen the native module.

Done in this pass:

- lifecycle bridge
- `MediaSession`
- DASH support
- stronger TS handling

### Phase 2

Route all Android TV / Fire TV playback to native by default.

Done now:

- Android mobile, Android TV, Google TV, and Fire TV all prefer native ExoPlayer as the mandatory playback engine
- Flutter Android rendering now hosts a native platform view for video instead of rendering video directly
- `media_kit` is no longer initialized for Android app startup and is not used as a normal Android playback path

### Phase 3

Reduce `media_kit` on Android to fallback-only.

Recommended policy:

- Android: native only in production
- Desktop/Linux/macOS/Windows: keep `media_kit`/mpv

### Phase 4

Add production diagnostics and remote support.

Recommended:

- structured playback error taxonomy
- channel startup KPI logging
- dropped frame counters
- audio underrun counters
- native decoder name telemetry
- stream fingerprinting by host, codec, container, manifest type

### Phase 5

Decide whether Fire TV should stay on upstream Media3 or switch to Amazon’s ExoPlayer port.

Only do this if:

- Fire-only regressions remain reproducible
- upstream Media3 workarounds plateau
- test matrix proves Amazon port improves your real problematic channels

## Test matrix

Minimum required devices:

- Fire TV Stick Lite / 4K / 4K Max
- Fire TV Cube
- Chromecast with Google TV
- one certified Android TV with 1 GB or 1.5 GB RAM
- one Android mobile handset

Streams to validate:

- HLS CMAF
- HLS MPEG-TS
- direct MPEG-TS URL
- DASH
- streams with multiple audio tracks
- streams with external and in-band subtitles
- known broken channels from your customer base

Scenarios:

- cold start to first frame
- 50 rapid channel switches
- HOME and return
- screen off/on
- HDMI reconnect
- long playback over 2+ hours
- app background during buffering
- audio focus loss

## KPIs that matter

- time to first frame
- join success rate
- channel switch success rate
- rebuffer count per hour
- fatal playback error rate
- decoder init failure rate
- dropped frames per minute
- audio underruns per hour
- ANR rate
- OOM/crash rate by device family

## Vega OS assessment

## What is officially real today

Official Vega documentation currently points to:

- React Native for Vega
- Vega Web Apps / WebView
- W3C media APIs on Vega
- VPKG packaging and Vega-specific tooling

It does not document Flutter as a first-class app framework for Vega.

### What that means for your project

- your current Flutter Android app is not a drop-in Vega target
- your native Kotlin Media3 player is not reusable on Vega
- your APK pipeline is not reusable on Vega because Vega submissions use `VPKG`

### What you can realistically reuse

- backend APIs
- Xtream / M3U / EPG contracts
- auth/session flows
- business rules
- favorites / continue watching data model
- content taxonomy
- design system decisions
- analytics taxonomy

### What you probably cannot reuse directly

- Flutter TV UI runtime
- Android `PlatformView` strategy
- Kotlin ExoPlayer playback module
- Android TV lifecycle code

### Can Flutter run through a web shell on Vega

Not as an officially documented Flutter-on-Vega path.

The official web path on Vega is the Vega Web App / WebView stack. That is a web app strategy, not a Flutter runtime strategy. You could theoretically ship a Flutter Web build inside a Vega web container, but for a serious OTT app I would treat that as a compromise path with higher risk around video integration, remote UX, startup time, player customization, and appstore certification.

### Do you need React Native for Vega

For a premium Vega TV app, yes, that is the most realistic official path today.

If you want full media integration, remote controls, focus correctness, and access to the Vega W3C media stack, React Native for Vega is the safest future-proof choice.

### Best Vega strategy

Recommended order:

1. keep Flutter + native Kotlin for Android / Fire OS today
2. extract business rules and service contracts into framework-agnostic documentation or shared schema
3. build a separate Vega frontend later using React Native for Vega
4. use Vega’s W3C media stack plus the officially documented HLS/DASH player path there

### Vega risk summary

- Flutter support is not officially documented
- web-shell reuse is possible only as a workaround, not as a best-practice OTT architecture
- native Android playback code does not carry over
- a separate Vega app is the realistic expectation

## Recommended next implementation steps

1. make native ExoPlayer the preferred engine on all Android devices after validating mobile
2. add structured diagnostics snapshot API to the native channel
3. add preferred audio/subtitle language APIs
4. add automated playback soak tests on at least one Fire TV and one Android TV device
5. decide later whether Fire TV should switch to Amazon’s ExoPlayer port

## Official references

- Media3 surface guidance: https://developer.android.com/media/media3/ui/surface
- Media3 `MediaSession`: https://developer.android.com/media/media3/session/control-playback
- Android TV media guidance: https://developer.android.com/media/implement/surfaces/android-tv
- Android TV memory guidance: https://developer.android.com/training/tv/playback/memory
- Media3 analytics: https://developer.android.com/media/media3/exoplayer/analytics
- Media3 HLS: https://developer.android.com/media/media3/exoplayer/hls
- Media3 live streaming: https://developer.android.com/media/media3/exoplayer/live-streaming
- Media3 track selection: https://developer.android.com/media/media3/exoplayer/track-selection
- Media3 progressive formats: https://developer.android.com/media/media3/exoplayer/progressive
- Media3 troubleshooting for MPEG-TS: https://developer.android.com/media/media3/exoplayer/troubleshooting
- Flutter platform views: https://docs.flutter.dev/platform-integration/android/platform-views
- Fire TV multimedia requirements: https://developer.amazon.com/docs/fire-tv/multimedia-app-requirements.html
- Fire TV media players: https://developer.amazon.com/docs/fire-tv/media-players.html
- Vega React Native overview: https://developer.amazon.com/docs/vega/0.21/vega-rn-overview.html
- Vega W3C media API: https://developer.amazon.com/docs/vega/latest/media-player.html
- Vega web apps: https://developer.amazon.com/docs/vega/latest/overview-of-webview.html
- Vega media requirements: https://developer.amazon.com/docs/vega/0.21/media-player-requirements.html
- Vega app packaging/submission: https://developer.amazon.com/docs/vega/latest/app-submission.html
