@echo off
rem Double-click to run adb-debloat. Extra arguments are passed through, e.g.  debloat.cmd -DryRun
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0debloat.ps1" %*
echo.
pause
