# gas

A macOS menu bar app that shows how much of your **Claude**, **OpenAI (Codex / ChatGPT)**, **Grok**, and **Gemini** plan you have used: the 5-hour session limit, the weekly limit, per-model weekly limits, and Gemini's 24-hour model-tier quotas.

**Website:** [gas.gor84.com](https://gas.gor84.com/)

<p align="center">
  <img src="docs/images/menu-and-panel.png" alt="The gas menu bar label, its menu, and the floating panel with Claude, OpenAI and Grok" width="439">
</p>

> Unofficial. gas is not affiliated with Anthropic, OpenAI, xAI or Google. It reads endpoints that are not documented, so a provider change can stop it until gas is updated.

## Features

- **Menu bar label:** the percent for each provider, at a glance.
- **Menu:** each limit with its percent and reset time, and the time of the next refresh.
- **Floating panel:** a small glass strip that stays on top, shown by default. Drag it by the handle that shows when you point at it; the curved arrow next to the handle switches between a vertical and a horizontal layout. In Settings → Floating panel, Double bars splits each provider's bar into separate session and weekly bars; a plan with only a weekly limit shows one bar. Minimized panel hides the bars and leaves the icon, the number and the age for each provider; a click on the pill at the panel's edge switches it too.
- **Holiday decoration:** a Santa hat on the floating panel from December 17 to 30, and a party hat on December 31 and January 1. Turn it off in Settings → Floating panel.
- **Alerts:** a warning and a critical level (65% and 85% by default) that you can change.
- **Pace forecast:** when a limit will run out before it resets, its row shows "empty in 2h 10m" at your current pace. Under 30 minutes, gas warns with a fuel pump symbol in the menu bar and on the panel. You can turn it off in Settings → Display.
- **Remaining or Used:** show the percent left (the default), or the percent used.
- **Reset date or time left:** the reset line shows the time left ("Resets in 5d 21h", the default) or the date ("Resets on Friday at 2am"). Choose in Settings → Display.
- **What's new:** after an update, a blue "What's new" appears in the menu, with a dot on the panel and the menu bar. It shows a short list of what was added, inside the menu. Settings → About opens it again.
- **First-time setup:** if Claude Code, Codex CLI, Grok CLI or Antigravity CLI is missing or signed out, a setup window installs it with the official installer and opens the sign-in page, after one click. gas shows only the tools you have installed; the setup window lists all of them. If you already have Gemini CLI, gas uses it for Gemini.
- **Claude and OpenAI token renewal:** when the Claude Code or Codex token expires, gas lets that tool renew it (see below).
- **Copy diagnostics:** Settings → About copies a report with no tokens in it.

## Requirements

- macOS 14 or later (the glass look needs macOS 26), or Windows 10 version 1809 or later on a 64-bit PC.
- For Claude: [Claude Code](https://claude.com/claude-code), signed in with a Claude subscription.
- For OpenAI: [Codex CLI](https://github.com/openai/codex), signed in with ChatGPT.
- For Grok: the [Grok CLI](https://x.ai/cli), signed in. gas shows it when the Grok CLI is installed; turn it on or off in Settings → Providers.
- For Gemini: [Antigravity CLI](https://antigravity.google/download) (`agy`), or [Gemini CLI](https://github.com/google-gemini/gemini-cli), signed in with Google (OAuth). gas shows it when either one is installed; turn it on or off in Settings → Providers.

## Install

### Mac

With [Homebrew](https://brew.sh):

```bash
brew install --cask gilador/tap/gas
```

Or by hand:

1. Download the latest `gas-<version>.pkg` from [Releases](../../releases) and open it.
2. gas is not signed with an Apple Developer ID, so macOS blocks it the first time. Click **Done**, open **System Settings → Privacy & Security**, and click **Open Anyway**.
3. When you update, macOS asks to let Installer modify apps. Click **Allow**.

Either way, gas is not notarized, so macOS asks you to confirm it the first time it opens (step 2). After that gas updates itself, also when installed with Homebrew.

### Windows

1. Download the latest `gas-<version>-windows-x64.exe` from [Releases](../../releases) and open it. It installs for your user only and needs no admin rights.
2. gas is not signed, so Windows warns the first time: **Windows protected your PC**. Click **More info**, then **Run anyway**. Your browser may also ask you to keep the download.

After that gas updates itself, without the warning. To remove it, uninstall gas in **Settings → Apps**; your gas settings stay.

## How it works

| | Claude | OpenAI | Grok | Gemini |
|---|---|---|---|---|
| Sign-in it reads | Claude Code's Keychain entry, through `/usr/bin/security` | `~/.codex/auth.json` (or `$CODEX_HOME`) | `~/.grok/auth.json` (read-only) | `~/.gemini/antigravity-cli/antigravity-oauth-token` or `~/.gemini/oauth_creds.json` first, probing Keychain only when no token file exists (read-only) |
| Usage endpoint | `api.anthropic.com/api/oauth/usage` | `chatgpt.com/backend-api/wham/usage` | `cli-chat-proxy.grok.com/v1/billing` | `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary` (for `agy`) or `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota` |

- gas refreshes all providers together every 5 minutes. A manual refresh is possible once a minute and updates them all, except one that waits out a rate limit. A provider that is about to run out is refreshed every 2 minutes, so the warning comes in time (Claude and OpenAI only).
- gas only **reads** the sign-ins. It never changes them.
- When the Claude token expires, gas runs `claude -p` one time, which is one short Haiku reply, so that Claude Code renews its own token. gas tries this at most once an hour. You can turn it off in Settings → Providers.
- When the OpenAI token expires, gas starts `codex app-server` one time and asks it for your limits, so that Codex renews its own token. This spends no prompt. gas tries this at most once an hour. You can turn it off in Settings → Providers.
- The Grok sign-in lasts about 6 hours, and only using the Grok CLI renews it. When it expires, gas keeps the last values and shows "Open Grok CLI to renew its sign-in". gas never runs Grok to read usage. gas shows the Grok CLI's weekly limit, the same number as `/usage` in the Grok CLI. grok.com's Usage & Billing page has a separate weekly meter with its own reset, so the two can differ.
- The Gemini sign-in expires after about an hour, and only using `agy` or Gemini CLI renews it. When it expires, gas keeps the last values and shows "Open agy to renew its sign-in" (or "Open Gemini CLI to renew its sign-in"). gas never runs `agy` or Gemini CLI to read usage: with `agy` it shows the 5-hour session, weekly, and per-group limits; with Gemini CLI it shows the 24-hour Pro, Flash, and Flash Lite quota pools.
- After a rate limit (HTTP 429), gas waits for the time the server gives. If Claude Code turns out to be signed out, gas shows "Not logged in. Run /login in Claude Code."

## Privacy

- Tokens are never logged, shown, or sent anywhere except the provider's own usage endpoint.
- gas state stays on your Mac, in `~/Library/Application Support/Gas`.
- Release builds send an anonymous daily check-in (gas version, macOS version, a random install ID) and, only if you opt in, which features you use and which error types you hit. Never your usage numbers, accounts, tokens or anything that identifies you. Turn either off in Settings → Privacy. Every property is listed in [docs/telemetry.md](docs/telemetry.md). Builds from source send nothing.
- The site has a plain-language [privacy page](https://gas.gor84.com/privacy/) and [terms](https://gas.gor84.com/terms/). It counts visits and download clicks without cookies.

## Build from source

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
swift test
```

```bash
xcodegen generate && xcodebuild -project AgentUsage.xcodeproj -scheme AgentUsageApp -destination 'platform=macOS' build
```

A copy you build yourself shows "Dev build" at the top of the popup and next to the version in Settings → About. An official release does not.

To make the `.pkg` and `.dmg`, see [docs/packaging.md](docs/packaging.md).

## Feature requests and contributing

- **Ideas:** [request a feature](https://github.com/gilador/gas/issues/new?template=feature_request.yml). The menu bar size slider came from one.
- **Bugs:** [report a bug](https://github.com/gilador/gas/issues/new?template=bug_report.yml).
- **Pull requests:** welcome. For anything bigger than a small fix, open an issue first so we can agree on the approach. Run `swift test` before you push, and see [AGENTS.md](AGENTS.md) for the project rules.

## License

[MIT](LICENSE)
