[CmdletBinding()]
param(
    [string]$FlutterCommand = 'flutter',
    [string]$FreezeLabel = 'final global product freeze',
    [string]$LocalXtreamUrl = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$workspacePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
Set-Location -LiteralPath $workspacePath
function Get-NormalBuildInputs {
    $inputs = @()
    foreach ($directoryName in @('lib', 'windows\runner', 'assets')) {
        $directoryPath = Join-Path $workspacePath $directoryName
        if (Test-Path -LiteralPath $directoryPath) {
            $inputs += @(Get-ChildItem -LiteralPath $directoryPath -File -Recurse)
        }
    }
    foreach ($fileName in @('pubspec.yaml', 'pubspec.lock', 'windows\CMakeLists.txt', 'nexoLogoApp.png')) {
        $inputPath = Join-Path $workspacePath $fileName
        if (Test-Path -LiteralPath $inputPath) { $inputs += Get-Item -LiteralPath $inputPath }
    }
    @($inputs | Sort-Object FullName -Unique | ForEach-Object {
        [ordered]@{path=$_.FullName.Substring($workspacePath.Length + 1);bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}
    })
}
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$snapshotRoot = Join-Path $workspacePath (Join-Path 'exports\Windows_3.6\_private' "normal_bundle_$runId")
if (Test-Path -LiteralPath $snapshotRoot) { throw 'Normal snapshot already exists; refusing to overwrite.' }
New-Item -ItemType Directory -Path $snapshotRoot -Force | Out-Null
$logPath = Join-Path $snapshotRoot 'normal_build.log'
$arguments = @('build','windows','--release','--no-pub','--target','lib/main.dart','--build-name=3.6.0','--build-number=3600')
$dartDefines = @()
if ($LocalXtreamUrl) {
    $endpoint = $null
    if ($LocalXtreamUrl -notmatch '^https?://[A-Za-z0-9._~:/\[\]-]+$' -or
        ![Uri]::TryCreate($LocalXtreamUrl, [UriKind]::Absolute, [ref]$endpoint) -or
        !$endpoint.Host -or $endpoint.UserInfo -or $endpoint.Port -eq 0) {
        throw 'LocalXtreamUrl must be an HTTP(S) server address without credentials or query.'
    }
    $dartDefines += "NEXO_XTREAM_LOCAL_URL=$LocalXtreamUrl"
    $arguments += "--dart-define=$($dartDefines[0])"
}
$inputsBefore = @(Get-NormalBuildInputs)
$startedUtc = (Get-Date).ToUniversalTime().ToString('o')
[ordered]@{startedUtc=$startedUtc;entryTarget='lib/main.dart';command=$FlutterCommand;arguments=$arguments;dartDefines=$dartDefines;freezeLabel=$FreezeLabel;sourceInputs=$inputsBefore} |
    ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $snapshotRoot 'build_inputs_before.json') -Encoding utf8
('Command: ' + $FlutterCommand + ' ' + ($arguments -join ' ')) | Set-Content -LiteralPath $logPath -Encoding utf8
('Source freeze: ' + $FreezeLabel) | Add-Content -LiteralPath $logPath -Encoding utf8
Write-Output "NORMAL build started. Provenance: $snapshotRoot"
& $FlutterCommand @arguments 2>&1 | Tee-Object -FilePath $logPath -Append
if ($LASTEXITCODE -ne 0) { throw "Normal Windows build failed ($LASTEXITCODE); see $logPath" }
$inputsAfter = @(Get-NormalBuildInputs)
$stable = (ConvertTo-Json -InputObject $inputsBefore -Depth 8 -Compress) -ceq (ConvertTo-Json -InputObject $inputsAfter -Depth 8 -Compress)
$releasePath = Join-Path $workspacePath 'build\windows\x64\runner\Release'
$bundlePath = Join-Path $snapshotRoot 'bundle'
New-Item -ItemType Directory -Path $bundlePath | Out-Null
Get-ChildItem -LiteralPath $releasePath -Force | Where-Object { $_.Name -notlike 'NEXO_QA_*.exe' } | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $bundlePath -Recurse
}
$files = @(Get-ChildItem -LiteralPath $bundlePath -File -Recurse | Sort-Object FullName | ForEach-Object {
    [ordered]@{path=$_.FullName.Substring($bundlePath.Length + 1);bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}
})
$manifest = [ordered]@{
    status=if ($stable) {'normal_source_frozen'} else {'obsolete_source_changed_during_build'};
    startedUtc=$startedUtc;finishedUtc=(Get-Date).ToUniversalTime().ToString('o');freezeLabel=$FreezeLabel;
    entryTarget='lib/main.dart';buildMode='release';buildName='3.6.0';buildNumber=3600;dartDefines=$dartDefines;
    command=$FlutterCommand;arguments=$arguments;buildLogPath=$logPath;sourceInputsStable=$stable;
    sourceInputsBefore=$inputsBefore;sourceInputsAfter=$inputsAfter;bundlePath=$bundlePath;
    exeSha256=(Get-FileHash -LiteralPath (Join-Path $bundlePath 'nexo.exe') -Algorithm SHA256).Hash;
    appSoSha256=(Get-FileHash -LiteralPath (Join-Path $bundlePath 'data\app.so') -Algorithm SHA256).Hash;
    files=$files;installationExecuted=$false;runtimeLaunchExecuted=$false
}
$manifestPath = Join-Path $snapshotRoot 'snapshot.json'
$manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding utf8
[pscustomobject]@{status=$manifest.status;bundlePath=$bundlePath;manifestPath=$manifestPath;exeSha256=$manifest.exeSha256;appSoSha256=$manifest.appSoSha256} | ConvertTo-Json -Compress | Write-Output
if (!$stable) { throw 'Product source changed during the build; preserved snapshot is obsolete and must not be packaged.' }
