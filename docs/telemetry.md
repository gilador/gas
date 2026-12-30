# What gas sends

Release builds of gas send anonymous usage data to PostHog, and the website counts visits. This page lists all of it. The code that builds what the apps send is `Sources/UsageCore/Analytics/AnalyticsEvent.swift`, and a test checks that nothing outside the lists below is sent.

Builds from source send nothing, because they have no PostHog key. Debug builds, tests and the widget never send.

## When

At most one send a day, at launch or at an hourly check. Nothing is sent until you have answered the privacy popup. A failed send is not retried faster than the next hourly check.

## Events

### `gas_active` (daily check-in, on by default)

| Property | Meaning |
|---|---|
| `app_version` | gas version, for example `1.4.0` |
| `os_version` | macOS major.minor, for example `15.1` |

### `gas_details` (opt-in, off by default)

| Property | Meaning |
|---|---|
| `providers_enabled` | provider ids that are on: `claude`, `openai`, `xai` |
| `providers_signed_out` | provider ids that needed a sign-in since the last send |
| `provider_error_categories` | counts of gas's own error categories per provider, for example `{"claude": {"rate_limited": 2}}` |
| `menu_opens` | how often the menu was opened |
| `low_fuel_warnings` | how many low-fuel warnings gas showed |
| `reset_notifications` | how many times gas told you about a new limit reset |
| `resets_used` | how many times the answer to `Use reset` was `reset` or `alreadyRedeemed`; an unclear attempt that later proved successful is not counted |
| `feedback_bug_clicks` | clicks on the report-a-bug button |
| `feedback_feature_clicks` | clicks on the suggest-a-feature button |
| `star_clicks` | clicks on the star button |
| `floating_panel`, `forecast`, `reset_countdown`, `double_bars`, `horizontal_panel`, `launch_at_login`, `auto_update`, `renew_claude_token`, `notifications` | whether each setting is on (true or false) |
| `display_mode` | the display mode setting |
| `language` | the first preferred language in macOS settings (gas has no language setting of its own) |

Counts cover the time since the last successful send. gas only counts while the details are on: nothing is counted while they are off or `DO_NOT_TRACK` is set, and turning them off clears the counts.

### Added to every event

| Property | Value |
|---|---|
| `app` | `"gas"` |
| `distinct_id` | a random ID made at the first send. It is not derived from your Mac, name or account. |
| `$process_person_profile` | `false`, so PostHog builds no person profile |
| `$geoip_disable` | `true`, so no location is looked up |

### Example

```json
{
  "event": "gas_active",
  "distinct_id": "6f1c2a9e-0000-4000-8000-000000000000",
  "timestamp": "2026-12-07T09:00:00Z",
  "properties": {
    "app": "gas",
    "app_version": "1.4.0",
    "os_version": "15.1",
    "$process_person_profile": false,
    "$geoip_disable": true
  }
}
```

`gas_details` has the same shape, with the properties from its table.

## The website

The home page of `gas.gor84.com` sends two events. The code is `site/assets/visits.js`. The other pages send nothing, and neither does a copy of the site on another address.

| Event | When | Its own properties |
|---|---|---|
| `$pageview` | the page opens | none |
| `gas_site_download_clicked` | a click on a download link or on a Homebrew copy button | `os`: `mac` or `windows`; `method`: `release` or `homebrew`; `placement`: `hero` or `install` |

| Property of both events | Value |
|---|---|
| `app`, `surface` | `"gas"`, `"site"` |
| `$current_url`, `$host`, `$pathname` | the page address, with only the `utm_` tags of its query |
| `utm_source`, `utm_medium`, `utm_campaign`, `utm_content`, `utm_term` | the campaign tags in the address, if any |
| `$referrer`, `$referring_domain` | the site the visitor came from, without the page, or `$direct` |
| `distinct_id`, `$session_id` | one random ID, made when the page opens and kept only in its memory |
| `$process_person_profile`, `$geoip_disable` | `false`, `true` |

The ID changes on every page load, so PostHog's visitor count is the number of page loads, not of people. A browser with Do Not Track or Global Privacy Control sends nothing, and known robots are left out.

## What is never sent

Names, emails, hostnames, usernames, file paths, IP addresses (see below), account, org or plan IDs, usage numbers or limits, server text, tokens. No sessions, screen recording, autocapture or crash reports.

## Turn it off

- Settings → Privacy: switch off the daily check-in (this also stops the details), or only the details.
- `defaults write com.gilad.agentusage analyticsDisabled -bool true`
- Start gas with `DO_NOT_TRACK=1` in its environment. A shell profile does not reach gas when it starts from Finder or at login; run `launchctl setenv DO_NOT_TRACK 1`, then quit and reopen gas.

Changes apply at the next check. Turning analytics off clears the counters.

## PostHog settings

- Region: EU (`https://eu.i.posthog.com/batch/`, fixed in code, normal certificate checks).
- "Discard client IP data" is on for the whole project, so IP addresses are not stored.
- No person profiles are created.
- The project is shared with another app. gas events are tagged `app: "gas"` and named with a `gas_` prefix, except the website's `$pageview`.

See also `docs/adr/0010-anonymous-analytics.md`.
