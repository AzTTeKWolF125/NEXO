@echo off
setlocal
set "LOG=%TEMP%\nexo_install.log"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install_nexo.ps1" > "%LOG%" 2>&1
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
  powershell.exe -NoProfile -Command "Add-Type -AssemblyName PresentationFramework; [System.Windows.MessageBox]::Show('No se pudo instalar NEXO. Revise: %LOG%', 'NEXO Installer', 'OK', 'Error') | Out-Null"
)
exit /b %RESULT%
