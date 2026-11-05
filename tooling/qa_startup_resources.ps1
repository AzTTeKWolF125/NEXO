param(
  [Parameter(Mandatory)][string]$Serial,
  [Parameter(Mandatory)][string]$Label,
  [int]$Runs = 3
)
$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$package = 'com.nexo.player.dev'
$outDir = Join-Path $PSScriptRoot "../.logs/resources_$Label"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$rows = foreach ($run in 1..$Runs) {
  & $adb -s $Serial shell am force-stop $package | Out-Null
  Start-Sleep -Seconds 1
  $startup = & $adb -s $Serial shell am start -W -n "$package/com.nexo.player.MainActivity"
  if ($LASTEXITCODE -ne 0) { throw 'ADB startup failed' }
  $output = $startup -join "`n"
  $totalMs = if ($output -match 'TotalTime:\s+(\d+)') { [int]$Matches[1] } else { $null }
  Start-Sleep -Seconds 5
  $appPid = (& $adb -s $Serial shell pidof $package).Trim()
  $mem = (& $adb -s $Serial shell dumpsys meminfo $package) -join "`n"
  $pss = if ($mem -match 'TOTAL PSS:\s+(\d+)') { [int]$Matches[1] } else { $null }
  [pscustomobject]@{ run=$run; androidTotalTimeMs=$totalMs; pssKb=$pss; pid=$appPid }
}
$rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $outDir 'startup.json')
$rows | Format-Table
