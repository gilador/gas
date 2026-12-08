# Anonymous analytics

## Why

GitHub shows stars and release downloads, but downloads include in-app updates and say nothing about who keeps gas running. The owner wants to know how much gas is really used, and, from people who agree, which parts they use and where they get stuck. gas is open source and sells itself on privacy, so the data must never identify a person, and everything about it must be easy to read and check.

## Goals

- Count active installs: daily and monthly active users, and retention by version.
- From users who opt in: which settings and features they use, and which provider problems they hit.
- Prove in code and tests that no personal data leaves the Mac.

## Non-goals

- No per-user tracking, sessions, screen recording, autocapture or crash reports.
- No analytics in Debug builds, forks, tests or the widget.

## Anti-goals (a failure even if it works)

- Any personal data in an event: names, emails, hostnames, usernames, file paths, IP addresses, account, org or plan IDs, usage numbers or limits, server text, tokens.
- Telemetry that a reader of the code or the README could call hidden.
- A network failure or a missing key that affects the rest of the app.

## Approaches

1. **Own small client (chosen).** `URLSession` POSTs to PostHog's batch API. Events are closed Swift types whose properties come only from an allowlist, so a new field needs a code change that a reviewer sees, and a leak test checks the encoded JSON. Auditable in about one file.
2. **PostHog's SDK (`posthog-ios`).** Faster to start, but it adds a dependency and sends device properties by default (the device name can be the Mac's name). Harder to prove PII-free. Rejected.
3. **Own proxy server** (for example a Cloudflare Worker). Adds rate limiting, but its URL is as extractable as a key, and it is one more service to run. Rejected.

## Decisions

### Two levels

| Level | Default | How to turn off | What is sent |
|---|---|---|---|
| Heartbeat | On | Settings switch, `defaults write com.gilad.agentusage analyticsDisabled -bool true`, or `DO_NOT_TRACK=1` in gas's environment | `gas_active` |
| Details | Off (opt-in) | Settings switch | `gas_details` |

Both switches can be changed at any moment and take effect at the next check. Turning off the heartbeat stops both levels, and the details switch is disabled while it is off.

No send happens until the user has answered or closed the privacy popup (below).

### Events

At most one send a day, holding `gas_active` and, if opted in, `gas_details`. No other events.

`gas_active` properties:
- `app_version` (for example `1.0.37`)
- `os_version`, major and minor only (for example `15.2`)

`gas_details` properties, all gas's own values:
- `providers_enabled`: list of provider ids (`claude`, `openai`, `xai`)
- `providers_signed_out`: provider ids whose sign-in was missing or rejected in the last day
- `provider_error_categories`: counts by provider and by gas's own status category (as `UsageLog.category` maps it) for the last day, for example `{"openai": {"rate_limited": 2}}`
- `menu_opens`: count in the last day
- `floating_panel`, `forecast`, `reset_countdown`, `double_bars`, `horizontal_panel`, `launch_at_login`, `auto_update`, `renew_claude_token`: booleans
- `display_mode`: `remaining` or `used`
- `notifications`: whether threshold notifications are on
- `low_fuel_warnings`: count in the last day
- `language`: the app's preferred language code (for example `en`)

No usage percentages, limits, reset times or plan names.

Every event also carries:
- `app: "gas"`.
- `distinct_id`: a random UUID made on first send, stored in UserDefaults (`analyticsInstallID`). It is not derived from any hardware or account value.
- `$process_person_profile: false`, so PostHog keeps no person profiles.
- `$geoip_disable: true`.

### Transport

- `POST https://eu.i.posthog.com/batch/`, fixed in code, normal certificate checks, as ADR 0004 point 5 requires.
- Request body only: no cookies, and the session uses an ephemeral configuration.
- The PostHog project is shared with the owner's other app (the free tier allows one project), in the EU region, with "Discard client IP data" turned on for the whole project. Every gas event carries `app: "gas"` and a `gas_` event-name prefix, so dashboards filter on it.
- Timing: check at launch and then every hour. Send when the last successful send is 24 hours or more ago. On failure, wait for the next hourly check. Never retry faster.
- Errors are logged as gas's own text only (status code and category), never the response body.

### The key

- The PostHog project key is not in the source. `scripts/build-release.sh` writes it into the staged app's `Info.plist` as `GASAnalyticsKey` before signing, from `GAS_POSTHOG_KEY` or the git-ignored `scripts/posthog-key.local`. If neither exists, the script stops, so a release can't ship without analytics by accident.
- A build without the key sends nothing. That covers Debug builds, forks and tests.
- The key is write-only and can be extracted from a release. This is accepted: the worst case is fake events, which can be filtered in PostHog, or the key rotated in the next release (ADR 0010).

### Where it lives

- `UsageCore/Analytics`: event types, the allowlist encoder, the send decision ("is a send due?", "is analytics off?") and the HTTP client. All tested with TDD.
- `App`: collects daily counts (menu opens, low-fuel warnings, error categories, signed-out providers) and setting values, and runs the hourly timer.
- Settings gets a **Privacy** section:
  - Toggle "Send an anonymous daily check-in" (default on; writes `analyticsDisabled`)
  - Toggle "Share anonymous usage details" (default off)
  - A "What gas sends" link to `docs/telemetry.md` on GitHub.
- A separate **privacy popup**, not part of What's new, shown once to anyone who hasn't seen it: after setup on a fresh install, and at the first launch after the update that adds analytics, before What's new. It has two checkboxes that mirror the Settings switches: **Send an anonymous daily check-in** (ticked) and **Share anonymous usage details** (unticked, disabled while the check-in is unticked), each with one line on what it sends and, for details, what it never contains. It links "What gas sends", says both can be changed any time in Settings, and has one **Done** button that saves both as set. The popup starts from the stored choices, and closing it any other way saves the boxes as shown.
- Popup copy:
  - Check-in: **Keep gas growing.** "One anonymous check-in a day. A bigger user count brings more contributors and more features."
  - Details: **Help decide what gets built next.** "Share which features you use and which errors you hit, so fixes and new providers go where they matter. Never your usage numbers or accounts."
- The popup is tracked by `privacyNoticeSeenRevision`. If a later release collects something new, the revision goes up and the popup shows again.
- What's new stays about features, and gets a **★ Star on GitHub** button.

### Docs

- `docs/telemetry.md` lists every event and property, the off switches, and the PostHog settings.
- The README gets a short "Privacy" paragraph linking to it.
- ADR 0010 records the decision.

## Tests

- The encoder output for both events contains exactly the allowlisted keys.
- Leak test: inject marker strings into every input the collector reads (hostname, user name, home path, server error text, token-shaped strings) and check that none reaches the encoded body.
- The send decision: not due before 24 hours, due after; nothing when the key is missing, when `analyticsDisabled` is set, or when `DO_NOT_TRACK` is set; details only when opted in.
- The client posts to the fixed URL, and a failure leaves the last-send time unchanged.

## Builder calls (settled in review)

- **Provider ids** are `ProviderID` raw values: `claude`, `openai`, `xai`.
- **`providers_signed_out`** lists providers whose status was `needsSignIn`, `keychainDenied` or `stale(fix: .signIn)` at any refresh since the last send.
- **`provider_error_categories`** counts gas's own categories: the HTTP mapping `UsageLog.category` already does (made `public` for reuse), plus `network` for transport failures and `keychain` for `keychainDenied`. Counted in the app from the snapshots `UsageViewModel` receives, so `UsageCore` providers are unchanged.
- **`low_fuel_warnings`** counts the warnings `ThresholdMonitor.lowFuelWarnings` posts.
- **Window:** "the last day" means since the last successful send. Counters reset only after a successful send, so counts from a failed send carry into the next one.
- **Collection:** counters only grow while check-in and details are on and `DO_NOT_TRACK` is unset. Turning details off clears them, like turning check-in off.
- **Opt-in timing:** turning on details does not send at once. Details go with the next due heartbeat.
- **Off switch:** `analyticsDisabled` and the details switch are read at every check, so a running timer stops sending at once. Turning analytics off clears the counters but keeps the install ID and last-send time, so turning it back on doesn't count as a new install.
- **Targets:** the client lives in `UsageCore` but only the app target calls it. The widget never does.

## Left to the builder

- Exact Swift type names and file split.
- How daily counters are stored and reset.
- The exact wording of the What's new item.
