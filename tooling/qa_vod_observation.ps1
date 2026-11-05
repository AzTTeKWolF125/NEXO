param(
  [Parameter(Mandatory)][string]$Serial,
  [Parameter(Mandatory)][string]$Label,
  [ValidateRange(1, 60)][int]$Minutes = 15
)
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$package = 'com.nexo.player.dev'
$safeLabel = $Label -replace '[^a-zA-Z0-9_-]', '_'
$outDir = Join-Path $PSScriptRoot "../.logs/vod_$safeLabel"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$initialPid = (& $adb -s $Serial shell pidof $package).Trim()
if (!$initialPid) { throw 'Open playback in NEXO DEV first.' }
$seen = [Collections.Generic.HashSet[string]]::new()
$samples = [Collections.Generic.List[object]]::new()
$started = Get-Date
for ($step = 0; $step -le ($Minutes * 4); $step++) {
  if ($step -gt 0) { Start-Sleep -Seconds 15 }
  $currentPid = (& $adb -s $Serial shell pidof $package).Trim()
  if ($currentPid -ne $initialPid) { throw "DEV process changed: $initialPid -> $currentPid" }
  & $adb -s $Serial logcat -d --pid=$initialPid -v threadtime 'NEXOVIDEO:I' 'NexoExoEngine:I' 'AndroidRuntime:E' 'flutter:E' '*:S' |
    ForEach-Object {
      $line = $_ -replace 'https?://\S+', '[URL]'
      if ($seen.Add($line)) { $line }
    } | Out-File -LiteralPath (Join-Path $outDir 'player_sanitized.txt') -Encoding utf8 -Append
  if ($step % 4 -eq 0) {
    $mem = (& $adb -s $Serial shell dumpsys meminfo $package) -join "`n"
    $pss = if ($mem -match 'TOTAL PSS:\s+(\d+)') { [int]$Matches[1] } else { 0 }
    $sample = [pscustomobject]@{time=(Get-Date).ToString('o'); elapsedSeconds=[int]((Get-Date)-$started).TotalSeconds; pid=$currentPid; pssKb=$pss}
    $samples.Add($sample)
    $samples | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $outDir 'memory.json')
    Write-Output "minute=$($step/4) pid=$currentPid pssKb=$pss"
  }
  if ($step % 20 -eq 0 -or $step -eq ($Minutes * 4)) {
    & $adb -s $Serial shell screencap -p /sdcard/nexo_qa.png | Out-Null
    & $adb -s $Serial pull /sdcard/nexo_qa.png (Join-Path $outDir "frame_$step.png") | Out-Null
  }
}
Write-Output "Completed observation in $outDir. Inspect frames and buffering events; unchanged PID alone does not prove smooth playback."
