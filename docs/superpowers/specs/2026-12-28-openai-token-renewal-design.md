# OpenAI token renewal

## Goal

When the Codex token expires, gas gets Codex to renew it, as it does with Claude Code, on the Mac and on Windows. The reasons and the test behind it are in [ADR 0033](../../adr/0033-codex-renews-its-own-sign-in.md).

## Behavior

| Case | What gas does |
|---|---|
| Token valid | Nothing new |
| Token expired, setting on | Asks Codex for the limits, reads `auth.json` again, fetches usage with the new token |
| Still expired after that | "Couldn't renew — sign in to Codex", with the Sign in button; no usage request |
| Tried less than an hour ago | Starts no process; reads `auth.json` again |
| Setting off | "Token expired — open Codex to refresh", as before |

## Setting

`Renew OpenAI token automatically` in Settings → Providers, under the Claude one. Key `renewOpenAIToken`, on by default, disabled while OpenAI is off. It is not added to the anonymous check-in.

## Parts

- `CodexRenewer` implements `TokenRenewer`; the hourly limit is shared with `ClaudeCodeRenewer`
- `CodexResetClient.renewSignIn` holds the conversation; it can never send `consume`
- `OpenAIUsageProvider` takes an optional renewer
- Each app reuses its existing way to start `codex app-server`

## Not included

Grok and Gemini, and renewal after a 401.
