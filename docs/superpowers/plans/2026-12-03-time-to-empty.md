# Time to empty Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show when each usage limit runs out at the current pace, warn at "low fuel", and sample faster only when a limit is close to empty.

**Architecture:** `UsageCore` gets a sample history, a pure forecast, a low-fuel evaluator and an urgent floor in the refresher, all test-first. The app records samples after each refresh, passes the urgent providers to the refresher, and shows the forecast in the menu rows, the menu bar label and the alert badge.

**Tech Stack:** Swift 5, SwiftPM package `UsageCore` (XCTest), SwiftUI app built with XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-03-time-to-empty-design.md`, with `docs/adr/0008-fast-sampling-near-empty.md`.

## Global Constraints

- History kept: 60 minutes. Pace window: 15 minutes. Minimum span: 4 minutes. Minimum rise: 1 percent.
- Horizon: 5 hours. Low fuel: under 30 minutes. Same reset window: reset times within 120 seconds.
- Urgent floor: 110 seconds; app tick while any provider is urgent: 120 seconds. Normal floor and tick stay as they are.
- Session rule: less than 15% left and a rise of at least 1 percent in the last 10 minutes. Pause after a 429: 6 hours.
- Per-model limits (`id` starts with `weekly_scoped`) get the row text only. xAI never samples fast.
- Time text: `2h 10m`, `25m`, `<1m`. Row text: `· empty in 2h 10m`. Low fuel symbol: `fuelpump` (row, menu bar), `fuelpump.fill` (alert badge), orange.
- Setting key `showTimeToEmpty`, default true, label "Show time to empty", in Settings → Display.
- Log line: `sampling <provider> fast=on|off`. No server text in logs (ADR 0004).
- AGENTS.md: tests first in `UsageCore`; no code comments except one short non-obvious WHY; match the code around the change.
- Do not commit. The session owner commits after the owner tests the build.

## Review Focus

1. The Mac slept for hours: samples older than 15 minutes give no forecast, and nothing shows a time in the past. (Task 1 test)
2. The clock moved back, or samples arrive out of order or with the same time: no crash, no negative or infinite time. (Task 1 test)
3. `usage_history.json` is missing or corrupt: gas starts with an empty history. (Task 1 test)
4. A provider's snapshot is stale, signed out or rate-limited: its rows show no forecast, the menu bar keeps the percent, and it is not urgent. (Task 1 test for urgency, Task 3 check for display)
5. The setting is off: no text, no alert, no fast sampling, but samples are still recorded so turning it on works at once. (Task 2 test for urgency input, Task 3 check)

---

### Task 1: Samples, forecast and low-fuel evaluation in UsageCore

**Files:**
- Create: `Sources/UsageCore/Forecast/UsageSample.swift`, `UsageHistory.swift`, `UsageForecast.swift`, `LowFuelEvaluator.swift`
- Modify: `Sources/UsageCore/Store/SnapshotStore.swift`, `Sources/UsageCore/Notifications/ThresholdEvaluator.swift` (share the same-window check)
- Test: `Tests/UsageCoreTests/UsageHistoryTests.swift`, `UsageForecastTests.swift`, `LowFuelEvaluatorTests.swift`, `SnapshotStoreTests.swift`

**Interfaces (produces):**

```swift
public struct UsageSample: Codable, Sendable, Equatable {
    public let provider: ProviderID; public let limitID: String
    public let percentUsed: Double; public let resetsAt: Date?; public let at: Date
}

public struct UsageHistory: Codable, Sendable, Equatable {
    public static let retention: TimeInterval = 60 * 60
    public static let rateLimitPause: TimeInterval = 6 * 60 * 60
    public init()
    /// status .ok: one sample per limit at snapshot.fetchedAt (skipped when not newer than the limit's newest sample).
    /// status .rateLimited: pauses fast sampling for the provider until fetchedAt + rateLimitPause.
    /// Drops a limit's samples when its reset time moved by more than 120 s or its percent went down. Prunes samples older than retention.
    public mutating func record(_ snapshot: UsageSnapshot, now: Date)
    public func samples(for provider: ProviderID, limitID: String) -> [UsageSample]   // oldest first
    public func isFastSamplingPaused(_ provider: ProviderID, now: Date) -> Bool
}

public enum UsageForecast {
    public static let paceWindow: TimeInterval = 15 * 60
    public static let minimumSpan: TimeInterval = 4 * 60
    public static let minimumRise = 1.0
    public static let horizon: TimeInterval = 5 * 60 * 60
    public static let lowFuel: TimeInterval = 30 * 60
    public static func emptyAt(limit: UsageLimit, samples: [UsageSample], now: Date) -> Date?
    public static func isLowFuel(_ emptyAt: Date, now: Date) -> Bool
    /// Forecasts for a snapshot's limits; empty unless snapshot.status == .ok.
    public static func forecasts(for snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> [String: Date]   // limit id -> emptyAt
    /// The soonest low-fuel time among provider-wide limits, nil when none.
    public static func lowFuelTime(for snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> Date?
    public static func isUrgent(_ snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> Bool
    public static func text(until date: Date, now: Date) -> String
}

public struct LowFuelWarning: Equatable, Sendable {
    public let provider: ProviderID; public let limit: UsageLimit; public let emptyAt: Date
}
public enum LowFuelEvaluator {
    /// Once per limit per reset window, keyed "<provider>#<limitID>#lowfuel" in state.fired. Provider-wide limits only.
    public static func evaluate(_ snapshot: UsageSnapshot, history: UsageHistory,
                                state: inout NotificationState, now: Date) -> [LowFuelWarning]
}

extension SnapshotStore {
    public func saveHistory(_ history: UsageHistory) throws      // usage_history.json, next to the board file
    public func loadHistory() -> UsageHistory                    // empty when missing or unreadable
}
```

`emptyAt` rule: take the limit's samples with `now - 15 min <= at <= now`, sorted by time. Return nil unless there are two, the span between oldest and newest is at least 4 minutes, and the rise is at least 1. `pace = rise / span`. `result = newest.at + (100 - newest.percentUsed) / pace`. Return nil when `newest.percentUsed >= 100`, when `result <= now`, when `resetsAt` exists and `result >= resetsAt`, or when `result - now > 5 h`.

`isUrgent`: false unless status is `.ok`, the provider is not paused, and either `lowFuelTime` is non-nil, or the limit with id `session` has `100 - percentUsed < 15` and its samples of the last 10 minutes rise by at least 1. xAI is excluded in Task 2 through the provider, not here.

- [ ] **Step 1: Write failing tests.** `UsageForecastTests`:
  - `testSteadyRiseGivesRunOutTime`: samples 40% at t0, 42% at t0+5m, 44% at t0+10m, reset at t0+5h, now = t0+10m → `emptyAt == t0 + 10m + 140m`.
  - `testNoForecast…` one test per rule: span 3 minutes; rise 0.5; no rise in the window (flat for 15 minutes after an earlier rise); limit at 100; would reset first (reset at t0+1h with the pace above); more than 5 hours away (rise of 1 over 15 minutes from 10%).
  - `testSamplesOlderThanWindowAreIgnored` (Review Focus 1): samples at t0 and t0+5m, now = t0+3h → nil.
  - `testOutOfOrderAndDuplicateTimesAreSafe` (Review Focus 2): shuffled samples give the same result; two samples with the same time give nil; a sample later than `now` is ignored.
  - `testLowFuel`: 29 minutes → true, 31 minutes → false.
  - `testTextFormats`: 130 min → `2h 10m`, 120 min → `2h 0m`, 25 min → `25m`, 40 s → `<1m`.
  - `testUrgent…`: low fuel on `weekly_all` → urgent; low fuel only on `weekly_scoped#x` → not urgent; session at 88% rising 2 in 10 minutes → urgent; `weekly_all` at 90% rising, no low fuel → not urgent; status `.stale` → not urgent (Review Focus 4); paused provider → not urgent.
  `UsageHistoryTests`: records one sample per limit for `.ok`; ignores `.stale`, `.error`, `.needsSignIn`; skips a snapshot whose `fetchedAt` is not newer; drops a limit's samples when the reset time moves by 10 minutes, keeps them at 60 seconds; drops them when the percent falls; prunes at 60 minutes; `.rateLimited` pauses for 6 hours and not longer; round-trips through `JSONEncoder`.
  `LowFuelEvaluatorTests`: fires once in a window, not again on the next refresh, again after the reset time changes; never for `weekly_scoped`; state key does not collide with threshold keys.
  `SnapshotStoreTests`: history round-trip; missing file and a file holding `not json` both load as empty (Review Focus 3).
- [ ] **Step 2: Run `swift test --filter 'UsageForecastTests|UsageHistoryTests|LowFuelEvaluatorTests|SnapshotStoreTests'`.** Expected: build failure, the types do not exist.
- [ ] **Step 3: Implement the four files and the store extension** to the interfaces above. Make `ThresholdEvaluator.isSameWindow` internal and reuse it.
- [ ] **Step 4: Run `swift test`.** Expected: all tests pass, including the 464 that existed.

### Task 2: Urgent floor in the refresher

**Files:**
- Modify: `Sources/UsageCore/Providers/UsageProvider.swift`, `Sources/UsageCore/Providers/XAI/XAIUsageProvider.swift`, `Sources/UsageCore/UsageRefresher.swift`
- Test: `Tests/UsageCoreTests/UsageRefresherTests.swift`, `XAIRefresherTests.swift`

**Interfaces (produces):**

```swift
public protocol UsageProvider { /* adds */ var fastMinimumInterval: TimeInterval? { get } }   // default 110; XAIUsageProvider: nil

UsageRefresher.refresh(_ board:, providers:, now:, manual:, urgent: Set<ProviderID> = [])
UsageRefresher.nextRequestDate(_ board:, provider:, now:, manual:, urgent: Set<ProviderID> = [])
UsageRefresher.nextRefreshDate(_ board:, providers:, now:, manual:, urgent: Set<ProviderID> = [])
```

For a non-manual request of an urgent provider the interval is `fastMinimumInterval ?? minimumInterval`. Manual requests and rate-limit waits are unchanged.

- [ ] **Step 1: Write failing tests:** an urgent provider requested 115 s ago is fetched, at 100 s it is not; a non-urgent provider at 115 s is not fetched; an urgent provider inside a rate-limit wait is not fetched; a manual refresh of an urgent provider still uses 60 s; an urgent xAI provider at 115 s is not fetched; existing calls without `urgent` behave as before.
- [ ] **Step 2: Run `swift test --filter 'UsageRefresherTests|XAIRefresherTests'`.** Expected: build failure on the new parameter.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `swift test`.** Expected: all pass.

### Task 3: App wiring and display

**Files:**
- Create: `App/TimeToEmptySettings.swift`
- Modify: `App/UsageViewModel.swift`, `App/ThresholdMonitor.swift`, `App/AlertCenter.swift`, `App/NotificationManager.swift`, `App/ProviderStripItem.swift`, `App/MenuContentView.swift` (`LimitRow`), `App/ProviderSection.swift`, `App/MenuBarLabelView.swift`, `App/PreferencesView.swift`, and the call sites of `ProviderSection`
- Test: `Tests/UsageCoreTests/AlertBlinkTests.swift` only if `AlertBlink` changes; app code has no unit tests in this repo

**Interfaces (consumes):** everything Task 1 and Task 2 produce.

- [ ] **Step 1: `TimeToEmptySettings`** with `static let key = "showTimeToEmpty"` and `static func isEnabled() -> Bool` (default true).
- [ ] **Step 2: `UsageViewModel`.** Load `history` from the store at init. After each refresh, record every snapshot of the updated board into the history and save it, whatever the setting. Publish the history. Compute `urgent`: enabled providers whose snapshot `UsageForecast.isUrgent`, empty when the setting is off; pass it to `UsageRefresher.refresh` and to the `nextRequestDate` and `nextRefreshDate` calls of the automatic path. Run the timer at 120 s while `urgent` is not empty and at `RefreshIntervals.seconds` otherwise, rescheduling only when that changes. Log `sampling <provider> fast=on|off` through `UsageLog.note` when a provider enters or leaves the set. Add `func emptyAt(_ provider: ProviderID, _ limit: UsageLimit, now: Date) -> Date?` and `func lowFuelTime(_ provider: ProviderID, now: Date) -> Date?`, both nil when the setting is off.
- [ ] **Step 3: Alerts.** `ThresholdMonitor` gains `lowFuelWarnings(in:history:now:)` using `LowFuelEvaluator` and the same stored `NotificationState`; it returns nothing when the setting is off. `AlertCenter.ActiveAlert` gains `lowFuel: Bool`, and `AlertCenter.raise(lowFuel:)` marks the provider, shows the panel like other alerts, and never calls `onCritical`. `NotificationManager.post(lowFuel:)` posts "`<Provider> · <limit label>`" with body "About 25 min left at this pace." where the build allows notifications. `ProviderStripItem` draws `fuelpump.fill` in orange for an alert with `lowFuel` that is not critical, and the triangle otherwise.
- [ ] **Step 4: Menu rows.** `LimitRow` takes `emptyAt: Date?`. Inside a `TimelineView(.everyMinute)`: nil or passed → today's text; low fuel → orange `fuelpump` image and `empty in 25m` in place of the percent; otherwise today's percent text followed by ` · empty in 2h 10m` in secondary color. The row stays on one line (`lineLimit(1)`, the label truncates first). `ProviderSection` gets `var emptyAt: (UsageLimit) -> Date? = { _ in nil }`, used only when `snapshot.status == .ok`; pass it from every call site that has the view model.
- [ ] **Step 5: Menu bar label.** In `MenuBarLabelView`, inside a `TimelineView(.everyMinute)`, when `viewModel.lowFuelTime(provider, now:)` is non-nil and in the future, show the `fuelpump` image and the time text in orange in place of that provider's percent.
- [ ] **Step 6: Setting.** Add `Toggle("Show time to empty", isOn:)` to the Display section of `PreferencesView`, bound to `TimeToEmptySettings.key`.
- [ ] **Step 7: Build.** Run `xcodegen generate && xcodebuild -project AgentUsage.xcodeproj -scheme AgentUsageApp -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build` with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Expected: `BUILD SUCCEEDED`. Run `swift test`. Expected: all pass.

### Task 4: Docs

**Files:** `README.md`, `docs/adr/0008-fast-sampling-near-empty.md`, `docs/adr/index.md`, `docs/adr/0004-provider-security-baseline.md`

- [ ] **Step 1:** README: a "Time to empty" bullet under Features, and a line in "How it works" that says gas refreshes every 5 minutes, or every 2 minutes for a provider that is close to empty.
- [ ] **Step 2:** Set ADR 0008 to Accepted, add it to the index, and add a one-line pointer to it at ADR 0004's request-floor rule.
