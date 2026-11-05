param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9._:-]+$')][string]$Serial,
    [ValidatePattern('^[A-Za-z0-9_.]+$')][string]$Package = 'com.nexo.player.dev',
    [ValidateRange(1, 1440)][int]$Minutes = 70,
    [ValidateRange(15, 300)][int]$SampleIntervalSeconds = 30,
    [string]$AdbPath = (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'),
    [string]$OutputDirectory,
    [string]$StopFile,
    [switch]$StartupRestartExpected,
    [switch]$CaptureQaPhase
)

# Observation only: no input, screenshot, installation, data/log clearing or
# network changes. Even adb stderr/logcat remains in memory until redacted.
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
if (-not (Test-Path -LiteralPath $AdbPath -PathType Leaf)) { throw 'ADB executable was not found.' }
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $PSScriptRoot ('../.logs/observation_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
foreach ($resultFile in @('manifest.json', 'events.jsonl', 'samples.jsonl', 'metrics.json', 'logcat_sanitized.txt')) {
    if (Test-Path -LiteralPath (Join-Path $OutputDirectory $resultFile)) {
        throw 'Observation output already contains evidence. Choose a new output directory.'
    }
}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
if ([string]::IsNullOrWhiteSpace($StopFile)) { $StopFile = Join-Path $OutputDirectory 'stop-observation.signal' }

function Protect-DiagnosticText([string]$Text) {
    if ($null -eq $Text) { return '' }
    # URLs, authority credentials, path credentials, query/JSON fields and
    # authorization headers are removed before writing any file or console line.
    $safe = [regex]::Replace($Text, '(?i)\b[a-z][a-z0-9+.-]*:(?:\\?/){2}[^\s<>"'']+', '[URL REDACTED]')
    $safe = [regex]::Replace($safe, '(?i)\bhttps?%3a(?:%2f){2}[^\s<>"'']+', '[URL REDACTED]')
    $safe = [regex]::Replace($safe, '(?i)/(live|movie|series)/[^/\s"'']+/[^/\s"'']+', '/$1/[REDACTED]/[REDACTED]')
    $safe = [regex]::Replace($safe, '(?i)(?:proxy-)?authorization\s*[:=]\s*(?:Basic|Bearer)\s+[^\s,;]+', 'Authorization: [REDACTED]')
    $safe = [regex]::Replace($safe, '(?i)((?:username|password|passwd|token|api[_-]?key|authorization)["'']?\s*[:=]\s*["'']?)[^\s&,;"''}\]]+', '$1[REDACTED]')
    return $safe
}

function New-AdbProcess([string[]]$Arguments) {
    $info = [System.Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $AdbPath
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    if ($info.PSObject.Properties.Name -contains 'ArgumentList') {
        foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
    } else {
        # All arguments are generated/validated locally. None contain credentials.
        $quoted = foreach ($argument in $Arguments) {
            '"' + [regex]::Replace([regex]::Replace($argument, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1') + '"'
        }
        $info.Arguments = $quoted -join ' '
    }
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $info
    [void]$process.Start()
    return $process
}

function Invoke-AdbRead([string[]]$Arguments, [int]$TimeoutMs = 5000) {
    $process = $null
    try {
        $process = New-AdbProcess (@('-s', $Serial) + $Arguments)
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit($TimeoutMs)
        if ($timedOut) {
            # Stop only the local read-only adb client created above.
            try { $process.Kill() } catch { }
            [void]$process.WaitForExit(2000)
        }
        $text = if ($stdout.IsCompleted) { Protect-DiagnosticText ($stdout.GetAwaiter().GetResult()) } else { '' }
        $errorText = if ($stderr.IsCompleted) { Protect-DiagnosticText ($stderr.GetAwaiter().GetResult()) } else { '' }
        $code = if ($process.HasExited) { $process.ExitCode } else { $null }
        return [pscustomobject]@{ Success = (-not $timedOut -and $code -eq 0); Text = $text; Error = $errorText; TimedOut = $timedOut; ExitCode = $code }
    } catch {
        return [pscustomobject]@{ Success = $false; Text = ''; Error = (Protect-DiagnosticText $_.Exception.Message); TimedOut = $false; ExitCode = $null }
    } finally {
        if ($null -ne $process) { $process.Dispose() }
    }
}

$logWriter = [System.IO.StreamWriter]::new((Join-Path $OutputDirectory 'logcat_sanitized.txt'), $false, $utf8)
$eventWriter = [System.IO.StreamWriter]::new((Join-Path $OutputDirectory 'events.jsonl'), $false, $utf8)
$sampleWriter = [System.IO.StreamWriter]::new((Join-Path $OutputDirectory 'samples.jsonl'), $false, $utf8)
$logWriter.AutoFlush = $true
$eventWriter.AutoFlush = $true
$sampleWriter.AutoFlush = $true
$knownProcessIds = [System.Collections.Generic.HashSet[string]]::new()
$pendingLines = @{}
$samples = [System.Collections.Generic.List[object]]::new()
$observedFatalProcessIds = [System.Collections.Generic.HashSet[string]]::new()
$runClock = [System.Diagnostics.Stopwatch]::StartNew()
$startedUtc = [DateTime]::UtcNow
$runStatus = 'running'
$currentPidSet = ''
$lastProcessCpu = $null
$script:lastHealth = $null
$script:lastFirstFrameUtc = $null
$script:lastRequestSerial = $null
$script:lastStreamIdentity = $null
$script:lastQaPhase = $null
$script:lastQaPhaseUtc = $null
$script:bufferStartCount = 0
$script:releaseFailureCount = 0
$script:logLineCount = 0
$script:logGapCount = 0
$script:logStartVerified = $false
$pidChangeCount = 0
$absentSampleCount = 0
$disconnectedSampleCount = 0
$logProcess = $null
$logRead = $null
$logErrorRead = $null
$nextLogRestartSeconds = 0.0
$nextPidPollSeconds = 0.0
$nextSampleSeconds = 0.0

function Write-ObservationEvent([string]$Kind, [hashtable]$Details = @{}) {
    $entry = @{ utc = [DateTime]::UtcNow.ToString('o'); elapsedSeconds = [math]::Round($runClock.Elapsed.TotalSeconds, 2); kind = $Kind }
    foreach ($key in $Details.Keys) { $entry[$key] = $Details[$key] }
    $eventWriter.WriteLine((Protect-DiagnosticText ($entry | ConvertTo-Json -Compress -Depth 6)))
}

function Save-RecognizedLogLine([string]$Line, [string]$ProcessId) {
    $safe = Protect-DiagnosticText $Line
    $logWriter.WriteLine($safe)
    $script:logLineCount++
    if ($safe -match 'FATAL EXCEPTION|Fatal signal|JNI DETECTED ERROR') {
        [void]$observedFatalProcessIds.Add($ProcessId)
        Write-ObservationEvent 'fatal_record_observed' @{ processId = $ProcessId; logTimeVerified = $script:logStartVerified }
    }
    if ($safe -match 'open request serial=(\d+)') { $script:lastRequestSerial = [long]$Matches[1] }
    if ($safe -match 'streamIdentity[=:]\s*([a-f0-9]{24})') { $script:lastStreamIdentity = $Matches[1] }
    if ($safe -match 'NEXO_QA\s+phase=([^\s]+)') {
        $script:lastQaPhase = $Matches[1]
        $script:lastQaPhaseUtc = [DateTime]::UtcNow.ToString('o')
    }
    if ($safe -match 'first frame elapsed=') { $script:lastFirstFrameUtc = [DateTime]::UtcNow.ToString('o') }
    if ($safe -match '\bbuffer start\b|\brebuffer started\b') { $script:bufferStartCount++ }
    if ($safe -match 'native release failed|Media3 release failed|releaseBlockedReason=native_release') { $script:releaseFailureCount++ }
    if ($safe -match '\bhealth positionMs=') {
        $fields = @{}
        foreach ($pair in [regex]::Matches($safe, '(\w+)=([^\s]+)')) {
            $fields[$pair.Groups[1].Value] = $pair.Groups[2].Value
        }
        $script:lastHealth = @{ observedUtc = [DateTime]::UtcNow.ToString('o'); processId = $ProcessId; fields = $fields }
    }
}

function Register-ProcessId([string]$ProcessId) {
    if (-not $knownProcessIds.Add($ProcessId)) { return }
    if ($pendingLines.ContainsKey($ProcessId)) {
        foreach ($pending in $pendingLines[$ProcessId]) { Save-RecognizedLogLine $pending $ProcessId }
        $pendingLines.Remove($ProcessId)
    }
}

function Receive-SanitizedLogLine([string]$Line) {
    # Redact before buffering, matching, output or persistence.
    $safe = Protect-DiagnosticText $Line
    # Opt-in Info collection is solely for the harness phase markers. Other
    # Flutter Info messages are discarded before buffering or persistence.
    if ($safe -match '\sI\s+flutter\s*:' -and $safe -notmatch 'NEXO_QA\s+phase=') { return }
    if ($safe -notmatch '^\d\d-\d\d\s+\d\d:\d\d:\d\d\.\d+\s+(\d+)\s+\d+\s+[VDIWEF]\s+') { return }
    $processId = $Matches[1]
    if ($safe -match ('\bProcess:\s*' + [regex]::Escape($Package) + '(?:[:,\s]|$)')) { Register-ProcessId $processId }
    if ($knownProcessIds.Contains($processId)) {
        Save-RecognizedLogLine $safe $processId
    } else {
        # Correlate new DEV PIDs at the next five-second poll, including the
        # AndroidRuntime header preceding its Process: line. Keep memory bounded.
        if (-not $pendingLines.ContainsKey($processId)) {
            if ($pendingLines.Count -ge 8) { $pendingLines.Remove(@($pendingLines.Keys)[0]) }
            $pendingLines[$processId] = [System.Collections.Generic.Queue[string]]::new()
        }
        $queue = $pendingLines[$processId]
        if ($queue.Count -ge 1024) { [void]$queue.Dequeue() }
        $queue.Enqueue($safe)
    }
}

function Read-Number([string]$Text, [string]$Pattern) {
    $match = [regex]::Match($Text, $Pattern, [System.Text.RegularExpressions.RegexOptions]::Multiline)
    if ($match.Success) { return [long]$match.Groups[1].Value }
    return $null
}

function Collect-ResourceSample {
    $sampleUtc = [DateTime]::UtcNow
    $state = Invoke-AdbRead @('get-state') 3000
    $record = [ordered]@{
        utc = $sampleUtc.ToString('o'); elapsedSeconds = [math]::Round($runClock.Elapsed.TotalSeconds, 2)
        deviceState = $state.Text.Trim(); deviceConnected = $state.Success -and $state.Text.Trim() -eq 'device'
        processIds = $currentPidSet; processPresent = -not [string]::IsNullOrWhiteSpace($currentPidSet)
        pssKb = $null; rssKb = $null; cpuPercentOfOneCore = $null; cpuMethod = 'unavailable'
        cpuCoreCount = $null; threads = $null; processStartTicks = $null; errors = @()
        requestSerialObserved = $script:lastRequestSerial; streamIdentityObserved = $script:lastStreamIdentity
        qaPhaseObserved = $script:lastQaPhase; lastQaPhaseUtc = $script:lastQaPhaseUtc
        lastFirstFrameUtc = $script:lastFirstFrameUtc; bufferingStartsObserved = $script:bufferStartCount
        releaseFailuresObserved = $script:releaseFailureCount; health = $script:lastHealth; healthAgeSeconds = $null
    }
    if ($null -ne $script:lastHealth) {
        $record.healthAgeSeconds = [math]::Round(($sampleUtc - [DateTime]::Parse($script:lastHealth.observedUtc).ToUniversalTime()).TotalSeconds, 2)
    }
    if (-not $record.deviceConnected) { $record.errors += 'device_unavailable'; return [pscustomobject]$record }
    if (-not $record.processPresent) { $record.errors += 'process_absent'; return [pscustomobject]$record }
    $processId = ($currentPidSet -split '\s+')[0]
    $memory = Invoke-AdbRead @('shell', 'dumpsys', 'meminfo', '-s', $processId) 8000
    if ($memory.Success) {
        $record.pssKb = Read-Number $memory.Text 'TOTAL PSS:\s*(\d+)'
        if ($null -eq $record.pssKb) { $record.pssKb = Read-Number $memory.Text '^\s*TOTAL\s+(\d+)\s' }
        $record.rssKb = Read-Number $memory.Text 'TOTAL RSS:\s*(\d+)'
    } else { $record.errors += 'meminfo_unavailable' }
    $status = Invoke-AdbRead @('shell', 'cat', "/proc/$processId/status") 3000
    if ($status.Success) {
        if ($null -eq $record.rssKb) { $record.rssKb = Read-Number $status.Text '^VmRSS:\s*(\d+)\s+kB' }
        $record.threads = Read-Number $status.Text '^Threads:\s*(\d+)'
    }
    $processStat = Invoke-AdbRead @('shell', 'cat', "/proc/$processId/stat") 3000
    $cpuStat = Invoke-AdbRead @('shell', 'cat', '/proc/stat') 3000
    if ($processStat.Success -and $cpuStat.Success) {
        $closeParen = $processStat.Text.LastIndexOf(')')
        $cpuMatch = [regex]::Match($cpuStat.Text, '(?m)^cpu\s+(.+)$')
        if ($closeParen -gt 0 -and $cpuMatch.Success) {
            $processFields = $processStat.Text.Substring($closeParen + 1).Trim() -split '\s+'
            $cpuFields = $cpuMatch.Groups[1].Value.Trim() -split '\s+'
            if ($processFields.Count -ge 22 -and $cpuFields.Count -ge 4) {
                $processTicks = [double]$processFields[11] + [double]$processFields[12]
                $totalTicks = 0.0
                foreach ($number in @($cpuFields | Select-Object -First 8)) { $totalTicks += [double]$number }
                $cores = [regex]::Matches($cpuStat.Text, '(?m)^cpu\d+\s').Count
                $startTicks = $processFields[19]
                $record.processStartTicks = $startTicks
                $record.cpuCoreCount = $cores
                if ($null -ne $script:lastProcessCpu -and $script:lastProcessCpu.processId -eq $processId -and
                    $script:lastProcessCpu.startTicks -eq $startTicks -and $totalTicks -gt $script:lastProcessCpu.totalTicks -and
                    $processTicks -ge $script:lastProcessCpu.processTicks -and $cores -gt 0) {
                    $record.cpuPercentOfOneCore = [math]::Round(100.0 * $cores * ($processTicks - $script:lastProcessCpu.processTicks) / ($totalTicks - $script:lastProcessCpu.totalTicks), 2)
                    $record.cpuMethod = 'proc_tick_delta_between_samples'
                } else { $record.cpuMethod = 'proc_first_sample_or_process_changed' }
                $script:lastProcessCpu = @{ processId = $processId; startTicks = $startTicks; processTicks = $processTicks; totalTicks = $totalTicks }
            }
        }
    }
    if ($record.cpuMethod -eq 'unavailable') {
        $record.errors += 'cpu_proc_counters_unavailable'
        $top = Invoke-AdbRead @('shell', 'top', '-b', '-n', '1', '-p', $processId) 5000
        if ($top.Success) {
            $topLines = @($top.Text -split "`r?`n")
            $header = $topLines | Where-Object { $_ -match '\bPID\b' -and $_ -match '%CPU|CPU%' } | Select-Object -First 1
            $row = $topLines | Where-Object { $_ -match ('^\s*' + [regex]::Escape($processId) + '\s') } | Select-Object -First 1
            if ($header -and $row) {
                $columns = $header.Trim() -split '\s+'
                $values = $row.Trim() -split '\s+'
                $cpuColumn = -1
                for ($columnIndex = 0; $columnIndex -lt $columns.Count; $columnIndex++) {
                    if ($columns[$columnIndex] -in @('%CPU', 'CPU%')) { $cpuColumn = $columnIndex; break }
                }
                if ($cpuColumn -ge 0 -and $cpuColumn -lt $values.Count) {
                    $cpuValue = 0.0
                    if ([double]::TryParse($values[$cpuColumn].TrimEnd('%'), [System.Globalization.NumberStyles]::Float,
                        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$cpuValue)) {
                        $record.cpuPercentOfOneCore = $cpuValue
                        $record.cpuMethod = 'top_single_snapshot_as_reported'
                    }
                }
            }
        }
    }
    if ($null -eq $record.rssKb) { $record.errors += 'rss_unavailable' }
    if ($null -eq $record.pssKb) { $record.errors += 'pss_unavailable' }
    return [pscustomobject]$record
}

try {
    $device = [ordered]@{ serial = $Serial; package = $Package }
    foreach ($property in @('ro.product.manufacturer', 'ro.product.model', 'ro.build.version.release', 'ro.build.version.sdk', 'ro.product.cpu.abi')) {
        $value = Invoke-AdbRead @('shell', 'getprop', $property) 3000
        $device[$property] = if ($value.Success) { $value.Text.Trim() } else { $null }
    }
    $installedPackage = Invoke-AdbRead @('shell', 'dumpsys', 'package', $Package) 5000
    $device.versionName = if ($installedPackage.Text -match 'versionName=([^\s]+)') { $Matches[1] } else { $null }
    $device.versionCode = if ($installedPackage.Text -match 'versionCode=(\d+)') { [long]$Matches[1] } else { $null }
    $manifest = [ordered]@{
        startedUtc = $startedUtc.ToString('o'); durationMinutesRequested = $Minutes; sampleIntervalSeconds = $SampleIntervalSeconds
        device = $device; stopFile = $StopFile; mode = 'read_only_observation'; sourceCredentialsStored = $false
        intentionalStartupRestartExpected = [bool]$StartupRestartExpected
        captureQaPhase = [bool]$CaptureQaPhase
        observerScriptSha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
        limitations = @('PID stability is not proof of healthy playback.', 'Health is parsed from observed engine logs, not a direct video/sound measurement.',
            'Missing proc counters are null, never zero.', 'Only recognized DEV PIDs are persisted; bounded pre-correlation buffers may lose early lines.',
            'No GPU captures, screen recording, user input, log clearing, app installation or network modifications are performed.')
    }
    [System.IO.File]::WriteAllText((Join-Path $OutputDirectory 'manifest.json'), ($manifest | ConvertTo-Json -Depth 8), $utf8)
    Write-ObservationEvent 'observation_started'
    Write-Output "Read-only observation: $OutputDirectory"
    while ($runClock.Elapsed.TotalSeconds -lt ($Minutes * 60.0)) {
        if (Test-Path -LiteralPath $StopFile) { $runStatus = 'stop_requested'; break }
        $elapsed = $runClock.Elapsed.TotalSeconds
        if ($elapsed -ge $nextPidPollSeconds) {
            $pidRead = Invoke-AdbRead @('shell', 'pidof', $Package) 3000
            $newPidSet = if ($pidRead.Success -and $pidRead.Text.Trim() -match '^\d+(?:\s+\d+)*$') {
                (@($pidRead.Text.Trim() -split '\s+' | Sort-Object) -join ' ')
            } else { '' }
            if ($newPidSet -ne $currentPidSet) {
                if ($currentPidSet) { $pidChangeCount++ }
                Write-ObservationEvent 'process_set_changed' @{ previous = $currentPidSet; current = $newPidSet; pidReadSucceeded = $pidRead.Success
                    expectedStartupTransition = ([bool]$StartupRestartExpected -and $runClock.Elapsed.TotalSeconds -lt 180.0) }
                $currentPidSet = $newPidSet
                $script:lastProcessCpu = $null
                $script:lastHealth = $null
                $script:lastFirstFrameUtc = $null
                $script:lastRequestSerial = $null
                $script:lastStreamIdentity = $null
                $script:lastQaPhase = $null
                $script:lastQaPhaseUtc = $null
            }
            foreach ($processId in @($newPidSet -split '\s+' | Where-Object { $_ })) { Register-ProcessId $processId }
            $nextPidPollSeconds = $runClock.Elapsed.TotalSeconds + 5.0
        }
        if ($null -eq $logProcess -and $elapsed -ge $nextLogRestartSeconds) {
            $deviceTime = Invoke-AdbRead @('shell', 'date', '+%m-%d_%H:%M:%S') 3000
            $startAt = '1'
            $script:logStartVerified = $deviceTime.Success -and $deviceTime.Text.Trim() -match '^\d\d-\d\d_\d\d:\d\d:\d\d$'
            if ($script:logStartVerified) { $startAt = ($deviceTime.Text.Trim() -replace '_', ' ') + '.000' }
            try {
                $flutterPriority = if ($CaptureQaPhase) { 'flutter:I' } else { 'flutter:W' }
                $logProcess = New-AdbProcess @('-s', $Serial, 'logcat', '-v', 'threadtime', '-T', $startAt,
                    'NEXOVIDEO:V', 'NexoExoEngine:V', 'NexoStreamSocket:V', 'AndroidRuntime:E', 'libc:F', $flutterPriority, '*:S')
                $logRead = $logProcess.StandardOutput.ReadLineAsync()
                $logErrorRead = $logProcess.StandardError.ReadToEndAsync()
                Write-ObservationEvent 'logcat_started' @{ deviceStartTimeVerified = $script:logStartVerified }
            } catch {
                Write-ObservationEvent 'logcat_start_failed' @{ reason = (Protect-DiagnosticText $_.Exception.Message) }
                $logProcess = $null
                $nextLogRestartSeconds = $runClock.Elapsed.TotalSeconds + 5.0
            }
        }
        $linesRead = 0
        while ($null -ne $logRead -and $logRead.IsCompleted -and $linesRead -lt 500) {
            $line = $logRead.GetAwaiter().GetResult()
            if ($null -eq $line) { $logRead = $null; break }
            Receive-SanitizedLogLine $line
            $linesRead++
            $logRead = $logProcess.StandardOutput.ReadLineAsync()
        }
        if ($null -ne $logProcess -and $logProcess.HasExited -and $null -eq $logRead) {
            $detail = if ($null -ne $logErrorRead -and $logErrorRead.IsCompleted) { Protect-DiagnosticText ($logErrorRead.GetAwaiter().GetResult()) } else { '' }
            Write-ObservationEvent 'logcat_gap' @{ exitCode = $logProcess.ExitCode; reason = $detail }
            $script:logGapCount++
            $logProcess.Dispose()
            $logProcess = $null
            $nextLogRestartSeconds = $runClock.Elapsed.TotalSeconds + 5.0
        }
        if ($elapsed -ge $nextSampleSeconds) {
            $sample = Collect-ResourceSample
            if (-not $sample.deviceConnected) { $disconnectedSampleCount++ }
            if ($sample.deviceConnected -and -not $sample.processPresent) { $absentSampleCount++ }
            $samples.Add($sample)
            $sampleWriter.WriteLine((Protect-DiagnosticText ($sample | ConvertTo-Json -Depth 8 -Compress)))
            Write-Output ('elapsed={0}s pid={1} pssKb={2} rssKb={3} cpuOneCorePercent={4} connected={5}' -f
                $sample.elapsedSeconds, $sample.processIds, $sample.pssKb, $sample.rssKb, $sample.cpuPercentOfOneCore, $sample.deviceConnected)
            $nextSampleSeconds += $SampleIntervalSeconds
            if ($nextSampleSeconds -lt $runClock.Elapsed.TotalSeconds) { $nextSampleSeconds = $runClock.Elapsed.TotalSeconds + $SampleIntervalSeconds }
        }
        Start-Sleep -Milliseconds 100
    }
    if ($runStatus -eq 'running') { $runStatus = 'duration_completed' }
} catch {
    $runStatus = 'observer_failed'
    Write-ObservationEvent 'observer_error' @{ reason = (Protect-DiagnosticText $_.Exception.Message) }
    throw ('Observer failed: ' + (Protect-DiagnosticText $_.Exception.Message))
} finally {
    if ($null -ne $logProcess) {
        try { if (-not $logProcess.HasExited) { $logProcess.Kill(); [void]$logProcess.WaitForExit(2000) } } catch { }
        # Drain already delivered lines before disposing the host-side reader.
        $remaining = 0
        while ($null -ne $logRead -and $logRead.IsCompleted -and $remaining -lt 2000) {
            try { $line = $logRead.GetAwaiter().GetResult() } catch { break }
            if ($null -eq $line) { break }
            Receive-SanitizedLogLine $line
            $remaining++
            $logRead = $logProcess.StandardOutput.ReadLineAsync()
        }
        $logProcess.Dispose()
    }
    $pssValues = @($samples | Where-Object { $null -ne $_.pssKb } | ForEach-Object { $_.pssKb })
    $rssValues = @($samples | Where-Object { $null -ne $_.rssKb } | ForEach-Object { $_.rssKb })
    $cpuValues = @($samples | Where-Object { $null -ne $_.cpuPercentOfOneCore } | ForEach-Object { $_.cpuPercentOfOneCore })
    $resourceSummary = @{}
    foreach ($entry in @(@{ name = 'pssKb'; values = $pssValues }, @{ name = 'rssKb'; values = $rssValues },
        @{ name = 'cpuPercentOfOneCore'; values = $cpuValues })) {
        $measured = $entry.values | Measure-Object -Minimum -Maximum -Average
        $resourceSummary[$entry.name] = @{ count = $entry.values.Count; minimum = $measured.Minimum; maximum = $measured.Maximum
            average = $measured.Average; first = ($entry.values | Select-Object -First 1); last = ($entry.values | Select-Object -Last 1) }
    }
    $summary = [ordered]@{
        startedUtc = $startedUtc.ToString('o'); finishedUtc = [DateTime]::UtcNow.ToString('o'); status = $runStatus
        actualDurationSeconds = [math]::Round($runClock.Elapsed.TotalSeconds, 2); samples = $samples.Count
        intentionalStartupRestartExpected = [bool]$StartupRestartExpected
        pidChangesObserved = $pidChangeCount; absentProcessSamples = $absentSampleCount; disconnectedSamples = $disconnectedSampleCount
        fatalRecordProcessIds = @($observedFatalProcessIds); sanitizedLogLines = $script:logLineCount; logcatGaps = $script:logGapCount
        bufferingStartsObserved = $script:bufferStartCount; releaseFailuresObserved = $script:releaseFailureCount
        resources = $resourceSummary
        playbackPassed = $null; requiresReview = $true
        notes = @('duration_completed means the observer finished its requested time, not that playback passed.',
            'Do not infer zero CPU/RAM from null samples or healthy video/audio from a stable PID.',
            'Correlate samples/logs with integration actions and physical observation.')
    }
    $summaryJson = Protect-DiagnosticText ($summary | ConvertTo-Json -Depth 8)
    [System.IO.File]::WriteAllText((Join-Path $OutputDirectory 'metrics.json'), $summaryJson, $utf8)
    $logWriter.Dispose()
    $eventWriter.Dispose()
    $sampleWriter.Dispose()
}
