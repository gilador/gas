# Limit resets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** gas shows how many limit resets a user holds, tells them when a new one arrives, and can use one through the provider's CLI. Codex first, on both apps.

**Architecture:** A provider-neutral `ResetSummary` rides on `UsageSnapshot`. The Codex count comes from the usage response gas already fetches. A small client in `UsageCore` talks JSON lines to `codex app-server` for the expiry date and for `consume`. The Mac app draws it in SwiftUI; on Windows the engine carries it in `ProviderState` and takes a `useReset` command, and the C# app draws it.

**Tech Stack:** Swift 6 (`UsageCore`, `UsageEngine`, XCTest), SwiftUI (`Mac/App`), C# WPF (`Windows/Gas`, xUnit).

**Spec:** `docs/superpowers/specs/2026-12-22-limit-resets-design.md`. Decision record: `docs/adr/0022-gas-can-ask-a-provider-cli-to-use-a-reset.md` (proposed).

**Status:** draft. The owner answered the spec's four questions on 2026-12-22. Do not start building before the owner approves the spec.

## Global Constraints

- **No agent ever sends `account/rateLimitResetCredit/consume` to a real `codex`.** It spends a real reset and cannot be undone. All automated tests use a fake. Only the owner runs the real one, by clicking `Use reset` in a test copy.
- Count text: 0 shows nothing, 1 shows `1`, 2 or more shows `1+`.
- No CLI or server text in the UI, logs or Copy diagnostics (ADR 0004). From the CLI only these fields are read: `availableCount`, `credits[].expiresAt`, `credits[].resetType`, `credits[].status`, and `outcome`. `title` and `description` are never decoded.
- gas reads no token for resets and adds no HTTPS endpoint (ADR 0022).
- One `Use reset` attempt has one idempotency key (a UUID), saved before `consume` is sent. gas never sends `consume` twice on its own. After an unknown outcome the next click reuses the saved key; a definite answer clears it.
- Before `consume`, the CLI's account must match the account gas shows and the CLI must report at least one available reset. Account ids are compared as SHA-256 tags and never stored or logged in the clear.
- `Use reset` is offered only when the provider's last fetch succeeded and is under 10 minutes old, and is disabled from the start of an attempt until usage data newer than the attempt has arrived.
- Both apps in one pull request (ADR 0017). What's new on both, revision 6.
- Code that is `#if os(Windows)` cannot be compiled on the Mac: keep logic platform-neutral and the Windows code a thin caller; the Windows session builds and tests it.
- No comments except one short line for a non-obvious why. Tests first for `UsageCore` logic.
- Tests: `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer && swift test`. Today: 682 core, 169 engine, 0 failures.

## Review Focus

- The CLI answers `consume` after the time limit, or the child dies mid-answer: gas must say "couldn't confirm", refresh, and never send a second `consume` with a new key for the same click. Test in Task 3.
- The count drops (a reset was used elsewhere) and later rises again: one notification for the rise, none for the drop. Test in Task 2.
- A stored `usage_board.json` from an older gas has no `resets` field: it loads, and the count is absent, not 0. Test in Task 1.
- A failed refresh keeps the last good snapshot: the reset count is kept with it, not dropped (`mergingLastGood`). Test in Task 1.
- The CLI prints text that is not JSON, or JSON with extra fields holding text: none of it reaches a snapshot, a log line or the report. Test in Task 3.

---

### Task 1: The reset summary and the Codex count

**Files:**
- Create: `Sources/UsageCore/Models/ResetSummary.swift`
- Modify: `Sources/UsageCore/Models/UsageSnapshot.swift` (new field; `mergingLastGood` at :72)
- Modify: `Sources/UsageCore/Providers/OpenAI/OpenAIUsageDTO.swift`, `OpenAIUsageProvider.swift` (:74-78)
- Modify: `Sources/UsageCore/UsageRefresher.swift` (:42), `Sources/UsageEngine/Sanitizer.swift` (:52): both rebuild a snapshot field by field
- Test: `Tests/UsageCoreTests/ResetSummaryTests.swift`, the OpenAI provider tests, `Tests/UsageEngineTests` sanitizer tests

**Interfaces:**
- Produces:
  - `public struct ResetItem: Codable, Equatable, Sendable { public let kind: String?; public let expiresAt: Date? }`
  - `public struct ResetSummary: Codable, Equatable, Sendable { public let available: Int; public let items: [ResetItem]; public let accountTag: String? }` with `public var firstExpiry: Date?` (the earliest `expiresAt` that is still in the future). `accountTag` is the first 16 hex characters of the SHA-256 of the provider's account id (`Hashing.sha256`, as the Claude provider tags tokens); for Codex from `account_id` in the usage response.
  - `UsageSnapshot.resets: ResetSummary?` (init parameter with default `nil`, last)
  - `public enum ResetCountText { public static func text(for available: Int) -> String? }`: `nil` for 0 or less, `"1"` for 1, `"1+"` above

- [ ] **Step 1: Failing tests.** `testCountText` (0 → nil, 1 → "1", 2 → "1+", 7 → "1+", -1 → nil). `testOpenAIFixtureMapsAvailableCount`: the fixture's `rate_limit_reset_credits.available_count` (0 in the fixture; add a second fixture `openai_usage_response_reset.json` with 2) becomes `snapshot.resets?.available`. `testResponseWithoutTheFieldHasNoSummary` → `resets == nil`. `testOldBoardWithoutResetsDecodes` → loads, `resets == nil`. `testMergingLastGoodKeepsResets`. `testSanitizerKeepsResets`.
- [ ] **Step 2: Run, expect failures.** `swift test --filter ResetSummaryTests`
- [ ] **Step 3: Implement.** Decode `rate_limit_reset_credits { available_count }` as optional in the DTO; a negative count is treated as absent. Carry `resets` through the three rebuild sites.
- [ ] **Step 4: Run `swift test`; all pass.**
- [ ] **Step 5: Commit** `feat(resets): snapshots carry the count of available resets`

### Task 2: Noticing a new reset

**Files:**
- Create: `Sources/UsageCore/Notifications/ResetArrivalEvaluator.swift`
- Test: `Tests/UsageCoreTests/ResetArrivalEvaluatorTests.swift`

**Interfaces:**
- Consumes: `ResetSummary`, `NotificationState` (`Sources/UsageCore/Notifications/ThresholdEvaluator.swift:7`, the `fired: [String: Double]` map).
- Produces:
  - `public struct ResetArrival: Equatable, Sendable { public let provider: ProviderID; public let kind: String?; public let expiresAt: Date? }`
  - `public enum ResetArrivalEvaluator { public static func evaluate(_ snapshot: UsageSnapshot, state: inout NotificationState) -> ResetArrival? }`. Key `"<provider>#resets"`, value the last seen count. Rules: `resets == nil` → no change, nil. No stored value → store, nil (silent on first sight). Count higher than stored → store, return an arrival with the kind and expiry of the newest item when known. Count equal or lower → store, nil.

- [ ] **Step 1: Failing tests:** first sight silent; 0 → 1 notifies once; 1 → 1 silent; 1 → 2 notifies; 2 → 1 silent then 1 → 2 notifies; `resets == nil` between two reads leaves the stored count; state survives encode and decode.
- [ ] **Step 2: Run, expect failures.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `swift test`; all pass.**
- [ ] **Step 5: Commit** `feat(resets): notice when the reset count goes up`

### Task 3: Talking to the Codex CLI

**Files:**
- Create: `Sources/UsageCore/Resets/LineChannel.swift`, `Sources/UsageCore/Resets/CodexResetClient.swift`, `Sources/UsageCore/Resets/ResetAttemptStore.swift`, `Sources/UsageCore/Resets/ProcessLineChannel.swift` (non-Windows)
- Test: `Tests/UsageCoreTests/CodexResetClientTests.swift`, `Tests/UsageCoreTests/ProcessLineChannelTests.swift`

**Interfaces:**
- Produces:
  - `public protocol LineChannel: Sendable { func send(_ line: String) async throws; func nextLine(before deadline: Date) async -> String?; func close() async }` (`nextLine` returns nil at the deadline or when the child ended)
  - `public enum ResetOutcome: Equatable, Sendable { case reset, alreadyRedeemed, nothingToReset, noCredit, unconfirmed, failed }`
  - `public struct CodexResetClient { public init(channel: any LineChannel, now: @escaping @Sendable () -> Date); public func details(timeout: TimeInterval) async -> [ResetItem]?; public func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome }`. `consume` first sends `account/rateLimits/read` (id 2) and returns `.failed` without sending `consume` unless the tag of the answer's `accountId` equals `expectedAccountTag` and `availableCount > 0`; then it sends `consume` as id 3.
  - `public final class ResetAttemptStore: @unchecked Sendable { public init(fileURL: URL?); public func begin(_ provider: ProviderID) -> UUID; public func finish(_ provider: ProviderID) }`: `begin` returns the saved pending key for the provider or makes and saves a new one (file `reset-attempts.json`, atomic write, a corrupt file loads empty); `finish` clears it. The caller calls `finish` for every outcome except `.unconfirmed`.
  - Requests, exactly: `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"gas","version":"<app version>"}}}`, then `{"jsonrpc":"2.0","method":"initialized"}`, then id 2 with method `account/rateLimits/read` (params `{"excludeResetCreditDetails":false}`), and for `consume` id 3 with method `account/rateLimitResetCredit/consume` (params `{"idempotencyKey":"<uuid>"}`).
  - Mapping of `result.outcome`: `reset` → `.reset`, `alreadyRedeemed` → `.alreadyRedeemed`, `nothingToReset` → `.nothingToReset`, `noCredit` → `.noCredit`. A JSON-RPC `error` for id 3 or an unknown outcome → `.failed`. No answer for id 3 before the deadline, or the channel ended after `consume` was sent → `.unconfirmed`. Anything that goes wrong before `consume` was sent (no `initialize` answer, a failed or mismatched read) → `.failed`.
  - `details` keeps only credits with `status == "available"`, and from each only `expiresAt` (seconds) and `resetType` mapped by a fixed table to a kind name (`codexRateLimits` → nil kind); unknown types give a nil kind.
  - `ProcessLineChannel(executable: URL, arguments: [String], environment: [String: String])`: starts the child with pipes, stderr to the null device; `close` ends the child. Time limits: 15 s for `details`, 60 s for `consume`.

- [ ] **Step 1: Failing tests** with a scripted fake channel: each outcome maps as above; lines that are not JSON and notifications without an id are skipped; `consume` is sent only after the `initialize` answer; the fake asserts that `consume` is written exactly once per call and with the given key; another account's tag or `availableCount` 0 gives `.failed` and `consume` is never written; the deadline case gives `.unconfirmed`; `ResetAttemptStore.begin` returns the same key until `finish`, also after a reload from disk; a channel that ends before `initialize` answers gives `.failed`. Leak test: answers carrying `title`, `description` and an `error.message` with a marker string; the marker appears in no returned value. `ProcessLineChannelTests` runs a tiny shell script as the child (echo a line back) to prove send, read, deadline and close.
- [ ] **Step 2: Run, expect failures.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `swift test`; all pass.**
- [ ] **Step 5: Commit** `feat(resets): a client that asks the Codex CLI about resets`

### Task 4: The Mac app

**Files:**
- Modify: `Mac/App/ProviderStripItem.swift` (`age` at :113, vertical :43, horizontal :53, minimized :35 and :56), `Mac/App/ProviderSection.swift` (header :13-18; new row between `content` :19 and the buttons :20-28), `Mac/App/UsageViewModel.swift` (refresh :219-222), `Mac/App/AlertCenter.swift`, `Mac/App/ThresholdMonitor.swift`, `Mac/App/NotificationManager.swift`, `Mac/App/PreferencesView.swift` (Notifications :104), `Mac/App/WhatsNew.swift`, `Mac/App/AnalyticsService.swift`, `Sources/UsageCore/Analytics/AnalyticsCounters.swift`, `AnalyticsEvent.swift`, `docs/telemetry.md`
- Create: `Mac/App/ResetActions.swift` (the `Use reset` flow), `Mac/App/ResetSettings.swift`
- Test: `Tests/UsageCoreTests/AnalyticsEventTests.swift` (the exact key set), a view-model test where one exists

**Interfaces:**
- Consumes: `ResetCountText`, `ResetArrivalEvaluator`, `CodexResetClient`, `ProcessLineChannel`, `CLITool.codex.locate()`.
- Produces: `ResetActions` (`@MainActor final class`, `ObservableObject`): `@Published private(set) var phase: [ProviderID: Phase]` with `enum Phase { case idle, working, done(String) }`; `func use(_ provider: ProviderID) async`. The key comes from `ResetAttemptStore.begin`; `finish` is called for every outcome except `.unconfirmed`. While `.working` further calls return at once. After the outcome it calls `viewModel.refresh(manual: true)` for `.reset`, `.alreadyRedeemed`, `.noCredit` and `.unconfirmed`, and the button stays disabled until a snapshot fetched after the attempt arrives. A debug build that shows the demo count never starts `codex`.

- [ ] **Step 1:** Panel: under the bar and above `age`, the circular-arrows icon and the count text in the healthy-bar green when `ResetCountText.text` is non-nil; same pair next to the percent in the horizontal and minimized branches. Add it to `helpText`.
- [ ] **Step 2:** Menu: count at the right end of the provider header; the row "1 reset available · use by <date>" / "1+ resets available · first expires <date>", prefixed "New: " until the menu has been opened once after an arrival; the `Use reset` button; an `NSAlert` confirmation with the spec's words; the result line from the spec's table; `Open Codex` on failure (`https://chatgpt.com/codex/settings/usage`).
- [ ] **Step 3:** Arrival: in `UsageViewModel.refresh`, after low fuel, run `ResetArrivalEvaluator` through `ThresholdMonitor` (same saved state), gated by the new setting; mark the provider's reset as new so its circular-arrows icon glows on the panel (a slow green pulse on the icon alone, until the menu is opened; no blink in `AlertCenter`, no popup), and post a system notification where `NotificationManager` has a center.
- [ ] **Step 4:** Expiry: when a snapshot's count is above 0 and differs from the count the cached details were read for, read `details` once in the background and merge the items into the shown summary.
- [ ] **Step 5:** Setting "Tell me when I get a reset" (default on). What's new item "Limit resets", revision 6. Analytics counters `reset_notifications` and `resets_used` following `lowFuelWarnings` (property, CodingKeys, decode, encode, `subtracting`, payload, the key-set test, `docs/telemetry.md`).
- [ ] **Step 6:** `swift test`, build the app, sign a Debug copy. Add a debug environment variable (as `GAS_DEBUG_PRIVACY` did) that shows a demo count of 1 and of 2 without a real reset, so the owner can see the panel and menu. `Use reset` in that mode talks to a fake, never to `codex`.
- [ ] **Step 7: Commit** `feat(resets): the Mac shows resets and can use one`

### Task 5: The engine, for Windows

**Files:**
- Modify: `Sources/UsageEngine/Messages.swift` (`ProviderState` :150, `PanelState` :209, `NotifyMessage.Level` :22, `InboundMessage` :270, `decodeInbound` :331, `encodeInbound` :368), `StateBuilder.swift` (:133, :270), `Engine.swift` (`handle` :169, `performRefresh` :268-270), `Notifications.swift` (:24), `Settings.swift` (`SettingKey` :4, `rules` :92), `WhatsNew.swift`, `HiddenChild.swift`, `docs/windows-engine-protocol.md`
- Create: `Sources/UsageEngine/ResetCenter.swift`, `Sources/UsageEngine/WindowsLineChannel.swift` (Windows only)
- Test: `Tests/UsageEngineTests` (new `ResetEngineTests.swift`; `ProtocolTests.swift` fixtures and the inbound list at :126), fixtures regenerated with `GAS_UPDATE_FIXTURES=1 swift test --filter ProtocolFixtureTests`

**Interfaces:**
- Produces, in `ProviderState`: `resets: ResetsState?` with `countText: String` (`"1"` or `"1+"`), `rowText: String`, `isNew: Bool`, `canUse: Bool`, `working: Bool`, `resultText: String?`, `fallbackURL: String?`. In `PanelState`: `resetsText: String?`.
- Inbound: `{"type":"useReset","provider":"openai","confirmed":true}` (the C# app sends it only after its own confirmation; the engine ignores it without `confirmed: true`) and `{"type":"resetsSeen","provider":"openai"}` (clears `isNew`).
- `NotifyMessage.Level` gains `reset`.
- Setting key `notifyNewReset`, default true.
- `WindowsLineChannel`: a `LineChannel` over a hidden child with stdin and stdout pipes, in the engine's job object so it ends with the engine.
- Protocol version stays 1: all new fields are optional and old C# builds ignore unknown fields and commands.

- [ ] **Step 1: Failing tests:** state carries `resets` for a snapshot with a count and omits it for nil or 0; `useReset` without `confirmed` does nothing; with it, a stub client's outcome becomes the right `resultText` and a refresh; `canUse` is false on a failed or older-than-10-minutes snapshot and from the attempt until newer data; an `.unconfirmed` outcome keeps the saved key and the next `useReset` sends the same one; a second `useReset` while working is ignored; an arrival sends one `notify` with level `reset` and the spec's text; `resetsSeen` clears `isNew`; the setting off sends no notify. New outbound fixture `state-resets.json`, new inbound fixtures.
- [ ] **Step 2: Run, expect failures.**
- [ ] **Step 3: Implement** on the Mac side; write `WindowsLineChannel` as a thin Windows-only caller and list it in the report as uncompiled.
- [ ] **Step 4: `swift test`; all pass.**
- [ ] **Step 5: Commit** `feat(resets): the engine reports resets and takes useReset`

### Task 6: The Windows app (Windows session)

**Files:** `Windows/Gas/Protocol/EngineMessages.cs` (:14, :92, :149), `EngineCommand.cs`, `MessageDecoder.cs`, `Panel/PanelModel.cs` (:81), `Panel/PanelView.cs` (`Age` :397, calls :221 and :272, minimized :226 and :253), `Popup/PopupModel.cs` (:118), `Popup/PopupView.xaml` (:167-236) and `.xaml.cs`, `Tray/TrayIcon.cs` (:56), `Core/SettingValues.cs`, `Settings/SettingsView.xaml`, `WhatsNew/WhatsNewContent.cs`; tests in `Windows/Gas.Tests` (`ProtocolTests.cs` commands table :192, `PanelTests`, `PopupTests`, `SettingsViewTests`, `WhatsNewTests`).

- [ ] **Step 1:** Records and commands for the new fields and the two inbound messages; tests read the new shared fixtures.
- [ ] **Step 2:** Panel line above the age text, its icon glowing (the same slow green pulse as on the Mac) while `isNew` is true; popup header count, row, `Use reset` button, a confirmation dialog with the spec's words, result text, `Open Codex`.
- [ ] **Step 3:** The `reset` notify level as a tray notification with an information icon; the settings toggle; the What's new item and a circular-arrows glyph present in both icon fonts.
- [ ] **Step 4:** Build `WindowsLineChannel` and run the Swift tests on Windows; C# tests in Debug and Release.
- [ ] **Step 5: Commit** `feat(resets): the Windows app shows resets and can use one`

### Task 7: Review and the owner's test

- [ ] **Step 1:** A security review of the CLI path against ADR 0004 and ADR 0022, by a reviewer that did not write it.
- [ ] **Step 2:** The owner tries a Debug copy on the Mac with the demo count, then on Windows.
- [ ] **Step 3:** **The owner, and only the owner,** clicks `Use reset` on a real Codex reset once, when he wants to spend it, and confirms the limits refill and the count drops. He holds one that expires on 2026-12-26.
- [ ] **Step 4:** Set ADR 0022 to Accepted. Open the pull request for review.

## Later: Claude

Not part of this plan's tasks. When the owner next holds a Claude reset:

1. Repeat the read-only check from the spec (one `/api/oauth/usage` request with the sign-in gas already reads, printing field names only) and see which `null` field filled in.
2. If a field holds the count: map it in `ClaudeUsageMapper` into the same `ResetSummary`; panel, menu and notification then work with no other change.
3. `Use reset` for Claude: try, once and by the owner, a terminal opened on `claude` with `/limit-reset`, as `Sign in…` opens one. Never run bare `/limit-reset` from an agent: it can spend a reset.
