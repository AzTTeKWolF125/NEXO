param(
  [ValidateSet('all', 'webos', 'tizen')][string]$Platform = 'all',
  [string]$TizenProfile = $env:NEXO_TIZEN_PROFILE,
  [string]$TizenCli = 'C:\tizen-studio\tools\ide\bin\tizen.bat',
  [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$clientRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$packageRoot = Join-Path $clientRoot 'packages'
$supportRoot = Join-Path $packageRoot 'soporte'
$distRoot = Join-Path $clientRoot 'dist'
$buildStart = [DateTime]::UtcNow
$results = [System.Collections.Generic.List[object]]::new()
$blocked = $false
Push-Location -LiteralPath $clientRoot
try {
  if (-not $SkipBuild) {
    & node (Join-Path $PSScriptRoot 'build.cjs')
    if ($LASTEXITCODE -ne 0) { throw 'El build estático falló.' }
  }
  New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
  $version = (Get-Content -LiteralPath (Join-Path $clientRoot 'package.json') -Raw | ConvertFrom-Json).version
  if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Versión de paquete inválida.' }

  if ($Platform -in @('all', 'webos')) {
    $aresPackage = Join-Path $clientRoot 'node_modules\.bin\ares-package.cmd'
    $aresConfig = Join-Path $clientRoot 'node_modules\.bin\ares-config.cmd'
    if (-not (Test-Path -LiteralPath $aresPackage)) {
      $blocked = $true
      $results.Add(@{ platform = 'webos'; status = 'blocked-cli-missing'; note = 'Ejecutar npm ci. Se requiere @webos-tools/cli.' })
    } else {
      $previousProfile = $null
      try {
        $profileOutput = (& $aresConfig --profile-details 2>&1 | Out-String)
        if ($profileOutput -match 'Current profile set to (tv|ose|signage|apollo)') { $previousProfile = $Matches[1] }
        if ($previousProfile -ne 'tv') {
          & $aresConfig --profile tv
          if ($LASTEXITCODE -ne 0) { throw 'No se pudo seleccionar perfil webOS TV.' }
        }
        & $aresPackage (Join-Path $distRoot 'webos') --no-minify --outdir $packageRoot
        if ($LASTEXITCODE -ne 0) { throw 'ares-package falló.' }
        $ipkFiles = @(Get-ChildItem -LiteralPath $packageRoot -File -Filter '*.ipk' | Where-Object { $_.LastWriteTimeUtc -ge $buildStart.AddSeconds(-2) })
        if ($ipkFiles.Count -eq 0) { throw 'ares-package no produjo IPK nuevo.' }
        foreach ($file in $ipkFiles) {
          $results.Add(@{ platform = 'webos'; file = $file.Name; sha256 = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant(); status = 'development-ipk'; physicalInstallationTested = $false; storePublished = $false })
        }
      } catch {
        $blocked = $true
        $results.Add(@{ platform = 'webos'; status = 'blocked-package-error'; note = $_.Exception.Message })
        Write-Warning $_.Exception.Message
      } finally {
        if ($previousProfile -and $previousProfile -ne 'tv') { & $aresConfig --profile $previousProfile | Out-Null }
      }
    }
  }

  if ($Platform -in @('all', 'tizen')) {
    # SDK writes public signatures and .manifest.tmp into its input directory.
    # Remove only confirmed generated files before making the UNSIGNED archive,
    # including when packaging the same completed build with -SkipBuild again.
    $cleanupCode = "const b = require('./tools/build.cjs'); const p = require('./tools/output-policy.cjs'); p.cleanOutput(require('node:path').join(b.dist, 'tizen'), b.allowedOutputFor('tizen'));"
    & node -e $cleanupCode
    if ($LASTEXITCODE -ne 0) { throw 'La salida Tizen contiene archivos desconocidos; se conservan y no se empaquetan.' }
    New-Item -ItemType Directory -Path $supportRoot -Force | Out-Null
    $sourceArchive = Join-Path $supportRoot 'nexo-tizen-source-UNSIGNED.zip'
    $sourceArchiveLabel = 'soporte/nexo-tizen-source-UNSIGNED.zip'
    # A source archive is deliberately NOT given the .wgt extension.
    Compress-Archive -LiteralPath (Join-Path $distRoot 'tizen') -DestinationPath $sourceArchive -Force
    if (-not (Test-Path -LiteralPath $TizenCli)) {
      $blocked = $true
      $results.Add(@{ platform = 'tizen'; status = 'blocked-cli-missing'; sourceArchive = $sourceArchiveLabel; installable = $false })
    } else {
      try {
        $profileNames = (& $TizenCli security-profiles list 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw 'No fue posible consultar nombres de perfiles de firma.' }
        if (-not $TizenProfile -or $profileNames -notmatch ('(?m)^' + [regex]::Escape($TizenProfile) + '\s')) {
          throw 'Falta perfil Samsung TV existente. Crear/importar en Certificate Manager con cuenta y DUID; ejecutar con -TizenProfile NOMBRE. No se crean certificados automáticamente.'
        }
        & $TizenCli package -t wgt -s $TizenProfile -o $packageRoot -- (Join-Path $distRoot 'tizen') | ForEach-Object {
          if ($_ -match '(?i)(author cert|distributor.*certificate)') { Write-Output 'SDK: certificado existente seleccionado (ruta omitida).' }
          else { Write-Output $_ }
        }
        if ($LASTEXITCODE -ne 0) { throw 'La firma/empaquetado de Tizen falló. Revisar vigencia, tipo TV y DUID en Certificate Manager.' }
        $widgets = @(Get-ChildItem -LiteralPath $packageRoot -File -Filter 'NEXO.wgt' | Where-Object { $_.LastWriteTimeUtc -ge $buildStart.AddSeconds(-2) })
        if ($widgets.Count -eq 0) { throw 'Tizen CLI no produjo un WGT nuevo.' }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        foreach ($file in $widgets) {
          $archive = [System.IO.Compression.ZipFile]::OpenRead($file.FullName)
          $certificateValidity = [System.Collections.Generic.List[object]]::new()
          try {
            $entries = @($archive.Entries | ForEach-Object { $_.FullName })
            if ('author-signature.xml' -notin $entries -or 'signature1.xml' -notin $entries) { throw 'El WGT carece de firmas esperadas; no se entrega como instalable.' }
            foreach ($signatureName in @('author-signature.xml', 'signature1.xml')) {
              $reader = [System.IO.StreamReader]::new($archive.GetEntry($signatureName).Open())
              try {
                [xml]$signatureXml = $reader.ReadToEnd()
                $publicCertificates = $signatureXml.SelectNodes("//*[local-name()='X509Certificate']")
                if ($publicCertificates.Count -eq 0) { throw 'Firma sin certificado público incrustado.' }
                foreach ($certificateNode in $publicCertificates) {
                  $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($certificateNode.InnerText))
                  try {
                    $timeValid = [DateTime]::UtcNow -ge $certificate.NotBefore.ToUniversalTime() -and [DateTime]::UtcNow -le $certificate.NotAfter.ToUniversalTime()
                    if (-not $timeValid) { throw 'Un certificado del WGT está fuera de su periodo de validez.' }
                    $certificateValidity.Add(@{ signature = $signatureName; notBeforeUtc = $certificate.NotBefore.ToUniversalTime().ToString('o'); notAfterUtc = $certificate.NotAfter.ToUniversalTime().ToString('o'); timeValid = $true })
                  } finally { $certificate.Dispose() }
                }
              } finally { $reader.Dispose() }
            }
          } finally { $archive.Dispose() }
          $widgetName = 'NEXO_TV_' + $version.Replace('.', '_') + '.wgt'
          $versionedWidget = Move-Item -LiteralPath $file.FullName -Destination (Join-Path $packageRoot $widgetName) -Force -PassThru
          $results.Add(@{ platform = 'tizen'; file = $versionedWidget.Name; sha256 = (Get-FileHash -LiteralPath $versionedWidget.FullName -Algorithm SHA256).Hash.ToLowerInvariant(); status = 'sdk-signed-wgt'; certificateTimeValidity = $certificateValidity.ToArray(); tvTrustAndDuidVerified = $false; physicalInstallationTested = $false; requiresMatchingDuid = $true; storePublished = $false })
        }
      } catch {
        $blocked = $true
        $results.Add(@{ platform = 'tizen'; status = 'blocked-signing-or-package'; note = $_.Exception.Message; sourceArchive = $sourceArchiveLabel; installable = $false })
        Write-Warning $_.Exception.Message
      }
    }
  }
  $report = @{ generatedUtc = [DateTime]::UtcNow.ToString('o'); nodeVersion = (& node --version); qualification = 'No TV física; no publicación. Firma no equivale a instalación comprobada.'; results = $results.ToArray() }
  $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $packageRoot 'build-report.json') -Encoding UTF8
  $results | ForEach-Object { Write-Output ($_.platform + ': ' + $_.status + $(if ($_.file) { ' -> ' + $_.file } else { '' })) }
} finally { Pop-Location }
if ($blocked) { exit 2 }
