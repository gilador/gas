# Windows support — design

- **Date:** 2026-12-15
- **Status:** Draft. The owner chose the approach (Swift core + C# UI) and the scope (full parity) on 2026-12-15. The details below wait for the owner's approval.

## Intent

gas runs only on macOS. People who use Claude Code, Codex CLI or Grok CLI on Windows have the same question ("how much of my plan is left?") and no gas. The Windows version must feel like the same app, and it must not become a second code base that drifts from the Mac one.

## Goals

- A Windows tray app with everything the Mac app has: the percent at a glance, the menu with each limit, the floating panel, alerts, the pace forecast, settings, first-time setup, Claude token renewal, What's new, the privacy notice and analytics, diagnostics, and updates.
- One copy of the logic. Providers, refresh rules, forecasts, alert decisions, update decisions and analytics decisions stay in Swift and are shared with the Mac app.
- The same security baseline (ADR 0004) on Windows, with leak tests for the new process boundary.
- The Mac app keeps working exactly as before.

## Non-goals

- A Windows 11 Widgets board widget. It needs an MSIX package; the floating panel covers the need.
- Windows on ARM in the first release. x64 first.
- The Microsoft Store, winget or a signed installer.
- Moving the Mac app onto the new engine. It may follow later; this work does not change how the Mac app is wired.
- Linux.

## Anti-goals

- Logic rewritten in C#. If the C# app decides when to refresh, when to alert or what a percent means, the two apps will drift.
- A token, or any server text, crossing from the engine to the UI.
- A local port or socket that another program can connect to.
- A Windows release that the Mac updater offers to Mac users, or the other way round.

## Constraints

- ADR 0004: read-only credentials, request floor, rate-limit waits per account, fixed HTTPS endpoints, no server text in logs, leak tests.
- AGENTS.md: logic is written test-first in the Swift package. Releases are public and are made only by repo admins with the release script.
- This PC cannot build or test the Mac app. Every change to `UsageCore` must also pass `swift test` and the app build on a Mac before it is pushed.
- The repo is on a network drive (`Z:`). Swift and .NET build output goes to a local folder.

## Approaches

1. **Swift core + C# UI** (chosen, ADR 0011). `UsageCore` builds on Windows. A small Swift program, the engine, runs it and reports state as JSON. A C# WPF app draws the UI.
2. **All Swift with a Win32 UI.** One language, but the glass panel, settings, setup wizard and What's new would be hand-drawn Win32. Roughly two to three times the UI code, and a plainer result.
3. **Full C# rewrite.** Simple to build, but every provider, fix and feature is written and tested twice.
4. **Tauri or Electron.** Shares nothing with the Mac app.

## Design

### The three parts

| Part | Language | What it does |
|---|---|---|
| `UsageCore` | Swift (exists) | Providers, models, forecast, alert and update decisions, analytics payloads. Gets small changes so that it builds on Windows. |
| `UsageEngine` + `gas-engine.exe` | Swift (new) | What `UsageViewModel`, `ThresholdMonitor`, `UpdateModel`, `SetupModel` and `AnalyticsService` do in the Mac app: the refresh timer, state files, settings, alerts, setup flows, update checks, analytics sends. `UsageEngine` is a library with tests; `gas-engine` is a thin program around it. |
| `Gas.exe` | C# / WPF / .NET 10 | The tray icon, the popup, the floating panel, the windows, toasts, launch at login. It shows what the engine reports and sends the user's actions back. It holds no usage logic. |

`UsageEngine` has no Windows-only code in its logic, so its tests run on the Mac too.

### How the UI and the engine talk

- `Gas.exe` starts `gas-engine.exe` as a child process and talks to it over the child's stdin and stdout. No port, no socket, no named pipe.
- Each message is one line of JSON (UTF-8). Every message has a `type`. The engine's first message carries a protocol version; the UI refuses an engine with another major version.
- **Engine → UI**
  - `state`: the whole picture, sent on every change and once a minute so that countdowns stay right. It holds, per provider: name, enabled, status, limits (label, percent, severity, reset text, forecast text), low-fuel flag and next refresh; plus the settings, the update phase, the setup rows, What's new, whether the privacy notice is due, and the active alerts.
  - `notify`: a toast to show (title, body, level).
  - `diagnostics`: the report text, in answer to a request.
- **UI → Engine**: `refresh`, `setSetting`, `setProviderEnabled`, `setup` (set up, try again, don't use, use, cancel), `signIn`, `update` (check, install, later), `whatsNewSeen`, `privacyAnswered`, `copyDiagnostics`, `menuOpened`, `feedback`, `networkChanged`, `quit`.
- The engine formats all text that depends on usage rules (percent, "Resets in 5d 21h", "empty in 2h 10m") with the existing `UsageCore` formatters. The UI does not format usage values.
- The engine exits when its stdin closes. The UI restarts an engine that died, with a growing wait, and shows the last state meanwhile.
- No message may hold a token, an account id or server text. A test builds states from boards whose providers hold marker secrets and fails if a marker appears in any message.

### What changes in UsageCore

| Mac-only today | On Windows |
|---|---|
| `SecurityCLITokenReader` (Claude token through `/usr/bin/security`) | A file reader for `%USERPROFILE%\.claude\.credentials.json` (or `CLAUDE_CONFIG_DIR`), read-only, through the same checks as Grok's file (`SignInFileWindows`, at most 1 MB). Same JSON, so `ClaudeCredentials.parse` is reused. |
| `CryptoKit` SHA-256 (3 files) | One small `sha256` helper: CryptoKit on Apple, the Windows hash API on Windows. No new package dependency. |
| `import Security`, `import os` | Wrapped in `#if canImport`. On Windows the log keeps only its in-memory lines. |
| `URLSession` | `import FoundationNetworking` where it exists. |
| `CLITool` paths, `/bin/zsh` lookup, install commands | Windows paths (`%USERPROFILE%\.local\bin\claude.exe` and so on), `where.exe`, and the official Windows installers. |
| `SignInScript` (a zsh script opened in Terminal) | A PowerShell script opened in a console window, with its own quoting rule and tests. |
| `ReleaseClient` picks `gas-<version>.pkg` | On Windows it picks `gas-<version>-windows-x64.exe` and its `.sha256`. A release without them is "no usable release", so nothing is offered. |
| Keychain entries in diagnostics | Whether each credentials file exists. Its folder is shown relative to the user folder (`~\.claude\.credentials.json`), compared without case and with either slash; a folder outside it, or one whose path holds the user's folder name, shows as "custom folder". The report never holds a full path or the user name. |

The Codex reader (`~/.codex/auth.json`) already uses the home folder. On Windows the Claude, Codex and Grok readers all read their file through `SignInFileWindows` (the checks below; caps: Claude 1 MB, Codex 256 KB, Grok 64 KB); the Mac readers are unchanged. The Grok reader uses those file checks, and the Grok HTTP client refuses redirects and caps the body on Windows too, so Grok is offered on Windows as on the Mac: an "xAI (Grok)" toggle in Settings, off by default, with the Grok CLI's official PowerShell installer and `grok login` in a console window for setup.

### Grok on Windows and the security baseline

How the Windows path meets each point of ADR 0004, read from the code on 2026-12-16:

- **No server text in logs or diagnostics. Met.** `XAIUsageProvider` turns every answer into a fixed gas text or `HTTP <code>`; `UsageLog` keeps only the status, its category, a checked `Retry-After` and the body size. The engine passes every status, label and the diagnostics board through `Sanitizer`, and the sign-in file's reader returns only an error kind, never file text. Setup never reads the installer's output or `grok login`'s output. Tests: `XAIUsageLogTests`, `GrokHTTPClientTests` and `EngineLeakTests.testNothingFromGrokReachesTheUIOrDiagnosticsOnWindows`, which run on Windows.
- **Read-only credentials. Met.** `SignInFileWindows` opens `auth.json` once with `GENERIC_READ` and `OPEN_EXISTING`, and reads it only if it is a plain disk file (not a link or folder), at most 64 KB, owned by the current user, with an access list that lets in only the user, SYSTEM and Administrators. Setup reads the same file to know whether Grok is signed in and never runs `grok` for that. The engine writes nothing under `.grok`; the files there are written by xAI's installer and by `grok login`, as on the Mac. `GROK_HOME` moves the folder the same way it does on the Mac (reader, `version.json` and setup's login check).
- **Request floor. Met.** The engine uses the shared `UsageRefresher`, so Grok is asked at most once every 4.5 minutes, manual refresh included, and never on the fast schedule (`XAIRefresherTests`, which run on Windows).
- **Rate-limit waits per account. Met.** The fingerprint of the account in `auth.json` keeps a 429 wait across token refreshes and ends it only when the account changes; the board, with the wait, is saved in `%LOCALAPPDATA%\gas`. Same shared code and tests as on the Mac.
- **Fixed HTTPS endpoints. Met.** `GrokHTTPClient` sends only to the fixed billing URL and has no environment override (the debug overrides in `ServiceEndpoints` cover Claude and OpenAI only). On Windows it refuses a redirect, so the token stays on the first host, and stops reading a body over 256 KB while it arrives (`GrokHTTPClientLoopbackTests`, against a local server).
- **Leak tests. Met, with one gap.** The reader, HTTP client, provider, log and engine leak tests above run on Windows. `GrokHTTPClientTests.testRedirectIsNotFollowed` is skipped there because FoundationNetworking traps on a stubbed redirect; the loopback tests cover the same rule over a real socket.

The downloaded install scripts (`irm <fixed url> | iex`) run with an allow-list environment only: the Windows variables PowerShell and a download need (`SystemRoot`, `windir`, `SystemDrive`, `ComSpec`, `PATHEXT`, `PATH`, `TEMP`, `TMP`, `USERPROFILE`, `HOMEDRIVE`, `HOMEPATH`, `APPDATA`, `LOCALAPPDATA`, `ProgramData`, the `ProgramFiles` and `CommonProgramFiles` variants, `PUBLIC`, `ALLUSERSPROFILE`, `USERNAME`, `USERDOMAIN`, `COMPUTERNAME`, `OS`, `PROCESSOR_ARCHITECTURE`, `PROCESSOR_ARCHITEW6432`, `NUMBER_OF_PROCESSORS`, `PSModulePath`), plus each tool's own folders (`CLAUDE_CONFIG_DIR`; `CODEX_HOME` and `CODEX_NON_INTERACTIVE=1`; `GROK_HOME` and `GROK_BIN_DIR`), names matched without case. API keys, tokens and anything else in gas's environment do not reach them. The CLI checks, sign-in consoles and the Claude token renewal run the user's own CLIs and keep gas's environment.

Known limits on Windows:

- Proxy variables (`HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`) are not passed to the install scripts, because a proxy URL can hold a password. An install behind a proxy that only works through those variables fails; the system proxy settings still apply.
- The Claude and Codex sign-in files get the same owner and access-list checks as Grok's, so a file written from an elevated console (owned by Administrators) or shared with another account is refused: Claude shows "Sign-in file access denied", Codex "Can't read Codex credentials".

- The reader refuses a sign-in file owned by Administrators, which is what a Grok CLI run from an elevated console writes. Grok then shows "Can't read Grok sign-in" until `grok login` is run again from a normal console.
- A link (junction or symbolic link) in place of a parent folder of `auth.json`, such as `.grok` itself, is followed; only the file itself must not be a link. The Mac reader behaves the same way.
- Two reader tests need admin rights or Developer Mode (creating a file symbolic link, and giving the file to another owner) and are skipped on a normal account.
- The Grok CLI's `version.json` is read with no owner or link check, as on the Mac. Only a short version string that passes a strict character check is used, as a request header to the fixed endpoint.
- Not tried with a real Grok CLI on Windows yet: the installer, `grok login` in the console window, and the shape and access list of the `auth.json` it writes.

### What the user sees on Windows

- **Tray icon** (instead of the menu bar label). Windows tray icons cannot show text for three providers, so the icon shows one number: the remaining (or used) percent of the provider closest to empty, in the alert color when it is past a threshold. A small pump mark shows low fuel and a dot shows an update or What's new. The tooltip lists every provider. There is no "Menu bar size" setting.
- **Popup** (the menu): a left click opens it above the tray. Same content as the Mac menu: providers, limits, reset line, forecast, next refresh, refresh button, update banner, What's new, sign-in links, Settings, Quit. A right click gives a short menu: Refresh, Settings, Quit.
- **Floating panel**: a borderless window that stays on top, hidden from the taskbar and Alt+Tab. Glass backdrop on Windows 11, a translucent fill on Windows 10. Drag from anywhere (ADR 0007), handle and rotate button on hover, vertical or horizontal, double bars, transparency, saved position, shown on an alert when hidden.
- **Alerts**: Windows toasts for warning, critical and low fuel, with the same text and the same once-per-window rule. The panel blink works as on the Mac. There is no fallback dialog.
- **Settings**: the same sections as on the Mac (Updates, Display, Providers, Notifications, Floating panel, Launch at login, Privacy, Troubleshooting, About), without the menu bar size.
- **Setup, sign-in, token renewal, What's new, privacy notice**: the same flows and texts, with Windows names ("your PC").
- **Holiday decoration** (ADR 0016): the engine picks the theme with the shared `SeasonalTheme` rule and the local calendar, sends it as `panel.seasonalTheme` while "Holiday decoration" is on, and sends a new `state` at local midnight; the UI only draws the hat. In season What's new opens with the greeting. While the hat is shown it counts as part of the panel for the work-area limit (its 13.6 dip left of and 23.2 dip above the panel's corner), on start, drag, layout, screen and DPI changes and when it appears; a panel pushed only by the hat goes back when it goes away, and the push is never saved.
- **One instance**: starting gas again closes the old one, as on the Mac.

### Where things are stored

- State (`usage_board.json`, `usage_history.json`), settings (`settings.json`), the alert state and the analytics install ID: `%LOCALAPPDATA%\gas`.
- Downloaded updates: `%LOCALAPPDATA%\gas\updates`.
- Launch at login: the per-user `Run` registry key, written by `Gas.exe`.
- The engine owns `settings.json`, including the UI-only values (panel position and so on), so there is one file and one writer.

### Analytics

- The same two events and the same rules (ADR 0010). The key is added only by the release build; `Gas.exe` passes it to the engine at start. Source builds send nothing.
- One new property on every event: the platform (`macos` or `windows`), so that the counts can be split. `os_version` holds the Windows version. This changes what is collected, so `docs/telemetry.md` and the privacy notice revision change with it. **Owner decision, see below.**

### Install and update

- Installer: a per-user installer (Inno Setup) into `%LOCALAPPDATA%\Programs\gas`. No admin rights. .NET and the Swift runtime are bundled, so the user installs nothing else.
- The installer is not signed, so SmartScreen warns the first time ("More info → Run anyway"), like Gatekeeper on the Mac. Updates downloaded by gas itself do not show the warning.
- Update: the engine checks GitHub as the Mac does (a minute after start, then every six hours, while "Check for updates automatically" is on; "Later" skips that version), downloads `gas-<version>-windows-x64.exe`, checks its SHA-256 against the release's `.sha256` before saving it into a folder only the user can open and again right before running it, and runs it itself with `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`, detached and outside any job, so it outlives `Gas.exe` and `gas-engine.exe`. `Gas.exe` never runs it: the engine is in the UI's job with silent breakaway, so its children survive the UI, and no message names a file to run. A release without Windows files is no update for Windows. The installer closes gas and starts it again. The `update` state and command are in `docs/windows-engine-protocol.md`.
- Requirements: Windows 10 22H2 or Windows 11, x64. The installer itself refuses anything older than Windows 10 1809 and anything that is not x64 (ARM64 included).

### Installer

- Built by `scripts/windows/make-installer.ps1` (the last step of `build.ps1`) from `Windows/Installer/gas.iss`. The version is `MARKETING_VERSION` in `project.yml`, the one number for both platforms: `Directory.Build.props` reads it at build time (and fails the build if it is missing or the entries differ), and `build.ps1` and `make-installer.ps1` read it the same way. The installer refuses to install into a folder that holds files but no `Gas.exe`, and the uninstaller wipes the folder only when it holds `Gas.exe`. Output next to the zip: `gas-<version>-windows-x64.exe` and `gas-<version>-windows-x64.exe.sha256` (`<hash>  <name>`, as the Mac `.sha256`). The compiler is found through `GAS_ISCC`, then `ISCC.exe` on PATH, then `C:\gas-build\tools\InnoSetup\ISCC.exe`.
- Per user, no UAC, into `%LOCALAPPDATA%\Programs\gas` (the folder `install-local.ps1` uses, so it replaces that copy). The folder page is hidden. Start Menu shortcut "gas", no desktop icon, an entry in Apps. English only, no license, ready or components page.
- Before copying it asks the running gas to quit (the `Local\gas.ui.quit` event, then waits up to 10 s), stops any `Gas.exe` or `gas-engine.exe` left in the install folder, and empties the folder, so a file that no longer ships does not stay.
- After install the last page has a checked "Start gas" box. In silent mode it starts gas by itself, unless `/NORUN` is given. It never asks for a reboot.
- Silent install and update: `gas-<version>-windows-x64.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART` (add `/NORUN` to not start gas). Silent uninstall: `%LOCALAPPDATA%\Programs\gas\unins000.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART`.
- Uninstall quits gas, removes the app folder and the shortcut, and removes the `Run` value `gas` if it points into the app folder. It keeps the user's settings and state in `%LOCALAPPDATA%\gas` (delete that folder by hand for a clean slate) and never touches `.claude`, `.codex` or `.grok`.
- SmartScreen: public builds are unsigned and carry no developer name, so Windows shows "Windows protected your PC" on the first run of the downloaded installer (More info, then Run anyway). This is a known limit, not worked around.
- `*.pdb` files are left out. Compression is LZMA2 solid.
- Test build: `make-installer.ps1 -TestBuild` has another AppId, the name "gas (installer test)", its own default folder, and never starts or stops gas or writes a `Run` value, so it cannot touch a real install.

### Repo layout

```
Package.swift                  + UsageEngine (library), gas-engine (program)
Sources/UsageEngine/           engine logic and the message types
Sources/gas-engine/            main.swift
Tests/UsageEngineTests/
Windows/Gas.sln
Windows/Gas/                   the WPF app
Windows/Gas.Tests/             xUnit: message decoding, tray icon text, view mapping
Windows/Installer/gas.iss
scripts/windows/               build, installer and local install scripts (PowerShell)
```

## Publishing the Windows files

The Mac release (`scripts/mac/release.sh`) creates the GitHub release and the tag `vX.Y.Z`. The Windows files are built from that tag on this PC and added to the same release. Only repo admins do this.

1. Wait for the Mac release to finish.
2. `git fetch --tags`, then `git checkout vX.Y.Z` (the script never switches branches; the working tree must be clean).
3. In a PowerShell with the build tools loaded (`. C:\gas-build\env.ps1`): `scripts\windows\publish.ps1 -DryRun -Tag vX.Y.Z` first, then `scripts\windows\publish.ps1 -Tag vX.Y.Z`.
4. `git checkout` the working branch again.

The script checks, in order: gh is found and signed in and the user is a repo admin; the tree is clean and HEAD is the tag's commit on origin; `project.yml` has the tag's version; the release exists, is not a draft and has no Windows files yet. It then runs `build.ps1` (all tests, app, zip, installer), verifies the installer against its `.sha256`, uploads the `.exe` and `.exe.sha256` (never overwriting), and reads the release back to confirm both assets and their sizes. `-DryRun` does every check without changing anything and reports each one; `-DryRun -UseExistingBuild` checks the installer already in `C:\gas-build\dist` instead of building. The Windows app sends no analytics yet, so no PostHog key is needed.

## Tests

- `UsageCore`: all current tests pass on macOS and on Windows. Tests that need the Keychain or zsh run on macOS only; the new Windows readers get their own tests.
- `UsageEngine`: state building, every command, settings, the alert rule, the update phases, the setup rows, and the leak test, with stub providers and a fake clock.
- `Gas.Tests`: decoding every message type from fixtures that the Swift tests also check, so the two sides cannot disagree silently.
- By hand on Windows: each phase of the plan ends with a build the owner runs.

## Open decisions for the owner

1. **Windows release.** `scripts/mac/release.sh` runs on a Mac and cannot build the Windows installer. Proposal: after the Mac release, an admin runs `scripts/windows/release.ps1` on a Windows PC; it builds the installer from the same tag and adds two assets to the release. The asset check becomes 5 assets when Windows is included. The other way is a GitHub Actions job, which would need the PostHog key as a repo secret. This is decided, with its own ADR, before the last phase.
2. **Platform property in analytics** (above): add it, or send nothing new and accept that Windows and Mac installs cannot be told apart.
3. **CI.** The repo has no CI. A workflow that runs `swift test` on macOS and Windows would catch a change on one system that breaks the other. Proposed, not required.

## To verify while building

- Claude Code on Windows keeps its sign-in in `.credentials.json` under the `claudeAiOauth` key. On this PC the file exists but has no such key, which fits a PC where only the desktop app is signed in.
- Whether the Grok CLI exists for Windows. Checked on 2026-12-16: it does. `irm https://x.ai/cli/install.ps1 | iex` installs it under `%USERPROFILE%\.grok` with `grok.exe` in `%USERPROFILE%\.grok\bin` (or `GROK_BIN_DIR`) and adds that folder to the user PATH (https://x.ai/cli). Grok is offered on Windows, off by default.
- The official one-line installers for Claude Code and Codex CLI on Windows. A tool without one gets a link to its install page in the setup window instead of a one-click install. Checked on 2026-12-16: both have one. Claude Code: `irm https://claude.ai/install.ps1 | iex` (https://code.claude.com/docs/en/setup). Codex CLI: `irm https://chatgpt.com/codex/install.ps1 | iex` (https://github.com/openai/codex); its installer asks questions unless `CODEX_NON_INTERACTIVE=1`.
- Whether `gas-engine.exe` can link the Swift runtime statically, or ships its DLLs.

## Left to the builder

- The exact fields of each message, within the rules above.
- Tray icon drawing and sizes for display scaling.
- How the toast is shown (tray balloon or app notification), as long as nothing must be installed.
