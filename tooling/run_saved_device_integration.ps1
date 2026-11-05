param(
  [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9._:-]+$')][string]$Serial,
  [string]$OutputDirectory,
  [ValidateSet('debug','profile')][string]$Mode='profile',
  [switch]$AttachOnly,
  [string]$Apk,
  [switch]$InstallInPlace,
  [string]$AdbPath=(Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'),
  [string]$FlutterPath='flutter'
)
# Saved DEV account only. Builds and credential provisioning are separate.
# Flutter only attaches; its package installer is never entered.
$ErrorActionPreference='Stop'
$taskRoot=Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $taskRoot
$taskPackage='com.nexo.player.dev'
$taskUtf8=[Text.UTF8Encoding]::new($false)
if(-not $OutputDirectory){$OutputDirectory=Join-Path $taskRoot ('.logs\stability_'+[DateTime]::UtcNow.ToString('yyyyMMdd')+'\integration_'+[DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss'))}
$OutputDirectory=[IO.Path]::GetFullPath($OutputDirectory)
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$taskLog=Join-Path $OutputDirectory 'integration_sanitized.log'
function Protect-QaText([string]$Text){
  $safe=[regex]::Replace($Text,'(?i)\b(?!file:)[a-z][a-z0-9+.-]*:(?:\\?/){2}[^\s<>"'']+','[URL REDACTED]')
  $safe=[regex]::Replace($safe,'(?i)\bhttps?%3a(?:%2f){2}[^\s<>"'']+','[URL REDACTED]')
  $safe=[regex]::Replace($safe,'(?i)/(live|movie|series)/[^/\s"'']+/[^/\s"'']+','/$1/[REDACTED]/[REDACTED]')
  $safe=[regex]::Replace($safe,'(?i)(?:proxy-)?authorization\s*[:=]\s*(?:Basic|Bearer)\s+[^\s,;]+','Authorization: [REDACTED]')
  return [regex]::Replace($safe,'(?i)((?:username|password|passwd|token|api[_-]?key|authorization)["'']?\s*[:=]\s*["'']?)[^\s&,;"''}\]]+','$1[REDACTED]')
}
function Write-QaLog([string]$Text){
  $safe=Protect-QaText $Text
  [IO.File]::AppendAllText($taskLog,$safe+[Environment]::NewLine,$taskUtf8)
  Write-Output $safe
}
function Invoke-QaAdb([string[]]$Arguments){
  $previous=$ErrorActionPreference;$ErrorActionPreference='Continue'
  $text=& $AdbPath -s $Serial @Arguments 2>&1
  $code=$LASTEXITCODE;$ErrorActionPreference=$previous
  return [pscustomobject]@{ExitCode=$code;Text=($text -join [Environment]::NewLine)}
}
function Assert-QaAdb($Result,[string]$Operation){
  if($Result.ExitCode -ne 0){throw ($Operation+': '+(Protect-QaText $Result.Text))}
}
$taskStart=[DateTime]::UtcNow.ToString('o')
$taskForwardPort=$null;$taskPid=$null;$taskExit=1;$taskStatus='runner_failed'
try{
  Write-QaLog "NEXO_QA runner=existing_app startUtc=$taskStart mode=$Mode"
  if($InstallInPlace){
    if(-not $Apk -or -not(Test-Path -LiteralPath $Apk -PathType Leaf)){throw 'An explicitly selected APK is required'}
    $taskAapt=Join-Path (Split-Path (Split-Path $AdbPath -Parent) -Parent) 'build-tools\36.0.0\aapt.exe'
    $taskBadging=(& $taskAapt dump badging $Apk 2>&1)-join [Environment]::NewLine
    if($LASTEXITCODE -ne 0 -or $taskBadging -notmatch "package: name='com\.nexo\.player\.dev'"){throw 'APK is not the DEV application'}
    $taskInstall=Invoke-QaAdb @('install','-r','-t',[IO.Path]::GetFullPath($Apk))
    if($taskInstall.ExitCode -ne 0 -or $taskInstall.Text -match '(?i)\bFailure\b|INSTALL_FAILED_' -or $taskInstall.Text -notmatch '(?m)^Success\s*$'){
      throw ('In-place update failed safely; no deletion fallback: '+(Protect-QaText $taskInstall.Text))
    }
    Write-QaLog ('NEXO_QA updateInPlace=success apkSha256='+(Get-FileHash -LiteralPath $Apk -Algorithm SHA256).Hash)
  }elseif($Apk){throw 'An APK alone does not authorize installation; use -InstallInPlace explicitly'}
  $taskInstalled=Invoke-QaAdb @('shell','pm','path',$taskPackage)
  Assert-QaAdb $taskInstalled 'Check DEV package'
  if($taskInstalled.Text -notmatch '^package:'){throw 'DEV is not installed'}
  if(-not $AttachOnly){
    Assert-QaAdb (Invoke-QaAdb @('shell','input','keyevent','224')) 'Wake test device'
    Assert-QaAdb (Invoke-QaAdb @('shell','am','force-stop',$taskPackage)) 'Stop previous DEV process'
    $taskLaunch=Invoke-QaAdb @('shell','am','start','-a','android.intent.action.MAIN','-n',"$taskPackage/com.nexo.player.MainActivity",'--ez','start-paused','true')
    Assert-QaAdb $taskLaunch 'Start installed harness'
    if($taskLaunch.Text -match '(?im)^Error:|unable to resolve Intent'){throw 'Android could not launch the DEV harness'}
  }
  $taskDeadline=[DateTime]::UtcNow.AddSeconds(90);$taskDeviceUri=$null
  while([DateTime]::UtcNow -lt $taskDeadline){
    $taskPidRead=Invoke-QaAdb @('shell','pidof',$taskPackage)
    $taskPidText=$taskPidRead.Text.Trim()
    if($taskPidRead.ExitCode -eq 0 -and $taskPidText -match '^\d+$'){
      $taskPid=[int]$taskPidText
      $taskServiceLogs=Invoke-QaAdb @('logcat','-d',('--pid='+$taskPidText),'-v','raw','-s','flutter')
      $taskUris=[regex]::Matches($taskServiceLogs.Text,'(?:Dart VM service is listening on|Observatory listening on)\s+(https?://[^\s]+)')
      if($taskUris.Count){$taskDeviceUri=[uri]$taskUris[$taskUris.Count-1].Groups[1].Value;break}
    }
    Start-Sleep -Milliseconds 500
  }
  if($null -eq $taskDeviceUri){throw 'No VM service from the installed harness within 90 seconds'}
  if($taskDeviceUri.Scheme -ne 'http' -or $taskDeviceUri.Host -notin @('127.0.0.1','localhost','::1','[::1]') -or
      $taskDeviceUri.UserInfo -or $taskDeviceUri.Query -or $taskDeviceUri.Fragment){throw 'Unexpected VM service URI; refusing attachment'}
  $taskForward=Invoke-QaAdb @('forward','tcp:0',('tcp:'+$taskDeviceUri.Port))
  Assert-QaAdb $taskForward 'Forward VM service'
  if($taskForward.Text.Trim() -notmatch '^\d+$'){throw 'Invalid forwarded port'}
  $taskForwardPort=[int]$taskForward.Text.Trim()
  $taskHostUri=[UriBuilder]::new($taskDeviceUri);$taskHostUri.Host='127.0.0.1';$taskHostUri.Port=$taskForwardPort
  # Authentication path retained in memory only; never print/persist its URI.
  Write-QaLog "NEXO_QA attachedPid=$taskPid forwardedPort=$taskForwardPort"
  $previous=$ErrorActionPreference;$ErrorActionPreference='Continue'
  $taskModeFlag='--'+$Mode
  & $FlutterPath drive --target integration_test/real_device_stress_test.dart --driver tooling/integration_saved_account_driver.dart `
    -d $Serial --no-pub --no-dds --keep-app-running $taskModeFlag --use-existing-app $taskHostUri.Uri.AbsoluteUri 2>&1 | ForEach-Object{Write-QaLog ([string]$_)}
  $taskExit=$LASTEXITCODE;$ErrorActionPreference=$previous
  $taskStatus=if($taskExit -eq 0){'passed'}else{'test_failed'}
}catch{
  Write-QaLog ('NEXO_QA runnerError='+$_.Exception.Message)
}finally{
  if($null -ne $taskForwardPort){$null=Invoke-QaAdb @('forward','--remove',('tcp:'+$taskForwardPort))}
  [IO.File]::WriteAllText((Join-Path $OutputDirectory 'result.json'),(@{startUtc=$taskStart;endUtc=[DateTime]::UtcNow.ToString('o');status=$taskStatus;exitCode=$taskExit;package=$taskPackage;serial=$Serial;mode=$Mode;processId=$taskPid;keepAppRunning=$true;flutterConnection='use_existing_app';installer='explicit_adb_in_place_only'}|ConvertTo-Json),$taskUtf8)
}
exit $taskExit
