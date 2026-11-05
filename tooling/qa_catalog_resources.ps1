param(
  [Parameter(Mandatory)][string]$Serial,
  [Parameter(Mandatory)][string]$Label,
  [int]$Rounds = 10,
  [ValidateRange(0.5, 3.0)][double]$CoordinateScale = 1.0
)
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$package = 'com.nexo.player.dev'
$outDir = Join-Path $PSScriptRoot "../.logs/resources_$Label"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$rows = [System.Collections.Generic.List[object]]::new()
$initialPid = (& $adb -s $Serial shell pidof $package).Trim()
if (!$initialPid) { throw 'Start the DEV app on a catalog screen first.' }
$started = ((& $adb -s $Serial shell date '+%m-%d_%H:%M:%S').Trim() -replace '_', ' ') + '.000'
$tapX = [int][Math]::Round(55 * $CoordinateScale)
$swipeX = [int][Math]::Round(900 * $CoordinateScale)
$swipeStart = [int][Math]::Round(650 * $CoordinateScale)
$swipeEnd = [int][Math]::Round(290 * $CoordinateScale)
$swipe = "input swipe $swipeX $swipeStart $swipeX $swipeEnd 170"
foreach ($round in 1..$Rounds) {
  foreach ($section in @(@{name='live'; y=175}, @{name='movies'; y=250}, @{name='series'; y=320})) {
    # Verified H96 1280x720 layout; Indurama 1920x1080 uses scale 1.5.
    $tapY = [int][Math]::Round($section.y * $CoordinateScale)
    & $adb -s $Serial shell input tap $tapX $tapY | Out-Null
    Start-Sleep -Milliseconds 900
    & $adb -s $Serial shell "$swipe; $swipe; $swipe" | Out-Null
    Start-Sleep -Milliseconds 900
    $appPid = (& $adb -s $Serial shell pidof $package).Trim()
    $mem = & $adb -s $Serial shell dumpsys meminfo $package
    $joined = $mem -join "`n"
    $pss = if ($joined -match 'TOTAL PSS:\s+(\d+)') { [int]$Matches[1] } else { 0 }
    $rows.Add([pscustomobject]@{round=$round; section=$section.name; pid=$appPid; pssKb=$pss})
    if ($appPid -ne $initialPid) { throw "Process changed during $($section.name): $appPid" }
  }
  Write-Output "round=$round pid=$initialPid"
}
$rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $outDir 'samples.json')
& $adb -s $Serial logcat -d -v threadtime --pid=$initialPid |
  Where-Object { $_.Length -ge 18 -and [string]::CompareOrdinal($_.Substring(0,18), $started) -ge 0 } |
  Where-Object { $_ -match 'Flutter|flutter|AndroidRuntime|GC|memory|Choreographer|Nexo|Skipped|Exception' } |
  ForEach-Object { $_ -replace 'https?://\S+', '[URL]' } |
  Set-Content -LiteralPath (Join-Path $outDir 'ui_log.txt')
& $adb -s $Serial shell screencap -p /sdcard/nexo_qa.png | Out-Null
& $adb -s $Serial pull /sdcard/nexo_qa.png (Join-Path $outDir 'final.png') | Out-Null
$rows | Measure-Object -Property pssKb -Minimum -Maximum -Average | Format-List
Write-Output "Saved $($rows.Count) samples; unchanged PID $initialPid; $outDir"
