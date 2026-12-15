# 0011. Gemini usage is read over HTTP with the CLI's OAuth token, not by driving the CLI

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

Gemini CLI shows remaining model-family quota in `/stats`, backed by Google's undocumented Cloud Code Assist quota endpoint (`POST https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`). As with Grok (ADR 0005), gas could either spawn `gemini` periodically to scrape `/stats`, or make the HTTP call directly with the CLI's stored OAuth access token.

Running `gemini` on every 5-minute poll starts a full Node.js agent runtime with extensions, MCP servers, and credential refresh side effects. Extracting Gemini CLI's OAuth client secret to refresh tokens in gas would also violate ADR 0004's read-only credential rule.

## Decision

gas reads Gemini usage over HTTPS with the Gemini CLI's OAuth access token and meets ADR 0004's baseline (spec: `docs/superpowers/specs/2026-12-08-gemini-usage-provider-design.md`):

- Polling never spawns an `agy` or `gemini` process. Setup installs Gemini CLI or opens Terminal on `agy` / `gemini` only on the user's click, and checks login status from the stored credentials.
- gas reads Antigravity (`agy`) credentials first (`gemini`/`antigravity-unified` or `gemini`/`antigravity` Keychain item via `/usr/bin/security`, or `~/.gemini/antigravity-cli/antigravity-oauth-token`), then falls back to Gemini CLI (`~/.gemini/oauth_creds.json` and `gemini-cli-oauth` Keychain item) read-only, extracting only the access token, expiry, and non-secret account identity for the account fingerprint. It never reads `refresh_token` and never refreshes or writes credentials.
- An expired or rejected (401) token keeps the last good values marked stale with "Open agy to renew its sign-in" (or "Open Gemini CLI to renew its sign-in"), and sends no request when already locally expired.
- Requests use a dedicated hardened `GeminiHTTPClient` session: ephemeral, no redirects, no cache/cookies/credential storage, 256 KB body cap, normal TLS validation, and a POST-only allowlist restricted to `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`, `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`, `daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`, `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`, `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`, and `cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`.
- Gemini is off by default and enabled in Settings → Providers, whose help text states gas reads Antigravity (`agy`) or Gemini CLI sign-in.

## Consequences

- Routine polling runs no CLI runtime, extensions, or MCP servers.
- Google OAuth access tokens expire after ~1 hour unless `agy` or Gemini CLI renews them, so users who have not run the CLI recently will see stale data until they open it or click Sign in.
- API-key and Vertex AI auth modes have no Code Assist quota buckets and are reported as unsupported rather than returning fabricated numbers.
- gas depends on undocumented `daily-cloudcode-pa.googleapis.com` / `cloudcode-pa.googleapis.com` endpoints and `agy` / Gemini CLI credential layouts, any of which can change.
