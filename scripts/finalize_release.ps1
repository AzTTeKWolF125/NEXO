$ErrorActionPreference = "Stop"

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$installerTemp = Join-Path $projectRoot "build\windows_installer_package"
$pubspec = Get-Content (Join-Path $projectRoot "pubspec.yaml")
$versionLine = $pubspec | Where-Object { $_ -match "^version:\s*" } | Select-Object -First 1
if (-not $versionLine -or $versionLine -notmatch "^version:\s*([^+]+)") {
  throw "No se pudo leer la version desde pubspec.yaml."
}
$releaseVersion = $Matches[1].Trim()
$outputDir = Join-Path $projectRoot "exports\NEXO_$releaseVersion"

$required = @(
  "NEXO_v${releaseVersion}_armv7.apk",
  "NEXO_v${releaseVersion}_arm64.apk",
  "NEXO_v${releaseVersion}_universal.apk",
  "NEXO_v${releaseVersion}_PlayStore.aab",
  "NEXO_v${releaseVersion}_Windows_Portable.zip",
  "NEXO_v${releaseVersion}_Windows_Installer.exe"
)
foreach ($name in $required) {
  if (-not (Test-Path -LiteralPath (Join-Path $outputDir $name))) {
    throw "Falta el artefacto final: $name"
  }
}

$releaseNotes = @"
NEXO v$releaseVersion

- Eliminada la doble SurfaceView que producia microtemblor en Android TV.
- Portadas visibles cargan sin espera artificial y conservan una cache limitada.
- El stream anterior se libera antes de abrir el siguiente canal.
- Zapping, VOD, series y cambio de audio verificados sin ANR ni cierres.
- El AAB de Play Store no contiene XTREAM LOCAL; los APK privados si lo incluyen.
"@
Set-Content -LiteralPath (Join-Path $outputDir "RELEASE_NOTES.md") `
  -Value $releaseNotes -Encoding UTF8

$hashLines = Get-ChildItem -LiteralPath $outputDir -File |
  Where-Object {
    $_.Name -ne "SHA256SUMS.txt" -and
    -not $_.Name.StartsWith("~")
  } |
  ForEach-Object {
    $hash = Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256
    "$($hash.Hash.ToLowerInvariant())  $($_.Name)"
  }
Set-Content -LiteralPath (Join-Path $outputDir "SHA256SUMS.txt") `
  -Value $hashLines -Encoding ASCII

if (Test-Path -LiteralPath $installerTemp) {
  $resolvedInstallerTemp = (Resolve-Path -LiteralPath $installerTemp).Path
  if (-not $resolvedInstallerTemp.StartsWith($projectRoot)) {
    throw "Ruta temporal fuera del proyecto."
  }
  Remove-Item -LiteralPath $resolvedInstallerTemp -Recurse -Force
}

$oldExportPaths = @(
  (Join-Path $projectRoot "platform_exports\android"),
  (Join-Path $projectRoot "platform_exports\store"),
  (Join-Path $projectRoot "platform_exports\windows"),
  (Join-Path $projectRoot "release_usable")
)
foreach ($oldExportPath in $oldExportPaths) {
  if (-not (Test-Path -LiteralPath $oldExportPath)) {
    continue
  }
  $resolvedOldExport = (Resolve-Path -LiteralPath $oldExportPath).Path
  if (-not $resolvedOldExport.StartsWith($projectRoot)) {
    throw "Export antiguo fuera del proyecto: $resolvedOldExport"
  }
  Remove-Item -LiteralPath $resolvedOldExport -Recurse -Force
}

Write-Host "Release v$releaseVersion finalizado en $outputDir"
