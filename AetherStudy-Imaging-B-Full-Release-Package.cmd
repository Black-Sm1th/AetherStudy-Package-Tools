@echo off
setlocal
title AetherStudy Imaging B Full Release Package

fltmc.exe >nul 2>&1
if errorlevel 1 (
  echo Requesting administrator privileges...
  set "AETHER_PACKAGE_ENTRY=%~f0"
  powershell.exe -NoLogo -NoProfile -Command "Start-Process -FilePath $env:AETHER_PACKAGE_ENTRY -Verb RunAs -ErrorAction Stop"
  if errorlevel 1 (
    pause
    exit /b 1
  )
  exit /b 0
)

set "PACK_SCRIPT=%~dp0package-all.ps1"
if not exist "%PACK_SCRIPT%" (
  echo Packaging script not found: "%PACK_SCRIPT%"
  pause
  exit /b 1
)

echo Starting clean imaging B (public/internal network choice) release build...
echo This mode rebuilds backend and client and uses maximum compression.
echo.
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PACK_SCRIPT%" -Edition ImagingChoose -Clean
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
  echo Packaging failed with exit code %RESULT%.
) else (
  echo Output directory: "%~dp0output-imaging-b-choose"
)
pause
exit /b %RESULT%
