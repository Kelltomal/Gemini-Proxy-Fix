# Gemini Proxy Fix

[![Latest release](https://img.shields.io/github/v/release/Kelltomal/Gemini-Proxy-Fix)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest)
[![Windows](https://img.shields.io/badge/platform-Windows%2011-0078D4)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases)

A small Windows tray utility for checking and repairing the local HTTP proxy connection between a VPN client, AI Unlocker, and Gemini. It starts at Windows sign-in, does not leave a console window open, and supports manual or optional automatic repair.

## Requirements

- Windows 11 with Windows PowerShell 5.1.
- [AI Unlocker (official GitHub repository)](https://github.com/confeden/Antigravity) installed and running. Gemini Proxy Fix is an independent companion utility, not an official AI Unlocker release.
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

### PowerShell: script is not digitally signed

The official release contains unsigned PowerShell scripts. Windows may block
downloaded files under the `RemoteSigned` policy.

- Download the release ZIP from this repository and verify the source and GitHub SHA-256 digest.
- Extract it locally. Run `Install.cmd`. If it detects downloaded scripts under `RemoteSigned`, it lists the two application files and asks for explicit confirmation (`YES`) before unblocking them. You can cancel without changes.
- Alternatively, after verifying the ZIP, right-click it → **Properties → Unblock → Apply**, then extract again. If already extracted, open PowerShell in that folder and run:

```powershell
Unblock-File -LiteralPath '.\proxy-recovery-tray.ps1', '.\github-update.ps1'
```

This changes only those files, not the execution policy. If the policy is
`AllSigned` or `Restricted`, the installer stops; contact your administrator
for an approved signed installation. Check your policy with
`Get-ExecutionPolicy -List`. See [Microsoft's guidance](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1).
No global policy changes are made.

### Automatic checks and repair

Enable **Auto-check and repair (1 min)** in the tray menu. It is off by default
and your choice is saved locally across restarts and updates. While enabled,
the tray checks the connection every minute and attempts the guarded repair
only if the selected upstream is reachable but the AI Unlocker route fails
or differs from your saved selection. Healthy connections are not restarted.
A missing VPN or unavailable upstream does not change AI Unlocker settings.

Automatic checks skip other active connection or update operations, update
the tray status and journal, and do not show a notification every minute.
Clear the checkbox to stop future checks; an already-running repair finishes
normally. No recurring Windows scheduled task is created.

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
git tag v1.8.4
git push origin v1.8.4
```

GitHub Actions runs the structure checks, builds the tagged release package, and publishes it as a GitHub Release. Use a new semantic version for each release. The next launch of an installed copy offers the update.

The digest protects download integrity, not a compromised repository account; keep GitHub account access and release permissions secure. Updates do not run without the user's confirmation.

## Русский

Скачайте архив из [Releases](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest), распакуйте и запустите `Install.cmd`. В трее откройте «Язык / Language» и выберите нужный язык. Для работы необходимы [AI Unlocker (GitHub)](https://github.com/confeden/Antigravity) и локальный HTTP/mixed-прокси VPN-клиента. Инструкция для Karing и Hoss доступна внутри приложения.

Если PowerShell сообщает об отсутствии цифровой подписи при политике `RemoteSigned`, проверьте архив и источник, затем подтвердите разблокировку двух файлов в `Install.cmd` (введите `YES`). Можно также разблокировать проверенный ZIP в его свойствах до распаковки. При `AllSigned` или `Restricted` установка остановится; обратитесь к администратору. Политика безопасности не изменяется.

В меню трея можно включить «Автопроверка и восстановление (1 мин)». По умолчанию выключено. При недоступном внешнем HTTP-прокси настройки не изменяются; при успешной проверке перезапуска нет. Снимите галочку, чтобы остановить автопроверку.
