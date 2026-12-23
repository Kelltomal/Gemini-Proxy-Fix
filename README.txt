Gemini Proxy Fix — Windows 11 / Windows PowerShell 5.1

INSTALL
1. Install and start AI Unlocker.
2. Connect Karing, Hoss, or another client with a local HTTP/mixed proxy.
3. Extract the archive and run Install.cmd. To update an existing copy, exit
   the tray app before running the installer.
4. Open the tray menu by left-click or right-click. Save the actual HTTP
   proxy address and port, then select Check connection or Restore proxy.
5. The built-in About / guide window includes Karing and Hoss instructions.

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
20 static structure checks passed. Runtime tests of the new language controls
and the update cycle on Windows are still required.

РУССКИЙ: распакуй архив, запусти Install.cmd. Настрой язык через Language /
Язык, адрес HTTP-прокси — в меню трея. Инструкция для Karing и Hoss внутри.
