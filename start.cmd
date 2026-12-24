@echo off
setlocal
chcp 65001 >nul
pushd "%~dp0" || (
  pause
  exit /b 1
)
set "BILIMUSIC_NODE="
for /f "delims=" %%I in ('where node 2^>nul') do if not defined BILIMUSIC_NODE set "BILIMUSIC_NODE=%%I"
if not defined BILIMUSIC_NODE (
  for %%P in ("%~dp0..") do if /i "%%~nxP"=="projects" if exist "%~dp0..\..\platform\scripts\workspace-layout.json" if exist "%~dp0..\..\platform\scripts\workspace.mjs" (
    for /d %%D in ("%~dp0..\..\local\tools\node-*") do (
      if exist "%%~fD\node.exe" set "BILIMUSIC_NODE=%%~fD\node.exe"
    )
  )
)
if not defined BILIMUSIC_NODE (
  echo Node.js not found. Install Node.js and add it to PATH.
  popd
  pause
  exit /b 1
)
"%BILIMUSIC_NODE%" "scripts\workspace.mjs" launch windows
set "BILIMUSIC_START_EXIT=%ERRORLEVEL%"
popd
if not "%BILIMUSIC_START_EXIT%"=="0" pause
exit /b %BILIMUSIC_START_EXIT%
