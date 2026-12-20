# Setup details in Copy diagnostics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Copy diagnostics gets a `== Setup` section that says, per CLI, where gas looked, what it found, and how the last install ended.

**Architecture:** A platform-neutral trace in `UsageCore/Setup` (lookup steps, install records, one shared store). The Mac and Windows lookups and both setup runners write into it; `DiagnosticsReport` renders it on both platforms. The last install per CLI is saved as JSON in gas's own folder.

**Tech Stack:** Swift 6, SwiftPM `UsageCore` / `UsageEngine`, XCTest. Mac app in `Mac/App`.

**Spec:** `docs/superpowers/specs/2026-12-20-diagnostics-setup-design.md`

## Global Constraints

- Never the installer's own output, server text, tokens, or the user's name or full home path in the report (ADR 0004).
- No analytics, nothing sent anywhere. No change to setup behavior.
- Code that is `#if os(Windows)` cannot be tested on the Mac: keep the logic in platform-neutral functions and make the Windows code a thin caller.
- No comments except one short line for a non-obvious why. Match the code around the change.
- Run tests with `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer && swift test`. All must pass (today: UsageCoreTests 656, UsageEngineTests 165).
- Commits: `type(scope): summary`, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- `where.exe` / `command -v` returns several lines, some unusable (a `.ps1`, a folder, a relative path): every line shows with its reason, and the first usable one is used, as today. Test in Task 1.
- A file name that contains the user's name, outside the home folder: the name is dropped, `custom folder` only. Test in Task 4.
- The saved file is missing, empty or corrupt at launch: gas starts with no install records and no error. Test in Task 3.
- A CLI gas has not looked for yet: the report says `not checked yet`, not `not found`. Test in Task 4.
- The lookup result is unchanged by the refactor: same URL as before for the same inputs. Tests in Task 2.

---

### Task 1: Trace types, lookup and store

**Files:**
- Create: `Sources/UsageCore/Setup/SetupTrace.swift`
- Test: `Tests/UsageCoreTests/SetupTraceTests.swift`

**Interfaces:**
- Produces:
  - `public enum LookupCheck: Equatable, Sendable { case usable, missing, skipped(String) }`
  - `public struct LookupStep: Equatable, Sendable { public let source: String /* "known" or "PATH" */; public let path: String; public let check: LookupCheck }`
  - `public struct LookupTrace: Equatable, Sendable { public let steps: [LookupStep]; public let used: String? }`
  - `public enum CLILookup { public static func run(known: [String], check: (String) -> LookupCheck, pathLookup: () async -> [String]?) async -> LookupTrace }`: checks `known` in order and stops at the first `.usable` without calling `pathLookup`; otherwise calls `pathLookup` once, adds every returned line (trimmed, empty lines dropped) as a `"PATH"` step, and uses the first `.usable`. `pathLookup` returning nil adds one step `LookupStep(source: "PATH", path: "", check: .missing)`.
  - `public enum InstallOutcome: String, Codable, Sendable { case ok, failed, timedOut = "timed out", notStarted = "did not start" }` with `public static func from(exitCode: Int32?, output: String, seconds: Int, timeout: Int) -> InstallOutcome`: output `InstallText.notStarted` → `.notStarted`; output `InstallText.timedOut` → `.timedOut`; exit 0 → `.ok`; exit nil → `.timedOut` when `seconds >= timeout - 1`, else `.notStarted`; any other exit → `.failed`.
  - `public struct InstallRecord: Codable, Equatable, Sendable { public let method: String; public let startedAt: Date; public let seconds: Int; public let exitCode: Int32?; public let outcome: InstallOutcome; public let shellVersion: String? }`
  - `public final class SetupTraceStore: @unchecked Sendable` (lock, like `SetupBoard`): `public static let shared`, `public init()`, `public func load(from url: URL)`, `public func recordLookup(_ tool: CLITool, _ trace: LookupTrace)`, `public func recordInstall(_ tool: CLITool, _ record: InstallRecord)` (saves to the loaded URL as JSON keyed by `tool.rawValue`, atomic write, ISO-8601 dates), `public var lookups: [CLITool: LookupTrace]`, `public var installs: [CLITool: InstallRecord]`.

- [ ] **Step 1: Write the failing tests** in `SetupTraceTests`:
  - `testKnownHitSkipsPathLookup`: known `["/a", "/b"]`, check `/b` usable; `pathLookup` fails the test if called. `used == "/b"`, steps `[/a missing, /b usable]`.
  - `testPathLinesShowWithReasons`: known `["/a"]` missing; path returns `["C:\\x\\codex.ps1", "", "  C:\\y\\codex.cmd  "]`, check marks `.ps1` as `.skipped("not .exe or .cmd")`. Steps end with the `.ps1` skipped and `C:\y\codex.cmd` usable; `used == "C:\\y\\codex.cmd"`.
  - `testNoPathResult`: path returns nil → last step `("PATH", "", .missing)`, `used == nil`.
  - `testOutcome`: the five rules above, one assertion each (`timeout: 300`, `seconds: 299` and `seconds: 0` for the nil cases).
  - `testInstallSurvivesReload`: record into a store loaded from a temp file, then a new store loads it and `installs[.codex]` equals the record.
  - `testCorruptFileLoadsEmpty`: a file with `not json` and an empty file both load with no installs, no throw.
- [ ] **Step 2: Run, expect failures:** `swift test --filter SetupTraceTests` → does not compile (types missing).
- [ ] **Step 3: Implement** `SetupTrace.swift` with the interfaces above.
- [ ] **Step 4: Run, expect pass:** `swift test --filter SetupTraceTests`.
- [ ] **Step 5: Commit** `feat(diagnostics): a setup trace for lookups and installs`.

### Task 2: Lookups record their trace

**Files:**
- Modify: `Sources/UsageCore/Setup/CLITool.swift` (`locate(home:isExecutable:shellLookup:)`, `locate()`)
- Modify: `Sources/UsageCore/Setup/CLIToolWindows.swift` (`locateOnWindows(environment:isExecutable:whereLookup:)`, `locateOnWindows()`)
- Test: `Tests/UsageCoreTests/SetupTraceTests.swift` (Mac), `Tests/UsageCoreTests/CLIToolWindowsTests.swift` (Windows only, run by the Windows session)

**Interfaces:**
- Consumes: `CLILookup.run`, `SetupTraceStore`.
- Produces:
  - `public func locateTrace(home: String, isExecutable: (String) -> Bool, shellLookup: (String) async -> String?) async -> LookupTrace` on `CLITool`; the existing `locate(home:…)` returns `locateTrace(…).used.map(URL.init(fileURLWithPath:))`. Mac check: not starting with `/` → `.skipped("not a full path")`; `isExecutable` false → `.missing`.
  - `public static func windowsCheck(_ path: String, fileExists: (String) -> (exists: Bool, isDirectory: Bool)) -> LookupCheck` on `CLITool`, **outside** the `#if os(Windows)` block so the Mac tests it: not absolute → `.skipped("not a full path")`; not `.exe`/`.cmd` → `.skipped("not .exe or .cmd")`; missing → `.missing`; a folder → `.skipped("a folder")`; else `.usable`.
  - `locateOnWindowsTrace(environment:isExecutable:whereLookup:)` the same way; `isWindowsExecutable` keeps its result.
  - `locate()` and `locateOnWindows()` record the trace in `SetupTraceStore.shared` before returning.

- [ ] **Step 1: Write the failing tests:** `testMacLocateTraceMatchesLocate` (same inputs give the same URL as before and the steps list the known paths in order); `testWindowsCheck` (the five results above, with a fake `fileExists`). Move `isAbsoluteWindowsPath` out of the `#if` block if `windowsCheck` needs it.
- [ ] **Step 2: Run, expect failures:** `swift test --filter SetupTraceTests`.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** `swift test`; all pass.
- [ ] **Step 5: Commit** `feat(diagnostics): lookups record where gas looked`.

### Task 3: Installs record how they ended

**Files:**
- Modify: `Mac/App/SetupModel.swift` (`AppSetupRunner.install`)
- Modify: `Sources/UsageEngine/SetupCenter.swift` (`EngineSetupRunner.install`)
- Modify: `Sources/UsageEngine/SetupBackend.swift` (add `shellVersion`)
- Modify: `Sources/UsageEngine/WindowsSetupBackend.swift` (implement `shellVersion`)
- Modify: `Sources/UsageEngine/EngineBootstrap.swift` and the Mac app start-up (load the store)
- Test: `Tests/UsageEngineTests/SetupTests.swift`

**Interfaces:**
- Consumes: `InstallRecord`, `InstallOutcome.from`, `SetupTraceStore`.
- Produces:
  - `func shellVersion() async -> String?` on `SetupBackend`, with a protocol-extension default of nil. Windows: runs `powershell.exe -NoProfile -NonInteractive -Command $PSVersionTable.PSVersion.ToString()` hidden, 10 s, captures output, returns it trimmed only if it matches `^[0-9]+(\.[0-9]+)*$`.
  - `EngineSetupRunner` takes `store: SetupTraceStore` (`SetupCenter` passes `.shared` by default; tests pass their own). Its `install` times the call and records `InstallRecord(method: "PowerShell irm | iex", …, timeout: 300)`; Mac `AppSetupRunner.install` records `method: "curl | \(tool.installerShell == "/bin/sh" ? "sh" : "bash")"`, timeout 300, `shellVersion: nil`. The record is made also when the install did not start.
  - Store file name: `setup-trace.json`. Windows: in the engine's state folder (the non-demo `folder` in `EngineBootstrap`). Mac: gas's Application Support folder, the one `StorageLocation` uses. Load once at launch.

- [ ] **Step 1: Write the failing test** `testInstallIsRecorded` in `SetupTests`: a stub backend whose install returns `ProcessOutput(exitCode: 1, output: InstallText.failed)` and `shellVersion` returns `"5.1.26100.1"`; after setup of Codex, the test store's `installs[.codex]` has exit 1, outcome `.failed`, the method above and that version. Add `testNotStartedIsRecorded` for a backend that cannot install (outcome `.notStarted`).
- [ ] **Step 2: Run, expect failures:** `swift test --filter SetupTests`.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** `swift test`; all pass. Build the Mac app (AGENTS.md command); it builds.
- [ ] **Step 5: Commit** `feat(diagnostics): installs record exit code, time and outcome`.

### Task 4: The Setup section in the report

**Files:**
- Modify: `Sources/UsageCore/Diagnostics/DiagnosticsReport.swift`
- Modify: `Sources/UsageEngine/Engine.swift` (`diagnosticsReport()`)
- Modify: `Mac/App/UsageViewModel.swift` (`diagnosticsReport(now:)`)
- Test: `Tests/UsageCoreTests/DiagnosticsReportTests.swift`

**Interfaces:**
- Consumes: `SetupTraceStore`, `LookupTrace`, `InstallRecord`.
- Produces:
  - `DiagnosticsPath.keepingName(_ path: String, home: String, windows: Bool) -> String`: under home as today (`~\…` or `~/…`, `custom folder` when a part contains the user name); outside home `custom folder` + separator + file name, or `custom folder` alone when the file name contains the user name (case-insensitive). Empty path (the "nothing on PATH" step) renders as `nothing found`.
  - `DiagnosticsReport.setupSection(tools: [CLITool], lookups: [CLITool: LookupTrace], installs: [CLITool: InstallRecord], display: (String) -> String) -> [String]`: lines `== Setup`, then per tool `<clientName> · found at <display(used)>` / `· not found` / `· not checked yet`; under it, two-space indented, each step `<display(path)> · found|not found|skipped: <reason>` (PATH steps prefixed `PATH · `), and `last install · <ISO start> · [PowerShell <version> ]<method> · exit <code or none> · <seconds> s · <outcome>`.
  - Both `render` functions take `setup: [String] = []`, inserted after the sign-in files (Windows) or the Keychain block (Mac), with one blank line before it.
  - The engine passes the tools of its platform (`CLITool.allCases` filtered by `dependencies.platform.providers`); the Mac passes `CLITool.allCases`. Both read `SetupTraceStore.shared`.

- [ ] **Step 1: Write the failing tests:** `testSetupSectionShape` (the spec's example: Codex not found, three known paths, a skipped `.ps1` on PATH, a failed install with PowerShell 5.1.26100.1 and exit 1, 14 s); `testNotCheckedYet`; `testUserNameNeverShows` (home `C:\Users\dana`, PATH line `D:\dana-tools\dana.cmd` and `C:\Users\dana\x\codex.exe` → the report contains no `dana` in any case); `testNoInstallerOutput` (a record built from output `"secret text"` → the report has no `secret text`).
- [ ] **Step 2: Run, expect failures:** `swift test --filter DiagnosticsReportTests`.
- [ ] **Step 3: Implement** the interfaces above and wire both callers.
- [ ] **Step 4: Run** `swift test`; all pass. Build the Mac app; it builds.
- [ ] **Step 5: Commit** `feat(diagnostics): Copy diagnostics shows the setup trace`.
