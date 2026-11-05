param(
    [Parameter(Mandatory=$true)][string]$Serial,
    [string]$Label = 'live',
    [int]$Changes = 20,
    [int]$DelaySeconds = 5,
    [int]$KeyCode = 19
)
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$package = 'com.nexo.player.dev'
$root = Join-Path $PSScriptRoot '..\.logs'
$folder = Join-Path $root (('qa_{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), ($Label -replace '[^a-zA-Z0-9_-]', '_')))
New-Item -ItemType Directory -Path $folder -Force | Out-Null
$initialPid = ( & $adb -s $Serial shell pidof $package ).Trim()
if (-not $initialPid) { throw 'Open NEXO DEV playback before starting this test.' }
$start = Get-Date
$deviceStart = ((& $adb -s $Serial shell date '+%m-%d_%H:%M:%S').Trim() -replace '_', ' ') + '.000'
$samples = @()
$seenLogs = [Collections.Generic.HashSet[string]]::new()
function Save-LogSlice {
    & $adb -s $Serial logcat -d --pid=$initialPid -v threadtime 'NEXOVIDEO:I' 'NexoExoEngine:I' 'NexoStreamSocket:I' 'AndroidRuntime:E' 'flutter:E' '*:S' |
        ForEach-Object {
            $line = $_ -replace 'https?://\S+', '[url]'
            if ($line.Length -lt 18 -or [string]::CompareOrdinal($line.Substring(0,18), $deviceStart) -lt 0) { return }
            if ($seenLogs.Add($line)) { $line }
        } | Out-File (Join-Path $folder 'logcat_sanitized.txt') -Encoding utf8 -Append
}
for ($i=0; $i -le $Changes; $i++) {
    if ($i -gt 0) {
        & $adb -s $Serial shell input keyevent $KeyCode | Out-Null
        Start-Sleep -Seconds $DelaySeconds
    }
    $currentPid = ( & $adb -s $Serial shell pidof $package ).Trim()
    if ($currentPid -ne $initialPid) { throw "Process changed at step $i ($initialPid -> $currentPid)" }
    Save-LogSlice
    if (($i % 5) -eq 0 -or $i -eq $Changes) {
        $memory = & $adb -s $Serial shell dumpsys meminfo $package
        $memory | Out-File (Join-Path $folder "memory_$i.txt") -Encoding utf8
        $total = [regex]::Match(($memory -join "`n"), 'TOTAL PSS:\s+(\d+)')
        $samples += [pscustomobject]@{Step=$i;Pid=$currentPid;PssKB=$total.Groups[1].Value;Time=(Get-Date).ToString('o')}
        Write-Output ("step={0} pid={1} pssKB={2}" -f $i,$currentPid,$total.Groups[1].Value)
    }
}
# Snapshot after each change so a small TV logcat ring cannot erase the run.
Save-LogSlice
$samples | ConvertTo-Json | Out-File (Join-Path $folder 'memory_samples.json') -Encoding utf8
$observedLog = Get-Content (Join-Path $folder 'logcat_sanitized.txt')
$opens = @($observedLog | Where-Object { $_ -match 'open request serial=\d+ live=true' }).Count
$frames = @($observedLog | Where-Object { $_ -match 'first frame elapsed=.*live=true' }).Count
[pscustomobject]@{ RequestedChanges=$Changes; ObservedOpenRequests=$opens; ObservedFirstFrames=$frames } |
    ConvertTo-Json | Out-File (Join-Path $folder 'observed_actions.json') -Encoding utf8
if ($Changes -gt 0 -and $opens -eq 0) {
    throw "No channel actually opened. The key/focus was ineffective; unchanged PID is not a passed zap test. Evidence: $folder"
}
Write-Output "Evidence: $folder ; elapsed=$([int]((Get-Date)-$start).TotalSeconds)s"
