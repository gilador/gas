# Time to empty — design

- **Date:** 2026-12-03
- **Status:** Approved by the owner on 2026-12-03

## Intent

gas shows how much of each limit is left. It does not say when the limit runs out. People care about the second: "can I finish this task before I hit the wall?"

The feature also has a promotion job. The app is called gas, so "gas tells you when the tank runs empty" is a headline no other usage tracker owns. Research on 2026-12-03 showed that the large trackers (CodexBar and others) already have pace, history, widgets and alerts, so a plain forecast is not news. The fuel framing is.

## Goals

- For each limit, show the time until it reaches 100% at the current pace, only when that happens before the limit resets.
- Warn clearly when less than 30 minutes are left ("low fuel").
- Keep the current look. The owner rejected dial gauges, E/F fuel bars and a trip-computer layout as too busy.
- Catch fast usage in time, with faster sampling only when a limit is close to empty.

## Non-goals

- Dial gauges, E/F marks, history charts, a new settings page.
- Changes to the floating panel beyond the low-fuel badge, or to the desktop widget.
- Reading the local session files of Claude Code or Codex.
- Forecasts longer than 5 hours ahead.

## Anti-goals

- A forecast that shows on every limit all the time. It appears only when it changes what the user would do.
- More requests during normal use. The 4.5 minute floor stays the default.
- A time that jumps around between refreshes.

## Constraints

- ADR 0004: request floor, rate-limit waits per account, no server text in logs. Fast sampling is an exception to the floor and gets its own ADR (0008).
- Providers report whole percents. A forecast needs a visible rise, so it cannot appear in the first minutes of a window.
- Logic lives in `UsageCore`, written test-first.

## Approaches

1. **Slope of recent samples** (chosen). Keep the samples of the last 60 minutes per limit. The pace is the rise in percent between the oldest and newest sample of the last 15 minutes. Simple, easy to test, and it follows the user's current pace.
2. **Average pace since the window started.** Needs only the current reading and the reset time. Rejected: after a quiet morning, a heavy hour that would empty the limit before the reset still looks like a slow, safe pace, so the warning never comes.
3. **Count tokens from local session files.** Reacts within seconds and needs no network. It needs a parser per tool, reads far more private data, and the mapping from tokens to percent is unknown. Left for a later version.

The owner approved the direction (a minimal "empty in" text, adaptive sampling) on 2026-12-03 and left the build choices to the builder. Approach 1 is the builder's call.

## Behavior

### Forecast

- A **sample** is one fresh reading of one limit: provider, limit id, percent used, reset time, and the time it was fetched. Only snapshots with status `ok` whose request reached the server add samples.
- gas keeps samples for 60 minutes. Samples of a limit are dropped when its reset time changes by more than 120 seconds or its percent goes down (a new window).
- The pace is `(newest percent − oldest percent) / time between them`, over the samples of the last 15 minutes.
- There is **no forecast** when:
  - the samples span less than 4 minutes, or the rise is less than 1 percent;
  - the percent has not risen in the last 15 minutes (the user is idle), which is the same window the pace is measured over;
  - the limit is already at 100%;
  - the limit would reset before it runs out;
  - the run-out time is more than 5 hours away.
- Otherwise the forecast is a fixed moment: `time of newest sample + (100 − percent used) / pace`. The display counts down to that moment and does not change until the next sample.
- If that moment passes with no new sample, the forecast is hidden.
- **Low fuel** means less than 30 minutes to the run-out moment.

### What the user sees

Menu, one limit row (today: `Session (5h)        62% left`):

```
Session (5h)              62% left · empty in 2h 10m
[==============------]
Resets at 18:40
```

Low fuel: the percent stays, and an orange `fuelpump` symbol sits right before it. Pointing at the symbol shows a hint above it, "Empty in 25m at this pace" (the owner's calls on 2026-12-03):

```
Weekly                              ⛽ 3% left
[=-------------------]
```

- The added text is secondary gray. The low-fuel symbol is orange.
- Colors of the bars stay as `LimitPalette` gives them today.
- Menu bar label: no change, except in low fuel. Then that provider's percent is replaced by the `fuelpump` symbol and the time, for example `⛽ 25m`. If several limits of one provider are low, the soonest is shown. Per-model limits (`weekly_scoped…`) never change the menu bar label; they get the row text only, as they block one model and are kept out of the headline today.
- Floating panel: no change except the low-fuel badge described under Notification. Widget: no change.
- Time format: `2h 10m`, `25m`, and `<1m` under a minute.

### Notification

When a limit enters low fuel, gas alerts once per limit per reset window, the same once-per-window rule as the threshold alerts:

- The existing in-app alert indicator (`AlertCenter`): the panel shows itself and the provider's icon gets the blinking badge. For a low-fuel alert the badge is the `fuelpump.fill` symbol in orange instead of the warning triangle. After the blinking ends, the fuel pump badge stays on the provider's icon in the panel, without blinking, for as long as the provider is in low fuel. It is a non-critical alert, so no dialog. This is the only channel that works in public ad-hoc builds.
- A system notification where the build allows it: "Claude · Session (5h): about 25 min left at this pace".

Per-model limits (`weekly_scoped…`) do not alert.

### Setting

Settings → Display: "Show pace forecast", on by default. Off hides the text, the menu bar change and the notification, and turns fast sampling off.

### Fast sampling

- A provider is **urgent** when one of its provider-wide limits is in low fuel, or when its session limit has less than 15% left and rose in the last 10 minutes. Weekly limits count only through low fuel, because a weekly limit can stay under 15% for days. Per-model limits never make a provider urgent.
- xAI is never urgent. Its manual refresh is already held to 4.5 minutes, and fast sampling must not be quicker than a manual refresh.
- An urgent provider may be requested every 2 minutes (floor: 110 seconds) instead of every 5. Other providers keep their normal schedule.
- A rate-limit wait always wins. After a 429, fast sampling is off for that provider for 6 hours.
- The manual refresh debounce does not change.
- The log notes `sampling <provider> fast=on|off` with no server text.

## Decided by the owner

- The pace is measured over the last 15 minutes, and there is no forecast when usage has not risen in those 15 minutes.
- Low fuel uses the existing alert indicator, with the fuel pump symbol added.

- A minimal text addition, not gauges ("too busy").
- Adaptive sampling instead of sampling every minute.
- An endpoint change by a provider is an accepted, standing risk.

## Builder's calls

- Approach 1 and its numbers: 60 minute history, 5 hour horizon, 30 minute low fuel, 15% and 2 minutes for fast sampling, 6 hour pause after a 429.
- History is saved next to the board file, so a restart keeps the forecast.
- One setting for the whole feature.
- Low fuel is a non-critical alert. xAI has no fast sampling. Per-model limits get the row text only. The 15% rule is for session limits only.

## Left to the builder

- Type and file names, where the history store sits, and how the timer switches between 5 and 2 minutes.
- Tests: forecast math and each "no forecast" rule, history pruning, the urgent floor in the refresher, the notification firing once per window, and that an old board file still loads.
- README: one feature bullet and one line in "How it works". ADR 0008 for fast sampling.
