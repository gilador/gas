# 0028. All providers refresh together, on one timer

- **Status:** Accepted
- **Date:** 2026-12-24

## Context

Grok and Gemini held a manual refresh to 4.5 minutes, while Claude and OpenAI used the 60 s of [ADR 0004](0004-provider-security-baseline.md). A click on Refresh updated some providers and silently skipped the others, and the footer still said "Updated 54s ago". From then on the providers also refreshed at different times.

Grok's longer wait was a choice of gas, not a limit of the server: its billing changes slowly and the endpoint is undocumented (spec: `docs/superpowers/specs/2026-10-24-grok-usage-provider-design.md`).

## Decision

- **One wait for a click.** Every provider has the 60 s debounce of ADR 0004, and the latest request of any enabled provider starts it for all. A click fetches every enabled provider or none, and the Refresh button is off during a refresh and while the wait runs. This replaces the button rule of [ADR 0006](0006-recover-refreshes-after-network-reconnection.md).
- **One timer.** Every refresh that sent a request restarts the 5-minute timer for all providers. A refresh that sent none leaves it alone.
- **One counter.** The menu footer and the floating panel show the same counter, and the panel shows it once instead of under every provider. It is the minimum over the providers: "Updated" is the smallest age and "Next refresh" the smallest countdown. With one shared timer these are the same for all providers most of the time, so one number is enough (the owner's choice).
- **Only numbers count.** The counter uses the providers with current numbers. When there is none, it uses those whose last numbers are still shown. A provider without numbers never sets the age, so a failed try does not read as "Updated now".
- **A start** inside the wait fetches nothing, then refreshes every provider once when the wait ends.

These stay per provider:

- A rate-limited provider sits out until its wait ends, then joins the next refresh. When every provider is limited, the button returns with the first one.
- A provider close to empty is sampled alone every 2 minutes ([ADR 0008](0008-fast-sampling-near-empty.md)). Its request also starts the 60 s wait for a click.
- A provider the user just acted on (turned on, set up, signed in, or given a limit reset) is fetched at once, or right after a refresh that is already running. Only its own 60 s debounce and its rate limit hold it back; a finished sign-in skips the debounce ([ADR 0030](0030-a-new-sign-in-refreshes-at-once.md)). All other providers are fetched with it, except those whose own last request is less than 60 s old. So the timer restarts with no data older than 60 s, apart from a provider with a problem.
- A request time in the future, from a clock that was set back, holds back only its own provider.
- A remembered Keychain denial is cleared only for a provider that a click fetches or that the user just acted on, so no other action brings the prompt back.
- After a reconnect each provider is fetched when its own floor allows (ADR 0006).

## Consequences

- A click sends more requests to Grok and Gemini than before: at most one a minute each, as for Claude and OpenAI.
- While a provider is close to empty, the Refresh button is off for up to half of the time.
- During fast sampling the other providers refresh on every third 2-minute tick, so every 6 minutes, while the counter follows the one sampled alone. The tooltip of each provider on the panel still says when its own data was read.
