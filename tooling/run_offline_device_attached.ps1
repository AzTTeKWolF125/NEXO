param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9._:-]+$')][string]$Serial,
    [Parameter(Mandatory=$true)][string]$VmServiceUri,
    [string]$FlutterExecutable = 'flutter',
    [string]$OutputDirectory
)
# Attach-only. This runner contains no installer, launcher or ADB command.
$ErrorActionPreference = 'Stop'
$flutterCommand = Get-Command -Name $FlutterExecutable -ErrorAction Stop
$qaUri = $null
if (-not [Uri]::TryCreate($VmServiceUri, [UriKind]::Absolute, [ref]$qaUri) -or
    $qaUri.Scheme -ne 'http' -or $qaUri.Host -notin @('127.0.0.1','localhost','::1','[::1]') -or
    $qaUri.UserInfo -or $qaUri.Query -or $qaUri.Fragment -or
    -not $qaUri.AbsolutePath.EndsWith('/')) {
    throw 'Expected an authenticated loopback VM service URI forwarded by the operator.'
}
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $repo ('.logs/offline_device_qa/' + [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss_fff'))
}
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$null = New-Item -ItemType Directory -Path $OutputDirectory -Force
$logPath = Join-Path $OutputDirectory 'driver_sanitized.txt'
$utf8 = [Text.UTF8Encoding]::new($false)
$previousOutput = [Environment]::GetEnvironmentVariable('NEXO_OFFLINE_QA_OUTPUT', 'Process')
[Environment]::SetEnvironmentVariable('NEXO_OFFLINE_QA_OUTPUT', $OutputDirectory, 'Process')
$driveArguments = @('drive','--profile','--target','integration_test/offline_download_device_test.dart',
    '--driver','tooling/offline_download_device_driver.dart','--no-pub','--no-dds',
    '--keep-app-running','--use-existing-app',$qaUri.AbsoluteUri,'-d',$Serial)
Push-Location -LiteralPath $repo
try {
    $oldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $flutterCommand.Source @driveArguments 2>&1 | ForEach-Object {
        # Includes the VM authentication path: never persist or echo raw URIs.
        $safe = [regex]::Replace([string]$_, '(?i)\b(?:https?|wss?)://[^\s<>"'']+', '[URL REDACTED]')
        [IO.File]::AppendAllText($logPath, $safe + [Environment]::NewLine, $utf8)
        Write-Output $safe
    }
    $qaExit = $LASTEXITCODE
    $ErrorActionPreference = $oldPreference
    if ($qaExit -ne 0) { throw "Offline Android integration failed; sanitized report: $OutputDirectory" }
    Write-Output "Offline Android integration passed; report: $OutputDirectory"
}
finally {
    Pop-Location
    [Environment]::SetEnvironmentVariable('NEXO_OFFLINE_QA_OUTPUT', $previousOutput, 'Process')
}
