# Contributing

Gemini Proxy Fix uses Windows PowerShell 5.1, WinForms, and a small GUI launcher. Work on a separate branch and avoid real AI Unlocker settings in tests.

## Tests

From the repository folder:

```powershell
python check_structure.py
powershell.exe -NoProfile -File .\test_windows.ps1
```

Windows tests parse both scripts, compile the menu renderer, and simulate network/service conditions to validate the production recovery policy, persistence, backoff and notifications. They do not contact Google, modify an installed AI Unlocker, or register tasks. Run a real Windows smoke test before releasing substantial changes: installation, both locales, tray, check/recover, auto checkbox, statistics, update and rollback.

## Releasing

Make a change, test it, bump the version in the main script and `version.json`, then commit and push. Tag a new semantic version only after the Windows workflow passes.

```bash
git tag v1.9.2
git push origin v1.9.2
```

The tagged workflow runs Windows checks before building and publishing its release ZIP. Existing releases are never replaced. For local packaging: `python3 build-release.py v1.9.2 Kelltomal/Gemini-Proxy-Fix`.

Describe what changed and what was not verified. Do not include real proxy settings, logs, access tokens, or personal paths in issues or commits.
