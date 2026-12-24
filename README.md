# Gemini Proxy Fix

**English** · [Русский](README.ru.md)

[![Latest release](https://img.shields.io/github/v/release/Kelltomal/Gemini-Proxy-Fix)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest)
[![Windows](https://img.shields.io/badge/Windows-11-0078D4)](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)](https://learn.microsoft.com/powershell/)
[![Checks](https://github.com/Kelltomal/Gemini-Proxy-Fix/actions/workflows/release.yml/badge.svg)](https://github.com/Kelltomal/Gemini-Proxy-Fix/actions/workflows/release.yml)

A lightweight Windows tray companion for **[AI Unlocker](https://github.com/confeden/Antigravity)**. Check and repair the connection between your local HTTP proxy, AI Unlocker DNS, and the Gemini API without opening a terminal.

[**Download the latest release**](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest) · [Report a problem](https://github.com/Kelltomal/Gemini-Proxy-Fix/issues) · [Contributing](CONTRIBUTING.md)

## Interface

![Illustrative preview of the Gemini Proxy Fix tray menu and diagnostics window](preview.svg)

*Illustrative interface preview using sample diagnostic data, not a live connection or a Windows screenshot.*

## Version 2.0

The diagnostics dashboard combines status, route/IP, history, filterable events and installed-component self-check. One-minute automatic checks remain opt-in; at most three automated repair opportunities per rolling hour prevent restart loops. Observed outage intervals are recorded, and read-only workers have a watchdog while potentially mutating repairs are never killed by it. Setup verifies a fresh tray-ready marker. Skip an individual update or roll back to the previous verified release.

**New:** [MCP setup and security](MCP.md) · [AI skill](SKILL.md). The optional local stdio adapter uses a randomly generated DPAPI-encrypted key; separate repair permission is off by default. No network listener.

## Features

| Tool | What it does |
|---|---|
| Connection check | Separates the upstream HTTP proxy, AI Unlocker listener, and Google API response. Shows HTTP status and request time. |
| Restore proxy | Rechecks the upstream before changing AI Unlocker settings; only restarts the DNS task when necessary. |
| Proxy profiles | Save separate Karing, Hoss and custom HTTP/mixed endpoints and switch from the tray. |
| Automatic recovery | Optional checks every minute, plus after network changes and resume. Failed repairs back off for 2, 4, 8, and at most 15 minutes. |
| Diagnostics and statistics | Last check, outage episodes, repair attempts, confirmed recoveries, and the next retry. |
| Stability history | 24-hour and 7-day charts of observed availability and HTTP latency, with failure reasons. |
| Tray notifications | Routine checks and recoveries are silent. One critical alert per outage after three consecutive unsuccessful repairs. |
| Route inspection | On-demand IP, country flag with copy, and Google API HTTP latency through both proxies. |
| Compatibility and conflicts | Check AI Unlocker settings schema and listening-port ownership; block repairs on unsupported settings or conflicts. |
| Diagnostic export | Save a redacted JSON report, excluding IP addresses, process names/PIDs, paths, logs and credentials. |
| Rollback | Select the previous verifiable stable GitHub release and confirm the downgrade. |
| Log | Opens Notepad++ in monitoring mode if available; falls back to Windows Notepad. |
| Updates and language | GitHub release checks on startup, SHA-256 verification, and English/Russian UI with automatic language selection. |

This project is independent from AI Unlocker and does not provide VPN services or Google API credentials. HTTP 401 demonstrates reachability, not successful account authentication.

## Requirements

- Windows 11 and Windows PowerShell 5.1.
- [AI Unlocker](https://github.com/confeden/Antigravity) installed and running.
- A VPN client with a local HTTP or mixed proxy, such as Karing or Hoss. SOCKS-only and TUN-only without HTTP proxy are not supported.
- Internet access for GitHub release checks.

## Installation

1. Open [Releases](https://github.com/Kelltomal/Gemini-Proxy-Fix/releases/latest) and download the **Setup EXE** (recommended) or installer ZIP, not the automatic source-code archive. The EXE offers Install and Uninstall and is unsigned; verify the release digest before running. It does not change persistent PowerShell execution policies; a process-only option is offered if the default is Restricted.
2. Extract the full ZIP to a local folder.
3. If an older copy is running, choose **Exit** from its tray menu. Run `Install.cmd`.
4. The app installs its launcher and an interactive logon task for the current Windows user. No recurring scheduled task is created.
5. Connect your VPN client, start AI Unlocker, and open the Gemini Proxy Fix tray menu with either mouse button.

You can delete the extracted installer folder after installation.

### If PowerShell says the script is not digitally signed

The package contains unsigned scripts. Under `RemoteSigned`, Windows may block downloaded scripts. Verify the release source and SHA-256 digest first. The installer lists affected application scripts and asks you to type `YES` before unblocking them. You can cancel without changes.

Alternatively, right-click the verified ZIP → **Properties → Unblock → Apply**, then extract again. If already extracted, open PowerShell in that folder:

```powershell
Unblock-File -LiteralPath '.\proxy-recovery-tray.ps1', '.\github-update.ps1'
```

If all five PowerShell execution-policy scopes are Undefined and Windows defaults to Restricted, Setup 2.0.1 asks to use RemoteSigned in Proxy Fix processes only. It records consent locally; it does not change Windows user or machine policy. If AllSigned or Restricted is explicitly configured, the installer stops. Contact your administrator for an approved installation. Check your policy with `Get-ExecutionPolicy -List`. [Microsoft's guidance](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1). The installer does not change persistent execution policy or Group Policy.

## Configure your VPN client

### Karing

1. Connect the VPN in Karing and locate its enabled HTTP/mixed proxy port.
2. In Fix, select **Proxy profile → Karing**, enter `127.0.0.1:3067` or your actual HTTP port, then select **Save proxy**.
3. Launch AI Unlocker. Select **Check connection**, then **Restore proxy** if needed.

### Hoss

Use the same steps, but select **Proxy profile → Hoss** and enter its actual local HTTP/mixed proxy address and port. The port depends on your configuration. Do not select a SOCKS-only port. The built-in **About / guide** explains both clients. Select **Custom** for other clients. Profiles retain their addresses separately; choosing a profile selects the local endpoint, not a VPN server. Restore proxy applies the selection through the existing guarded recovery (or enable automatic mode). Existing saved addresses are preserved.

## Automatic mode and diagnostics

Check **Auto-check and repair (1 min)** in the tray menu. This is off by default and persists across launches. Every minute, and shortly after Windows detects a network change or resumes from sleep, the app checks all available stages; when the upstream is healthy but the local route fails, it attempts recovery. A stopped service or unreachable upstream is not restarted by automatic repair. Failed attempts are spaced 2 → 4 → 8 → 15 minutes apart while checks continue every minute. Healthy checks clear the backoff. Manual repair remains available.

Open **Diagnostics and statistics** for a snapshot of the latest check. The three stage indicators are independent. “ms” measures total HTTP request time, not ICMP ping. Outages count transitions to an unhealthy connection rather than repeated checks; a confirmed recovery is counted only if an unhealthy route is successfully repaired and passes a follow-up check.

Open **Stability history** for 24 hourly or 28 six-hour buckets (24 hours or 7 days). Green shows successful checks, red shows failures, gray means no samples. Hover over bars for values; the failure list records the original cause even when an automatic repair succeeds. Availability is the share of measured successful checks, not continuous uptime. Latency is the average of successful Gemini HTTP measurements; periods without checks are not treated as outages. History starts in 1.9.2 and is retained locally for a rolling week.

Routine results remain visible in the tray and diagnostics; notifications are silent except for one critical warning after three failed automatic repairs while the external proxy is available. A healthy check resets the warning. Automatic checks do not overlap a running repair or update check. Uncheck the option to stop new automatic actions; a repair already underway finishes normally. Local statistics and preferences remain on your PC.

## Route, diagnostics and rollback

Select **IP, country and Google latency** to query the Cloudflare trace endpoint separately through each configured proxy and measure Google API HTTP response time. Click the IP to copy it; hover over the flag for the country name and click to copy that name. Windows flag emoji limitations are handled with built-in flag images for common countries. This lookup is manual only. Split tunneling may give Cloudflare a different egress from Gemini; the result is not proof of the Google route. No IP lookup is performed directly as a fallback.

Diagnostics shows listening process names/PIDs locally and a recommended next action. Fix blocks repairs if the known settings schema changes or another process occupies an AI Unlocker port; it never terminates a conflicting process. **Export redacted diagnostics** saves only allowlisted state and counters. No raw logs, credentials, IPs, paths or process identities are included.

**Roll back version** fetches the latest older stable release with a valid digest, asks for confirmation, and uses the verified staged installer. User preferences remain unchanged. After rollback choose Later if the prior version offers an update.

The tray and windows follow the Windows app theme (including high contrast), with DPI-aware layouts. Windows may limit per-monitor DPI awareness in older hosts.

## Language

The app detects the Windows display language: Russian on a Russian system, English otherwise. Select **Language → Auto (Windows) / English / Русский** at any time.

## Updating

The app offers a newer stable GitHub release at startup. Choose **Update**, **Later**, or **Skip this version**, or select **Check for updates** manually. The ZIP is verified against the SHA-256 digest reported by GitHub. Selected proxy, language, automatic mode, and local statistics remain unchanged. No token is required for public releases. The digest verifies download integrity, not the security of the repository account.

## Troubleshooting

| Result | Next step |
|---|---|
| Upstream unreachable | Check that your VPN is connected and that its local HTTP/mixed port matches the saved address. |
| AI Unlocker stopped | Start AI Unlocker and run **Check connection** again. |
| API unreachable through AI Unlocker | Inspect **Diagnostics and statistics** and the log; run **Restore proxy** if the upstream is healthy. |
| HTTP 401 | The API is reachable without an account token. Check sign-in in the actual client separately. |
| Installer blocked | Review the signature instructions above; do not lower system security policies. |

## Development

[Build and contribute](CONTRIBUTING.md) · [Security](SECURITY.md) · [Issues](https://github.com/Kelltomal/Gemini-Proxy-Fix/issues)

Windows CI parses both PowerShell scripts, compiles the WinForms renderer, and tests the actual recovery decisions with isolated, simulated network/service boundaries. Tagged publication depends on the Windows tests. Running the application against a real VPN and AI Unlocker still needs an end-to-end Windows check.
