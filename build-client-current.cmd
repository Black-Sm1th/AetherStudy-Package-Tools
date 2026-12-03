@echo off
setlocal

set "EDITION=%~1"
if not defined EDITION set "EDITION=Main"

if /i "%EDITION%"=="Main" (
  set "CLIENT_SOURCE=client-source-current"
  set "CLIENT_BUILD=client-build-current"
  set "QMAKE_EDITION_ARG=CONFIG+=product_c CONFIG+=network_public"
) else if /i "%EDITION%"=="ImagingC" (
  set "CLIENT_SOURCE=client-source-imaging-c"
  set "CLIENT_BUILD=client-build-imaging-c"
  set "QMAKE_EDITION_ARG=CONFIG+=product_c CONFIG+=tenant_imaging CONFIG+=network_public"
) else if /i "%EDITION%"=="ImagingChoose" (
  set "CLIENT_SOURCE=client-source-imaging-choose"
  set "CLIENT_BUILD=client-build-imaging-choose"
  set "QMAKE_EDITION_ARG=CONFIG+=product_b CONFIG+=tenant_imaging CONFIG+=network_choose"
) else (
  echo Unsupported client edition: %EDITION%
  echo Expected Main, ImagingC, or ImagingChoose.
  exit /b 2
)

echo Building AetherStudy client edition: %EDITION%
call "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
if errorlevel 1 exit /b %errorlevel%

cd /d "%~dp0"
if not exist "%CLIENT_BUILD%" mkdir "%CLIENT_BUILD%"
cd /d "%CLIENT_BUILD%"

rem Qt 5 and Qt 6 object files are ABI-incompatible. Remove old outputs
rem before qmake so a Qt upgrade cannot link stale Qt 5 objects.
if exist "release" rmdir /s /q "release"
if exist "debug" rmdir /s /q "debug"
if exist "Makefile" del /f /q "Makefile"

rem QMAKE_EDITION_ARG is a fixed, script-defined list of qmake arguments.
"D:\Qt\6.8.3\msvc2022_64\bin\qmake.exe" "..\%CLIENT_SOURCE%\MedClaw.pro" -spec win32-msvc "CONFIG+=release" %QMAKE_EDITION_ARG%
if errorlevel 1 exit /b %errorlevel%

"D:\Qt\Tools\QtCreator\bin\jom\jom.exe" release
if errorlevel 1 exit /b %errorlevel%

rem Deploy Qt 6 runtime DLLs, plugins, QML modules, and WebEngine files beside AetherStudy.exe.
"D:\Qt\6.8.3\msvc2022_64\bin\windeployqt.exe" --release --qmldir "%~dp0%CLIENT_SOURCE%" --no-translations "release\AetherStudy.exe"
exit /b %errorlevel%
