@echo off
rem Removes LayoutFixer installed in this folder. See uninstall.ps1 for what it does.
copy /y "%~dp0uninstall.ps1" "%TEMP%\layoutfixer-uninstall.ps1" >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 (Join-Path $env:TEMP 'layoutfixer-uninstall.ps1')))) -Dir '%~dp0.' %*" & del "%TEMP%\layoutfixer-uninstall.ps1" & pause & exit /b
