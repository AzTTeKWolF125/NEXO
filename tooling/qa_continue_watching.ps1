param(
    [Parameter(Mandatory)][string]$Serial,
    [Parameter(Mandatory)][string]$Label,
    [int]$CardX = 543,
    [int]$CardY = 999,
    [int]$BackX = 140,
    [int]$BackY = 92,
    [ValidateRange(1, 30)][int]$Cycles = 10
)
# Start on the DEV dashboard with its Continue Watching card visible. These
# coordinates are screen-specific. This test never clears application data.
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe'
$package = 'com.nexo.player.dev'
$out = Join-Path $PSScriptRoot ('../.logs/reentry_' + ($Label -replace '[^a-zA-Z0-9_-]', '_'))
New-Item -ItemType Directory -Force $out | Out-Null
$appPid = (& $adb -s $Serial shell pidof $package).Trim()
if (!$appPid) { throw 'Open the DEV dashboard before running this test.' }
$seen = [Collections.Generic.HashSet[string]]::new()
$rows = [Collections.Generic.List[object]]::new()
function Read-NewLog {
    & $adb -s $Serial logcat -d --pid=$appPid -v threadtime 'NEXOVIDEO:I' 'AndroidRuntime:E' '*:S' |
        ForEach-Object {
            $line = $_ -replace 'https?://\S+', '[URL]'
            if ($seen.Add($line)) { $line }
        }
}
Read-NewLog | Out-File (Join-Path $out 'before.txt')
for ($cycle = 1; $cycle -le $Cycles; $cycle++) {
    & $adb -s $Serial shell input tap $CardX $CardY
    Start-Sleep -Seconds 7
    if ((& $adb -s $Serial shell pidof $package).Trim() -ne $appPid) {
        throw "DEV process changed on cycle $cycle."
    }
    $log = @(Read-NewLog)
    $log | Out-File (Join-Path $out "cycle_$cycle.txt")
    $frame = $log | Where-Object { $_ -match 'first frame elapsed=' } | Select-Object -Last 1
    $resume = $log | Where-Object { $_ -match 'vod recovery resumed position=' } | Select-Object -Last 1
    if (!$frame -or !$resume) { throw "Cycle $cycle did not confirm resumed video. Inspect its log." }
    if ($frame -notmatch 'requestElapsed=(\d+)ms') { throw 'Missing first-frame timing.' }
    $openMs = [long]$Matches[1]
    if ($resume -notmatch 'position=(\d+)ms') { throw 'Missing saved resume position.' }
    $resumeMs = [long]$Matches[1]
    if ($resumeMs -le 1000) { throw 'Continue Watching started at zero.' }
    & $adb -s $Serial shell screencap -p /sdcard/nexo_qa.png | Out-Null
    & $adb -s $Serial pull /sdcard/nexo_qa.png (Join-Path $out "frame_$cycle.png") | Out-Null
    # Use the actual UI back button, independent of a device's key mappings.
    & $adb -s $Serial shell input tap 20 200
    & $adb -s $Serial shell input tap $BackX $BackY
    Start-Sleep -Seconds 2
    $closed = @(Read-NewLog)
    $closed | Out-File (Join-Path $out "cycle_$cycle.txt") -Append
    if (!($closed | Where-Object { $_ -match 'session release finalized.*pending=0' })) {
        throw "Cycle $cycle did not confirm player release."
    }
    $rows.Add([pscustomobject]@{cycle=$cycle; resumeMs=$resumeMs; firstFrameMs=$openMs; pid=$appPid})
    $rows | ConvertTo-Json | Out-File (Join-Path $out 'summary.json')
    Write-Output "cycle=$cycle resumeMs=$resumeMs firstFrameMs=$openMs release=complete"
}
& $adb -s $Serial shell dumpsys meminfo $package | Out-File (Join-Path $out 'memory_after.txt')
Write-Output "Completed $Cycles native resume/release checks. Inspect captured frames for visible video."
