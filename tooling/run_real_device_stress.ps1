# Compatibility entry point. Saved account, explicit safe update, attach only.
& (Join-Path $PSScriptRoot 'run_saved_device_integration.ps1') @args
exit $LASTEXITCODE