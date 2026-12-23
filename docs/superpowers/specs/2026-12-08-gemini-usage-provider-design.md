# Gemini Usage Provider — Design

_Date: 2026-12-08. Status: accepted. Follows ADR 0004 (provider security baseline) and ADR 0005 (HTTP over driving the CLI)._

## Goal

Show the Gemini CLI's model-family quota next to Claude, OpenAI, and xAI: in the menu bar label, the menu, the floating panel, the widget, and the threshold alerts.

## Data source

Gemini CLI has no public plan-usage API. Its `/stats` and quota display call Google's internal Cloud Code Assist endpoint directly using the CLI's Google OAuth access token:

`POST https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`

Headers: `Authorization: Bearer <access_token>`, `Content-Type: application/json`, `Accept: application/json`.

Body: `{"project":"<projectId>"}` when a Google Cloud project ID is known (from `GOOGLE_CLOUD_PROJECT`, `GOOGLE_CLOUD_PROJECT_ID`, or a prior `loadCodeAssist` discovery), or `{}` otherwise.

When no project ID was configured and `retrieveUserQuota` returns HTTP 400 or an empty bucket list, gas resolves `cloudaicompanionProject` with one follow-up call:

`POST https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`

Body: `{"metadata":{"ideType":"GEMINI_CLI","pluginType":"GEMINI"}}`

The discovered project ID is cached in memory per account fingerprint so subsequent refreshes send only one `retrieveUserQuota` request.

Response fields used (everything else ignored):

```json
{
  "buckets": [
    {
      "modelId": "gemini-2.5-pro",
      "remainingFraction": 0.72,
      "resetTime": "2026-01-06T09:00:00Z",
      "tokenType": "REQUESTS"
    }
  ]
}
```

## Credentials — read-only

gas checks token files first and probes Keychain only when no token file exists on disk:
1. Antigravity token file (`~/.gemini/antigravity-cli/antigravity-oauth-token`, or `$ANTIGRAVITY_APP_DATA_DIR/antigravity-oauth-token`).
2. Gemini CLI OAuth file (`~/.gemini/oauth_creds.json`, respecting `GEMINI_CLI_HOME`).
3. Only when neither file exists: Antigravity Keychain (`service: "gemini"`, accounts `"antigravity-unified"` then `"antigravity"`), then Gemini CLI Keychain (`service: "gemini-cli-oauth"`, account `"main-account"`) via `/usr/bin/security` with a 15-second timeout and in-memory denial memory until manual retry.

Within each tier, if an earlier credential is malformed or locally expired, gas tries the next source and picks the first unexpired credential.

- **Read-only and minimal.** gas reads only `access_token`, expiry (ISO-8601 or epoch s/ms), account track, and non-secret account identity (`sub:` / `email:` from `id_token`, `id_token_email`/`email`/`account`, or `active` from `~/.gemini/google_accounts.json` to compute the SHA-256 account fingerprint). Plaintext account email is extracted only when the opt-in "Show signed-in username" toggle is enabled, reusing the auth read during `fetch()`. It never extracts or stores `refresh_token`, and never writes, refreshes, repairs, or chmods credential stores.
- **File safety.** Reading token files uses hardened file-descriptor checks: regular file owned by the current user, not a symlink (`O_NOFOLLOW`), not group/world-writable (`mode & 0o022 == 0`), bounded size (64 KB), and short retries for mid-rename reads.
- **Unsupported auth detection.** If no OAuth credentials exist, gas checks `~/.gemini/settings.json` for `gemini-api-key` or `vertex-ai` so API-key users get a clear message.
- **Account fingerprint.** SHA-256 of the store key + normalized account identity (`sub:` or `email:`) — never of `access_token` or `refresh_token`. Returns `nil` when no account identity is present so rate-limit waits and cached project IDs never carry over across accounts.

## Design

### Mapping (`UsageCore`)

- **Antigravity (`agy`) summary (`retrieveUserQuotaSummary`) & per-model fallback (`daily-cloudcode-pa:retrieveUserQuota`)**:
  - Primary `Gemini Models` group maps 5-hour bucket → `id: "session"` (`"Session (5h)"`) and weekly bucket → `id: "weekly_all"` (`"Weekly"`).
  - Secondary groups (`Claude and GPT models`, `Gemini 4 Argon`) map to `weekly_scoped#<name>` and never override the primary Gemini headline.
  - Non-disabled buckets with a valid `resetTime` and omitted proto3 zero `remainingFraction` map to `0.0` remaining (`100%` used).
  - When `daily-cloudcode-pa:retrieveUserQuotaSummary` omits the Gemini group, gas falls back to `daily-cloudcode-pa:retrieveUserQuota`, aggregates `gemini-*` models (separating `argon`) by explicit `window`/`bucketId` when present, or by treating a later-resetting bucket for the same model as weekly before falling back to the 6-hour reset horizon, and merges with the remaining summary groups.
- **Gemini CLI (`cloudcode-pa:retrieveUserQuota`)**:
  - Group buckets with a non-empty `modelId` and finite `remainingFraction` into tiers: `daily_pro` (`"Pro (24h)"`), `daily_flash` (`"Flash (24h)"`), `daily_flash_lite` (`"Flash Lite (24h)"`), or `daily` (`"Daily (Gemini)"`), picking the tightest bucket per tier.
- `percentUsed` strips IEEE 754 noise (`(((1 - clamped) * 100) * 10_000).rounded() / 10_000`) so exact fractions do not round off by 1%.

### Provider & HTTP client

- `GeminiUsageProvider` mirrors `XAIUsageProvider`:
  - `minimumInterval`: 4.5 minutes (`270s`), `manualMinimumInterval`: 4.5 minutes (`270s`), `fastMinimumInterval`: `nil`.
  - Pre-flight local expiry check with 60 s margin; expired or 401 returns `.stale(reason: "Open agy to renew its sign-in", fix: .signIn)` (or `"Open Gemini CLI to renew its sign-in"` for Gemini CLI) so last-good values stay visible.
  - 403 returns `.error(message: "Gemini denied access")` with `failure: .http(403)`.
  - 429 honors `Retry-After` (seconds or HTTP-date), capped by `RateLimitBackoff`.
- `GeminiHTTPClient`:
  - Dedicated `URLSessionConfiguration.ephemeral` with cache, cookies, and credential storage disabled, 15 s request / 30 s resource timeouts, redirect refusal, 256 KB body cap, and normal system TLS validation.
  - Strict POST-only allowlist for `daily-cloudcode-pa.googleapis.com/v1internal:{retrieveUserQuotaSummary,retrieveUserQuota,loadCodeAssist}` and `cloudcode-pa.googleapis.com/v1internal:{retrieveUserQuotaSummary,retrieveUserQuota,loadCodeAssist}`.

### UI & Setup

- `ProviderID.gemini` added to `displayOrder` after `.xai`, **off by default** (`isEnabledByDefault == false`), enabled in Settings → Providers.
- `ProviderIcon` renders the vector `GeminiIcon` asset (`gemini.svg`) optically balanced with `OpenAIIcon` and `ClaudeIcon`.
- `CLITool.gemini` prefers `agy` and falls back to `gemini`, installs the latest Gemini CLI on the user's click when missing (`brew install gemini-cli`, else `npm install -g @google/gemini-cli`, run by absolute path; `GeminiInstallPlan` picks which), shows a dialog with Google's install page (`https://github.com/google-gemini/gemini-cli`) when neither Homebrew nor npm is found, opens Terminal for interactive sign-in, and checks login status from `FileGeminiAuthReader` without executing the CLI.
- Floating panel clips bar fills and the weekly tick to the outer `Capsule()`, draws only the binding fill on Gemini's compact strip to match Codex's clean track, and shows all buckets in the dropdown menu.

## Windows

Gemini is in the Windows app too (ADR 0017), through the Swift engine (ADR 0011). The engine does the work; the C# UI only shows what the engine sends.

- **Offered, off by default.** `EnginePlatform.providers` includes `.gemini`, so `availableProviders`, `providerEnabled.gemini`, `setProviderEnabled`, `setup` and `signIn` all accept it, exactly as for xAI. Settings help text: "Reads the Antigravity (agy) or Gemini CLI sign-in from %USERPROFILE%\.gemini to show your Gemini usage."
- **Network.** `GeminiHTTPClient` runs on Windows with the same allowlist, POST only, ephemeral session and 256 KB cap. FoundationNetworking has no streaming `bytes(for:)`, so the shared `BoundedReceiver` (also used by `GrokHTTPClient`) refuses redirects and cancels a body that passes the cap while it arrives.
- **Credentials.** File-based only, read-only, through `SignInFileWindows` (a plain file owned by the user that only the user, SYSTEM and Administrators can open). The paths are the Mac ones under `%USERPROFILE%`: `.gemini\antigravity-cli\antigravity-oauth-token` (or `%ANTIGRAVITY_APP_DATA_DIR%`), then `.gemini\oauth_creds.json` (respecting `GEMINI_CLI_HOME`), with `google_accounts.json` and `settings.json` next to it. There is no Keychain step and gas never reads Windows Credential Manager. `google_accounts.json` and `settings.json` pass the same private-file check; when they do not, gas only loses the fallback account identity and the API-key hint.
- **Unverified.** Where `agy` and Gemini CLI really keep their sign-in on Windows has not been checked on a PC. If either uses Windows Credential Manager or another folder, Gemini shows "Not logged in" on Windows until this is revisited.
- **Finding the CLI.** `%APPDATA%\npm\gemini.cmd` first (npm's default global folder), then `where.exe` for `agy`, then `gemini`. Sign-in opens a PowerShell console with `agy login`, or with `gemini` alone, which signs in on first start.
- **Install.** When neither is found, the engine looks for npm: `%ProgramFiles%\nodejs\npm.cmd`, then `where.exe npm`. With npm, Set up runs `npm.cmd install -g @google/gemini-cli` (latest, no pin) by its absolute path with an argument array (cmd.exe is started by `HiddenChild` with its fixed quoting), hidden, ended with the engine, with only the allow-listed system variables of `WindowsEnvironment` and npm's folder first on PATH. Without npm, the setup row stays `cliMissing` with the text "Gemini CLI needs npm — or install it yourself. …", an `openInstallPage` button and `installPageUrl` `https://github.com/google-gemini/gemini-cli`; Set up and Try again look for npm again. No winget.
