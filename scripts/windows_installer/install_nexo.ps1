$ErrorActionPreference = "Stop"

$packagePath = Join-Path $PSScriptRoot "nexo_windows_release.zip"
if (-not (Test-Path -LiteralPath $packagePath)) {
  throw "No se encontro el paquete: $packagePath"
}

$installDir = Join-Path $env:LOCALAPPDATA "Programs\NEXO"
$tempDir = Join-Path $env:TEMP ("nexo_install_" + [Guid]::NewGuid().ToString("N"))
$stagingDir = Join-Path $env:TEMP ("nexo_stage_" + [Guid]::NewGuid().ToString("N"))

New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null
try {
  Expand-Archive -LiteralPath $packagePath -DestinationPath $tempDir -Force

  $sourceExe = Join-Path $tempDir "nexo.exe"
  if (-not (Test-Path -LiteralPath $sourceExe)) {
    throw "El paquete no contiene nexo.exe."
  }

  Get-Process -Name "nexo" -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue

  Copy-Item -Path (Join-Path $tempDir "*") -Destination $stagingDir -Recurse -Force

  if (Test-Path -LiteralPath $installDir) {
    Remove-Item -LiteralPath $installDir -Recurse -Force
  }
  Move-Item -LiteralPath $stagingDir -Destination $installDir

  $exePath = Join-Path $installDir "nexo.exe"
  if (-not (Test-Path -LiteralPath $exePath)) {
    throw "No se encontro nexo.exe despues de instalar."
  }

  $shell = New-Object -ComObject WScript.Shell

  $desktopShortcut = Join-Path ([Environment]::GetFolderPath("Desktop")) "NEXO.lnk"
  $shortcut = $shell.CreateShortcut($desktopShortcut)
  $shortcut.TargetPath = $exePath
  $shortcut.WorkingDirectory = $installDir
  $shortcut.IconLocation = $exePath
  $shortcut.Save()

  $startMenuDir = Join-Path ([Environment]::GetFolderPath("Programs")) "NEXO"
  New-Item -ItemType Directory -Path $startMenuDir -Force | Out-Null
  $startShortcut = Join-Path $startMenuDir "NEXO.lnk"
  $shortcut = $shell.CreateShortcut($startShortcut)
  $shortcut.TargetPath = $exePath
  $shortcut.WorkingDirectory = $installDir
  $shortcut.IconLocation = $exePath
  $shortcut.Save()

  $uninstallPath = Join-Path $installDir "Uninstall NEXO.cmd"
  @"
@echo off
taskkill /IM nexo.exe /F >nul 2>&1
start "" cmd /c "timeout /t 1 /nobreak >nul & rmdir /s /q ""$installDir"" & del /q ""$desktopShortcut"" & rmdir /s /q ""$startMenuDir"""
"@ | Set-Content -LiteralPath $uninstallPath -Encoding ASCII

  Start-Process -FilePath $exePath -WorkingDirectory $installDir
  Write-Host "NEXO instalado en $installDir"
} finally {
  if (Test-Path -LiteralPath $tempDir) {
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
  }
  if (Test-Path -LiteralPath $stagingDir) {
    Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
