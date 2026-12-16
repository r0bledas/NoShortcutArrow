@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0NoShortcutArrow.ps1" -Undo
echo.
pause
