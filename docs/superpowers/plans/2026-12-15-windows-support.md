# Windows support Implementation Plan

> **For agentic workers:** work phase by phase and task by task. Each phase ends with a build the owner runs. Do not start a phase before the owner has approved the one before it. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** gas runs on Windows with everything the Mac app has, sharing the Swift logic.

**Architecture:** `UsageCore` builds on Windows. A new Swift library `UsageEngine` and program `gas-engine` own the refresh timer, state, settings and decisions, and report JSON lines on stdout. A C# WPF app `Gas.exe` draws the UI and sends the user's actions on the engine's stdin.

**Tech Stack:** Swift 6 toolchain for Windows (package stays at tools version 5.9), XCTest; .NET 10, WPF, xUnit; Inno Setup.

**Spec:** `docs/superpowers/specs/2026-12-15-windows-support-design.md`, with `docs/adr/0011-windows-ui-over-a-swift-engine.md`.

## Global Constraints

- ADR 0004 holds on Windows: read-only credentials, request floor, rate-limit waits, fixed HTTPS endpoints, no server text in logs, leak tests. Never read, print or log a token value, also while debugging.
- No usage logic in C#. If a C# file compares a percent to a threshold, formats a reset time or decides when to refresh, it is wrong.
- No new Swift package dependency.
- Every `UsageCore` change keeps the Mac behavior: guard Windows code with `#if os(Windows)` and Apple code with `#if canImport(...)`. Do not change a Mac code path to make Windows easier.
- The Mac app (`Mac/App/`, `Mac/Widget/`, `project.yml`) is not touched. Public `UsageCore` names that the Mac app uses keep their names.
- Build output goes to a local folder, not the network drive: `swift build --scratch-path C:\gas-build\swift`, and `-o C:\gas-build\dotnet` for .NET.
- AGENTS.md: tests first for Swift logic; no code comments except one short non-obvious WHY; match the code around the change.
- Do not commit, push or release. The session owner commits after the owner has tested the build.
- The Mac cannot be tested from the Windows PC. Each phase that changes `UsageCore` lists "passes `swift test` on a Mac" as an open check for the owner.

## Review Focus

1. A Mac code path changed by accident: compare each touched `UsageCore` file with `main` and confirm the Apple branch is the old code.
2. A token or server text in a message: the leak test covers `state`, `notify` and `diagnostics`.
3. The engine outlives the UI, or two engines run: the engine exits on stdin EOF; the UI is single-instance.
4. The UI shows old numbers as fresh after the engine died: the popup shows the age of the state.
5. A path with a space or a quote in the sign-in script: quoting tests with such paths.
6. A Windows release asset offered to a Mac, or a Mac `.pkg` to Windows: `ReleaseClient` tests for both.

---

## Phase 0: Toolchain

- [ ] Install the Swift toolchain for Windows, Visual Studio Build Tools (MSVC and the Windows SDK) and the .NET 10 SDK. Needs the owner at the PC for the admin prompts.
- [ ] `swift --version`, `dotnet --version` and a hello-world of each build and run.

## Phase 1: UsageCore builds and passes its tests on Windows

**Done when:** `swift test --scratch-path C:\gas-build\swift` passes on Windows, and the owner has run `swift test` on a Mac.

- [ ] **1.1 Build errors.** Run `swift build`. Fix by category: `import FoundationNetworking` behind `#if canImport`; `import Security` and `import os` behind `#if canImport`; `UsageLog` keeps only the in-memory buffer without `os`; `KeychainTokenReader`, `SecurityCLITokenReader` and the Keychain part of `DiagnosticsReport` compile only on Apple systems.
- [ ] **1.2 SHA-256 helper.** Test first, with the standard test vectors: `Sources/UsageCore/Hashing.swift` with a SHA-256 function. CryptoKit on Apple; `BCryptHash` from `WinSDK` on Windows. Replace the three `SHA256.hash` calls. Existing checksum and fingerprint tests must still pass unchanged.
- [ ] **1.3 Claude token from a file.** Test first: `FileClaudeTokenReader` reads `.credentials.json` from `CLAUDE_CONFIG_DIR` or `~/.claude`, read-only. Missing file → `.notFound`; bad JSON → `.malformed`; unreadable → `.accessDenied`. A file with no `claudeAiOauth` key must read as "Not logged in", not as an error.
- [ ] **1.4 Release asset per system.** Test first: `ReleaseClient.parse` takes the asset name for the running system. macOS: `gas-<v>.pkg`. Windows: `gas-<v>-windows-x64.exe`. A release with only Mac assets is `noUsableRelease` on Windows. `ReleaseInfo.pkgURL` keeps its name.
- [ ] **1.5 Tests that assume macOS.** Mark tests that need the Keychain, `/usr/bin/security`, zsh or POSIX permissions with `#if !os(Windows)` or `XCTSkip`. Do not weaken a test to make it pass.
- [ ] **1.6 Owner check.** List the touched files and the Mac commands (`swift test`, the app build) for the owner.

## Phase 2: The engine

**Done when:** `gas-engine.exe` run in a terminal prints a `state` line with real numbers for a signed-in provider, answers `refresh` typed on stdin, and exits on Ctrl+Z; `UsageEngineTests` pass on Windows.

- [ ] **2.1 Package targets.** `UsageEngine` (library), `gas-engine` (program), `UsageEngineTests`.
- [ ] **2.2 Messages.** Test first: `Codable` types for every message in the spec, with a protocol version. Golden fixtures in `Tests/UsageEngineTests/Fixtures/protocol/`, one file per message type; the C# tests read the same files later.
- [ ] **2.3 Settings store.** Test first: `settings.json` with typed keys and the Mac defaults (thresholds 65 and 85, panel on, forecast on, reset countdown on, check for updates on, renew Claude token on, provider defaults from `ProviderID.isEnabledByDefault`). Unknown keys survive a rewrite. A corrupt file starts from defaults and is not overwritten until a setting changes.
- [ ] **2.4 Engine core.** Test first, with stub providers and a fake clock: the refresh tick (5 minutes, 2 when urgent), manual refresh with its debounce, history recording, threshold and low-fuel alerts with saved alert state, next-refresh times, network recovery on `networkChanged`. Port the rules from `Mac/App/UsageViewModel.swift` and `Mac/App/ThresholdMonitor.swift` one by one.
- [ ] **2.5 State builder.** Test first: board + history + settings → `state`, with all display text from the `UsageCore` formatters. The leak test from the spec lives here.
- [ ] **2.6 Program.** `main.swift`: read lines from stdin, write lines to stdout, flush after each, exit on EOF. Nothing but protocol lines on stdout; log lines go to the in-memory buffer.
- [ ] **2.7 Runtime packaging.** Find out whether the engine can link the Swift runtime statically. If not, list the DLLs to ship.

## Phase 3: Tray app with the popup

**Done when:** the owner starts `Gas.exe`, sees the tray icon with a percent, opens the popup with each provider's limits, and Refresh works.

- [ ] **3.1 Solution.** `Windows/Gas.sln`, `Gas` (WPF, .NET 10, x64), `Gas.Tests` (xUnit).
- [ ] **3.2 Engine client.** Start the engine, read and write lines, decode messages (tests read the Swift fixtures), restart with a growing wait, stop it on exit.
- [ ] **3.3 Tray icon.** The number, the color, the pump mark and the dot, drawn for 100% to 250% scaling; the tooltip; left click and right click.
- [ ] **3.4 Popup.** Provider sections, limit rows, reset line, forecast, next refresh, Refresh with its debounce, state age, Quit.
- [ ] **3.5 One instance.**

## Phase 4: Alerts and settings

**Done when:** a lowered threshold produces a toast once per window; every setting in the spec's list works and survives a restart.

- [ ] **4.1 Toasts** for `notify`.
- [ ] **4.2 Settings window**, all sections except Updates and Privacy (Phases 7 and 8).
- [ ] **4.3 Launch at login.**
- [ ] **4.4 Remaining or Used, reset date or time left, pace forecast, double bars**: settings reach the engine and the popup follows.

## Phase 5: Floating panel

**Done when:** the panel matches the Mac one in content and behavior on Windows 11, and is usable on Windows 10.

- [ ] **5.1 Window**: borderless, on top, not in the taskbar or Alt+Tab, backdrop, transparency.
- [ ] **5.2 Content**: provider strip items, single and double bars, vertical and horizontal, low-fuel badge, dots.
- [ ] **5.3 Behavior**: drag from anywhere, handle and rotate on hover, saved position kept on screen when a display is removed, shown on an alert and hidden again when unpinned, alert blink.

## Phase 6: Setup, sign-in, token renewal

**Done when:** on a PC without Claude Code, the setup window installs it after one click and the sign-in completes; an expired Claude token is renewed once.

- [ ] **6.1 CLI tools on Windows.** Test first: `CLITool` known paths, lookup (`where.exe`) and installer command for Windows; `isExecutable` accepts `.exe` and `.cmd`. Verify each tool's official Windows installer and record the source URL in the spec. A tool without one returns no installer, and setup offers its install page.
- [ ] **6.2 Sign-in script for Windows.** Test first: a PowerShell script with single-quote escaping, tested with paths that hold spaces, quotes, dollar signs and backticks. The Mac script and its tests do not change.
- [ ] **6.3 Engine**: setup flows and rows (reuse `SetupFlow`, `SignInWatcher`), the Windows runner, `signIn`, `ClaudeCodeRenewer` with the Windows `claude` path.
- [ ] **6.4 UI**: setup window, first-run order (refresh → inspect → setup or privacy notice), sign-in links in the popup.

## Phase 7: What's new, privacy, analytics, diagnostics, feedback

- [ ] **7.1 Engine**: What's new state, privacy notice state, analytics service (key passed at start, counters, daily send), diagnostics for Windows, feedback counters.
  - What's new is done: `state.whatsNew`, `whatsNewSeen`, the fresh-install rule and `GAS_DEBUG_WHATSNEW`. The rest is open.
  - Holiday theme done (revision 4 of the notes): the `holidayDecoration` setting, `state.panel.seasonalTheme` from `SeasonalTheme`, a new `state` at local midnight, the seasonal What's new item, an Updates item, and `GAS_DEBUG_THEME` for debug builds (`Sources/UsageEngine/Seasonal.swift`, `Tests/UsageEngineTests/HolidayTests.swift`). The `holiday` self-test checks the engine-driven hat and the switch.
- [ ] **7.2 UI**: What's new in the popup with its dots, privacy window, Settings → Privacy, Troubleshooting and About.
  - What's new is done: the popup row and section, the dot on the tray icon and the panel, and the What's new window from Settings → About. The rest is open.
- [ ] **7.3 Docs**: `docs/telemetry.md` for Windows, and the platform property if the owner approves it.

## Phase 8: Installer, updates, release

**Blocked on:** the owner's decision about how Windows releases are made (spec, open decision 1), with its ADR.

- [x] **8.1 Installer**: Inno Setup script, per-user, closes and restarts gas, uninstaller removes the `Run` key. Done: `Windows/Installer/gas.iss`, `scripts/windows/make-installer.ps1`, wired into `build.ps1`. Tested with the test build; the real installer is still to be run by hand.
- [ ] **8.2 Update**: engine update phases; the UI runs the checked installer; Settings → Updates; the update banner.
  - Engine done: `state.update` (phases, banner and Settings texts, dot), `tray.dot` = update or What's new, the `update` command (`check`, `install`, `later`), the Mac timing and "Later" rule, download with SHA-256 checks into `<state dir>\updates`, and `GAS_DEBUG_UPDATE` for debug builds (`Sources/UsageEngine/Updates.swift`, `Tests/UsageEngineTests/UpdateTests.swift`). Changed from the line above: the engine, not the UI, starts the checked installer (reasons in the protocol doc). UI done: the popup banner and the dot on its Settings button, the Settings → General rows ("Check for updates automatically", the check button, the status or `installLabel` button), a clean exit on the installer's quit signal, and the `update` self-test (`GAS_UI_SELFTEST=update`). Not yet checked: a real install from a published release.
- [ ] **8.3 Build scripts** (`build.ps1` now ends with the installer step; `package.ps1` and the PostHog key rule are open): `scripts/windows/build.ps1` and `package.ps1`, with the PostHog key rule of the Mac build.
- [ ] **8.4 Release**: the Windows step of the release, the release skill, and the asset check. Script done: `scripts/windows/publish.ps1` (dry run and real mode, see "Publishing the Windows files" in the spec), with one version for both platforms from `project.yml`. Still open: the real run, the release skill, the asset check, and the ADR.
- [ ] **8.5 Docs**: README (Windows install, requirements, how it works), `docs/packaging.md`, AGENTS.md build commands for Windows, ADR 0011 to Accepted.
