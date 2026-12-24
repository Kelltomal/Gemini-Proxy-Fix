Gemini Proxy Fix 2.0.1 — Windows 11 / Windows PowerShell 5.1

NEW IN 2.0
Unified dashboard, filtered events, observed outage durations, self-check,
first-run setup, update skip, repair budget and worker watchdog.
Optional MCP: enable from tray, copy generated config, keep key private.
Separate repair permission; DPAPI protects key at rest. No open port.
Docs: https://github.com/Kelltomal/Gemini-Proxy-Fix/blob/main/MCP.md
Skill: https://github.com/Kelltomal/Gemini-Proxy-Fix/blob/main/SKILL.md
Setup EXE offers per-user installation and removal without changing execution policy.

DOWNLOAD / DOCUMENTATION
https://github.com/Kelltomal/Gemini-Proxy-Fix
AI Unlocker: https://github.com/confeden/Antigravity

INSTALL
1. Download the release ZIP, extract it, and run Install.cmd.
2. Connect Karing, Hoss, or another client with local HTTP/mixed proxy.
3. Start AI Unlocker, select Karing, Hoss or Custom under Proxy profile, and save the actual address.
4. Select Check connection, then Restore proxy if needed.

POWERSHELL SIGNATURE ERROR
Under RemoteSigned, verify the release ZIP and digest. Install.cmd asks
for YES before unblocking the two application scripts. Alternatively
unblock the verified ZIP in Properties before extracting it. Or, from the
extracted folder, run:
Unblock-File -LiteralPath '.\proxy-recovery-tray.ps1', '.\github-update.ps1'
Explicit AllSigned or Restricted require administrator-approved installation.
If all scopes are Undefined and Windows defaults to Restricted, Setup or
Install.cmd offers RemoteSigned only for Fix processes with your consent.
No global or persistent policy is changed.

AUTO CHECKS AND DIAGNOSTICS
Auto-check and repair (1 min) is off by default. When enabled it checks the
route every minute and after network changes/resume; failed repairs wait 2, 4, 8, up to 15 minutes. It never
repairs an unreachable upstream or stopped DNS service. Uncheck to stop
new automatic checks. Manual repair is always available.
Diagnostics and statistics shows stage indicators, HTTP status, latency,
outage episodes, repair attempts, verified recoveries and retry time.
Stability history shows measured availability, latency and failure reasons
for 24 hours or 7 days. History is local; gaps mean no samples.
HTTP 401 confirms reachability, not sign-in. ms is HTTP request duration.
Routine checks and recoveries are silent. One critical alert per outage
after three failed automatic repairs, with upstream reachable. Diagnostics
are stored locally.

ROUTE AND SAFETY
IP, country and Google latency checks only on demand through both proxies.
Click IP or country flag to copy; Cloudflare egress may differ from Gemini.
Repair is blocked for unknown AI Unlocker settings or port conflicts.
Export redacted diagnostics omits IPs, logs, process identities and paths.
Roll back version prompts before installing the previous verified stable release.

UPDATES AND LANGUAGE
Stable updates are offered at startup and verified by SHA-256. Settings
and statistics persist. Language / Язык → Auto (Windows), English, Русский.
Open log uses Notepad++ monitoring where available, or Notepad.
It is safe to remove the extracted installer folder after installation.

РУССКИЙ: распакуйте архив и запустите Install.cmd. Выберите HTTP/mixed-порт
Karing или Hoss, сохраните его в меню. Включите автопроверку по желанию.
«Диагностика и статистика» показывает состояние маршрута и сбои.
Подробная инструкция: https://github.com/Kelltomal/Gemini-Proxy-Fix/blob/main/README.ru.md
