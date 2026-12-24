# Limit resets

Status: built on the Mac and on Windows, 2026-12-23. The owner's click on a real reset is still to come.

## Why

Claude and Codex give their users **limit resets**: one-time boosts, saved on the account, that refill the usage limits when the user redeems one. They expire. Today gas does not show them at all, so a user can run low while holding a reset, or lose a reset to its expiry date without knowing it existed.

The owner's words: "showing it is first priority, and also notify when a new count is available … having a reset button from gas could make the UX much simpler."

## Goals

1. **Show the count** of available resets per provider, on the floating panel and in the menu. One reset shows as `1`, more than one as `1+`: the user needs to know he has one, and that he has more than one, not the exact number. No resets shows nothing.
2. **Notify** when a new reset arrives, for example "You just got a reset on Codex", and with the kind when the provider names one: "You just got a Fable reset on Claude".
3. **Use a reset from gas**: a `Use reset` button in the menu, with a confirmation in gas, that redeems the reset.
4. Both apps (ADR 0017). Codex first; Claude follows when its data source is known (see "Claude").

## Non-goals

- Buying resets, or showing prices. Paid resets and usage credits are different things.
- A reminder before a reset expires. The expiry date is shown; a reminder can come later.
- Using a reset automatically. gas never redeems without a click and a confirmation.
- Grok. It has no resets.

## Anti-goals

- A reset spent by accident, by a retry, or twice. A used reset cannot be undone.
- A wrong count. A count gas is not sure of is not shown.
- Any CLI or server text in the UI, the logs or Copy diagnostics (ADR 0004).
- gas reading or sending a token to redeem. The provider's own CLI does it with its own sign-in.

## What was checked on 2026-12-22

| Fact | How it was checked |
| --- | --- |
| The Codex usage response gas already fetches has `rate_limit_reset_credits.available_count` and `applicable_available_count`. | `Tests/UsageCoreTests/Fixtures/openai_usage_response.json`; gas ignores the field today. |
| The Codex CLI (0.162.1) has a documented protocol, `codex app-server` (JSON-RPC over stdin and stdout, marked experimental), with `account/rateLimits/read` and `account/rateLimitResetCredit/consume`. | `codex app-server generate-json-schema`. |
| `account/rateLimits/read` works from a process gas could start, and returns `rateLimitResetCredits { availableCount, credits[] }`, each credit with `id`, `resetType`, `status`, `grantedAt`, `expiresAt`, `title`, `description`. | A live read-only run on the owner's Mac: 1 credit, `resetType: codexRateLimits`, expiring 2026-12-26. |
| `consume` takes `idempotencyKey` (required; the same key on a retry) and an optional `creditId`, and answers one of `reset`, `nothingToReset`, `noCredit`, `alreadyRedeemed`. | The generated schema. **Never run**, because it spends a real reset. |
| Claude Code (2.1.353) has a `/limit-reset` command with the kinds `fable`, `full`, `5-hour` and `weekly`, and asks before it uses one. | Text inside the Claude Code program. Not run. |
| Claude's usage response (`/api/oauth/usage`, the one gas reads) has no reset count while the account holds no reset. About 20 code-named fields are `null`. | A live read-only run on the owner's Mac, printing field names only. The owner had no Claude reset that day. |
| Where Claude Code reads its reset count from. | **Not found.** See "Claude". |

## Approaches

**Order of work**

1. **Codex now, Claude when a reset shows up (chosen, proposed by the agent; the owner asked for a draft PR with this plan).** Everything is built provider-neutral and switched on for Codex. Claude is a small follow-up once its count can be read.
2. Wait and ship both together. Rejected: it could be weeks until the owner holds a Claude reset to look at.
3. Build Claude on a guess at which code-named field holds the count. Rejected: a wrong guess shows wrong numbers.

**How `Use reset` redeems**

1. **Ask the provider's CLI (chosen; the owner: "if we can, just do a CLI command").** gas starts `codex app-server` and sends `consume`. The CLI uses its own sign-in; gas reads no token and calls no new endpoint.
2. Open the provider's web page. Kept only as the fallback when the CLI path fails.
3. gas calls the provider's redeem endpoint itself with the user's token. Rejected: it makes gas a writer of account state with a credential it may only read (ADR 0004).

## Design

### Data

- A provider snapshot gets an optional reset summary: the available count, and a list of known resets, each with an optional kind name (for example "Fable") and an optional expiry date. `nil` means "this provider has no reset information"; a count of 0 means "none available".
- **Codex count:** from `rate_limit_reset_credits.available_count` in the usage response gas already fetches. No new request, so the count is as fresh as the percentages.
- **Codex expiry and kind:** not in the usage response. When the count is above 0 and gas has no details for that count, it asks the CLI once (`account/rateLimits/read`) and keeps the answer in memory until the count changes. A failed read is tried again no sooner than 10 minutes later. If the CLI is missing or fails, gas shows the count without a date. Only `expiresAt`, `status` and `resetType` are used, and the earliest `expiresAt` among available resets is the date shown; `title` and `description` are provider text and are never read. Codex has one kind today (`codexRateLimits`), which gas shows without a kind name.
- When the two sources disagree, the count from the usage response wins.
- `applicable_available_count` is not used in the first version. Its meaning is not documented.

### What the user sees

Count text: `1` for one, `1+` for more. One icon everywhere, two circular arrows, in the green gas uses for a healthy bar. *(Owner's pick, 2026-12-22: start with the circular arrows.)*

Hovering the icon and its number reads "1 reset is available", or "More than 1 reset is available". While `Use reset` is offered, the text ends with ". Click to use it.", and a click on the icon or its number, on the panel and in the menu, opens the same confirmation as the button. *(Owner's request, 2026-12-23.)*

Floating panel, vertical layout, above the "4m ago" line of that provider (since ADR 0028 the panel shows that line once, at its end):

```
   48%
  ▕██▏
  ⟳ 1
  4m ago
```

The horizontal layout and the minimized pill show the same icon and count next to the provider's percent. A provider without resets looks exactly as today.

Menu, under a provider. The count sits at the right end of the provider's header line (the header has no percent of its own; percents are per limit):

```
Codex CLI                                     ⟳1
Session (5h)       79% left · resets in 3h 10m
Weekly             48% left · resets Thu 09:00
⟳ 1 reset available · use by Dec 26      [ Use reset ]
```

With more than one: "1+ resets available · first expires Dec 26". Without a known date the "use by" part is left out.

### Notification

- Sent when a provider's count is higher than the last count gas saw for that account. Text: "You just got a reset on Codex", or with a kind, "You just got a Fable reset on Claude". Body: "Use it from the gas menu when you run low." plus "Use by Dec 26." when known.
- The last seen count is saved per provider, so a restart does not notify again. A notification waits for the one attempt to read the expiry date, so its text can carry the date. The first time gas ever sees a count for an account it stays silent: an update must not greet every user with a notification about a reset they have had for weeks. *(Agent's call.)*
- If one reset is used and another granted between two refreshes, the count is the same and gas says nothing. Accepted.
- A new setting, on by default, in the Notifications section: "Tell me when I get a reset".
- **How it reaches the user differs by platform, as for low-fuel warnings today:**
  - Windows: a tray notification with the text above.
  - Mac: public builds are signed ad-hoc, and macOS gives such builds no system notifications (`NotificationManager` only works in a team-signed build). So on the Mac the circular-arrows icon of that provider glows: a slow, soft green pulse on the icon alone, wherever the panel shows the count. Nothing else on the panel changes: no blink, no frame around the provider. The glow stops when the menu has been opened once, and until then the menu row reads "New: 1 reset available". When macOS notifications are not allowed, a small gas dialog with the text above and one button, `Copy that`, also tells the user; the critical-limit notice uses the same dialog. When they are allowed, the system notification is posted instead of the dialog. *(Owner's decision, 2026-12-22: the icon glows, no green frame, and a dialog, which replaces the earlier "no popup". That the glow stops when the menu opens is the agent's call.)*
  - Both: the panel icon glows the same way on Windows, so the two panels match. *(Agent's call, for parity.)*

### Use reset

1. The button shows when the count is above 0 and the provider's data is current (step 7).
2. A click opens a confirmation in gas: "Use a Codex reset? It refills your Codex limits now. This can't be undone." with `Use reset` and `Cancel`.
3. On confirm, gas finds the Codex CLI the way setup does and starts `codex app-server`. It sends `initialize` and `initialized`, then `account/rateLimits/read`. gas goes on only if the CLI's account is the one whose usage gas shows and the CLI also reports at least one available reset; otherwise it stops with the failure message. This keeps a CLI signed in to another account from spending that account's reset.
4. Then gas sends `account/rateLimitResetCredit/consume` with a UUID as `idempotencyKey` and no `creditId` (the provider picks the next reset).
5. **One attempt, one key, no retry by gas.** The key is saved before `consume` is sent; if it cannot be saved, nothing is sent. gas never sends `consume` twice on its own. If the answer is unknown (time limit, the child ended, gas quit, an error answer, an answer gas cannot read), the key stays saved, and the next click on `Use reset` for that provider and account reuses it, so a reset that did go through answers `alreadyRedeemed` instead of spending another. Keys are kept per account: a key saved for one account is never used, judged or cleared for another. A definite answer clears the key; so does fresh usage data that shows a lower count than at the click.
6. While an attempt runs, and after it until usage data fetched after the answer has arrived, the button is disabled and reads "Checking your limits…". The refresh after an attempt uses the normal manual refresh, with its request floor (ADR 0004). Two answers free the button at once, with no refresh: `nothingToReset`, and a failure before anything was sent when no earlier key is saved.
7. The button is offered only on current data: the provider's last fetch succeeded, is less than 10 minutes old, and names the account. On older or failed data the count still shows, like the percentages do, but without the button. The confirmation can stay open for long, so the same check runs again on the data of the moment the user confirms; if it fails, nothing is sent and gas shows the failure message.
8. Results, all in gas's own fixed words:

| Answer | gas says | Then |
| --- | --- | --- |
| `reset` | "Your Codex limits were reset. The numbers update in about a minute." until data fetched after the answer arrives, then "Your Codex limits were reset." | refresh |
| `alreadyRedeemed` | the same | refresh |
| `nothingToReset` | "Your Codex limits don't need a reset right now. Your reset is kept." | nothing; the button is free at once |
| `noCredit` | "No reset is available any more." | refresh |
| No answer in time, the CLI ended after `consume` was sent, an error answer to `consume`, or an answer gas cannot read | "Couldn't confirm the reset. Checking your limits." | refresh; the key is kept; the fresh count decides |
| CLI missing, another account, or a failure before `consume` was sent | "Couldn't use the reset from gas." with an `Open Codex` button | the button opens the Codex usage page; nothing opens by itself. The button is free at once, unless a key from an earlier unclear attempt is still saved; then as the row above |

After an unclear answer the fresh count decides. Lower than at the click: "Your Codex limits were reset.", and the key is cleared. Not lower: "Couldn't use the reset from gas." with `Open Codex`, and the key is kept for the next click.

### Security

This is the first gas action that changes something on a user's account. It gets its own decision record (ADR 0022, proposed in this branch):

- Only after a click on `Use reset` and a second click on the confirmation. Never from a notification, a timer, a deep link or the engine on its own.
- Only through the provider's own CLI, found at the paths setup already trusts. On Windows it is started with the installers' allow-list environment plus what the CLI needs to find its sign-in (`CODEX_HOME`) and the network (proxy variables); on the Mac as setup starts the CLI today. gas reads no token for it and adds no HTTPS endpoint.
- Only the documented messages `initialize`, `initialized`, `account/rateLimits/read` and `account/rateLimitResetCredit/consume`. The CLI's output is parsed for the fields named in this spec and otherwise dropped: never shown, logged or put in Copy diagnostics.
- A security review of this path before it ships, like a new provider (ADR 0004).

### Claude

- Built in the same shape, switched off until the count can be read.
- **To find the count:** the next time the owner holds a Claude reset, repeat the read-only check from 2026-12-22 (one `/api/oauth/usage` request, field names only) and see which `null` field filled in. If none did, the count comes from another request that Claude Code makes, and Claude stays "use only" or waits.
- **To use a reset:** gas opens a terminal on Claude Code with `/limit-reset`, the way `Sign in…` opens a terminal today, and Claude Code asks its own confirmation. This is unverified: it must be tried once with a real reset, by the owner.
- Until then the Claude rows show nothing new.

### Both apps

- The Mac app reads the summary from `UsageCore` and draws it in SwiftUI.
- On Windows the engine puts the summary into each provider's state and accepts a `useReset` command; the C# app draws the panel line, the menu row, the confirmation and the notification. The Windows session builds and tests the C# half.
- What's new on both: "Limit resets: gas shows the resets you have, tells you when you get one, and can use one for you." Revision 6.
- Analytics, Mac only as today and only with the details checkbox: how many reset notifications were shown and how many times `Use reset` succeeded. No counts of resets held.

## Testing

- Unit tests first for: the count text (`0` nothing, `1`, `2` and more `1+`), the Codex mapping, the notification rule (higher count only, silent on first sight, saved across restarts, one per increase), the mapping of each `consume` answer, the idempotency key reused within one attempt, and leak tests that CLI text never reaches a snapshot, a log line or Copy diagnostics.
- The CLI conversation is tested against a fake `app-server` script, never the real one.
- **A real `consume` is run only by the owner**, on a test copy, when he chooses to spend a reset. No agent runs it. He holds one Codex reset that expires on 2026-12-26.

## Left to the builder

- Type and field names, and where the "last seen count" is stored on each platform.
- The exact SF Symbol and the Windows glyph for the circular arrows.
- How gas holds a two-way conversation with the CLI. No gas code does this today: `ProcessRunner` and `HiddenChild` give the child no stdin. `app-server` exits when its stdin closes, before a slow answer arrives (checked), so stdin must stay open until the answer is read.
- The time limits for the CLI read and for `consume`.

## Owner's answers (2026-12-22)

1. The icon: the circular arrows, in both places.
2. Silent on first sight: yes. gas does not notify for a reset you already had when you update.
3. No setting to hide the count on the panel.
4. Telling the user on the Mac: the icon glows, and a gas dialog with `Copy that` shows when macOS notifications are not allowed. No green frame around the provider.
