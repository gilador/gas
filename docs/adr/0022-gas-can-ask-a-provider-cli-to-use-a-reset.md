# 0022. gas can ask a provider's CLI to use a limit reset

- **Status:** Proposed
- **Date:** 2026-12-22

## Context

Until now gas only read: usage numbers over fixed HTTPS endpoints, and the sign-in stores of other tools, which it never writes (ADR 0004, AGENTS.md). Limit resets add the first thing a user wants gas to *do* on an account: redeem a reset, which refills the limits and cannot be undone.

The providers' own CLIs can redeem. The Codex CLI has a documented protocol for it (`codex app-server`, request `account/rateLimitResetCredit/consume`). The other way, gas calling the provider's redeem endpoint with the user's token, would turn a credential gas may only read into one it acts with.

## Decision

gas may ask a provider's own CLI to use a limit reset, under these rules:

1. **Only on the user's word.** A click on `Use reset`, then a click on a confirmation that says it cannot be undone. Never from a notification, a timer, a link, or the engine on its own.
2. **Only through the provider's CLI**, found at the paths setup already trusts and started with the allow-list environment the installers get. gas reads no token for it, sends no token, and adds no HTTPS endpoint.
3. **Only the named requests** of the CLI's documented protocol. For Codex: `initialize`, `account/rateLimits/read`, `account/rateLimitResetCredit/consume`.
4. **One attempt, one idempotency key.** A retry of the same attempt reuses the key, so it cannot spend a second reset. A new click is a new attempt.
5. **No CLI text leaves the parser.** gas reads the fields the design names and drops the rest. Results are shown in gas's own fixed words. Nothing from the CLI is logged or put in Copy diagnostics.
6. **Unknown is said as unknown.** After a timeout gas does not claim success or failure; it refreshes usage and shows what the provider reports.
7. The path gets a security review before it ships, as a new provider does.

Reading stays as ADR 0004 says. This record adds one narrow way to act; it does not loosen the read-only rule for credential stores or allow gas to call write endpoints.

## Consequences

- A user can spend a reset without leaving gas, and gas still never holds the power to do so by itself: without the CLI and its sign-in, the button fails closed and offers the provider's page.
- gas now depends on a CLI protocol that Codex marks experimental. When it changes, `Use reset` fails closed; the count, which comes from the usage data, keeps working.
- gas needs code that talks to a child process over stdin and stdout, on both systems. It had none.
- A real redeem can be tested only by spending a real reset. Automated tests use a fake CLI; the owner runs the real one.
