# 0034. gas lets Codex renew its own sign-in

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

gas renews an expired Claude token by running Claude Code once. For OpenAI it only said "Token expired — open Codex to refresh". gas may not write `~/.codex/auth.json` or use its refresh token (ADR 0004), so only Codex can renew.

gas already talks to `codex app-server` for limit resets (ADR 0022). In a test with Codex CLI 0.180.0 on Linux, a made-up expired sign-in and a stand-in server, `account/rateLimits/read` made Codex renew the token and save it before it asked for the limits. No request to a model was seen. When the renewal was refused, Codex could still give an answer.

## Decision

When the Codex token has expired, gas starts `codex app-server`, sends `initialize`, `initialized` and `account/rateLimits/read`, and reads `auth.json` again.

- At most once an hour, and only while `Renew OpenAI token automatically` is on (the default). Off: no Codex process is started for this.
- Only a token in `auth.json` that has not expired counts as success, never the answer itself.
- gas waits 90 seconds, longer than the 45 seconds Codex gives its own renewal, because a renewal that is cut off could lose a rotated refresh token.
- gas reads no refresh token, sends no token to Codex and logs only whether it answered.

Grok and Gemini stay as they are (ADR 0005, ADR 0027): starting their CLIs has side effects that gas cannot turn off.

## Consequences

- People who rarely open Codex keep fresh OpenAI numbers.
- Codex asks its server for its plugin list each time it starts, as it already does for resets.
- After a failed try, for example without a network, gas waits up to an hour. Opening Codex or clicking Sign in works at once.
- A token the server refuses before its expiry (401) is not renewed; gas still asks to open Codex.
- `app-server` is experimental. If it changes, gas shows "Couldn't renew — sign in to Codex".
