---
name: gemini-proxy-fix
description: Connect to and safely diagnose a user's existing Gemini Proxy Fix 2.0 Windows installation via its opt-in local MCP adapter. Use for proxy status, Gemini API reachability, AI Unlocker DNS troubleshooting, and explicitly approved guarded recovery.
---

# Gemini Proxy Fix

Read [MCP.md](MCP.md) before setup. This skill describes an external app, not a new MCP host.

## Connect
- Verify that Gemini Proxy Fix 2.0 is installed on the Windows machine, and the user has enabled MCP from the tray. Ask them to copy the generated configuration directly into their trusted host or secret-store workflow; do not request the key in chat or display it in logs.
- Merge the `gemini-proxy-fix` stdio server entry with existing MCP configuration; do not overwrite other servers. Use the exact app-generated local executable/path and environment setting. Do not enable repair or rotate the key on behalf of the user.
- For a remote host, use a pre-existing authenticated connector to the Windows user session; do not open public network listeners, bypass local policy, or copy the DPAPI key to a different user.
- Verify `tools/list` and `proxy_status`. If tools are absent, check enablement, key validity and client reconnection without exposing the key.

## Diagnose
1. Call `proxy_status` first ({}). It is a cached, redacted snapshot, not a fresh probe.
2. If needed call `proxy_check` ({}) once. Explain the returned state and recommend the next action. HTTP 401 from the Google API probe means reachability, not successful authentication. Missing route info is not an outage by itself.
3. Never request raw settings, logs, API credentials or arbitrary shell access. The MCP adapter returns allowlisted information only.
4. Do not change VPN profiles or system settings from an agent in response to a diagnostic result.

## Recover only with approval
- Explain the reason and expected effect (AI Unlocker DNS task may restart), and obtain explicit user approval. `proxy_recover` exists only when the user separately enables recovery in Fix.
- Call `proxy_recover` once with `{"confirmed":true}`. A key, prior tool-list availability or an unrelated authorization does not itself authorize changes.
- A blocked compatibility check, occupied port, inaccessible upstream, disabled service, cooldown, hourly limit, or ongoing repair is a reason to stop, not bypass the safeguard.
- Verify using a single `proxy_status` or `proxy_check` after completion. Do not repeatedly invoke recovery. Never stop or modify unrelated tasks.
