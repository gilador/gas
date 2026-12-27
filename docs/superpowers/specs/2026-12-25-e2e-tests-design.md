# End-to-end tests for the Mac and Windows apps

Status: phases 1 and 2 are built, 2026-12-27

## Why

gas has unit tests for its logic (`swift test`, `dotnet test`) and nothing that starts the real app and uses it like a person. A change can pass every test and still ship a popup that does not open, a panel that starts off screen, or a setting that does nothing. Today those are found by the owner's hand test, or by users.

Windows has a manual in-app self-test (`GAS_UI_SELFTEST`) that writes log lines and is never run by CI. The Mac has nothing.

## Goals

1. One list of **user journeys**, each with one test in the Mac app and one in the Windows app (ADR 0017)
2. The tests drive the **real built app through real clicks**: XCUITest on the Mac, UI Automation on Windows
3. The app under test shows **demo data only**: no network, no sign-in files, no Keychain
4. The suite of an app runs with **one command**, and running it is a rule **before a pull request opens**
5. Every bug that a closed GitHub issue records, and that can be seen in the UI, has a journey named after the issue
6. Installers and a real update are tested on a clean machine (phase 3)

## Non-goals

- Real provider accounts. The fetch path, errors and rate limits stay with the unit tests and the loopback tests
- Pixel comparison. `--snapshot` on Windows stays what it is, a tool for the eye
- The widget on the Mac. WidgetKit cannot be driven by XCUITest in a useful way
- Replacing unit tests. Logic is still written test-first in `UsageCore`

## Anti-goals

- A test run that reads or writes a real credential store, or sends anything to a provider or to PostHog
- A test run that changes the developer's own gas: its settings, its panel position, its login item, its saved usage
- Flaky tests. A test that fails without a bug is fixed or removed the same day, never retried until green
- Test-only code in a release build. Every seam is inside `#if DEBUG`

## What was checked on 2026-12-25

| Fact | Where |
| --- | --- |
| The Windows app already has every seam the suite needs: `GAS_DEBUG_DEMO`, `GAS_STATE_DIR`, `GAS_UI_LOG`, `GAS_DEBUG_UPDATE`, `GAS_DEBUG_WHATSNEW`, `GAS_DEBUG_RESETS`, `GAS_DEBUG_THEME`. Launch at login is off under the first two | `Sources/UsageEngine/Platform.swift`, `Windows/Gas/Login/LaunchAtLogin.cs` |
| The Mac app has **no demo mode**. It builds its providers itself, reads the Keychain at launch, and keeps settings in `UserDefaults.standard` (35 uses) and usage in `~/Library/Application Support/gas` | `Mac/App/UsageViewModel.swift`, `Mac/App/StorageLocation.swift` |
| `DemoProvider` is in `UsageEngine`. The Mac app links only `UsageCore` | `Sources/UsageEngine/DemoProviders.swift`, `project.yml` |
| Windows has automation names on most controls and ids on a few. The Mac has no accessibility identifiers at all | `Windows/Gas/**/*.xaml`, `Mac/App` |
| `GAS_UI_SELFTEST` has 6 scenarios that call the app's own methods and log the result. `build.ps1` does not run it | `Windows/Gas/Core/DebugSelfTest.cs` |
| The Mac app is not sandboxed | `Mac/App/AgentUsageApp.entitlements` |
| At launch the Mac app terminates every other app with its own bundle id. A test copy with the real id would quit the developer's gas | `Mac/App/AgentUsageApp.swift` |
| The Mac app has no `GAS_DEBUG_UPDATE`; only the engine has it | `Sources/UsageEngine/Updates.swift`, `Mac/App/UpdateModel.swift` |
| Two demo numbers (Codex 91 and 88) are above the critical level, so a Mac demo run would open the critical dialog at every launch | `Sources/UsageEngine/DemoProviders.swift`, `Mac/App/AppDelegate.swift` |
| Closed issues: #1 (the critical dialog blocked refreshes), #17 (menu bar size setting), #23 (closed without a UI change) | `gh issue list --state closed` |
| This Mac has Xcode and xcodegen and no dotnet. The Windows PC cannot build the Mac app | memory, Windows support spec |

### Mac spike, 2026-12-25

Run on branch `spike/e2e-mac` with Xcode 27.3: 4 UI tests, all pass, about 31 seconds. The real gas kept running through every run.

| Question | Result |
| --- | --- |
| Can a test click the menu bar item? | Yes. It is `app.statusItems` with the id `gas.menubar`, hittable, and a real click opens the popover |
| Can a test see inside the popover? | Yes. `popup.refresh`, `popup.settings` and `popup.provider.claude` are found by id and are hittable. A click on `popup.settings` opens Settings |
| Is the floating panel in the tree? | Yes, as a dialog, not a window: `app.windows` is empty. Ids on the `NSPanel`, its hosting view and the SwiftUI root are all found. A click on it opens the menu |
| Can a test drag the panel? | Yes, with `click(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)`: it moved by exactly -150 and +100. `press(forDuration:thenDragTo:)` never reaches the panel, fast or slow |
| Does a second target keep the real gas safe? | Yes. `AgentUsageE2EHost` builds with the id `com.gilad.agentusage.e2e`, signed ad-hoc without the hardened runtime, and has its own settings domain |
| Does a `schemes:` block break the normal build? | No. Xcode still makes the `AgentUsageApp` scheme, and the documented build command passes |
| Does a UI test need a permission prompt here? | No run stalled on one on this Mac. A clean Mac may still ask once |
| Can the `xcode-27` runner run UI tests? | Not tried: it needs a push |

What the harness must do because of this:

- Drag with `click(forDuration:thenDragTo:)`, never `press`
- Look for the panel under `dialogs` or by id under any type, never under `windows`
- Give each launch its state folder and delete it after: the spike left one temporary folder per launch
- Place the test panel away from the default corner with launch arguments, so it never sits on the developer's own panel. A value given this way wins over a saved one, so a journey that checks the saved position (J10) writes the start position to the test copy's settings instead
- A second, unnamed dialog (64 by 56, at the panel's top edge) is in the tree, most likely the holiday decoration. Tests find the panel by id

### Windows spike, 2026-12-26 and 27

Run on GitHub's `windows-2022` machine at 1024 by 768, with FlaUI.UIA3 5.0.0 on .NET 10: J01 and J02 passed three times in a row, 14 to 24 seconds a run after the build ([run](https://github.com/gilador/gas/actions/runs/51998494193)). Each failed when an id it uses was broken on purpose. On the owner's Windows 11 PC they also passed three times in a row, 14 to 16 seconds a run. The owner's gas kept running, and its settings and startup entry did not change. With J03 to J12, all 12 journeys passed five times in a row there at 3840 by 2160, about 87 seconds a run, again without a change to the owner's gas.

| Question | Result |
| --- | --- |
| Can a test click the tray icon? | Yes, with a real click. `Shell_NotifyIconGetRect` gives its position without reading Explorer's tree |
| What if the icon is behind the arrow? | The call returns `S_FALSE` and the arrow's position. A first click opens the flyout, then the icon has its own position for the second click. Both places happened on the runner |
| Can a test see the popup and the panel? | Yes, both are top-level windows of the process, found by id. WPF layout panels are not in the tree, so groups that need an id are wrapped in `AutomationGroup` |
| What does a demo launch show at 91%? | Two Windows notifications, Claude at 72% and OpenAI at 91%, and no dialog |
| Can a test drag the panel? | Yes, with a real press, move and release on an icon: it moved by exactly 200 and -50 (phase 2) |

What the harness must do because of this:

- Treat only negative results of `Shell_NotifyIconGetRect` as a failure
- Set both alert limits to 100 in the start settings, so no notification covers the tray and the popup
- Write the start settings to `demo\settings.json` in the state folder: the demo engine does not read the file above it
- Click the tray icon again after 3 seconds if nothing opened
- Read a row of the popup only inside a wait: each new state builds the rows again, and for a moment a row has no place and no text

## Design

### The journey list

`docs/e2e-journeys.md` is the single list. Each journey has an id, one sentence of what the user does and sees, and the ids of the controls it touches. A test carries its journey id in its name: `testJ02_PopupShowsUsage` on the Mac, `J02_PopupShowsUsage` on Windows.

`scripts/check-e2e-parity.sh` reads the list and both suites and fails when a journey has no test in one app. A journey that fits one app says so in the list, with the reason, for example `Mac only: Windows sizes tray icons itself`. The script has its own tests in `scripts/tests/` and runs in `ci-scripts`.

Control ids are the same string in both apps: `accessibilityIdentifier` on the Mac, `AutomationProperties.AutomationId` on Windows. Tests find controls by id, never by visible text, so a copy change does not break a test.

### Mac

- A UI-test target `AgentUsageE2E` in `project.yml`, sources in `Mac/E2E/`, with its own scheme. `swift test` and the normal app build do not run it
- **Demo mode**, Debug only: `GAS_DEBUG_DEMO=1` gives the app the demo providers and skips the Keychain reader, the network monitor's recovery fetches, analytics, the real update check, the notification permission prompt and the login item. `DemoProvider` moves from `UsageEngine` to `UsageCore` so both apps share one set of demo numbers
- **Its own storage**, Debug only: `GAS_STATE_DIR=<folder>` puts saved usage and resets in that folder. The app under test is a second app target, `AgentUsageE2EHost`: the same sources, no widget, and the bundle id `com.gilad.agentusage.e2e`, so its settings are in their own defaults domain and it never meets the developer's installed gas. Each test starts the app with a fresh folder and a cleared domain
- In demo mode the threshold monitor fires nothing. The journey for issue #1 opens the dialog with `GAS_DEBUG_CRITICAL`
- `GAS_DEBUG_UPDATE` comes to the Mac app, with the parser shared with the engine
- Accessibility identifiers on the menu bar item, the menu, the floating panel, Settings, setup, What's new and the dialog card

### Windows

- An xUnit project `Windows/Gas.E2E/` that uses FlaUI (UIA3). It is **not** in `Gas.sln`, so `dotnet test Windows\Gas.sln` and `build.ps1` stay as fast as they are
- Each test starts the Debug `Gas.exe` with `GAS_DEBUG_DEMO=1`, a fresh `GAS_STATE_DIR` and a `GAS_UI_LOG` file. No new seam is needed
- `AutomationId` on every control a journey touches, with the shared ids
- `GAS_UI_SELFTEST` stays for now. When a journey covers what a scenario checks, the scenario is removed in the same pull request

### Running it

```bash
scripts/mac/e2e.sh
```

```powershell
pwsh -File scripts/windows/e2e.ps1
```

Each script builds the Debug app, runs the suite, and on a failure leaves a screenshot, the UI log and the test report in `build/e2e/`. Target: under 5 minutes per app.

The rule, added to `AGENTS.md`: **before a pull request opens, the e2e suite of every app the change can reach has passed, and the pull request says so.** A change under `Mac/` reaches the Mac app, under `Windows/` the Windows app, under `Sources/` both.

A person has one machine. For the other app there is an `e2e` workflow, started by hand on the pushed branch (`workflow_dispatch`), with one job per app. It is not a required check: the rule is the gate, the workflow is how to meet it without the second machine.

### Journeys in the first version

| Id | Journey | Notes |
| --- | --- | --- |
| J01 | First run with everything ready: no setup window opens by itself, the panel is on screen, and Setup opened from the popup lists every provider | ADR 0024. In demo mode every tool is found and signed in. A first run that needs attention is a later journey: it needs a second demo state |
| J02 | The popup shows each demo provider with its numbers and reset line, and Refresh updates the time | |
| J03 | Show remaining, time left until reset and pace forecast each change what the popup shows | ADR 0009 |
| J04 | Turning a provider off removes it from the popup and the panel, and the last one cannot be turned off | |
| J05 | Extended, horizontal and minimized each change the panel, and it stays fully on screen | ADR 0012, 0019 |
| J06 | The panel drags from anywhere on it and is at the same place after a restart | ADR 0007 |
| J07 | A click in the Settings sidebar scrolls to the section and keeps it highlighted | ADR 0014 |
| J08 | Quit asks on the gas dialog card, and the app is gone after a yes | ADR 0023 |
| J09 | An unseen What's new shows its row, the window opens, the row is gone after, Earlier shows the history | `GAS_DEBUG_WHATSNEW` |
| J10 | The update banner shows each phase | `GAS_DEBUG_UPDATE` |
| J11 | A reset shows its badge, Use reset asks first, and the count drops after a yes | `GAS_DEBUG_RESETS`, ADR 0022 |
| J12 | The holiday decoration shows on a forced date and hides when its setting is off | `GAS_DEBUG_THEME`, ADR 0016 |
| J13 | Issue #1: while the critical dialog is open, a refresh still finishes | Windows needs a debug trigger like the Mac's `GAS_DEBUG_CRITICAL` |
| J14 | Issue #17: the menu bar size setting makes the menu bar item larger | Mac only |

Issue #23 gets no journey: it was closed without a change a user can see.

From now on a bug fix for an issue that can be seen in the UI adds its journey in the same pull request.

### Installers and a real update (phase 3)

These cannot run on a developer's machine before every pull request: the Mac installer replaces the real gas in `/Applications`. They run in the `e2e` workflow on clean runners, and in the release dry run.

- Windows: install with `make-installer.ps1 -TestBuild` (its own AppId and folder), start it, see the tray icon and the popup, uninstall, check nothing is left
- Mac: install the pkg and the dmg copy, start it, see the menu bar item and the popup, remove it
- Update: install the previous release, let it find a newer build, and check the new version starts with the old settings. How the old build is pointed at a test feed without weakening the fixed update endpoint is **not designed yet** and gets its own section before phase 3 starts

## Phases

0. **Spike, both apps.** Prove the test runner can click the menu bar item and the tray icon and can see the floating panel. Both are the known hard parts: a tray icon lives in Explorer's window, and the panel is a non-activating window. If a real click is not reliable, that one step falls back to a Debug-only open command, and the spec is updated before more is built
1. **Harness.** Mac demo mode and storage, shared ids, both test projects, both scripts, the journey list, the parity check, J01 and J02
2. **The journeys.** J03 to J14, the `AGENTS.md` rule, the `e2e` workflow, an ADR for the rule
3. **Installers and a real update**

Each phase is one pull request with both apps, so the parity check is never red between two pull requests.

The plan for phases 0 to 2 is `docs/superpowers/plans/2026-12-25-e2e-tests.md`.

## Risks

- **UI tests on the Mac need a one-time permission** for Xcode to control the computer. `e2e.sh` checks for it and says what to allow
- **The Mac runner.** Whether the `xcode-27` runner can run UI tests is not known. The local spike passed; the runner part of phase 0 is still open
- **The Mac suite needs an unlocked screen that nobody is using.** Found on 2026-12-25: with the screen locked, every test failed at its first wait, because no window of gas shows. While it runs it takes the mouse and keyboard. `e2e.sh` stops at once on a locked screen. So the suite cannot run while the developer works, and not after the Mac locks itself either
- **Run time grows.** Past 5 minutes people stop running it. Journeys share one app launch where their state allows

## Not needed

- A What's new entry: nothing a user can see changes
- New provider review (ADR 0004): no provider is added, and demo mode sends nothing

## Open questions

1. Is a hand-started workflow enough for the app a person cannot build, or should the `e2e` workflow run on every pull request too?
2. Should the installer tests (phase 3) also gate the release dry run from the first day?
