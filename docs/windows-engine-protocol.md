# gas engine protocol (Windows)

`gas-engine.exe` runs the usage logic. `Gas.exe` (the C# UI) starts it as a child process and talks to it over the child's stdin and stdout. This page is the contract between the two. Decisions behind it: [ADR 0011](adr/0011-windows-ui-over-a-swift-engine.md).

## Launch

```
gas-engine.exe [--state-dir <folder>] [--app-version <version>]
```

| Input | Meaning |
|---|---|
| `--state-dir <folder>` | Where the engine keeps its files. First choice. |
| `GAS_STATE_DIR` (env) | Used when `--state-dir` is missing. |
| default | `%LOCALAPPDATA%\gas`. |
| `--app-version <v>` | Shown in `hello` and in diagnostics. Default `dev`. |
| `GAS_DEBUG_DEMO` (env, any non-empty value) | Demo mode: canned numbers, no network, no sign-in files read, no board, history or alert state written. Its settings go to a `demo` folder inside the state folder, so the real `settings.json` is never read or changed. For UI work and screenshots only. |
| `GAS_DEBUG_WHATSNEW` (env, any non-empty value) | Debug builds only: `whatsNew.unseen` is true at start, whatever is stored, until `whatsNewSeen`. For testing and screenshots. A release engine ignores it. |
| `GAS_DEBUG_THEME` (env, `christmas`, `newyear` or `none`) | Debug builds only: forces the season instead of the date, for `panel.seasonalTheme` (still off while `holidayDecoration` is off) and the seasonal What's new item. Any other value is ignored. A release engine ignores it. |
| `GAS_DEBUG_UPDATE` (env, `<version>` or `<version>:<phase>`) | Debug builds only, for the self-test and screenshots: update checks find a made-up release of that version without any network, and a download of it always fails (`Update failed: the download did not finish`); nothing is ever run. With `:available`, `:downloading`, `:installing` or `:failed` the engine starts in that phase. Any other value is ignored. A release engine ignores it. Example: `GAS_DEBUG_UPDATE=9.9.9:available`. |
| `GAS_DEBUG_RESETS` (env, any value, also an empty one) | Debug builds only: Codex shows made-up limit resets (2 for the value `2`, none for `0`, otherwise 1), new at start, the first one expiring four days ahead. `useReset` then talks to an in-memory stand-in that takes two seconds, answers "reset" and lowers the count by one. No `codex` process is started, no notification is sent and nothing about resets is saved. Codex must have a row in `providers`, so with `GAS_DEBUG_DEMO` it works without a sign-in. A release engine ignores it. |
| `ANTHROPIC_BASE_URL`, `CHATGPT_BASE_URL` (env) | Debug builds only, for development: an `https` URL, or `http` to `127.0.0.1` or `localhost`. Anything else is ignored. A release engine ignores both and always uses the fixed HTTPS endpoints (ADR 0004). |

Files in the state folder: `settings.json`, `alert_state.json`, `reset-attempts.json` (the key of a `useReset` whose end is not known, and which reset is still new), `usage_board.json`, `usage_history.json`, the `sign-in` folder (the sign-in script and its marker; only the user can open it), and the `updates` folder (the downloaded installer; only the user can open it, and the engine empties it at every start and before every download). The engine is the only writer. The UI never reads or writes them.

Start the engine with `CreateNoWindow = true` and redirected stdin and stdout, and read stdout all the time: the engine waits while the pipe is full. The CLIs it runs for setup get no window of their own; only the sign-in console is visible.

The engine needs no Swift runtime DLLs (it links the Swift runtime statically). It needs the Microsoft Visual C++ runtime (`vcruntime140.dll`, `msvcp140.dll`), which the installer must ship next to it or install.

## Lifecycle

- One JSON object per line, UTF-8, ending in `\n`. Every object has a `type`.
- The first line from the engine is `hello`. The UI checks `protocol`; a different number means the UI must not use this engine.
- After `hello` the engine sends `state` at once, then refreshes. A start counts as a manual refresh: the manual debounce (60 s, counted from the latest request of any enabled provider) applies instead of the request floor. A start inside it refreshes every provider once when it ends (ADR 0028).
- The engine sends `state` after every change, after every command it understood, and at least once a minute.
- A line the engine cannot read, or a `type` it does not know, is ignored. Extra fields are ignored.
- The engine exits when its stdin closes or on `quit`. Close stdin to stop it.
- Stdout carries protocol lines only. Stderr is not part of the protocol.
- No message carries a token, an account id or text from a server.
- Dates are ISO 8601 strings in UTC, for example `2026-12-16T12:00:00Z`.
- A field whose value is absent is left out (read a missing field as `null`).

Fixtures: `Tests/UsageEngineTests/Fixtures/protocol/` holds one file per message (`hello.json`, `state-healthy.json`, `state-problems.json`, `state-setup.json`, `state-setup-busy.json`, `state-grok.json`, `state-christmas.json`, `state-update-available.json`, `state-update-downloading.json`, `state-update-installing.json`, `state-update-failed.json`, `state-update-check-failed.json`, `state-resets.json`, `state-resets-failed.json`, `notify.json`, `notify-reset.json`, `diagnostics.json`, and `inbound/*.json` (including `whatsNewSeen.json` and `update-check.json`, `update-install.json`, `update-later.json`, `useReset.json`, `resetsSeen.json`) for the UI's commands). Regenerate them with `GAS_UPDATE_FIXTURES=1 swift test --filter UsageEngineTests.ProtocolFixtureTests`. The Swift tests check them, so the C# tests can trust them.

## Engine → UI

### `hello`

| Field | Type | Meaning |
|---|---|---|
| `protocol` | int | Protocol version. Now `1`. |
| `engineVersion` | string | The `--app-version` value. |
| `platform` | string | `windows`, `macos` or `other`. |

### `notify`

A toast to show. The engine already applied the once-per-window rule; show every `notify` you get.

| Field | Type | Meaning |
|---|---|---|
| `id` | string | Stable id, for example `openai#session#critical`. A newer toast with the same id may replace the old one. |
| `provider` | string | `claude`, `openai` or `xai`. |
| `title`, `body` | string | The texts to show. |
| `level` | string | `warning`, `critical`, `lowFuel` or `reset`. `reset`: the user got a limit reset (id `openai#reset`), sent once per arrival and only while `notifyNewReset` is on. |

### `diagnostics`

The answer to `copyDiagnostics`. `text` is the report to put on the clipboard.

### `state`

The whole picture. Draw from the latest `state` only.

| Field | Type | Meaning |
|---|---|---|
| `generatedAt` | date | When the engine made this state. Use it to show that the numbers are old when the engine stops sending. |
| `loading` | bool | No data yet at all. Show "Loading…". |
| `providers` | array | Enabled providers that have data, in display order. See below. |
| `availableProviders` | array | Every provider this PC offers, for Settings: `id`, `name` (Settings label), `enabled`, `canDisable` (false for the last enabled one), `helpText` (string?, a line to show under the label; today only for `xai`). |
| `footerText` | string? | The popup footer, for example `Updated 3m ago · Next refresh in 2 mins`. One counter for all providers: the smallest age and the smallest countdown among those whose status is `ok`, or, when none is, among those that still have limits. Without any limits there is no `Updated` part (ADR 0028). |
| `tray` | object | The tray icon. See below. |
| `settings` | object | Every setting with its current value. See Settings. |
| `refresh` | object | `inFlight` (bool), `manualAllowed` (bool), `manualAllowedAt` (date?, when the Refresh button works again), `manualWaitText` (string?, for example `Try again in 42 seconds`). The engine sends a new `state` when `manualAllowed` changes. |
| `alerts` | object | `active` (bool, any alert blinking), `endsAt` (date?), `blinkPeriod` (seconds on, then off), `blinks` (count). When `active` turns true, show the floating panel if it is hidden; when it turns false, hide it again if it was shown only for the alert. |
| `setup` | object? | The setup window. See below. Always sent by the engine; left out only in old fixtures. |
| `firstRun` | object? | Present until the UI sends `setSetting setupShown true`. See First run. |
| `whatsNew` | object | What's new. See below. An older engine leaves it out: read that as nothing unseen and no items. |
| `update` | object | Update checks. See below. An older engine leaves it out: read that as phase `idle`, no dot and no banner. |
| `panel` | object | The floating panel as a whole. See below. Always sent, `{}` without a theme; an older engine leaves it out: read that as no theme. |

#### `providers[]`

| Field | Type | Meaning |
|---|---|---|
| `id`, `name` | string | `claude` / `Claude`, `openai` / `OpenAI`. |
| `enabled` | bool | Always true here; disabled providers are left out. |
| `status.kind` | string | `ok`, `stale`, `needsSignIn`, `accessDenied`, `error`, `rateLimited`. |
| `status.message` | string? | The line to show when the status is not `ok`. |
| `status.tone` | string | `normal`, `warning` (orange) or `error` (red). |
| `status.offersSignIn` | bool | Show "Sign in…". |
| `status.offersSetup` | bool | Show "Set up…" (when there is no sign-in link). |
| `status.until` | date? | End of a rate-limit wait. |
| `fetchedAt` | date | When the numbers were read. |
| `ageText` | string | The age of the same counter, for example `12m ago`: equal for every provider, so the floating panel shows it once. Empty when no provider has limits. |
| `dataFromText` | string? | `Data from Dec 16, 3:04 PM`, under the status when it is not `ok`. |
| `emptyText` | string? | `Waiting for first data…` when there are no limits and no message. |
| `placeholderLabels` | [string] | Labels for the empty rows when `limits` is empty. |
| `nextRefreshAt`, `nextRefreshText` | date, string | Next refresh for this provider, for example `in 4 mins`. |
| `limits` | array | See below. |
| `headlineLimitId` | string? | The limit that decides whether the provider can be used. |
| `sessionLimitId`, `weeklyLimitId`, `scopedLimitId` | string? | The session, weekly and per-model limits, if any. `scopedLimitId` marks the pointer on the panel bar and is absent for Gemini. |
| `panel.percentText` | string | The number for a single bar in the floating panel. |
| `panel.backLimitId`, `panel.frontLimitId` | string? | Single bar: draw the back layer, then the front layer on top. Gemini has only the front layer, its headline limit. |
| `panel.doubleBarLimitIds` | [string] | Double bars: one bar per id, in this order. |
| `panel.minimizedText` | string | The number for the minimized panel: the time left (`1h 20m`) while the provider runs low, as in the Mac menu bar, else the same text as `panel.percentText`. |
| `panel.minimizedLowFuel` | bool | True when `panel.minimizedText` is the time left; the UI draws it in orange. |
| `panel.resetsText` | string? | The number next to the circular-arrows icon, `1` or `1+`. Absent when the provider has no reset: draw no icon and leave no space. |
| `panel.resetsHelp` | string? | The tooltip for the circular-arrows icon and its number, shown on hover; the same text as `resets.countHelp`. Present exactly when `panel.resetsText` is. |
| `panel.resetsNew` | bool? | The circular-arrows icon glows (a slow, soft green pulse on the icon alone). Present exactly when `panel.resetsText` is; the same value as `resets.isNew`. |
| `lowFuel`, `lowFuelText` | bool, string? | The pump mark and its time, for example `25m`. |
| `alert` | object? | Blinking badge: `startedAt`, `critical`, `lowFuel`, `badge` (`warning`, `critical` or `lowFuel`). |
| `helpText` | string | Tooltip for the provider in the floating panel (lines joined by `\n`). |
| `resets` | object? | The limit resets the user holds. Present only while there is at least one, or a result to show. See below. |

#### `providers[].limits[]`

| Field | Type | Meaning |
|---|---|---|
| `id`, `label` | string | For example `session` / `Session (5h)`. |
| `percentUsed` | number | Raw used percent. |
| `displayPercent` | int | The percent to show (left or used, per `usageDisplay`). |
| `percentText` | string | The menu text: `28% left` or `72%`. |
| `shortPercentText` | string | `28%`, for the panel. |
| `barFraction` | number | Bar fill, 0 to 1. |
| `severity` | string | `normal`, `warning`, `critical`. Front and back layer colors follow it. |
| `palette` | string | Menu bar color: `red`, `orange`, `green`, `white` or `purple`. |
| `purpleLevel` | number? | For `purple`: 0 (light lavender) to 1 (dark purple). |
| `barLetter` | string | `h`, `w`, `d` or empty, under a double bar. |
| `resetsAt` | date? | The reset time. |
| `resetText` | string? | `Resets in 5d 21h` or `Resets on Friday at 2am`, per `showResetCountdown`. |
| `resetHint` | string? | The other form, for the hover hint. |
| `forecastText` | string? | `empty in 2h 10m`, shown after the percent. |
| `lowFuel`, `lowFuelHint` | bool, string? | Show the pump mark with the hint `Empty in 25m at this pace`. |
| `helpText` | string | Panel tooltip for this bar, for example `Weekly: 59% left`. |

#### `providers[].resets`

A limit reset is a one-time refill of the usage limits, saved on the user's account ([ADR 0022](adr/0022-gas-can-ask-a-provider-cli-to-use-a-reset.md)). The engine decides every word and when the button works; the UI draws, asks for the confirmation and sends `useReset`.

| Field | Type | Meaning |
|---|---|---|
| `countText` | string? | `1`, or `1+` for more than one. For the circular-arrows icon at the right end of the provider's header line. Absent when only a result is left to show. |
| `countHelp` | string? | The tooltip for the circular-arrows icon and its number, shown on hover. It ends with `. Click to use it.` while the count is clickable, which is while `canUse` is true: a click on the count, in the popup or on the panel, opens the same confirmation as the button. Present exactly when `countText` is. |
| `rowText` | string? | The whole menu row, for example `New: 1 reset available · use by Dec 26`. Absent exactly when `countText` is: then draw no row. |
| `isNew` | bool | The panel icon glows. `resetsSeen` ends it. `rowText` keeps its `New: ` until the next `resetsSeen`. |
| `canUse` | bool | Show the button with `useText`, enabled. |
| `offer` | string? | What the button is for: an opaque random value, good for one attempt. `useReset` has to repeat it. It changes after each attempt, and when the account or its count changes. Present exactly when `canUse` is true. |
| `working` | bool | Show the button with `checkingText`, disabled: an attempt runs, or newer data has not arrived yet. With both `canUse` and `working` false there is no button. They are never both true. |
| `resultText` | string? | How the last attempt ended, a line under the row. |
| `fallbackURL` | string? | Show a link with `fallbackText` under `resultText` that opens this page in the browser. Nothing is sent, and nothing opens by itself. |
| `fallbackText` | string? | `Open Codex`. Present exactly when `fallbackURL` is. |
| `useText`, `checkingText` | string | `Use reset`, `Checking your limits…`. |
| `confirmTitle`, `confirmDetail`, `cancelText` | string | The confirmation: `Use a Codex reset?`, `It refills your Codex limits now. This can't be undone.`, `Cancel`. Its other button is `useText`. |

- The button opens the confirmation, and so does a click on the count while `canUse` is true. Only the confirmation's `useText` button sends `useReset`; Enter must not press it and Escape cancels, because a reset cannot be taken back.
- Keep the `offer` of the `state` the confirmation was opened for, and send that one with `useReset`. Close the confirmation without sending when `canUse` turns false or `offer` changes: the reset the user was asked about is no longer on offer. An offer that was sent once is used up: never send it again, take the next one from the `state`.
- After `useReset` a `state` with `working` true follows, then one with `resultText`. The engine then refreshes as soon as its request floor allows, and `working` turns false with the new data.
- A second `useReset` while `working` is ignored. The engine never repeats an attempt by itself.
- The button goes away by itself when the data is ten minutes old or the last fetch failed; the count stays.

#### `tray`

| Field | Type | Meaning |
|---|---|---|
| `text` | string | The number to draw (no `%`), or `–` without data. |
| `providerId` | string? | Whose number it is: the enabled provider closest to empty. |
| `severity` | string | `normal`, `warning` or `critical`: the color of the number. |
| `lowFuel` | bool | Draw the pump mark. |
| `dot` | bool | Draw the dot: `update.dot` or `whatsNew.unseen`, as on the Mac. The floating panel draws the same dot in its top-left corner. |
| `tooltip` | string | Tooltip text, under 120 characters, lines joined by `\n`. |

#### `panel`

| Field | Type | Meaning |
|---|---|---|
| `seasonalTheme` | string? | The holiday decoration on the panel's top-left corner: `christmas` (a Santa hat), `newYear` (a party hat), or absent or null for none. The engine decides it with `SeasonalTheme` from `UsageCore` and the user's local calendar, and leaves it out while `holidayDecoration` is off; the UI never looks at the clock. A value the UI does not know means none. The engine sends a new `state` at local midnight, so following `state` is enough. Example: `"panel":{"seasonalTheme":"christmas"}`. |

#### `setup`

Draw the Mac setup window from it: the title, the subtitle, one row per provider and a button with `doneLabel`. The engine decides every text and button.

| Field | Type | Meaning |
|---|---|---|
| `title`, `subtitle`, `doneLabel` | string | `Set up providers`, `Connect the tools gas uses to read your usage.`, `Done`. |
| `rows` | array | One per provider this PC offers, in display order. See below. |
| `busy` | bool | A row is working (installing, waiting for sign-in, reading usage, checking). |
| `needsAttention` | bool | An enabled provider needs the user (CLI missing, not logged in, a failed step). |
| `openRequest` | int | Starts at 0. When it grows, open the setup window (a `signIn` that could not start). |

`rows[]`:

| Field | Type | Meaning |
|---|---|---|
| `provider`, `name` | string | `claude` / `Claude`, `openai` / `OpenAI`, `xai` / `xAI`, `gemini` / `Gemini`. |
| `kind` | string | `checking`, `ready`, `cliMissing`, `notLoggedIn`, `rateLimited`, `readError`, `signInNeeded`, `turnedOff`, `installing`, `waitingForSignIn`, `readingUsage`, `installFailed`, `binaryNotFound`, `loginTimedOut`, `loginCheckFailed`, `cancelled`. For icons and tests only; draw from the texts. |
| `title` | string | The bold line: the name, or `Claude — ready` with a green check when `tone` is `ready`. |
| `statusText` | string | The line under it (not shown for `ready`). |
| `tone` | string | `normal`, `ready` (green), `muted` (gray, for `Not used`). |
| `busy` | bool | Show a spinner; the row has no buttons then. |
| `needsAttention` | bool | This row is a reason for `setup.needsAttention`. |
| `buttons` | array | `id`, `label`, `style` (`primary`: a button on the right; `link`: the small `Don't use` link under the text). Ids: `setUp`, `tryAgain`, `use`, `dontUse` (send `setup` with that action) and `openInstallPage` (open `installPageUrl` in the browser; nothing is sent). |
| `installPageUrl` | string? | The vendor's install page, only with an `openInstallPage` button. |

A provider that is off has a row too: `turnedOff` with `Use` when its CLI is installed, `cliMissing` with the usual install buttons when it is not. It has no `dontUse` and never needs attention. When a set-up or `Try again` finds the CLI, the provider is turned on.

Rows read `checking` until the engine has looked at the CLIs: at the first launch, and after `setupInspect`. Send `setupInspect` each time the setup window opens.

#### `whatsNew`

The engine owns the Windows list and decides when it is unseen; the UI only draws it.

| Field | Type | Meaning |
|---|---|---|
| `unseen` | bool | Show the "What's new" row in the popup and the dot. |
| `title` | string | `What's new in gas`. |
| `revision` | int | The revision of these notes. Now `6`. |
| `items` | array | The season's greeting and the latest release only. `icon` (string key: `resets`, `fixes`, `sidebar`, `panel`, `login`, `update`, `holiday-christmas`, `holiday-newyear`, `holiday`; the UI maps it to a glyph and draws a neutral one for a key it does not know), `title`, `detail`. |
| `history` | array | The earlier releases, newest first: `version` (for example `1.0.42`) and `items`, shaped like `items` above. An older UI may ignore it. |

In season the first item greets it: `Merry Christmas 🎄` (`holiday-christmas`) or `Happy New Year 🎉` (`holiday-newyear`), with the detail `A festive hat sits on the floating panel. Turn it off in Settings → Floating panel.` It follows the same theme as `panel.seasonalTheme` but not the `holidayDecoration` switch, as on the Mac. Out of season it is left out. Then `Never miss a reset`.

The Windows view shows `history` under an `Earlier` row, closed by default, newest first, each release under its version, in a list that scrolls.

The seen revision is stored in `settings.json` as `whatsNewSeenRevision` (the Mac key). `setSetting` cannot change it; only `whatsNewSeen` and the first-run rule do. `unseen` follows `WhatsNewDecision`: a fresh install (the engine started with `setupShown` false) never shows the notes, and when `setupShown` turns true in that run the engine stores the current revision as seen. An install that already had `setupShown` true shows them while nothing is stored or the stored revision is lower.

#### `update`

The engine checks GitHub, downloads and verifies the installer, and starts it; the UI only draws the texts and sends `update` commands. The rules are the Mac's (`UpdateModel`, `UpdateDecision`, `ReleaseClient`, `UpdateDownloader` in `UsageCore`).

| Field | Type | Meaning |
|---|---|---|
| `phase` | string | `idle`, `checking`, `upToDate`, `checkFailed`, `available`, `downloading`, `installing` or `failed`. For tests and icons; draw from the texts. |
| `version` | string? | The new version, for example `1.0.41`. Present in `available`, `downloading`, `installing` and `failed`. |
| `dot` | bool | True in `available`, `downloading`, `installing` and `failed`. Part of `tray.dot`; also the dot on the Settings button in the popup footer, as on the Mac. |
| `banner` | object? | The popup's update banner. Present exactly when `dot` is true. See below. |
| `statusText` | string | The line next to the "Check for updates" button in Settings → General, for example `Version 1.0.40`, `Checking…`, `Up to date (1.0.40)`, `Couldn't check: GitHub answered HTTP 403`, `GitHub is busy, try again at 5:36pm`, `Downloading…`, `Installing…`, `Update failed: the checksum does not match`. |
| `checkLabel` | string | `Check for updates`: the Settings button that sends `update` `check`. |
| `checkEnabled` | bool | False while `checking`, `downloading` or `installing`: draw the button disabled. |
| `installLabel` | string? | `Update available`, only in `available`. When present, Settings shows a prominent button with this label that sends `update` `install`, in place of `statusText` (the Mac Settings row). |
| `releasePageUrl` | string | `https://github.com/gilador/gas/releases/latest`, a fixed URL, for the `openReleasePage` button. |

`banner`:

| Field | Type | Meaning |
|---|---|---|
| `text` | string | `gas 1.0.41 is available`, `Downloading gas 1.0.41…`, `Installing gas 1.0.41… gas will restart.`, or `Update failed: <reason>`. |
| `tone` | string | `normal`, or `warning` (orange text, the Mac's failed banner). |
| `busy` | bool | Show a small spinner before the text (`downloading`, `installing`); there are no buttons then. |
| `buttons` | array | `id`, `label`, `style` (`primary`: the default, right-most button; `secondary`). In order, left to right. Ids: `later` (send `update` `later`), `install` (send `update` `install`; labelled `Update` or `Try again`), `openReleasePage` (open `releasePageUrl` in the browser; nothing is sent). |

Draw the banner as the Mac menu does: above the providers, between dividers, only while `banner` is present. `available`: the text in bold, then `Later` and `Update`. `failed`: the orange text on its own line, then `Open release page` on the left and `Try again` on the right.

Phases, and what moves between them:

```
idle ──check──▶ checking ──▶ upToDate | checkFailed | available
idle ──(automatic check finds a newer version)──▶ available
available ──later──▶ idle            (that version is skipped until a newer one or a manual check)
available | failed ──install──▶ downloading ──▶ installing ──(the installer quits gas)
                                     │               └──(not quit after 10 min)──▶ failed
                                     └──(download or checksum fails, installer does not start)──▶ failed
```

- Automatic checks: the first one minute after the engine starts, then every six hours from the start, only while `checkForUpdates` is on. They never show `checking`, and a failed one changes nothing (the next one comes six hours later). One that finds no newer version (or only the skipped one) moves `upToDate`, `checkFailed`, `available` and `failed` back to `idle`, as on the Mac.
- `check` (manual, from Settings) runs whatever `checkForUpdates` says, ignores the skipped version, and shows `checking`, then `upToDate`, `checkFailed` or `available`.
- A release without the Windows installer and its `.sha256` (a Mac-only release) is "no update": `upToDate` after a manual check, `idle` after an automatic one.
- The engine reads the latest version from the redirect of `https://github.com/gilador/gas/releases/latest`, then makes sure the installer's `.sha256` is there. It asks GitHub's API only when one of the two gives no clear answer, so the reasons in `checkFailed` come from the API ([ADR 0037](adr/0037-the-update-check-reads-the-release-page.md)).
- A newer version is one that `UpdateDecision` says is greater than the engine's `--app-version`. An engine whose version is not a number (`dev`) never checks.
- `later` stores the version as `skippedUpdateVersion` in `settings.json` (the Mac key). `setSetting` cannot change it.
- Every reason in `checkFailed` and `failed` is a fixed text: `GitHub answered HTTP <code>`, `GitHub is busy, try again at <time>` (GitHub's request limit is used up; shown without `Couldn't check:`, and `try again later` when GitHub gives no time within the next hour), `GitHub's answer could not be read`, `GitHub could not be reached`, `the release has no checksum`, `the checksum does not match`, `the download did not finish`, `the download could not be saved`, `the installer did not start`, `the installer did not finish`.
- Commands that do not fit the phase are ignored (`install` outside `available` and `failed`, `later` outside `available`, `check` while `checking`, `downloading` or `installing`).

**Who starts the installer: the engine** ([ADR 0018](adr/0018-windows-engine-starts-the-installer.md)). It downloads `gas-<version>-windows-x64.exe` and its `.sha256` from `https://github.com/gilador/gas/releases/download/` only (HTTPS to the end of any redirect, at most 64 KB for the checksum and 512 MB for the installer, counted while the bytes arrive, and refused at once when the declared length is larger), checks the SHA-256 in memory before it writes anything, saves the file into `<state dir>\updates` (a folder only the user can open), checks the file's SHA-256 again right before it starts it, and starts `<file> /VERYSILENT /SUPPRESSMSGBOXES /NORESTART` with `CreateProcess`, detached, with no inherited handles, asking Windows to take it out of any job (and starting it plainly if Windows refuses). The saved file's name comes from the version, never from the server: both download URLs must end in exactly `gas-<version>-windows-x64.exe` and `gas-<version>-windows-x64.exe.sha256` (no `..` segment, no percent-encoding), and the `.sha256` file must be `<hash>  gas-<version>-windows-x64.exe`. The installer gets only the system variables of the engine's environment (`SystemRoot`, `windir`, `SystemDrive`, `ComSpec`, `PATH`, `PATHEXT`, `TEMP`, `TMP`, `USERPROFILE`, `HOMEDRIVE`, `HOMEPATH`, `APPDATA`, `LOCALAPPDATA`, `ProgramData`, the `ProgramFiles` and `CommonProgramFiles` variants, `PUBLIC`, `ALLUSERSPROFILE`, `OS`, `PROCESSOR_ARCHITECTURE`, `PROCESSOR_ARCHITEW6432`, `NUMBER_OF_PROCESSORS`, `PSModulePath`; `WindowsEnvironment.installerNames`), so API keys, tokens and proxy settings reach neither it nor the PowerShell it starts. A file that fails a check is never written or is deleted, and is never run. The reasons:

- The engine runs in the UI's job object, which has `JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK`, so anything the engine starts is outside that job and survives when the UI closes the job. The installer does not run inside the engine's own `HiddenChild` jobs either. So it outlives both `Gas.exe` and `gas-engine.exe`, which it stops before it copies.
- The check and the start happen in one process, a moment apart. Telling the UI to run a file would add a message that names a path to execute; the engine keeps that out of the protocol.
- The installer then asks the running gas to quit (`Local\gas.ui.quit`), replaces the files and starts gas again; the new engine starts in `idle` and empties the `updates` folder (a file still in use stays until the next start).

So the UI never runs anything for updates. There is no message that carries a file path.

#### First run

`firstRun` has `ready` (bool) and `openSetup` (bool). At the first launch (`setupShown` is false) the engine refreshes, turns the providers on or off to match what is installed (see Settings), checks every CLI, then sets `ready`. When `ready` turns true: if `openSetup` is true, open the setup window; otherwise go on as after any start (the privacy notice comes in phase 7). Then send `setSetting` with `setupShown` true, which removes `firstRun`. This is the Mac order: refresh → inspect → setup window or privacy notice, once.

## UI → Engine

| Message | Fields | Effect |
|---|---|---|
| `refresh` | | Manual refresh of every enabled provider, except rate-limited ones. The engine keeps one debounce for all of them, so inside it nothing is fetched (ADR 0028). |
| `setSetting` | `key` (string), `value` (JSON) | Changes a setting. An invalid value is ignored; the next `state` shows the real value. |
| `setProviderEnabled` | `provider` (string), `enabled` (bool) | Same as `setSetting` with `providerEnabled.<id>`. Turning one on refreshes it. The last enabled provider cannot be turned off. |
| `copyDiagnostics` | | The engine answers with `diagnostics`. |
| `menuOpened` | | The popup opened. Accepted; no effect yet. |
| `networkChanged` | `connected` (bool) | Send on every network change. After a disconnect, `connected: true` refreshes each provider as soon as its request floor allows. |
| `quit` | | The engine exits. |
| `setup` | `provider` (string), `action` (string) | A setup row's button: `setUp`, `tryAgain`, `dontUse`, `use`, or `cancel`. `setUp` on a `signInNeeded` row opens the same sign-in console as `signIn`, because the CLI can still report the old account as signed in. `cancel` without `provider` stops every row; send it when the setup window closes. `dontUse` on the last enabled provider is ignored. |
| `setupInspect` | | Checks every row again (CLI installed, logged in). Send it when the setup window opens. |
| `whatsNewSeen` | | The user opened What's new (the popup section or the window). Stores the current revision as seen; `whatsNew.unseen` turns false. |
| `update` | `action` (string) | `check` (Settings' "Check for updates"), `install` (the `install` button of the banner, or Settings' `installLabel` button) or `later` (the `later` button). See `update`. Any other action is ignored. |
| `useReset` | `provider` (string), `confirmed` (bool), `offer` (string) | Uses one limit reset through the provider's CLI. Send it only after the user confirmed, with `confirmed` `true` and the `offer` the confirmation was opened for. With any other `confirmed`, with an `offer` that is not the current one, or without one of them, the engine does nothing. Only `openai` can do it today; any other provider is ignored. See `providers[].resets`. |
| `resetsSeen` | `provider` (string) | The popup opened while a provider has `resets`. Send it once per opening, not once per provider and not on every `state`: the first one ends the glow, the next one also removes `New: ` and an old `resultText`. |
| `signIn` | `provider` (string) | The popup's "Sign in…" link. The engine opens a console window that signs in, and refreshes when it is done. If the CLI is missing or the window cannot open, `setup.openRequest` grows and the rows are checked again. |

## Settings

Keys and defaults match the Mac app. Numbers snap to their step.

| Key | Type | Default | Allowed |
|---|---|---|---|
| `warningThreshold` | number | 65 | 15 to 100, step 1 |
| `criticalThreshold` | number | 85 | 15 to 100, step 1 |
| `usageDisplay` | string | `remaining` | `remaining`, `used` ("Show remaining") |
| `showResetCountdown` | bool | true | "Show time left until reset" |
| `showTimeToEmpty` | bool | true | "Show pace forecast" |
| `showDesktopPanel` | bool | true | Floating panel on |
| `panelExtended` | bool | false | Double bars; no effect while `panelMinimized` is on |
| `panelMinimized` | bool | false | Minimized panel: no bars, only icon, number and age |
| `panelHorizontal` | bool | false | Horizontal panel |
| `panelTransparency` | number | 0.05 | 0 to 1, step 0.05 |
| `holidayDecoration` | bool | true | "Holiday decoration": `panel.seasonalTheme` is sent only while it is on |
| `notifyNewReset` | bool | true | "Tell me when I get a reset" (Settings → Notifications). Off: no `notify` with level `reset`, and a new reset does not glow; the count still shows |
| `desktopPanelOriginX`, `desktopPanelOriginY` | number or null | null | Saved panel position; null means none |
| `renewClaudeToken` | bool | true | Renew the Claude token automatically |
| `renewOpenAIToken` | bool | true | Renew the OpenAI token automatically |
| `checkForUpdates` | bool | true | "Check for updates automatically" (Settings → General). Off stops the automatic checks only |
| `launchAtLogin` | bool | true | The UI writes the `Run` key; the engine only keeps the value |
| `providerEnabled.claude`, `providerEnabled.openai` | bool | true | |
| `setupShown` | bool | false | The first launch is handled; see First run |

Grok (`xai`) and Gemini (`gemini`) are offered on Windows as on the Mac and are off by default (`providerEnabled.xai` and `providerEnabled.gemini` are `false`). A `providerEnabled` flag the user has not chosen follows the PC: after the first refresh of every start, and after a successful set-up, the engine stores it as on when the CLI is found or the last fetch found a sign-in to use (status ok, stale or rate-limited), and as off otherwise. It changes nothing when that would leave every provider off (ADR 0024). Beside each flag it stores this way, the engine stores `providerAutomatic.<id>`: `true` in `settings.json`. A flag without that mark is the user's choice, also one from an older version, and the engine never changes it. `setSetting` or `setProviderEnabled` with a `providerEnabled` value, also the value it already has, and the setup actions `use`, `dontUse`, `setUp` and `tryAgain` (once the CLI is found) make the flag a choice and remove the mark. The mark is not in `state.settings`, and `setSetting` cannot change it. Unknown keys in `settings.json` are kept. A broken `settings.json` reads as defaults and stays as it is until a setting changes.

## Setup on Windows

- Installers: the vendors' official PowerShell one-liners, run hidden by Windows PowerShell with a 5-minute limit. Claude Code: `irm https://claude.ai/install.ps1 | iex` ([docs](https://code.claude.com/docs/en/setup)). Codex CLI: `irm https://chatgpt.com/codex/install.ps1 | iex` with `CODEX_NON_INTERACTIVE=1` ([docs](https://github.com/openai/codex)). Grok CLI: `irm https://x.ai/cli/install.ps1 | iex` ([page](https://x.ai/cli)). Antigravity CLI, for Gemini: `irm https://antigravity.google/cli/install.ps1 | iex` ([page](https://antigravity.google/download)); Gemini CLI is used when it is there but never installed. Their output is never read; a failure shows a fixed gas text.
- A tool without an installer gets `Open install page` and `Try again` instead of `Set up`.
- CLIs are looked for in `%USERPROFILE%\.local\bin`, `%LOCALAPPDATA%\Microsoft\WinGet\Links` (Claude), `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin` (Codex), `%APPDATA%\npm` (`.cmd`), `GROK_BIN_DIR` (when absolute), `%USERPROFILE%\.grok\bin` (Grok) and `%LOCALAPPDATA%\agy\bin` (Antigravity), then with `where.exe $PATH:<name>`; for Gemini the names are `agy`, then `gemini`.
- Login status: Claude Code and Codex are asked (`auth status`, `login status`), hidden. Grok is never run for it: as on the Mac, its status comes from its sign-in file (`%USERPROFILE%\.grok\auth.json`, or `GROK_HOME\auth.json`), read only. Gemini works the same way, from the token files under `%USERPROFILE%\.gemini`.
- Setup signs in to Gemini in the console window described next, because `agy` and Gemini CLI sign in there; the other tools sign in hidden and open the browser.
- Sign-in from the popup: the engine writes a PowerShell script (UTF-8 with BOM) into `<state dir>\sign-in` and starts `powershell.exe -NoProfile -ExecutionPolicy Bypass -File <script>` in a new console window. The window stays open until the user presses Enter or closes it.
- Token renewal: with `renewClaudeToken` on, the engine runs `claude -p "Reply with OK" --model haiku --tools= …` hidden, at most once an hour, as on the Mac. With `renewOpenAIToken` on, it starts `codex app-server` as for a reset and sends only `account/rateLimits/read`, at most once an hour, when the Codex token has expired (ADR 0034).

## Using a reset on Windows

- The engine finds Codex as setup does and starts `codex app-server` hidden, in a job that ends with the engine, for one conversation: to read the expiry dates when it has none for the current count (after a failure no sooner than ten minutes later), and once per `useReset`. A `.cmd` shim from npm runs through `cmd.exe`, as in setup.
- The child gets the system variables that the update installer gets, plus `CODEX_HOME` and the proxy variables (`HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, `NO_PROXY`), so no API key or token variable reaches it. `NoDefaultCurrentDirectoryInExePath` is set to `1`, so that `cmd.exe` runs no program from the working folder.
- Its stderr is dropped. Nothing it writes is shown, logged or put in the diagnostics report.
