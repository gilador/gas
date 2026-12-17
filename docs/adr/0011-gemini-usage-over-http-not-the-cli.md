# 0011. Gemini usage is read over HTTP with the CLI's OAuth token, not by driving the CLI

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

Gemini CLI shows remaining model-family quota in `/stats`, backed by Google's undocumented Cloud Code Assist quota endpoint (`POST https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`), and Antigravity (`agy`) uses `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`. As with Grok (ADR 0005), gas could either spawn `agy` / `gemini` periodically to scrape output, or make the HTTP call directly with the CLI's stored OAuth access token.

Running `gemini` on every 5-minute poll starts a full Node.js agent runtime with extensions, MCP servers, and credential refresh side effects. Extracting Gemini CLI's OAuth client secret to refresh tokens in gas would also violate ADR 0004's read-only credential rule.

## Decision

gas reads Gemini usage over HTTPS with the Antigravity or Gemini CLI OAuth access token and meets ADR 0004's baseline (spec: `docs/superpowers/specs/2026-12-08-gemini-usage-provider-design.md`):

- **No CLI polling and no unpinned package-manager installs.** Polling never spawns an `agy` or `gemini` process. When neither tool is installed, Setup opens Google's official Gemini CLI install page (`https://github.com/google-gemini/gemini-cli`) instead of running unpinned `brew` / `npm` commands in a login shell, and opens Terminal on `agy` / `gemini` only on the user's click.
- **File-first, read-only credentials with bounded Keychain probing.** gas checks token files first (`~/.gemini/antigravity-cli/antigravity-oauth-token`, then `~/.gemini/oauth_creds.json`) and probes Keychain items (`gemini`/`antigravity-unified`, `gemini`/`antigravity`, `gemini-cli-oauth`/`main-account`) via `/usr/bin/security` only when no token file exists. Keychain invocations enforce a 15-second timeout and remember a denial in memory until the user explicitly retries (manual refresh), avoiding repeated macOS Keychain prompts. If an earlier source is malformed or locally expired, gas tries the next source in the same tier to pick the first unexpired credential.
- **Minimal fields and account-scoped fingerprints.** gas extracts only the access token, expiry, account track, and a hashed account fingerprint (`sub:` / `email:`), returning `nil` when no account identity is present so rate-limit waits and cached project IDs never carry over across accounts. Plaintext account email is extracted only when the opt-in "Show signed-in username" setting is enabled, reusing the credential read during `fetch()`. gas never reads `refresh_token` and never refreshes or writes credentials.
- **Expired tokens stay stale.** An expired or rejected (401) token keeps the last good values marked stale with "Open agy to renew its sign-in" (or "Open Gemini CLI to renew its sign-in"), and sends no request when already locally expired.
- **Hardened HTTP client.** Requests use a dedicated `GeminiHTTPClient` session: ephemeral, no redirects, no cache/cookies/credential storage, 256 KB body cap, normal TLS validation, and a POST-only allowlist restricted to `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`, `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`, `daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`, `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`, `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`, and `cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`.
- **Antigravity client identity (deliberate tradeoff).** Empirical testing against `daily-cloudcode-pa.googleapis.com` shows that an honest `gas/1.0` User-Agent is rejected with HTTP 403 on `retrieveUserQuotaSummary` and causes `loadCodeAssist` to omit `cloudaicompanionProject`, while an unversioned `antigravity` / `antigravity/cli` User-Agent returns 200 but omits the `Gemini Models` quota group. gas therefore sends the minimal accepted User-Agent `antigravity/cli/<version> (gas)` (dropping internal build/CL metadata while identifying `(gas)` in the comment) together with `ideType: ANTIGRAVITY` and `X-Aicode-Account-Track` (`consumer` / `business`). `GeminiUsageProvider.antigravityClientVersion` is bumped in code whenever Google raises the minimum accepted Antigravity CLI version, mirroring how `ClaudeUsageProvider.userAgent` is maintained.
- **Opt-in provider.** Gemini is off by default and enabled in Settings → Providers, whose help text states gas reads Antigravity (`agy`) or Gemini CLI sign-in.

## Consequences

- Routine polling runs no CLI runtime, extensions, or MCP servers, and touches the Keychain only when no token file exists and access has not been denied.
- Google OAuth access tokens expire after ~1 hour unless `agy` or Gemini CLI renews them, so users who have not run the CLI recently will see stale data until they open it or click Sign in.
- API-key and Vertex AI auth modes have no Code Assist quota buckets and are reported as unsupported rather than returning fabricated numbers.
- Calling Google's pre-release `daily-cloudcode-pa.googleapis.com` host with an Antigravity-prefixed User-Agent and `ideType: ANTIGRAVITY` carries inherent risk: Google may change the endpoint, raise the minimum version, or restrict third-party callers on that host.
