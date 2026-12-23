@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "%~dp0proxy-recovery-tray.ps1" -Mode Install
if errorlevel 1 pause
