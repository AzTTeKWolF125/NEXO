param(
    [string]$FlutterExecutable = 'flutter',
    [ValidateRange(32, 1024)][int]$SizeMiB = 256,
    [ValidateRange(0, 1048576)][int]$FragmentBytes = 0,
    [switch]$ThrottleAfter20Percent,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Label = 'current'
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$stamp = [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss_fff')
$output = Join-Path $repo ".logs/offline_throughput/$stamp`_$Label"
$null = New-Item -ItemType Directory -Path $output -Force
$variables = @{
    NEXO_OFFLINE_BENCHMARK = '1'
    NEXO_OFFLINE_BENCHMARK_MIB = [string]$SizeMiB
    NEXO_OFFLINE_BENCHMARK_SPLIT = [string]$FragmentBytes
    NEXO_OFFLINE_BENCHMARK_THROTTLE = $(if ($ThrottleAfter20Percent) { '1' } else { '0' })
    NEXO_OFFLINE_BENCHMARK_LABEL = $Label
    NEXO_OFFLINE_BENCHMARK_OUTPUT = (Join-Path $output 'result.json')
}
$previous = @{}
foreach ($name in $variables.Keys) {
    $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    [Environment]::SetEnvironmentVariable($name, $variables[$name], 'Process')
}
Push-Location -LiteralPath $repo
try {
    # This is a host-only loopback test. It cannot install apps, reach a media
    # provider, access saved accounts or alter application download directories.
    & $FlutterExecutable test --no-pub test/offline_download_throughput_test.dart -r expanded 2>&1 |
        Tee-Object -FilePath (Join-Path $output 'test.txt')
    if ($LASTEXITCODE -ne 0) { throw "Offline benchmark failed. Local report: $output" }
    $result = Get-Content -LiteralPath (Join-Path $output 'result.json') -Raw | ConvertFrom-Json
    Write-Output ('Completed: {0:N2} MiB/s; cancellation cleanup: {1:N2} ms; SHA verified.' -f
        $result.completionMiBPerSecond, $result.cancelCleanupMs)
    Write-Output "Report: $output"
}
finally {
    Pop-Location
    foreach ($name in $variables.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
}
