param(
    [Parameter(Mandatory = $true)][string]$LogPath,
    [Parameter(Mandatory = $true)][string]$OutputJsonPath,
    [Parameter(Mandatory = $true)][int]$AppProcessId,
    [int]$FromSerial = 3,
    [int]$ToSerial = 52,
    [string[]]$ReportedChannelNames = @()
)

# Local analysis only. Input must be a previously sanitized logcat capture.
$ErrorActionPreference = 'Stop'
$lines = @(Get-Content -LiteralPath $LogPath)
$pidPattern = '^\d\d-\d\d\s+\d\d:\d\d:\d\d\.\d+\s+' + $AppProcessId + '\s+'
$records = [Collections.Generic.List[object]]::new()
for ($index = 0; $index -lt $lines.Count; $index++) {
    if ($lines[$index] -notmatch $pidPattern) { continue }
    $records.Add([pscustomobject]@{ Line = $index + 1; Text = $lines[$index] })
}
$starts = @($records | Where-Object { $_.Text -match 'open request serial=(\d+) live=(true|false)' } |
    ForEach-Object {
        [void]($_.Text -match 'open request serial=(\d+) live=(true|false)')
        [pscustomobject]@{ Serial = [long]$Matches[1]; Live = ($Matches[2] -eq 'true'); Line = $_.Line; Text = $_.Text }
    })
$transitions = [Collections.Generic.List[object]]::new()
$allRequestLatencies = [Collections.Generic.List[long]]::new()
$allReleaseLatencies = [Collections.Generic.List[long]]::new()

function Get-TimePrefix([string]$Text) {
    if ($Text -match '^(\d\d-\d\d\s+\d\d:\d\d:\d\d\.\d+)') { return $Matches[1] }
    return $null
}

function Get-Distribution($Values) {
    $ordered = @($Values | Sort-Object)
    if ($ordered.Count -eq 0) { return @{ count = 0; minimum = $null; median = $null; p95 = $null; maximum = $null } }
    $middle = [int][math]::Floor($ordered.Count / 2.0)
    $median = if ($ordered.Count % 2 -eq 0) { ($ordered[$middle - 1] + $ordered[$middle]) / 2.0 } else { $ordered[$middle] }
    return @{ count = $ordered.Count; minimum = $ordered[0]; median = $median
        p95 = $ordered[[int][math]::Ceiling(0.95 * $ordered.Count) - 1]; maximum = $ordered[-1] }
}

for ($startIndex = 0; $startIndex -lt $starts.Count; $startIndex++) {
    $start = $starts[$startIndex]
    if (-not $start.Live -or $start.Serial -lt $FromSerial -or $start.Serial -gt $ToSerial) { continue }
    $endLine = if ($startIndex + 1 -lt $starts.Count) { $starts[$startIndex + 1].Line } else { $lines.Count + 1 }
    $window = @($records | Where-Object { $_.Line -ge $start.Line -and $_.Line -lt $endLine })
    $gate = $window | Where-Object { $_.Text -match ('open release gate passed serial=' + $start.Serial + '\s') } | Select-Object -First 1
    $candidate = $window | Where-Object { $_.Text -match 'open candidate=\d+ live=true' } | Select-Object -First 1
    $frames = @($window | Where-Object { $_.Text -match 'first frame elapsed=\d+ms requestElapsed=\d+ms.*live=true' })
    $firstFrame = $frames | Select-Object -First 1
    $frameLatency = $null
    $hardware = $null
    if ($null -ne $firstFrame) {
        [void]($firstFrame.Text -match 'requestElapsed=(\d+)ms')
        $frameLatency = [long]$Matches[1]
        $allRequestLatencies.Add($frameLatency)
        $hardware = $firstFrame.Text -match '\bdecoder=mediacodec\b'
    }
    $gatePending = $null
    $gateWait = $null
    if ($null -ne $gate -and $gate.Text -match 'pending=(\d+) wait=(\d+)ms') {
        $gatePending = [int]$Matches[1]
        $gateWait = [long]$Matches[2]
    }
    $releases = [Collections.Generic.List[object]]::new()
    $scheduled = @($window | Where-Object {
        $_.Text -match 'session native release scheduled id=(\d+)' -and
        ($null -eq $candidate -or $_.Line -lt $candidate.Line)
    })
    foreach ($release in $scheduled) {
        [void]($release.Text -match 'scheduled id=(\d+)')
        $releaseId = [long]$Matches[1]
        $completion = $window | Where-Object { $_.Text -match ('session release completed id=' + $releaseId + '\s') } | Select-Object -First 1
        $releaseSuccess = $null
        $releaseMs = $null
        if ($null -ne $completion -and $completion.Text -match 'success=(true|false) elapsed=(\d+)ms') {
            $releaseSuccess = $Matches[1] -eq 'true'
            $releaseMs = [long]$Matches[2]
            $allReleaseLatencies.Add($releaseMs)
        }
        $releases.Add([pscustomobject]@{
            id = $releaseId; scheduledLine = $release.Line; completionLine = $(if ($completion) { $completion.Line } else { $null })
            successExplicit = $releaseSuccess; elapsedMs = $releaseMs
            completedBeforeGate = ($releaseSuccess -eq $true -and $null -ne $gate -and $completion.Line -lt $gate.Line)
        })
    }
    $shutdowns = @($window | Where-Object {
        $_.Text -match 'shutdown signalled=\d+ tracked=\d+ exact=true' -and
        ($null -eq $candidate -or $_.Line -lt $candidate.Line)
    } | ForEach-Object {
        [void]($_.Text -match 'shutdown signalled=(\d+) tracked=(\d+) exact=true')
        [pscustomobject]@{ line = $_.Line; signalled = [int]$Matches[1]; tracked = [int]$Matches[2] }
    })
    $socketSamples = @($window | Where-Object { $_.Text -match 'native socket session=(\d+) fd=\d+ tracked=(\d+)' } | ForEach-Object {
        [void]($_.Text -match 'native socket session=(\d+) fd=\d+ tracked=(\d+)')
        [pscustomobject]@{ line = $_.Line; session = [long]$Matches[1]; tracked = [int]$Matches[2] }
    })
    $peakTracked = if ($socketSamples.Count) { ($socketSamples | Measure-Object -Property tracked -Maximum).Maximum } else { $null }
    $shutdownConfirmed = @($shutdowns | Where-Object { $_.signalled -gt 0 }).Count -gt 0
    $allReleasesBeforeGate = $releases.Count -gt 0 -and @($releases | Where-Object { -not $_.completedBeforeGate }).Count -eq 0
    $shutdownBeforeRelease = $releases.Count -gt 0
    foreach ($priorRelease in $releases) {
        if (@($shutdowns | Where-Object { $_.signalled -gt 0 -and $_.line -lt $priorRelease.scheduledLine }).Count -eq 0 -or
            $null -eq $priorRelease.completionLine -or $priorRelease.completionLine -le $priorRelease.scheduledLine) {
            $shutdownBeforeRelease = $false
        }
    }
    $beforeOpen = $null -ne $gate -and $null -ne $candidate -and $gate.Line -lt $candidate.Line
    $flags = @($window | Where-Object { $_.Text -match 'native release failed|Media3 release failed|recover reason=|hard-reopen|recovery limit reached|FATAL EXCEPTION|Fatal signal' } |
        ForEach-Object { [pscustomobject]@{ line = $_.Line; time = (Get-TimePrefix $_.Text) } })
    $transitions.Add([pscustomobject]@{
        serial = $start.Serial; requestLocalTime = (Get-TimePrefix $start.Text); requestLine = $start.Line; endExclusiveLine = $endLine
        firstFrameLocalTime = $(if ($firstFrame) { Get-TimePrefix $firstFrame.Text } else { $null })
        firstFrameLine = $(if ($firstFrame) { $firstFrame.Line } else { $null }); firstFrameCount = $frames.Count
        requestToFirstFrameMs = $frameLatency; firstFrameHardware = $hardware
        gateLine = $(if ($gate) { $gate.Line } else { $null }); gatePending = $gatePending; gateWaitMs = $gateWait
        candidateOpenLine = $(if ($candidate) { $candidate.Line } else { $null })
        releases = @($releases); socketShutdowns = $shutdowns; socketObservations = $socketSamples; peakExactTrackedSockets = $peakTracked
        previousSocketShutdownConfirmed = $shutdownConfirmed; allPriorReleasesCompletedBeforeGate = $allReleasesBeforeGate
        shutdownBeforeNativeRelease = $shutdownBeforeRelease
        candidateOpenedAfterGate = $beforeOpen; releaseSocketGateSequenceConfirmed = ($shutdownConfirmed -and $shutdownBeforeRelease -and $allReleasesBeforeGate -and $beforeOpen -and $gatePending -eq 0)
        issueLines = $flags
    })
}
$expectedSerials = @($FromSerial..$ToSerial)
$observedSerials = @($transitions | ForEach-Object { $_.serial })
$missingSerials = @($expectedSerials | Where-Object { $_ -notin $observedSerials })
$summary = [ordered]@{
    analyzedUtc = [DateTime]::UtcNow.ToString('o'); inputLog = [IO.Path]::GetFullPath($LogPath); appProcessId = $AppProcessId
    fromSerial = $FromSerial; toSerial = $ToSerial; expectedRequestCount = $expectedSerials.Count; observedRequestCount = $transitions.Count
    missingSerials = $missingSerials; completeRequestedRange = ($missingSerials.Count -eq 0)
    requestsWithFirstFrame = @($transitions | Where-Object { $null -ne $_.requestToFirstFrameMs }).Count
    requestsWithHardwareFirstFrame = @($transitions | Where-Object { $_.firstFrameHardware -eq $true }).Count
    confirmedReleaseSocketGateSequences = @($transitions | Where-Object releaseSocketGateSequenceConfirmed).Count
    requestsWithIssueLines = @($transitions | Where-Object { $_.issueLines.Count -gt 0 }).Count
    requestToFirstFrameMs = (Get-Distribution $allRequestLatencies); nativeReleaseMs = (Get-Distribution $allReleaseLatencies)
    percentileMethod = 'nearest_rank'; streamIdentityAvailableInNativeLog = $false
    operatorReportedChannelNames = $ReportedChannelNames
    limitations = @('Native request-to-first-frame excludes remote key propagation.', 'Exact tracked playback sockets are not all process sockets or XUI administrative session counts.',
        'No channel identity hash is printed in these native log lines; missing identity remains unavailable.', 'Serial windows count requests, not distinct channels. Reported channel names are operator information, not identities parsed from these log lines.')
    transitions = @($transitions)
}
$destination = [IO.Path]::GetFullPath($OutputJsonPath)
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination))
[IO.File]::WriteAllText($destination, ($summary | ConvertTo-Json -Depth 12), [Text.UTF8Encoding]::new($false))
[pscustomobject]$summary | Select-Object analyzedUtc, appProcessId, observedRequestCount, expectedRequestCount, completeRequestedRange,
    requestsWithFirstFrame, requestsWithHardwareFirstFrame, confirmedReleaseSocketGateSequences, requestsWithIssueLines,
    requestToFirstFrameMs, nativeReleaseMs | ConvertTo-Json -Depth 5
