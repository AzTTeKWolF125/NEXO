# Read-only UI resource comparison:2063 versus2064

`qa_ui_perf_readonly.ps1` reads DEV package metadata, existing PID, device RAM,
CPU count, per-app `cpuinfo` window averages, Android native View framestats and `dumpsys meminfo`. It never sends
keys/taps, starts/stops an app, installs anything, changes account/cache data,
resets counters or reads logcat/UI hierarchies. Only the operator controls TV.
The declared APK SHA is operator metadata; this collector does not verify the
installed APK bytes. Version code is checked on the actual installed package.

Use the same device, release/profile mode, resolution/refresh rate, account,
catalog/category, cache state, number/rate of D-pad moves and thermal state for
both builds. Keep playback stopped for catalog tests. Separate scenarios:

1. Home idle30s after imagery settles.
2. Home focus30s using the same navigation sequence.
3. Catalog focus/scroll30s in the same category with warm cached images.
4. Detail focus30s. Test player controls separately from native video playback.

Repeat each warm scenario three times per build. Record cold-cache first-use
separately; this tool deliberately does not clear caches to manufacture it.
Do not keep only the fastest run. Wait for thermal recovery when necessary.

```powershell
pwsh -File tooling/qa_ui_perf_readonly.ps1 -Serial '<device>' -Label '2063_catalog_focus' -ExpectedVersionCode 2063 -Scenario catalog_focus -CacheState warm -DurationSeconds 30
# After the operator installs/opens the next build and restores the same scene:
pwsh -File tooling/qa_ui_perf_readonly.ps1 -Serial '<device>' -Label '2064_catalog_focus' -ExpectedVersionCode 2064 -Scenario catalog_focus -CacheState warm -DurationSeconds 30
python tooling/summarize_ui_perf.py '<2063 run folder>' --compare '<2064 run folder>' --output '<comparison.json>'
```

Raw snapshots, installed version and exact sampling cost/timestamps remain in
`.logs/ui_perf/`. Samples are deduplicated across the recent frame ring and
frames already present at the baseline are excluded. Polling adds overhead;
use identical intervals. A ring is often about128 frames, but its actual size
and available columns vary. Overwritten frames cannot be recovered. Long
gaps can be ordinary idle time; they do not prove dropped frames.

**Interpretation limits:**`gfxinfo` reports Android View/HWUI windows. Flutter
normally paints its own surface, while IJK video has a separate native
SurfaceView. Native completion/deadline metrics are not Flutter build/raster
times, GPU jank, decoded video FPS, or proof that video pixels change. An empty
ring is unavailable timing, never zero jank. Graphics PSS/mtrack are partial
driver-accounted memory; unsupported or absent fields remain null, not zero.
`cpuinfo` can return an old cached multi-minute window. The summary retains
those observed values but excludes them from current CPU statistics unless the
window is fresh and contained within the capture. Missing current CPU is null.
Current CPU is separately measured with `/proc/PID/stat` and `/proc/stat` deltas,
validating PID, process start ticks and monotonic counters. It uses the same
method as the playback observer:100×cores×processTickDelta/totalCpuTickDelta.
`getconf CLK_TCK`, when available, enables a host Stopwatch cross-check; no tick
rate is invented.100% means one CPU core, so multi-core use may exceed100%.

For a true Flutter smoothness comparison, collect `FrameTiming`/DevTools
performance data in a profile build on the physical low-end TV, using the same
scenarios. Keep UI-build and raster durations separate; compare p95 and missed
display budgets. Do not use debug timing or infer Flutter timings from the
native View CSV. This collector intentionally emits
`flutterFrameTiming.available=false` until that evidence exists. It can compare
memory and Android host timing; it cannot independently certify60FPS or GPU
improvement. Keep player stability/zapping evidence separate.

Sources:Flutter [performance best practices](https://docs.flutter.dev/perf/best-practices),
[physical/profile guidance](https://docs.flutter.dev/perf/ui-performance), Android
[dumpsys framestats](https://developer.android.com/tools/dumpsys),
[non-View rendering limitations](https://developer.android.com/topic/performance/vitals/render).

Offline parser regression:
`python -m unittest discover -s tooling/tests -p test_ui_perf_summary.py`.
