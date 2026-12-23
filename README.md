# Gemini Proxy Fix

[![Latest release](https://img.shields.io/github/v/release/Kelltomal/Gemini-Proxy-Fix)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest)
[![Windows](https://img.shields.io/badge/platform-Windows%2011-0078D4)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases)

A small Windows tray utility for checking and repairing the local HTTP proxy connection between a VPN client, AI Unlocker, and Gemini. It starts at Windows sign-in, does not leave a console window open, and performs repairs only on request.

## Requirements

- Windows 11 with Windows PowerShell 5.1.
- AI Unlocker installed and running.
- A VPN client with a working local HTTP or mixed proxy, such as Karing or Hoss.
- An internet connection for GitHub release checks.

This utility is not a VPN, does not supply API credentials, and does not guarantee account sign-in. SOCKS-only and TUN-only setups without a local HTTP proxy are not supported.

## Install

1. Download the installer ZIP from [the latest release](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest). Do not use the automatic source-code ZIP.
2. Extract it and run `Install.cmd`.
3. Connect your VPN client and start AI Unlocker.
4. Open the tray menu, enter the actual local HTTP proxy address (e.g. `127.0.0.1:3067`), and select **Save proxy**.
5. Select **Check connection**, then **Restore proxy** if needed.

Both left-click and right-click open the tray menu. The built-in guide provides separate instructions for Karing and Hoss. If Notepad++ is available, the log opens in live monitoring mode; otherwise, Windows Notepad is used.

### Language

Initial language selection follows the Windows display language: Russian for a Russian UI, English otherwise. In the tray menu select **Language → Auto (Windows) / English / Русский**. The choice is applied immediately and persists between launches and updates.

## Updates

The app checks [GitHub Releases](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases) at startup. When a newer stable release is available, select **Update** or **Later**. The app checks the downloaded ZIP's SHA-256 digest provided by GitHub before applying the release. The selected proxy and language remain unchanged.

The release source is preconfigured in GitHub distribution archives; clients do not need access tokens. You can manually check for updates or change/disable the source from the tray menu.

## Release a new version

After making and testing the changes on Windows, commit your files and push a new version tag:

```bash
git add .
git commit -m "Describe changes"
git push origin main
git tag v1.8.2
git push origin v1.8.2
```

GitHub Actions runs the structure checks, builds the tagged release package, and publishes it as a GitHub Release. Use a new semantic version for each release. The next launch of an installed copy offers the update.

The digest protects download integrity, not a compromised repository account; keep GitHub account access and release permissions secure. Updates do not run without the user's confirmation.

## Русский

Скачайте архив из [Releases](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest), распакуйте и запустите `Install.cmd`. В трее откройте «Язык / Language» и выберите нужный язык. Для работы необходимы AI Unlocker и локальный HTTP/mixed-прокси VPN-клиента. Инструкция для Karing и Hoss доступна внутри приложения.
