param(
    [Parameter(Mandatory)][string]$Serial,
    [Parameter(Mandatory)][string]$Label,
    [Parameter(Mandatory)][int]$ResumeX,
    [Parameter(Mandatory)][int]$ResumeY,
    [ValidateRange(240, 3600)][int]$PauseSeconds = 300
)
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe'
$package = 'com.nexo.player.dev'
$out = Join-Path $PSScriptRoot ('../.logs/pause_' + ($Label -replace '[^a-zA-Z0-9_-]', '_'))
New-Item -ItemType Directory -Force $out | Out-Null
$appPid = (& $adb -s $Serial shell pidof $package).Trim()
if (!$appPid) { throw 'Open a movie/episode in NEXO DEV, pause it with controls visible, then run.' }
function Read-PlayerLog {
    (& $adb -s $Serial logcat -d --pid=$appPid -v threadtime 'NEXOVIDEO:I' 'AndroidRuntime:E' '*:S') |
        ForEach-Object { $_ -replace 'https?://\S+', '[URL]' }
}
$before = @(Read-PlayerLog)
$health = $before | Where-Object { $_ -match 'health positionMs=' } | Select-Object -Last 1
if ($health -notmatch 'playing=false' -or $health -notmatch 'positionMs=(\d+)') {
    throw 'Playback is not confirmed paused. No test was run.'
}
$pausedPosition = [long]$Matches[1]
$before | Out-File (Join-Path $out 'before.txt')
$started = Get-Date
& $adb -s $Serial shell dumpsys meminfo $package | Out-File (Join-Path $out 'memory_before.txt')
Write-Output "Paused at $pausedPosition ms. Waiting $PauseSeconds s."
Start-Sleep -Seconds $PauseSeconds
if ((& $adb -s $Serial shell pidof $package).Trim() -ne $appPid) { throw 'DEV process changed during pause.' }
$stillPaused = @(Read-PlayerLog)
$health = $stillPaused | Where-Object { $_ -match 'health positionMs=' } | Select-Object -Last 1
if ($health -notmatch 'playing=false') { throw 'Playback resumed without user action during pause.' }
$stillPaused | Out-File (Join-Path $out 'paused.txt')
# Controls may auto-hide while paused. A first tap outside every button only
# reveals the overlay; tapping the invisible Play coordinates would not resume.
& $adb -s $Serial shell input tap 20 200
Start-Sleep -Milliseconds 500
& $adb -s $Serial shell input tap $ResumeX $ResumeY
Start-Sleep -Seconds 20
$after = @(Read-PlayerLog)
$after | Out-File (Join-Path $out 'after.txt')
$health = $after | Where-Object { $_ -match 'health positionMs=' } | Select-Object -Last 1
if ($health -notmatch 'playing=true' -or $health -notmatch 'positionMs=(\d+)') {
    throw 'Playback did not resume. Inspect after.txt.'
}
$position = [long]$Matches[1]
if ($position -lt $pausedPosition - 5000 -or $position -gt $pausedPosition + 25000) {
    throw "Resume position changed unexpectedly: $pausedPosition -> $position"
}
if ($health -notmatch 'outputFps=([\d.]+)' -or [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) -lt 15) {
    throw 'No healthy output reported after resume. Inspect actual picture too.'
}
& $adb -s $Serial shell dumpsys meminfo $package | Out-File (Join-Path $out 'memory_after.txt')
& $adb -s $Serial shell screencap -p /sdcard/nexo_qa.png | Out-Null
& $adb -s $Serial pull /sdcard/nexo_qa.png (Join-Path $out 'resumed.png') | Out-Null
[pscustomobject]@{
    serial=$Serial; pid=$appPid; pausedMs=$pausedPosition; resumedMs=$position
    observedPauseSeconds=$PauseSeconds; started=$started.ToString('o'); ended=(Get-Date).ToString('o')
    result='position-and-native-output-pass; screenshot/visual inspection required'
} | ConvertTo-Json | Out-File (Join-Path $out 'summary.json')
Write-Output "Resume checks passed: $pausedPosition -> $position. Inspect resumed.png; FPS alone is not proof of visible motion."
