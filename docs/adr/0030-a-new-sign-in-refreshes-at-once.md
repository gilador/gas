# 0030. A new sign-in refreshes the provider at once

- **Status:** Accepted
- **Date:** 2026-12-26

## Context

A provider the user just acted on still waited out its own 60 s debounce ([ADR 0028](0028-all-providers-refresh-together.md)). After a sign-in from gas, that debounce was often still running, because gas had just sent the old sign-in and got a refusal. The refresh after the sign-in then sent nothing, and gas kept showing the old problem until the next timer, up to 5 minutes later.

## Decision

When a sign-in that gas started finishes, gas fetches that provider at once, without its 60 s debounce.

- Only a finished sign-in counts. `Try again`, `Set up` on a tool that is already signed in, and turning a provider on keep the debounce.
- A rate-limit wait still wins, unless the account changed ([ADR 0004](0004-provider-security-baseline.md)).
- The other providers keep their own debounce.

## Consequences

- gas shows the new account's usage within a few seconds of the sign-in.
- The request floor has one more exception. A person has to finish a sign-in for each extra request, so it cannot turn into a stream of them.
- A sign-in made outside gas, or more than 5 minutes after the click, still shows up at the next refresh.
