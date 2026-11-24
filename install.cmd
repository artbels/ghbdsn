@echo off
rem Installs LayoutFixer from this folder (no download). See install.ps1 for what it does.
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 '%~dp0install.ps1'))) -Source '%~dp0.' %*"
pause
