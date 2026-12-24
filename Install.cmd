@echo off
setlocal DisableDelayedExpansion
set "GEMINI_FIX_INSTALL_DIR=%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $policy = Get-ExecutionPolicy; $scopes = @(Get-ExecutionPolicy -List); $defaultScope = ($policy -eq 'Restricted' -and @($scopes | Where-Object { $_.ExecutionPolicy -ne 'Undefined' }).Count -eq 0); if ($policy -in @('AllSigned','Restricted') -and -not $defaultScope) { Write-Host ('Installation blocked by explicit PowerShell policy: ' + $policy); Write-Host 'This release is unsigned. Consult your administrator; no policy will be changed.'; exit 1 }; $files = @('proxy-recovery-tray.ps1','github-update.ps1') | ForEach-Object { Join-Path $env:GEMINI_FIX_INSTALL_DIR $_ }; foreach ($file in $files) { if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw ('Missing required file: ' + $file) } }; if ($defaultScope) { Write-Host 'Windows has the default Restricted policy (all scopes Undefined).'; Write-Host 'Allow RemoteSigned only for Gemini Proxy Fix processes; no user or machine policy will be changed.'; Write-Host 'Review the code and verify the official release first.'; if ((Read-Host 'Allow process-only RemoteSigned? Type YES to continue') -cne 'YES') { exit 1 } }; if ($policy -eq 'RemoteSigned' -or $defaultScope) { $blocked = @($files | Where-Object { Get-Item -LiteralPath $_ -Stream Zone.Identifier -ErrorAction SilentlyContinue }); if ($blocked.Count) { Write-Host 'Windows marked these unsigned scripts as downloaded from the Internet:'; $blocked | ForEach-Object { Write-Host $_ }; Write-Host 'Review the code and verify the official release at https://github.com/Kelltomal/Gemini-Proxy-Fix/releases first.'; if ((Read-Host 'Trust these files and unblock them? Type YES to continue') -cne 'YES') { Write-Host 'Installation cancelled. No files were unblocked.'; exit 1 }; foreach ($file in $blocked) { Unblock-File -LiteralPath $file -ErrorAction Stop } } }; if($defaultScope) { exit 10 }; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 11 goto failed
if errorlevel 10 goto scoped
if errorlevel 1 goto failed
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "%~dp0proxy-recovery-tray.ps1" -Mode Install
goto finish
:scoped
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -STA -File "%~dp0proxy-recovery-tray.ps1" -Mode Install -AllowDefaultPolicy
:finish
if errorlevel 1 goto failed
exit /b 0
:failed
echo Installation failed. See the error above and README.txt.
pause
exit /b 1
