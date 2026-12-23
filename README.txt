Gemini Proxy Fix — Windows 11 / Windows PowerShell 5.1

INSTALL
1. Install and start AI Unlocker: https://github.com/confeden/Antigravity
2. Connect Karing, Hoss, or another client with a local HTTP/mixed proxy.
3. Extract the archive and run Install.cmd. To update an existing copy, exit
   the tray app before running the installer.
4. Open the tray menu by left-click or right-click. Save the actual HTTP
   proxy address and port, then select Check connection or Restore proxy.
5. The built-in About / guide window includes Karing and Hoss instructions.

POWERSHELL SIGNATURE ERROR
If RemoteSigned blocks downloaded unsigned scripts, verify the release source
and SHA-256 digest. Install.cmd lists the affected application files and asks
you to type YES before unblocking them. You may cancel without changes.
Alternatively, unblock the verified ZIP in Properties before extracting it,
or open PowerShell in the extracted folder and run:
Unblock-File -LiteralPath '.\proxy-recovery-tray.ps1', '.\github-update.ps1'
AllSigned or Restricted policies require administrator-approved installation.
Check Get-ExecutionPolicy -List. The installer never changes the policy.

LANGUAGE
Auto (Windows) detects the OS display language (Russian or English fallback).
Select Language / Язык → Auto, English or Русский to change it at any time.

UPDATES
Releases are checked at launch. Updates are offered, never forced; archives
are verified against GitHub's SHA-256 digest before installation. Proxy and
language settings remain unchanged. No token is required for public releases.
The startup task and GUI launcher are created in %LOCALAPPDATA%\AGUnlocker.
It is safe to remove the extracted installer folder after installation.

LOG
Open log uses Notepad++ 8.4.1+ with Monitoring (tail -f) where available;
otherwise it opens Windows Notepad. Older Notepad++ versions require manual
activation of View → Monitoring (tail -f).

The app performs no periodic network repair; repairs are manual.
HTTP 401 confirms API reachability without confirming account sign-in.
The utility does not replace a VPN and supports local HTTP/mixed proxies only.
22 static structure checks passed. Windows runtime tests of the installer,
language controls and update cycle are still required.

РУССКИЙ: распакуй архив, запусти Install.cmd. Настрой язык через Language /
Язык, адрес HTTP-прокси — в меню трея. Инструкция для Karing и Hoss внутри.

Если при RemoteSigned нет цифровой подписи, проверьте источник и архив,
затем подтвердите разблокировку в Install.cmd, введя YES. При AllSigned или
Restricted обратитесь к администратору. Политика Windows не изменяется.
