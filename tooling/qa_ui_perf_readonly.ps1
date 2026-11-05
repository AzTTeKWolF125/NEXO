#requires -Version 7.0
param(
  [Parameter(Mandatory)][string]$Serial,
  [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]{1,64}$')][string]$Label,
  [Parameter(Mandatory)][ValidateRange(1, 99999999)][int]$ExpectedVersionCode,
  [ValidateSet('home_idle','home_focus','catalog_focus','catalog_scroll','detail_focus','player_controls')]
  [string]$Scenario = 'catalog_focus',
  [ValidateSet('warm','cold','mixed')][string]$CacheState = 'warm',
  [ValidateSet('release','profile')][string]$BuildMode = 'release',
  [ValidateRange(5, 300)][int]$DurationSeconds = 30,
  [ValidateRange(750, 5000)][int]$IntervalMs = 1000,
  [ValidateRange(24, 144)][double]$AssumedDisplayHz = 60,
  [ValidatePattern('^$|^[A-Fa-f0-9]{64}$')][string]$DeclaredInstalledApkSha256 = '',
  [string]$AdbPath = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
  [string]$PythonPath = 'python'
)
$ErrorActionPreference = 'Stop'
$package = 'com.nexo.player.dev'
$repo = Split-Path -Parent $PSScriptRoot
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss_fff')
$runDir = Join-Path $repo ".logs/ui_perf/$($Label)_$stamp"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null

# Direct argv, no shell command interpolation. Every call below is read-only.
function Invoke-AdbRead([string[]]$Command) {
  $start = [System.Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $AdbPath
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  foreach ($arg in @('-s', $Serial) + $Command) { $start.ArgumentList.Add($arg) }
  $process = [System.Diagnostics.Process]::new()
  $process.StartInfo = $start
  try {
    if (!$process.Start()) { throw 'Could not start the read-only ADB client.' }
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    if (!$process.WaitForExit(10000)) {
      $process.Kill() # Only the exact client process created above, never adb server.
      throw 'Read-only ADB sample timed out.'
    }
    $value = $stdout.GetAwaiter().GetResult()
    $null = $stderr.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0) { throw 'Read-only ADB command failed.' }
    return $value.Trim()
  } finally { $process.Dispose() }
}

function Save-ReadText([string]$Name, [string]$Value) {
  # No logcat, UI hierarchy, account files or network URLs are collected.
  $safe = [regex]::Replace($Value, '(?i)https?://[^\s<>"'']+', '[source]')
  Set-Content -LiteralPath (Join-Path $runDir $Name) -Value $safe -Encoding utf8
}

function Save-AppCpu([string]$Name, [string]$ProcessId) {
  try {
    $cpuInfo = Invoke-AdbRead @('shell', 'dumpsys', 'cpuinfo')
    $appLine = '(?m)^\s*[\d.]+%\s+' + [regex]::Escape($ProcessId) + '/' + [regex]::Escape($package) + ':.*$'
    $lines = @([regex]::Matches($cpuInfo, '(?m)^CPU usage from.*$') | ForEach-Object Value)
    $lines += @([regex]::Matches($cpuInfo, $appLine) | ForEach-Object Value)
    Save-ReadText $Name ($lines -join "`n")
  } catch { Save-ReadText $Name 'App CPU sample unavailable.' }
}

function Save-ProcessTicks([string]$Name, [string]$ProcessId) {
  $record = [ordered]@{ pid=$ProcessId; available=$false }
  try {
    $before = $processClock.Elapsed.TotalMilliseconds
    $stat = Invoke-AdbRead @('shell', 'cat', "/proc/$ProcessId/stat")
    $after = $processClock.Elapsed.TotalMilliseconds
    $cpuStat = Invoke-AdbRead @('shell', 'cat', '/proc/stat')
    $endParen = $stat.LastIndexOf(')')
    $total = [regex]::Match($cpuStat, '(?m)^cpu\s+(.+)$')
    if ($endParen -le 0 -or !$total.Success) { throw 'Process counters unavailable.' }
    $fields = $stat.Substring($endParen + 1).Trim() -split '\s+'
    $cpuFields = $total.Groups[1].Value.Trim() -split '\s+'
    if ($fields.Count -lt 22 -or $cpuFields.Count -lt 4) { throw 'Process counters incomplete.' }
    $record.available = $true
    $record.processTicks = [long]$fields[11] + [long]$fields[12]
    $record.processStartTicks = $fields[19]
    $record.totalCpuTicks = 0L
    foreach ($number in @($cpuFields | Select-Object -First 8)) { $record.totalCpuTicks += [long]$number }
    $record.cpuCoreCount = [regex]::Matches($cpuStat, '(?m)^cpu\d+\s').Count
    $record.hostElapsedMs = ($before + $after) / 2
    $record.processReadCostMs = $after - $before
  } catch { $record.failure = 'proc_counters_unavailable' }
  $record | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runDir $Name) -Encoding utf8
}

$serialBytes = [Text.Encoding]::UTF8.GetBytes($Serial)
$serialHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($serialBytes)).Substring(0, 16)
$manifest = [ordered]@{
  schema = 2; label = $Label; package = $package; scenario = $Scenario
  cacheState = $CacheState; buildMode = $BuildMode; deviceSerialHash = $serialHash
  declaredInstalledApkSha256 = $DeclaredInstalledApkSha256
  apkShaVerifiedByCollector = $false
  assumedDisplayHz = $AssumedDisplayHz; intervalMs = $IntervalMs
  startedUtc = (Get-Date).ToUniversalTime().ToString('o')
  status = 'capturing'; processStable = $true; samples = @()
  frameScope = 'Android native View/HWUI framestats only; NOT Flutter raster or video frames'
  flutterFrameTimingAvailable = $false
  deviceMutations = @()
}
try {
  $packageInfo = Invoke-AdbRead @('shell', 'dumpsys', 'package', $package)
  if ($packageInfo -notmatch '\bversionCode=(\d+)') { throw 'Installed DEV version was not found.' }
  $manifest.versionCode = [int]$Matches[1]
  if ($manifest.versionCode -ne $ExpectedVersionCode) { throw 'Installed version does not match the requested benchmark.' }
  $manifest.versionName = if ($packageInfo -match '\bversionName=([^\r\n]+)') { $Matches[1].Trim() } else { $null }
  $manifest.model = Invoke-AdbRead @('shell', 'getprop', 'ro.product.model')
  $manifest.sdk = Invoke-AdbRead @('shell', 'getprop', 'ro.build.version.sdk')
  $manifest.abi = Invoke-AdbRead @('shell', 'getprop', 'ro.product.cpu.abi')
  $memory = Invoke-AdbRead @('shell', 'cat', '/proc/meminfo')
  $manifest.totalMemoryKb = if ($memory -match 'MemTotal:\s+(\d+)') { [long]$Matches[1] } else { $null }
  $cpu = Invoke-AdbRead @('shell', 'cat', '/proc/cpuinfo')
  $manifest.logicalProcessors = [regex]::Matches($cpu, '(?m)^processor\s*:').Count
  $appPid = Invoke-AdbRead @('shell', 'pidof', $package)
  if ($appPid -notmatch '^\d+$') { throw 'Start one DEV main process manually before collecting.' }
  $manifest.pid = $appPid
  $manifest.processCpuMethod = 'proc_tick_delta_between_samples; same method as playback observer'
  $manifest.clockTicksPerSecond = $null
  try {
    $hz = Invoke-AdbRead @('shell', 'getconf', 'CLK_TCK')
    if ($hz -match '^\d+$' -and [int]$hz -gt 0) { $manifest.clockTicksPerSecond = [int]$hz }
  } catch {}
  $processClock = [Diagnostics.Stopwatch]::StartNew()
  Save-ReadText 'baseline_gfxinfo.txt' (Invoke-AdbRead @('shell', 'dumpsys', 'gfxinfo', $package, 'framestats'))
  Save-ReadText 'mem_0000.txt' (Invoke-AdbRead @('shell', 'dumpsys', 'meminfo', $package))
  Save-AppCpu 'cpu_0000.txt' $appPid
  Save-ProcessTicks 'ticks_0000.json' $appPid
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $nextDue = 0L
  $lastMemoryAt = 0L
  $index = 0
  while ($clock.Elapsed.TotalSeconds -lt $DurationSeconds) {
    $remaining = $nextDue - $clock.ElapsedMilliseconds
    if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int][Math]::Min($remaining, 1000)) }
    if ($clock.ElapsedMilliseconds -lt $nextDue) { continue }
    $index++
    $sampleStart = $clock.ElapsedMilliseconds
    $currentPid = Invoke-AdbRead @('shell', 'pidof', $package)
    if ($currentPid -ne $appPid) {
      $manifest.processStable = $false
      throw 'DEV process changed during the benchmark; run is not comparable.'
    }
    Save-ReadText ('gfx_{0:D4}.txt' -f $index) (Invoke-AdbRead @('shell', 'dumpsys', 'gfxinfo', $package, 'framestats'))
    $hasMemory = $clock.ElapsedMilliseconds - $lastMemoryAt -ge 5000
    if ($hasMemory) {
      Save-ReadText ('mem_{0:D4}.txt' -f $index) (Invoke-AdbRead @('shell', 'dumpsys', 'meminfo', $package))
      Save-AppCpu ('cpu_{0:D4}.txt' -f $index) $appPid
      Save-ProcessTicks ('ticks_{0:D4}.json' -f $index) $appPid
      $lastMemoryAt = $clock.ElapsedMilliseconds
    }
    $manifest.samples += [ordered]@{ index=$index; elapsedMs=$sampleStart
      readCostMs=($clock.ElapsedMilliseconds-$sampleStart); memorySample=$hasMemory }
    $nextDue += $IntervalMs
    if ($nextDue -lt $clock.ElapsedMilliseconds) { $nextDue = $clock.ElapsedMilliseconds }
    Write-Output "sample=$index elapsedMs=$sampleStart (read-only; operator controls UI)"
  }
  Save-ReadText 'mem_final.txt' (Invoke-AdbRead @('shell', 'dumpsys', 'meminfo', $package))
  Save-AppCpu 'cpu_final.txt' $appPid
  Save-ProcessTicks 'ticks_final.json' $appPid
  $manifest.durationActualMs = $clock.ElapsedMilliseconds
  $manifest.status = 'complete'
} catch {
  $manifest.status = 'failed'
  $manifest.failure = $_.Exception.Message
  throw
} finally {
  $manifest.endedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runDir 'manifest.json') -Encoding utf8
  Write-Output "Capture saved: $runDir"
}
& $PythonPath (Join-Path $PSScriptRoot 'summarize_ui_perf.py') $runDir
if ($LASTEXITCODE -ne 0) { throw 'Capture succeeded but offline summarization failed.' }
