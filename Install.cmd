@echo off
setlocal DisableDelayedExpansion
set "GEMINI_FIX_INSTALL_DIR=%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $policy = Get-ExecutionPolicy; if ($policy -in @('AllSigned','Restricted')) { Write-Host ('Installation blocked by PowerShell policy: ' + $policy); Write-Host 'This release is unsigned. Consult your administrator; no policy will be changed.'; exit 1 }; $files = @('proxy-recovery-tray.ps1','github-update.ps1') | ForEach-Object { Join-Path $env:GEMINI_FIX_INSTALL_DIR $_ }; foreach ($file in $files) { if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw ('Missing required file: ' + $file) } }; if ($policy -eq 'RemoteSigned') { $blocked = @($files | Where-Object { Get-Item -LiteralPath $_ -Stream Zone.Identifier -ErrorAction SilentlyContinue }); if ($blocked.Count) { Write-Host 'Windows marked these unsigned scripts as downloaded from the Internet:'; $blocked | ForEach-Object { Write-Host $_ }; Write-Host 'Review the code and verify the official release at https://github.com/Kelltomal/Gemini-Proxy-Fix/releases first.'; if ((Read-Host 'Trust these files and unblock them? Type YES to continue') -cne 'YES') { Write-Host 'Installation cancelled. No files were unblocked.'; exit 1 }; foreach ($file in $blocked) { Unblock-File -LiteralPath $file -ErrorAction Stop } } }; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
  pause
  exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "%~dp0proxy-recovery-tray.ps1" -Mode Install
if errorlevel 1 (
  echo Installation failed. See README.txt for troubleshooting.
  pause
  exit /b 1
)
exit /b 0
