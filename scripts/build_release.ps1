param(
  [string]$ProviderConfigUrl = "",
  [string]$LocalXtreamUrl = "",
  [string]$FlutterPath = "flutter"
)

$ErrorActionPreference = "Stop"
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$exportsRoot = Join-Path $projectRoot "exports"
$windowsRelease = Join-Path $projectRoot "build\windows\x64\runner\Release"
$dartDefines = @()
$pubspec = Get-Content (Join-Path $projectRoot "pubspec.yaml")
$versionLine = $pubspec | Where-Object { $_ -match "^version:\s*" } | Select-Object -First 1
if (-not $versionLine -or $versionLine -notmatch "^version:\s*([^+]+)") {
  throw "No se pudo leer la version desde pubspec.yaml."
}
$releaseVersion = $Matches[1].Trim()
$outputDir = Join-Path $exportsRoot "NEXO_$releaseVersion"
$artifactPrefix = "NEXO_v$releaseVersion"

if ($ProviderConfigUrl) {
  if (-not $ProviderConfigUrl.StartsWith("https://")) {
    throw "ProviderConfigUrl debe usar HTTPS."
  }
  $dartDefines += "--dart-define=NEXO_PROVIDER_CONFIG_URL=$ProviderConfigUrl"
}

if ($LocalXtreamUrl) {
  if (-not $LocalXtreamUrl.StartsWith("http://") -and
      -not $LocalXtreamUrl.StartsWith("https://")) {
    throw "LocalXtreamUrl debe usar HTTP o HTTPS."
  }
  $dartDefines += "--dart-define=NEXO_XTREAM_LOCAL_URL=$LocalXtreamUrl"
  $dartDefines += "--dart-define=NEXO_SHOW_XTREAM_LOCAL=true"
}

Push-Location $projectRoot
try {
  & $FlutterPath pub get
  & $FlutterPath analyze lib
  & $FlutterPath test
  & $FlutterPath build apk --release --split-per-abi `
    --target-platform android-arm,android-arm64 @dartDefines
  & $FlutterPath build apk --release @dartDefines
  # The Play Store bundle intentionally exposes only externally supplied
  # Xtream/M3U/local-file sources. Never embed the private LAN shortcut.
  & $FlutterPath build appbundle --release --dart-define=PLAY_STORE=true

  $windowsBuild = Join-Path $projectRoot "build\windows"
  if (Test-Path -LiteralPath $windowsBuild) {
    $resolvedWindowsBuild = (Resolve-Path -LiteralPath $windowsBuild).Path
    if (-not $resolvedWindowsBuild.StartsWith($projectRoot)) {
      throw "Ruta build/windows fuera del proyecto."
    }
    Remove-Item -LiteralPath $resolvedWindowsBuild -Recurse -Force
  }
  & $FlutterPath build windows --release @dartDefines

  if (Test-Path -LiteralPath $outputDir) {
    $resolvedOutput = (Resolve-Path -LiteralPath $outputDir).Path
    if (-not $resolvedOutput.StartsWith($projectRoot)) {
      throw "Directorio de exportacion fuera del proyecto."
    }
    Remove-Item -LiteralPath $resolvedOutput -Recurse -Force
  }
  New-Item -ItemType Directory -Path $outputDir | Out-Null

  Copy-Item "build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk" `
    (Join-Path $outputDir "${artifactPrefix}_armv7.apk")
  Copy-Item "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" `
    (Join-Path $outputDir "${artifactPrefix}_arm64.apk")
  Copy-Item "build\app\outputs\flutter-apk\app-release.apk" `
    (Join-Path $outputDir "${artifactPrefix}_universal.apk")
  Copy-Item "build\app\outputs\bundle\release\nexo-release.aab" `
    (Join-Path $outputDir "${artifactPrefix}_PlayStore.aab")
  $portableDir = Join-Path $outputDir "${artifactPrefix}_Windows_Portable"
  Copy-Item $windowsRelease $portableDir -Recurse
  Compress-Archive -Path (Join-Path $windowsRelease "*") `
    -DestinationPath (Join-Path $outputDir "${artifactPrefix}_Windows_Portable.zip") `
    -CompressionLevel Optimal

  $installerSource = Join-Path $projectRoot "build\windows_installer_package"
  if (Test-Path -LiteralPath $installerSource) {
    $resolvedInstallerSource = (Resolve-Path -LiteralPath $installerSource).Path
    if (-not $resolvedInstallerSource.StartsWith($projectRoot)) {
      throw "Ruta temporal del instalador fuera del proyecto."
    }
    Remove-Item -LiteralPath $resolvedInstallerSource -Recurse -Force
  }
  New-Item -ItemType Directory -Path $installerSource | Out-Null
  Copy-Item (Join-Path $PSScriptRoot "windows_installer\install_nexo.cmd") `
    (Join-Path $installerSource "install_nexo.cmd")
  Copy-Item (Join-Path $PSScriptRoot "windows_installer\install_nexo.ps1") `
    (Join-Path $installerSource "install_nexo.ps1")
  Copy-Item (Join-Path $outputDir "${artifactPrefix}_Windows_Portable.zip") `
    (Join-Path $installerSource "nexo_windows_release.zip")

  $installerExe = Join-Path $outputDir "${artifactPrefix}_Windows_Installer.exe"
  $sedPath = Join-Path $installerSource "nexo_installer.sed"
  $installerSourceWithSlash = $installerSource.TrimEnd("\") + "\"
  $sed = @"
[Version]
Class=IEXPRESS
SEDVersion=3
[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=1
HideExtractAnimation=1
UseLongFileName=1
InsideCompressed=0
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=
DisplayLicense=
FinishMessage=
TargetName=$installerExe
FriendlyName=NEXO v$releaseVersion
AppLaunched=install_nexo.cmd
PostInstallCmd=<None>
AdminQuietInstCmd=install_nexo.cmd
UserQuietInstCmd=install_nexo.cmd
SourceFiles=SourceFiles
[SourceFiles]
SourceFiles0=$installerSourceWithSlash
[SourceFiles0]
%FILE0%=
%FILE1%=
%FILE2%=
[Strings]
FILE0="install_nexo.cmd"
FILE1="install_nexo.ps1"
FILE2="nexo_windows_release.zip"
"@
  Set-Content -LiteralPath $sedPath -Value $sed -Encoding ASCII
  & "$env:WINDIR\System32\iexpress.exe" /N /Q $sedPath
  # IExpress can need over a minute to wrap the ~35 MB Windows payload on
  # slower disks even though the process itself is healthy.
  $installerDeadline = (Get-Date).AddSeconds(120)
  while (-not (Test-Path -LiteralPath $installerExe) -and
      (Get-Date) -lt $installerDeadline) {
    Start-Sleep -Milliseconds 500
  }
  if (-not (Test-Path -LiteralPath $installerExe)) {
    throw "IExpress no genero el instalador Windows."
  }
  $stableSizeChecks = 0
  $lastInstallerSize = -1L
  $installerStableDeadline = (Get-Date).AddSeconds(90)
  while ($stableSizeChecks -lt 3 -and (Get-Date) -lt $installerStableDeadline) {
    Start-Sleep -Seconds 1
    $installerSize = (Get-Item -LiteralPath $installerExe).Length
    if ($installerSize -gt 1MB -and $installerSize -eq $lastInstallerSize) {
      $stableSizeChecks++
    } else {
      $stableSizeChecks = 0
      $lastInstallerSize = $installerSize
    }
  }
  if ($stableSizeChecks -lt 3) {
    throw "El instalador Windows no termino de escribirse a tiempo."
  }
  # IExpress may keep the source directory open briefly after the output EXE
  # appears. Cleanup is best-effort and must not invalidate a completed release.
  for ($cleanupAttempt = 0; $cleanupAttempt -lt 10; $cleanupAttempt++) {
    try {
      Remove-Item -LiteralPath $installerSource -Recurse -Force -ErrorAction Stop
      break
    } catch {
      if ($cleanupAttempt -eq 9) {
        Write-Warning "No se pudo borrar la carpeta temporal: $installerSource"
      } else {
        Start-Sleep -Milliseconds 500
      }
    }
  }

  $releaseNotes = @"
NEXO v$releaseVersion

- Eliminada la doble SurfaceView en Android TV que producia microtemblor.
- Cadencia estable verificada en vivo a 30 fps y en series a 24 fps.
- Portadas visibles permanecen montadas al desplazarse y cargan sin espera artificial.
- Cache de imagenes redimensionada y limitada para equipos con poca RAM/almacenamiento.
- Cada cambio de canal espera el cierre nativo del stream anterior antes de abrir el nuevo.
- Zapping secuencial y agresivo probado sin ANR ni cierre de la aplicacion.
- Cambio de audio en caliente conserva la posicion y mantiene abierto el selector.
- El AAB de Play Store no contiene el acceso XTREAM LOCAL de la red privada.
- APK ARM32, ARM64 y universal; no se publica un x86 falso sin librerias IJK.
- Windows portable e instalador regenerados desde el mismo codigo 1.4.0.
"@
  Set-Content -LiteralPath (Join-Path $outputDir "RELEASE_NOTES.md") `
    -Value $releaseNotes -Encoding UTF8

  $hashLines = Get-ChildItem -LiteralPath $outputDir -File |
    Where-Object {
      $_.Name -ne "SHA256SUMS.txt" -and
      -not $_.Name.StartsWith("~") -and
      $_.Extension -ne ".tmp"
    } |
    ForEach-Object {
      $hash = Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256
      "$($hash.Hash.ToLowerInvariant())  $($_.Name)"
    }
  Set-Content -LiteralPath (Join-Path $outputDir "SHA256SUMS.txt") `
    -Value $hashLines -Encoding ASCII

  $oldExportPaths = @(
    (Join-Path $projectRoot "platform_exports\android"),
    (Join-Path $projectRoot "platform_exports\store"),
    (Join-Path $projectRoot "platform_exports\windows"),
    (Join-Path $projectRoot "platform_exports\linux"),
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

  # Keep one unambiguous release folder. IJK 0.8.8 in this project only
  # ships ARM native libraries, so no misleading x86/x86_64 APK is exported.
  Get-ChildItem -LiteralPath $exportsRoot -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $outputDir } |
    ForEach-Object {
      $resolvedOldExport = (Resolve-Path -LiteralPath $_.FullName).Path
      if (-not $resolvedOldExport.StartsWith($exportsRoot)) {
        throw "Export antiguo fuera de exports: $resolvedOldExport"
      }
      Remove-Item -LiteralPath $resolvedOldExport -Recurse -Force
    }

  Write-Host "Artefactos generados en $outputDir"
} finally {
  Pop-Location
}
