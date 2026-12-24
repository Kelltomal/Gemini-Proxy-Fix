# Security

This project is an independent companion for AI Unlocker. The installer runs for the current user, validates matching scheduled tasks and does not change Windows execution policy. The repair rechecks the configured upstream before modifying AI Unlocker settings. Automatic mode is opt-in. The app saves backups of prior settings and local preferences; automatic updates require consent and verify the release archive's SHA-256 digest.

The HTTP probe does not send account credentials. Logs and aggregate diagnostic statistics are stored locally under the current user's AGUnlocker directory, not submitted to a telemetry service.

## Report issues

For ordinary bugs, use [GitHub Issues](https://github.com/Kelltomal/Gemini-Proxy-Fix/issues) and include the app version, a redacted error message, and reproduction steps. Remove tokens, IPs beyond localhost, personal paths, and other private information from attachments.

For a suspected vulnerability, use the repository's [Security tab](https://github.com/Kelltomal/Gemini-Proxy-Fix/security) and its private reporting option if enabled. If unavailable, request a private contact channel without posting exploit details or personal data publicly.
