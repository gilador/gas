# 0008. A provider close to empty may be sampled every 2 minutes

- **Status:** Accepted
- **Date:** 2026-12-03

## Context

ADR 0004 sets a request floor of at least 4.5 minutes per provider. The time-to-empty forecast (spec: `docs/superpowers/specs/2026-12-03-time-to-empty-design.md`) needs fresher data in one case: heavy use close to the limit. There, a few percent can go in 5 minutes, so the forecast and the low-fuel warning arrive late.

Sampling every minute all the time was rejected. It sends five times the requests to undocumented endpoints, raises the chance of a 429, and percents arrive as whole numbers, so most extra samples repeat the last value.

## Decision

A provider is urgent when one of its provider-wide limits is forecast to run out within 30 minutes, or its session limit has less than 15% left and rose in the last 10 minutes. Per-model limits never count, and xAI is never urgent. An urgent provider has a floor of 110 seconds instead of 4.5 minutes.

- Everything else in ADR 0004 stays. A rate-limit wait always wins.
- After a 429, fast sampling is off for that provider for 6 hours.
- Turning off "Show pace forecast" turns fast sampling off.

## Consequences

- Requests rise only during heavy use near a limit, at most 2.5 times the normal rate for that provider.
- The low-fuel warning is at most about 2 minutes late instead of 5.
- The floor is no longer one fixed number per provider, so the refresher needs the forecast as an input.
