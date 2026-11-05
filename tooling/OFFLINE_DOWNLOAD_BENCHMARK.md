# Offline download benchmark

Run this alone, outside other Flutter commands. It downloads synthetic binary
data from an ephemeral HTTP server bound to **127.0.0.1**, using the actual
`OfflineDownloadService`, one connection and a private temporary directory. It
does not use providers, credentials, ADB, installed applications or user files.

```powershell
pwsh -File tooling/benchmark_offline_download.ps1 -Label normal -SizeMiB 256
pwsh -File tooling/benchmark_offline_download.ps1 -Label fragmented -SizeMiB 64 -FragmentBytes 1024
pwsh -File tooling/benchmark_offline_download.ps1 -Label source_limit -SizeMiB 64 -ThrottleAfter20Percent
```

Pass `-FlutterExecutable 'C:/path/to/flutter/bin/flutter.bat'` if Flutter is not on
PATH. The script restores its temporary environment variables and writes JSON
and a host test log under `.logs/offline_throughput/`.

The report contains:

- Receive throughput for 0–20%, 20–40%, 40–60%, 60–80% and 80–100%. Measurement
  begins after HTTP response headers, before each disk-backed stream write.
- Full service elapsed time and MiB/s, including preparation, final disk drain,
  close, rename and metadata write. One MiB is 1,048,576 bytes.
- Source chunk sizes, HTTP request count, maximum concurrent transfers, metadata
  writes, progress notifications and an independent SHA-256 comparison.
- Cancellation after at least 25%, its cleanup duration, closed fixture request
  and absence of `.part` files. Cancellation is a second sequential request, not
  another connection in parallel.

`-FragmentBytes` splits native HTTP events in the test client while retaining the
real HTTP transport and real file sink. It tests sensitivity to small source
events; it does not claim that a provider emits those exact event sizes.
`-ThrottleAfter20Percent` deliberately delays the local source by at least 2 ms
per 64 KiB after 20%; host scheduler granularity can make the actual delay larger.
It proves that the measurement distinguishes a source limit from a client
percentage threshold. It does not emulate a particular provider's policy.

The service buffers small packets to 256 KiB before disk writes and yields sooner
when another packet arrives after 100 ms. Large packets pass through directly.
At most one pending buffer and the current source packet are retained per job;
the disk sink still controls stream backpressure. Progress is measured from
received bytes and can lead the file by the pending buffer. Completed means the
validated body was drained and renamed, not a per-packet durable `fsync`.

Do not infer Android TV flash speed, Internet throughput, Wi-Fi behavior or
server limits from a Windows host test. OS filesystem cache, host CPU, antivirus
and storage load affect results. Repeat baseline and changed source under the
same conditions; small changes in the normal case are noise until repeated.
The app keeps its existing maximum of two jobs and does not add multipart/range
connections or transparent retries. Failed/interrupted downloads currently
restart from zero on manual retry; safe HTTP validator-based resume is separate
work, not an explanation for a throughput drop within one request.

## Optional coordinated origin-only diagnosis

`probe_offline_origin.py` performs one bounded real-provider read **only when the
operator has authorized that provider/account**. It takes the base endpoint,
username and password solely from the process environment variables
`NEXO_OFFLINE_ORIGIN_BASE`, `NEXO_OFFLINE_ORIGIN_USER` and
`NEXO_OFFLINE_ORIGIN_PASSWORD`. Do not put them in an APK, command arguments,
source or report. Restore/remove those variables afterward.

The probe checks that the account is active with zero reported connections,
uses a minimal series-category/catalog/info sequence to select one short direct
episode, then reads at most 256 MiB or 180 seconds without writing the video.
`NEXO_OFFLINE_ORIGIN_EPISODE_ID` and optional
`NEXO_OFFLINE_ORIGIN_EPISODE_EXTENSION` reuse an already identified episode
and avoid catalog queries. The output path is set with
`NEXO_OFFLINE_ORIGIN_OUTPUT`.

It follows at most three normal HTTP/HTTPS redirects. Each redirect creates a
fresh GET with only neutral Accept/encoding/User-Agent/connection headers;
Authorization, cookies and caller headers are not forwarded. Locations and
tokens remain in memory. No range, retry, parallel connection or rate-limit
bypass is used. HTML, manifests and JSON responses are rejected.

JSON contains Content-Length-based 20% intervals when reached, independent
32 MiB intervals, bytes/time/mean rate and the final server-reported active
connection count after closing. If the time/byte cap prevents 20% coverage,
report that limit. Closing a partial response intentionally aborts that one
transfer; it does not delete or modify server content. An internal-origin result
cannot establish the external provider's behavior, and a no-file Python read
does not measure the app's disk path.
