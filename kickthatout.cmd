@echo off
rem Double-click to run KickThatOut. Extra arguments are passed through, e.g.  kickthatout.cmd -DryRun
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0kickthatout.ps1" %*
echo.
pause
