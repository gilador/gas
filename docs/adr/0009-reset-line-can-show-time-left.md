# 0009. The reset line can show the time left

- **Status:** Accepted
- **Date:** 2026-12-03

## Context

[ADR 0002](0002-reset-and-refresh-time-format.md) made the reset line a wall-clock time ("Resets on Wednesday at 3pm"), with the time left in a hover hint. Some users plan by time left ("Resets in 5d 21h") and find the date the wrong way round.

## Decision

The default is now the time left, by the owner's decision on 2026-12-03, which replaces the default of ADR 0002. A setting, "Show time left until reset" in Settings → Display, on by default, chooses between the two. When it is on:

- The line reads "Resets in 5d 21h" (`ResetTime.countdown`).
- The ⓘ hover hint shows the wall-clock time ("Resets on Wednesday at 3pm").
- The same swap applies to the reset text in the provider tooltip on the desktop panel.

Format of the countdown, minutes rounded up:

- A day or more: days and hours, hours left out when 0 ("in 5d 21h", "in 5d").
- Under a day: hours and minutes, minutes left out when 0 ("in 3h 12m", "in 3h").
- Under an hour: minutes ("in 12m").
- Not in the future: "now".

## Consequences

- Everyone sees the countdown after the update. Turning the setting off brings back the wall-clock line of ADR 0002.
- The countdown is English-only and lives in UsageCore with unit tests, like the other time formatters.
- The line redraws once a minute, so the countdown can be up to a minute behind.
