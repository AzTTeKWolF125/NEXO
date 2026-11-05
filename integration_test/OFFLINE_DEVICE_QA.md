# Isolated offline download QA on Android

`offline_download_device_test.dart` is an alternative application entry point.
It never calls the normal app's `main()`, account state, saved downloads,
SharedPreferences or `OfflineDownloadService.instance`. Its package guard
requires **com.nexo.player.offlineqa**. It uses the real IO service with an
in-memory manifest and a unique private cache subdirectory, deleted afterward.
No provider address or credentials are accepted or compiled into this test.

The server binds to 127.0.0.1 **inside the Android process**. Its reusable payload
block is 64 KiB; it never allocates the whole 64–128 MiB file. File verification
also streams SHA-256. Android's actual app filesystem receives the download.

Checks and report:

- One 64 MiB download by default (set `NEXO_OFFLINE_QA_MIB=128` for 128 MiB).
  Five 20% receive intervals, headers time, end-to-end MiB/s including file close,
  chunk size statistics, whole-file length and streaming SHA-256 equality.
- A second sequential HTTP transfer canceled after at least 25%; waits for the
  real client/sink/request cleanup, verifies the partial is removed and the
  completed movie remains intact.
- Three small real episode transfers, first held until all are queued; verifies
  FIFO, increasing arrival order, matching series/season folder, separate next
  season, hashes, manifest order and maximum one active request in this fixture.
- 250 ms process RSS samples summarized as initial/peak/last; all test files
  cleaned. RSS is context, not an assertion that Flutter/native/OS buffers equal
  the explicit Dart payload/write buffers.

This measures local client and OS-cached storage behavior. Loopback server and
client share the Dart process, so CPU/native translation affects throughput.
It does not measure real-provider throttling, Wi-Fi, durable flash `fsync`, media
decode, XUI connection slots or the incident's external cause. A fixed app-side
20% cliff is not assumed.

## Build, only in the coordinated Gradle window

Use a **separate QA application ID**, never the production or saved DEV package.
The existing Gradle configuration supports the suffix environment variable.
Profile/AOT avoids the debug kernel cache and better approximates release IO.
Choose the ARM ABI supported by the target; x86_64 emulator ARM native-bridge
availability must be checked by the operator. Native-bridge results must be
labeled separately from physical hardware.

```powershell
$env:NEXO_TEST_APPLICATION_ID_SUFFIX = '.offlineqa'
$env:NEXO_USE_DEBUG_SIGNING = 'true'
$env:GRADLE_USER_HOME = Join-Path $PWD '.tmp/gradle_qa_home'
$env:JAVA_HOME = 'C:/Program Files/Android/Android Studio/jbr'
flutter build apk --profile --no-pub --target integration_test/offline_download_device_test.dart --target-platform android-arm64 --build-name 0.0.0 --build-number 1 --dart-define NEXO_OFFLINE_QA_MIB=64
Copy-Item -LiteralPath build/app/outputs/flutter-apk/app-profile.apk -Destination .tmp/offline_download_qa_profile.apk
```

Restore these task environment variables after building; later product builds
must always pass their intended version/name explicitly. Verify package ID,
signature and SHA of the copied APK before installation. Record that SHA beside
the result; the app does not pretend to verify its installed APK hash itself.

## Operator installs and launches; Flutter only attaches

There is deliberately no `flutter test -d`, `flutter run`, prebuilt binary
installer or fallback that deletes app data. Root/operator controls installation
and device interaction. Install only the verified `.offlineqa` APK with explicit
`adb -s SERIAL install -r -t PATH`; require exit0, a standalone `Success` line and
absence of `Failure`/`INSTALL_FAILED_*`. Do not retry with uninstall or clear data.

Launch that QA component normally, with `--ez start-paused true` so the host can
attach before this short test finishes:

```powershell
adb -s SERIAL shell am start -a android.intent.action.MAIN -n com.nexo.player.offlineqa/com.nexo.player.MainActivity --ez start-paused true
```

Read the current QA PID's Flutter VM service line without saving its raw URI.
Forward that device port with `adb -s SERIAL forward tcp:0 tcp:DEVICE_PORT`.
Construct `$qaVmUri` by replacing only its port/host with the returned localhost
forward; preserve its **authentication path and trailing slash**. Do not disable
authentication. Then, in a free Flutter CLI window:

```powershell
pwsh -File tooling/run_offline_device_attached.ps1 -Serial SERIAL -VmServiceUri $qaVmUri -FlutterExecutable C:/path/to/flutter/bin/flutter.bat
```

The wrapper only runs `flutter drive --use-existing-app --keep-app-running
--no-dds --no-pub --profile`. It has no ADB command, install, uninstall, launch,
force-stop, data deletion or input action. It sanitizes URI output and the host
driver writes only this fixture's aggregate report under `.logs/offline_device_qa/`.
Remove only the forward created for this run when done, not all device forwards.
The application remains installed; operator decides whether to close/remove this
separate QA package afterward. Production and DEV packages are never targeted.

Run independently on phone API36.1, Google TV API36 and physical Android TV;
record serial/model, real/emulated CPU/ABI, OS, APK/source hashes and available
storage alongside each report. No run is claimed until executed and passed.
