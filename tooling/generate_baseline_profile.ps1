param(
    [Parameter(Mandatory = $true)] [string] $Serial
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' })
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$java = 'C:\Program Files\Android\Android Studio\jbr'
$gradle = Join-Path $root 'android\gradlew.bat'
$api = (& $adb -s $Serial shell getprop ro.build.version.sdk).Trim()

if (-not ($api -as [int]) -or [int]$api -lt 33) {
    throw "Baseline Profiles requiere Android 13/API 33 o superior sin root. $Serial usa API $api."
}

$env:JAVA_HOME = $java
$env:ANDROID_HOME = $sdk
$env:ANDROID_SDK_ROOT = $sdk
$env:ANDROID_SERIAL = $Serial
$env:NEXO_TEST_APPLICATION_ID_SUFFIX = '.dev'
$env:NEXO_USE_DEBUG_SIGNING = 'true'

# Solo se limpia la variante DEV. La instalación de Play Store permanece intacta.
$devInstalled = & $adb -s $Serial shell pm list packages com.nexo.player.dev
if ($devInstalled -match 'package:com\.nexo\.player\.dev') {
    & $adb -s $Serial shell pm clear com.nexo.player.dev | Out-Null
}

Push-Location (Join-Path $root 'android')
try {
    & $gradle :app:generateReleaseBaselineProfile `
        '-Pandroid.testInstrumentationRunnerArguments.targetPackage=com.nexo.player.dev' `
        --no-daemon
    if ($LASTEXITCODE -ne 0) {
        throw 'No se pudo generar el Baseline Profile.'
    }
}
finally {
    Pop-Location
}

Write-Host 'Perfil generado en android\app\src\release\generated\baselineProfiles'
