[CmdletBinding()]
param(
    [string]$ReleaseDirectory,
    [string]$ExportDirectory,
    [string]$Compiler,
    [string]$VisualStudioDirectory,
    [string]$BuildManifest,
    [switch]$StageOnly
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$workspacePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$exportsPath = [IO.Path]::GetFullPath((Join-Path $workspacePath 'exports'))
if (!$ReleaseDirectory) { $ReleaseDirectory = Join-Path $workspacePath 'build\windows\x64\runner\Release' }
if (!$ExportDirectory) { $ExportDirectory = Join-Path $exportsPath 'Windows_3.6' }
$releasePath = (Resolve-Path -LiteralPath $ReleaseDirectory).Path
$exportPath = [IO.Path]::GetFullPath($ExportDirectory)
if (!$exportPath.StartsWith($exportsPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'ExportDirectory must stay inside this workspace exports directory.'
}
if (Test-Path -LiteralPath $exportPath) {
    if ((Get-Item -LiteralPath $exportPath).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'ExportDirectory cannot be a junction or symbolic link.'
    }
}

$exePath = Join-Path $releasePath 'nexo.exe'
if (!(Test-Path -LiteralPath $exePath -PathType Leaf)) { throw 'Normal nexo.exe is missing.' }
$exeInfo = (Get-Item -LiteralPath $exePath).VersionInfo
if ($exeInfo.ProductVersion -notmatch '^3\.6\.0([+.]3600)?$' -or
    $exeInfo.FileMajorPart -ne 3 -or $exeInfo.FileMinorPart -ne 6 -or
    $exeInfo.FileBuildPart -ne 0 -or $exeInfo.FilePrivatePart -ne 3600) {
    throw "Release must be the normal 3.6.0+3600 build, not a stale/QA binary. Observed ProductVersion=$($exeInfo.ProductVersion), FileVersion=$($exeInfo.FileVersion)."
}
foreach ($required in @('flutter_windows.dll', 'libmpv-2.dll', 'data\icudtl.dat', 'data\app.so', 'data\flutter_assets\AssetManifest.bin', 'data\flutter_assets\NOTICES.Z')) {
    if (!(Test-Path -LiteralPath (Join-Path $releasePath $required) -PathType Leaf)) { throw "Release dependency missing: $required" }
}
if (!$BuildManifest) { $BuildManifest = Join-Path (Split-Path -Parent $releasePath) 'snapshot.json' }
if (!(Test-Path -LiteralPath $BuildManifest -PathType Leaf)) { throw 'An immutable NORMAL build snapshot.json is required.' }
$buildMetadata = Get-Content -LiteralPath $BuildManifest -Raw | ConvertFrom-Json
foreach ($field in @('entryTarget', 'status', 'buildMode', 'buildName', 'buildNumber', 'dartDefines', 'exeSha256', 'appSoSha256')) {
    if ($field -notin $buildMetadata.PSObject.Properties.Name) { throw "Build provenance field missing: $field" }
}
if ($buildMetadata.entryTarget -ne 'lib/main.dart' -or $buildMetadata.status -ne 'normal_source_frozen' -or
    $buildMetadata.buildMode -ne 'release' -or $buildMetadata.buildName -ne '3.6.0' -or
    $buildMetadata.buildNumber -ne 3600) {
    throw 'Packaging requires a frozen NORMAL 3.6.0+3600 lib/main.dart release.'
}
$dartDefines = @($buildMetadata.dartDefines)
if ($dartDefines.Count -gt 1 -or ($dartDefines.Count -eq 1 -and
    $dartDefines[0] -cnotmatch '^NEXO_XTREAM_LOCAL_URL=https?://[A-Za-z0-9._~:/\[\]-]+$')) {
    throw 'Only the private Xtream endpoint may be configured in the Windows release.'
}
if ($buildMetadata.exeSha256 -ne (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash -or
    $buildMetadata.appSoSha256 -ne (Get-FileHash -LiteralPath (Join-Path $releasePath 'data\app.so') -Algorithm SHA256).Hash) {
    throw 'Executable/AOT hashes no longer match the immutable normal build manifest.'
}
$qaMarkers = @(
    'QA LOCAL · DATOS SINTÉTICOS · SIN CUENTAS REALES · NO DISTRIBUIR',
    'Dedicated desktop QA target only', 'NEXO_QA_FIXTURE_DIR',
    'NEXO_QA_VIDEO_PATH', 'https://synthetic.invalid'
)
$aotBytes = [IO.File]::ReadAllBytes((Join-Path $releasePath 'data\app.so'))
foreach ($encoding in @([Text.Encoding]::UTF8, [Text.Encoding]::Unicode, [Text.Encoding]::GetEncoding(28591))) {
    $aotText = $encoding.GetString($aotBytes)
    foreach ($qaMarker in $qaMarkers) {
        if ($aotText.IndexOf($qaMarker, [StringComparison]::Ordinal) -ge 0) {
            throw "QA-only marker found in AOT ($($encoding.WebName)): $qaMarker. Do not distribute."
        }
    }
    $aotText = $null
}
$aotBytes = $null
if (@(Get-ChildItem -LiteralPath (Join-Path $releasePath 'data') -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) {
    throw 'Release data contains symbolic links or junctions; inspect them before packaging.'
}

if (!$VisualStudioDirectory) {
    $vswherePath = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (!(Test-Path -LiteralPath $vswherePath)) { throw 'vswhere is unavailable; specify VisualStudioDirectory.' }
    $instances = @(& $vswherePath -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
    if ($LASTEXITCODE -ne 0 -or !$instances.Count) { throw 'No C++ Visual Studio installation found.' }
    $VisualStudioDirectory = $instances[0]
}
$redistRoot = Join-Path $VisualStudioDirectory 'VC\Redist\MSVC'
$redistVersion = Get-ChildItem -LiteralPath $redistRoot -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$redistVersion) { throw 'Visual C++ redistributable directory is missing.' }
$crtDirectory = Get-ChildItem -LiteralPath (Join-Path $redistVersion.FullName 'x64') -Directory | Where-Object { $_.Name -match '^Microsoft\.VC\d+\.CRT$' } | Select-Object -First 1
if (!$crtDirectory) { throw 'App-local x64 C++ runtime is unavailable.' }
$toolsVersion = Get-ChildItem -LiteralPath (Join-Path $VisualStudioDirectory 'VC\Tools\MSVC') -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
$dumpbinPath = Join-Path $toolsVersion.FullName 'bin\Hostx64\x64\dumpbin.exe'
if (!(Test-Path -LiteralPath $dumpbinPath)) { throw 'dumpbin is required for dependency verification.' }

if (!$Compiler) {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 7\ISCC.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
    )
    $Compiler = $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}
if (!$StageOnly -and (!$Compiler -or !(Test-Path -LiteralPath $Compiler -PathType Leaf))) {
    throw 'Inno Setup compiler not found. No compiler/system installation was attempted.'
}

# Every run stages into a fresh private directory. No recursive deletion occurs.
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$workPath = Join-Path $exportPath (Join-Path '_private' $runId)
$payloadPath = Join-Path $workPath 'payload'
$compilerOutputPath = Join-Path $workPath 'compiled'
New-Item -ItemType Directory -Path $payloadPath, $compilerOutputPath -Force | Out-Null
$rootFiles = @(Get-ChildItem -LiteralPath $releasePath -File)
$excluded = @()
$optionalExclusions = @()
# These two SDK sidecars are installed unconditionally by transitive plugins:
# * dartjni is used by path_provider_android; Windows uses path_provider_windows.
# * ANGLE's archive includes a zlib debug DLL that its shipped PE files do not
#   import. Do not redistribute the debug CRT or introduce a Java requirement.
# Omit only after checking all other PE imports/string references, the AOT
# snapshot and native-asset manifests. Keep the untouched normal snapshot.
$optionalNames = @('dartjni.dll', 'zlib.dll')
$referenceBinaries = @($rootFiles | Where-Object {
    $_.Name -notin $optionalNames -and
    ($_.Extension -eq '.dll' -or $_.Name -eq 'nexo.exe')
}) + @(Get-Item -LiteralPath (Join-Path $releasePath 'data\app.so'))
foreach ($optionalName in $optionalNames) {
    $optionalPath = Join-Path $releasePath $optionalName
    if (!(Test-Path -LiteralPath $optionalPath -PathType Leaf)) { continue }
    $marker = if ($optionalName -eq 'dartjni.dll') { 'dartjni' } else { $optionalName }
    foreach ($referenceBinary in $referenceBinaries) {
        if ($referenceBinary.Extension -ne '.so') {
            $importsReport = @(& $dumpbinPath /nologo /dependents $referenceBinary.FullName)
            if ($LASTEXITCODE -ne 0) { throw "Cannot inspect optional dependency references in $($referenceBinary.Name)" }
            if (@($importsReport | Where-Object { $_.Trim() -ieq $optionalName }).Count) {
                throw "$optionalName is imported by $($referenceBinary.Name); it cannot be omitted."
            }
        }
        $asciiContent = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($referenceBinary.FullName))
        if ($asciiContent.IndexOf($marker, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            throw "$optionalName has a binary reference in $($referenceBinary.Name); inspect before omitting."
        }
        $asciiContent = $null
    }
    foreach ($assetManifestName in @('native_assets.json', 'data\flutter_assets\NativeAssetsManifest.json')) {
        $assetManifestPath = Join-Path $releasePath $assetManifestName
        if (Test-Path -LiteralPath $assetManifestPath) {
            $manifestText = [IO.File]::ReadAllText($assetManifestPath)
            if ($manifestText.IndexOf($marker, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                throw "$optionalName is registered in $assetManifestName; it cannot be omitted."
            }
        }
    }
    $optionalExclusions += [ordered]@{
        file=$optionalName; sha256=(Get-FileHash -LiteralPath $optionalPath -Algorithm SHA256).Hash;
        reason=if ($optionalName -eq 'dartjni.dll') { 'Android-only path_provider JNI sidecar, not referenced or registered in Windows AOT/PE/native assets.' }
            else { 'Unused ANGLE archive sidecar importing debug CRT; no dependency or binary reference from the shipped Windows runtime.' };
        evidence='No PE imports, literal binary references, AOT references or native-asset registrations; source remains in immutable normal snapshot.'
    }
}
foreach ($file in $rootFiles) {
    if ($file.Name -in $optionalNames -or ($file.Extension -eq '.exe' -and $file.Name -ne 'nexo.exe') -or $file.Extension -in @('.pdb', '.lib', '.exp')) {
        $excluded += $file.Name
        continue
    }
    if ($file.Extension -notin @('.exe', '.dll', '.json', '.bin', '.pak', '.dat', '.txt', '.md')) {
        throw "Unexpected release root file; inspect before including: $($file.Name)"
    }
    Copy-Item -LiteralPath $file.FullName -Destination $payloadPath
}
Copy-Item -LiteralPath (Join-Path $releasePath 'data') -Destination $payloadPath -Recurse
Get-ChildItem -LiteralPath $crtDirectory.FullName -File -Filter '*.dll' | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $payloadPath -Force
}
$licensesPath = Join-Path $payloadPath 'licenses'
New-Item -ItemType Directory -Path $licensesPath -Force | Out-Null
Get-ChildItem -LiteralPath (Join-Path $workspacePath 'licenses') -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $licensesPath
}
$pluginLicense = Join-Path $workspacePath 'windows\flutter\ephemeral\.plugin_symlinks\media_kit_libs_windows_video\LICENSE'
if (!(Test-Path -LiteralPath $pluginLicense)) { throw 'media-kit Windows license is missing.' }
Copy-Item -LiteralPath $pluginLicense -Destination (Join-Path $licensesPath 'MEDIA_KIT_WINDOWS_LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $workspacePath 'installer\WINDOWS_COMPONENTS.txt') -Destination $licensesPath
foreach ($licenseName in @('ANGLE_LICENSE.txt', 'MPV_COPYRIGHT.txt', 'COPYING.LGPLv3', 'COPYING.GPLv3')) {
    $licenseSource = Join-Path $workspacePath (Join-Path 'installer\licenses' $licenseName)
    if (!(Test-Path -LiteralPath $licenseSource -PathType Leaf)) { throw "Windows component license missing: $licenseName" }
    Copy-Item -LiteralPath $licenseSource -Destination $licensesPath
}

function Read-PeMachine([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $reader = New-Object IO.BinaryReader($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw "Not a PE file: $Path" }
        $stream.Position = 0x3c
        $offset = $reader.ReadInt32()
        $stream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x00004550) { throw "Invalid PE header: $Path" }
        return $reader.ReadUInt16()
    } finally { $reader.Dispose(); $stream.Dispose() }
}

$dependencies = @()
$unresolved = @()
$windowsLibraries = @(
    'advapi32.dll', 'avicap32.dll', 'avrt.dll', 'bcrypt.dll', 'bcryptprimitives.dll',
    'cfgmgr32.dll', 'combase.dll', 'comctl32.dll', 'comdlg32.dll', 'crypt32.dll',
    'd3d9.dll', 'd3d11.dll', 'd3d12.dll', 'dcomp.dll', 'dbghelp.dll', 'dnsapi.dll',
    'dwmapi.dll', 'dwrite.dll', 'dxgi.dll', 'dxva2.dll', 'gdi32.dll', 'hid.dll',
    'imm32.dll', 'iphlpapi.dll', 'kernel32.dll', 'kernelbase.dll', 'mf.dll',
    'mfplat.dll', 'mfreadwrite.dll', 'mfuuid.dll', 'msimg32.dll', 'msvcrt.dll',
    'netapi32.dll', 'normaliz.dll', 'nsi.dll', 'ntdll.dll', 'ole32.dll',
    'oleacc.dll', 'oleaut32.dll', 'opengl32.dll', 'powrprof.dll', 'propsys.dll',
    'psapi.dll', 'rpcrt4.dll', 'secur32.dll', 'setupapi.dll', 'shcore.dll',
    'shell32.dll', 'shlwapi.dll', 'ucrtbase.dll', 'uiautomationcore.dll',
    'user32.dll', 'userenv.dll', 'usp10.dll', 'uxtheme.dll', 'version.dll',
    'winhttp.dll', 'wininet.dll', 'winmm.dll', 'winspool.drv', 'wintrust.dll',
    'wldap32.dll', 'ws2_32.dll', 'wtsapi32.dll'
)
$binaries = @(Get-ChildItem -LiteralPath $payloadPath -File | Where-Object { $_.Extension -in @('.exe', '.dll') })
foreach ($binary in $binaries) {
    if ((Read-PeMachine $binary.FullName) -ne 0x8664) { throw "Non-x64 binary in payload: $($binary.Name)" }
    $report = @(& $dumpbinPath /nologo /dependents $binary.FullName)
    if ($LASTEXITCODE -ne 0) { throw "Dependency inspection failed: $($binary.Name)" }
    $imports = @($report | Where-Object { $_ -match '^\s+([a-zA-Z0-9_.+-]+\.dll)\s*$' } | ForEach-Object { $_.Trim() } | Sort-Object -Unique)
    foreach ($dependency in $imports) {
        if ($dependency -match '(?i)^(ucrtbased|vcruntime\d+(?:_\d+)?d|msvcp\d+(?:_\d+)?d|concrt\d+d)\.dll$') {
            throw "Debug CRT dependency cannot ship in release: $($binary.Name):$dependency"
        }
        $resolution = if (Test-Path -LiteralPath (Join-Path $payloadPath $dependency)) { 'payload' }
            elseif ($dependency -match '^(api-ms-win-|ext-ms-win-)') { 'windows_api_set' }
            elseif ($dependency.ToLowerInvariant() -in $windowsLibraries -and (Test-Path -LiteralPath (Join-Path $env:SystemRoot (Join-Path 'System32' $dependency)))) { 'windows_system32' }
            else { 'unresolved' }
        $dependencies += [ordered]@{ binary=$binary.Name; dependency=$dependency; resolution=$resolution }
        if ($resolution -eq 'unresolved') { $unresolved += "$($binary.Name):$dependency" }
    }
}
foreach ($runtimeFile in @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
    if (!(Test-Path -LiteralPath (Join-Path $payloadPath $runtimeFile))) { throw "Required app-local runtime missing: $runtimeFile" }
}
if ($unresolved.Count) { throw ('Unresolved binary dependencies: ' + ($unresolved -join ', ')) }
if (@(Get-ChildItem -LiteralPath $payloadPath -Filter 'NEXO_QA_*.exe' -Recurse).Count) { throw 'QA executable leaked into payload.' }
$inventory = @(Get-ChildItem -LiteralPath $payloadPath -File -Recurse | Sort-Object FullName | ForEach-Object {
    [ordered]@{ path=$_.FullName.Substring($payloadPath.Length + 1); bytes=$_.Length; sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
})
$validation = [ordered]@{
    createdUtc=(Get-Date).ToUniversalTime().ToString('o'); applicationVersion='3.6.0+3600'; installerVersion='3.6';
    sourceReleaseDirectory=$releasePath; stageDirectory=$payloadPath; sourceExeSha256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash;
    productVersion=$exeInfo.ProductVersion; fileVersion=$exeInfo.FileVersion; visualStudioDirectory=$VisualStudioDirectory;
    buildManifestPath=(Resolve-Path -LiteralPath $BuildManifest).Path; entryTarget=$buildMetadata.entryTarget;
    normalAotMarkerChecks=[ordered]@{markers=$qaMarkers;encodings=@('UTF-8','UTF-16LE','Latin-1');matches=@();scope='Literal marker guard supplements normal-entrypoint build provenance; it is not a complete reverse-engineering proof.'};
    appLocalCrtDirectory=$crtDirectory.FullName; compiler=$Compiler; excludedRootFiles=$excluded; optionalLibraryExclusions=$optionalExclusions;
    files=$inventory; dependencies=$dependencies; unresolvedDependencies=$unresolved;
    preservesUserData=$true; installationExecuted=$false; runtimeLaunchExecuted=$false;
    dependencyVerificationScope='Static imports and architecture of packaged PE files. Windows API sets resolve on supported Windows 10/11. Dynamic/GPU loading still requires runtime QA.'
}
$validation | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $workPath 'validation.json') -Encoding utf8
if ($StageOnly) { Write-Output "Validated staging: $payloadPath"; exit 0 }
$issPath = Join-Path $workspacePath 'installer\NEXO_3.6.iss'
$iconPath = Join-Path $workspacePath 'windows\runner\resources\app_icon.ico'
& $Compiler /Qp "/DPayloadDir=$payloadPath" "/DInstallerOutputDir=$compilerOutputPath" "/DAppIcon=$iconPath" $issPath 2>&1 | Tee-Object -FilePath (Join-Path $workPath 'iscc.log')
if ($LASTEXITCODE -ne 0) { throw "ISCC failed with code $LASTEXITCODE; staging is preserved." }
$compiledPath = Join-Path $compilerOutputPath 'NEXO_Setup_3.6.exe'
if (!(Test-Path -LiteralPath $compiledPath -PathType Leaf)) { throw 'ISCC did not produce the expected installer.' }
$publishedPath = Join-Path $exportPath 'NEXO_Setup_3.6.exe'
if (Test-Path -LiteralPath $publishedPath) {
    Copy-Item -LiteralPath $publishedPath -Destination (Join-Path $workPath 'previous_NEXO_Setup_3.6.exe')
}
Copy-Item -LiteralPath $compiledPath -Destination $publishedPath -Force
$installerInfo = [ordered]@{path=$publishedPath;bytes=(Get-Item -LiteralPath $publishedPath).Length;sha256=(Get-FileHash -LiteralPath $publishedPath -Algorithm SHA256).Hash;validationPath=(Join-Path $workPath 'validation.json');installationExecuted=$false}
$installerInfo | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $workPath 'installer.json') -Encoding utf8
$installerInfo | ConvertTo-Json -Compress | Write-Output
