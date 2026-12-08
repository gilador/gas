# Anonymous Analytics and Feedback Links Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** gas sends an anonymous daily check-in to PostHog, plus opt-in usage details, asks once in a privacy popup, and gets feedback and star links in Settings.

**Architecture:** Pure logic (event types, allowlist encoder, send decision, counters, feedback URLs, HTTP client) lives in `UsageCore/Analytics` and is built test-first. The app target owns storage in UserDefaults, the hourly timer, the hooks that feed counters, the privacy popup and the Settings UI. The release script injects the PostHog key into the staged `Info.plist`. A build without the key sends nothing.

**Tech Stack:** Swift 5.9, SwiftUI and AppKit, macOS 14, XCTest, `URLSession`, bash.

**Specs:** `docs/superpowers/specs/2026-12-07-anonymous-analytics-design.md`, `docs/superpowers/specs/2026-12-07-feedback-links-design.md`, ADR `docs/adr/0010-anonymous-analytics.md`

## Global Constraints

- Endpoint is the constant `https://eu.i.posthog.com/batch/`. It is never read from files, the environment or responses.
- Events are only `gas_active` and `gas_details`, and at most one send happens per 24 hours.
- Every event has these fields:
  - `app: "gas"` in its properties
  - `distinct_id`: a random UUID string kept in UserDefaults under `analyticsInstallID`
  - `$process_person_profile: false`
  - `$geoip_disable: true`
- `gas_active` properties are exactly `app_version` and `os_version`, where `os_version` is major.minor only.
- Never send:
  - names, hostnames, user names or paths
  - IP addresses, account, org or plan IDs
  - usage percentages, limits, reset times or plan names
  - server text or tokens
- UserDefaults keys:

  | Key | Type | Meaning |
  |---|---|---|
  | `analyticsDisabled` | Bool, default false | Check-in switch, inverted |
  | `analyticsDetailsEnabled` | Bool, default false | Details switch |
  | `analyticsInstallID` | String | Random install ID |
  | `analyticsLastSend` | Date | Last successful send |
  | `analyticsCounters` | Data, JSON | Counters since the last send |
  | `privacyNoticeSeenRevision` | Int | Last privacy popup revision the user saw |

- The key comes from Info.plist `GASAnalyticsKey`. Empty or missing means nothing is sent.
- `DO_NOT_TRACK` set to any non-empty value other than `0` means nothing is sent.
- Nothing is sent until `privacyNoticeSeenRevision >= PrivacyNotice.revision`, where `PrivacyNotice.revision = 1`.
- Popup copy, verbatim:
  - Title: "Help improve gas"
  - Check-in: "Keep gas growing." / "One anonymous check-in a day. A bigger user count brings more contributors and more features."
  - Details: "Help decide what gets built next." / "Share which features you use and which errors you hit, so fixes and new providers go where they matter. Never your usage numbers or accounts."
  - Footer: "What gas sends" link, then "Change any time in Settings."
  - Button: "Done"
- Code style (AGENTS.md): no comments except a one-line non-obvious WHY. Match the code around it.
- Logging follows ADR 0004: an analytics failure is logged only as `analytics HTTP <status> <category>` or `analytics network error <code>`, never a body.

## Review Focus

1. **No network, or PostHog returns 5xx:** the app keeps working, no retry happens before the next hourly check, and counters are kept. *Test in Task 4.*
2. **The clock moves backwards, or `analyticsLastSend` is in the future:** a send must still become due, rather than stalling forever. *Test in Task 2.*
3. **The user turns the check-in off while details are on:** nothing is sent, and the details toggle shows as disabled. *Test in Task 2, plus a UI check in Task 7.*
4. **A fresh install closes setup early, or quits before seeing the popup:** nothing is sent, and the popup shows at next launch. *Test in Task 2.*
5. **Corrupt `analyticsCounters` data:** it decodes to empty counters instead of crashing. *Test in Task 3.*

---

### Task 1: Events and allowlist encoder

**Files:**
- Create: `Sources/UsageCore/Analytics/AnalyticsEvent.swift`
- Test: `Tests/UsageCoreTests/AnalyticsEventTests.swift`

**Interfaces:**
- Produces:
  - `public struct AnalyticsDetails: Equatable, Sendable`, with fields:
    - `providersEnabled: [ProviderID]`
    - `providersSignedOut: [ProviderID]`
    - `errorCategories: [ProviderID: [String: Int]]`
    - `menuOpens: Int`
    - `lowFuelWarnings: Int`
    - `feedbackBugClicks: Int`
    - `feedbackFeatureClicks: Int`
    - `starClicks: Int`
    - `floatingPanel`, `forecast`, `resetCountdown`, `doubleBars`, `horizontalPanel`, `launchAtLogin`, `autoUpdate`, `renewClaudeToken`, `notifications`: all `Bool`
    - `displayMode: String`
    - `language: String`
  - `public enum AnalyticsPayload { static func batch(apiKey: String, installID: String, appVersion: String, osVersion: OperatingSystemVersion, details: AnalyticsDetails?, now: Date) throws -> Data }`. It returns the JSON body `{"api_key":…, "batch":[…]}`. Each batch item has `event`, `distinct_id`, `timestamp` (ISO 8601) and `properties`.
  - `public static func osString(_ v: OperatingSystemVersion) -> String`, which returns `"15.2"`.

- [ ] **Step 1: Write failing tests**
  - `testActiveOnlyHasExactKeys`: decode the body. The batch has 1 item with `event == "gas_active"`. Its `properties` keys are exactly `["app", "app_version", "os_version", "$process_person_profile", "$geoip_disable"]`, with `os_version == "15.2"` for input `15.2.1`.
  - `testDetailsAddsSecondEventWithExactKeys`: the batch has 2 items, the second is `gas_details`, and its property keys equal the snake_case set from the spec, plus `feedback_bug_clicks`, `feedback_feature_clicks`, `star_clicks`, `app` and the two `$` keys. Provider lists encode as raw values such as `["claude","openai"]`.
  - `testNoDetailsWhenNil`: a `nil` details value gives exactly 1 event.
  - `testBodyHasNoMachineOrUserValues`: build a full details payload and assert the body string contains none of `ProcessInfo.processInfo.hostName`, `NSUserName()`, `NSFullUserName()` or `NSHomeDirectory()`.
- [ ] **Step 2: Run** `swift test --filter AnalyticsEventTests`. Expected: FAIL, because the types are not defined.
- [ ] **Step 3: Implement.** Build the properties as `[String: Any]` from the struct fields only. Encode with `JSONSerialization` and `.sortedKeys`.
- [ ] **Step 4: Run** the same filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(analytics): event types and allowlist encoder`.

### Task 2: Send decision

**Files:**
- Create: `Sources/UsageCore/Analytics/AnalyticsDecision.swift`
- Test: `Tests/UsageCoreTests/AnalyticsDecisionTests.swift`

**Interfaces:**
- Produces:
  - `public struct AnalyticsGate: Equatable { var hasKey: Bool; var disabled: Bool; var doNotTrack: String?; var noticeSeenRevision: Int?; var noticeRevision: Int; var detailsEnabled: Bool; var lastSend: Date? }`
  - `public enum AnalyticsPlan: Equatable { case skip, activeOnly, activeAndDetails }`
  - `public enum AnalyticsDecision { static func plan(_ gate: AnalyticsGate, now: Date) -> AnalyticsPlan; static func doNotTrack(_ value: String?) -> Bool; static let interval: TimeInterval = 86_400 }`

- [ ] **Step 1: Write failing tests**
  - `testSkipsWithoutKey`
  - `testSkipsWhenDisabledEvenIfDetailsOn`
  - `testSkipsForDoNotTrack1`. `"1"` and `"true"` skip; `"0"`, `""` and `nil` don't.
  - `testSkipsBeforeNoticeSeen` covers both `nil` and `0` when the revision is 1.
  - `testDueWhenNeverSent`
  - `testNotDueAt23h59m`
  - `testDueAt24h`
  - `testDueWhenLastSendInFuture`, so a clock that moved backwards can't stall sending
  - `testDetailsOnlyWhenEnabled` returns `.activeAndDetails` vs `.activeOnly`
- [ ] **Step 2: Run** `swift test --filter AnalyticsDecisionTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `plan(_:now:)`.
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(analytics): send decision`.

### Task 3: Counters

**Files:**
- Create: `Sources/UsageCore/Analytics/AnalyticsCounters.swift`
- Modify: `Sources/UsageCore/Network/UsageLog.swift:41`, making `category(_:)` `public`
- Test: `Tests/UsageCoreTests/AnalyticsCountersTests.swift`

**Interfaces:**
- Consumes: `FetchStatus`, `ProviderID`, `UsageLog.category`.
- Produces: `public struct AnalyticsCounters: Codable, Equatable`, with:
  - fields `menuOpens`, `lowFuelWarnings`, `feedbackBugClicks`, `feedbackFeatureClicks`, `starClicks`: `Int`
  - `signedOut: Set<ProviderID>`
  - `errors: [ProviderID: [String: Int]]`
  - `mutating func record(status: FetchStatus, httpStatus: Int?, for: ProviderID)`
  - `static func decode(_ data: Data?) -> AnalyticsCounters`, which returns empty counters on nil or corrupt data
  - `func encoded() -> Data`

- [ ] **Step 1: Write failing tests**
  - `testNeedsSignInMarksSignedOut`
  - `testKeychainDeniedMarksSignedOutAndCountsKeychain`
  - `testStaleSignInMarksSignedOut`
  - `testRateLimitedCounts`: `.rateLimited` increments `errors[p]["rate_limited"]`
  - `testErrorWithStatusUsesCategory`: `.error` with httpStatus 500 gives `"server_error"`, and with nil gives `"network"`
  - `testOkCountsNothing`
  - `testErrorMessageNeverStored`: record `.error(message: "MARKER-sk-ant-123")` and assert the encoded data contains no `"MARKER"`
  - `testCorruptDataDecodesEmpty`
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the full suite with `swift test`. Expected: PASS, including the existing UsageLog tests.
- [ ] **Step 5: Commit** `feat(analytics): daily counters`.

### Task 4: HTTP client

**Files:**
- Create: `Sources/UsageCore/Analytics/AnalyticsClient.swift`
- Test: `Tests/UsageCoreTests/AnalyticsClientTests.swift`

**Interfaces:**
- Produces:
  - `public protocol AnalyticsTransport: Sendable { func post(_ url: URL, body: Data) async throws -> HTTPURLResponse }`
  - `public struct URLSessionAnalyticsTransport: AnalyticsTransport`. It uses `URLSession(configuration: .ephemeral)`, `Content-Type: application/json`, and no cookies.
  - `public struct AnalyticsClient { init(transport: AnalyticsTransport); static let endpoint = URL(string: "https://eu.i.posthog.com/batch/")!; func send(_ body: Data) async -> Bool }`. It returns true only for 2xx. It logs failures through `UsageLog.note` as `analytics HTTP <status> <category>` or `analytics network error <code>`.

- [ ] **Step 1: Write failing tests** with a fake transport:
  - `testPostsToFixedEndpoint`
  - `testTrueOn200`
  - `testFalseOn500`
  - `testFalseOnURLError`
  - `testFailureLogNeverContainsBody`: the fake returns 400. Check the log lines via the existing UsageLog test hook in `UsageLogTests` and assert they contain no request-body marker.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(analytics): PostHog batch client`.

### Task 5: Feedback links

**Files:**
- Create: `Sources/UsageCore/Analytics/FeedbackLinks.swift`
- Test: `Tests/UsageCoreTests/FeedbackLinksTests.swift`

**Interfaces:**
- Produces: `public enum FeedbackLinks`, with:
  - `static func bug(appVersion: String, os: String) -> URL`
  - `static func feature(appVersion: String, os: String) -> URL`
  - `static let repo = URL(string: "https://github.com/gilador/gas")!`

- [ ] **Step 1: Write failing tests.**
  - The bug URL is `https://github.com/gilador/gas/issues/new`, with query items exactly `template=bug_report.yml`, `version=<appVersion>`, `os=<os>`.
  - The feature URL is the same, with `template=feature_request.yml`.
  - A version string with a space or `&` is percent-encoded.
- [ ] **Step 2: Run, then implement with `URLComponents`, then run again.** Expected: FAIL, then PASS.
- [ ] **Step 3: Add the issue templates.**
  - Create `.github/ISSUE_TEMPLATE/bug_report.yml` and `feature_request.yml` as GitHub issue forms.
    - Each has `version` and `os` input ids, which the URL query fills in.
    - The bug form asks for the provider (dropdown: Claude, OpenAI, Grok, Other), what happened and what was expected.
    - The bug form shows a markdown note: "Don't paste tokens, auth files or diagnostics that contain secrets."
  - Create `config.yml` with `blank_issues_enabled: true`.
- [ ] **Step 4: Commit** `feat(feedback): issue links and templates`.

### Task 6: App analytics service and hooks

**Files:**
- Create: `App/AnalyticsService.swift`
- Modify:
  - `App/AppDelegate.swift`: start the service after launch
  - `App/StatusItemController.swift:50-62`: count a menu open when the popover is shown
  - `App/UsageViewModel.swift:198-228`: record each snapshot's status, and add `lowFuel.count`

**Interfaces:**
- Consumes: Tasks 1 through 4.
- Produces: `@MainActor final class AnalyticsService`, with:
  - `static let shared`
  - `func start()`
  - `func recordMenuOpen()`
  - `func record(status: FetchStatus, httpStatus: Int?, for: ProviderID)`
  - `func recordLowFuel(_ count: Int)`
  - `func recordFeedback(_ kind: FeedbackKind)`, where `enum FeedbackKind { case bug, feature, star }`
  - `func checkNow() async`

- [ ] **Step 1: Implement `AnalyticsService`.**
  - **Key:** read `Bundle.main.object(forInfoDictionaryKey: "GASAnalyticsKey") as? String`.
  - **Gate inputs:** `ProcessInfo.processInfo.environment["DO_NOT_TRACK"]` plus the UserDefaults keys from Global Constraints. The install ID is made with `UUID().uuidString` on the first send.
  - **Schedule:** `start()` runs `checkNow()` at once, then every 3600 s through a `Timer`.
  - **Details:** read the setting values from the same UserDefaults keys the views use: `showDesktopPanel`, `TimeToEmptySettings.key`, `ResetDisplaySettings.key`, `UsageDisplayMode.key`, `ProviderSettings.key(_)`, the extended/horizontal panel keys, and the keys used in `PreferencesView` for updates, launch at login, Claude renewal and notifications. Also read `Locale.preferredLanguages.first` cut to its language code.
  - **After a send:** on success, set `analyticsLastSend = now` and reset the counters. On failure, change nothing.
  - **When `analyticsDisabled` is true:** clear the counters at each check.
  - **HTTP status:** add an optional `httpStatus` to the view model's snapshot handling only if the refresher already exposes it. Otherwise pass `nil`, so `.error` counts as `network`.
- [ ] **Step 2: Wire the hooks.** Make one call at each site listed under Files.
- [ ] **Step 3: Build** with the AGENTS.md build command. Expected: `BUILD SUCCEEDED`.
- [ ] **Step 4: Check that a Debug run sends nothing.** Launch the ad-hoc signed Debug app and check Console for `analytics` lines. Expected: none, because the build has no key.
- [ ] **Step 5: Commit** `feat(analytics): daily check-in service`.

### Task 7: Privacy popup and Settings → Privacy

**Files:**
- Create: `App/PrivacyNotice.swift`, holding `enum PrivacyNotice { static let revision = 1; static let seenKey = "privacyNoticeSeenRevision" }` and `struct PrivacyNoticeView: View`
- Modify:
  - `App/AppDelegate.swift:29-50`, to set the order in which the popup and What's new appear
  - `App/PreferencesView.swift`, to add a `Section("Privacy")` before "Troubleshooting"
  - `App/DesktopPanelController.swift`, to present the popup window, following how setup is presented
  - `App/SetupModel.swift`, to show the popup when setup finishes
  - `Sources/UsageCore/Update/WhatsNewDecision.swift`, to add `PrivacyNoticeDecision.shouldShow(lastSeen: Int?, latest: Int) -> Bool`

**Interfaces:**
- Consumes: the `AnalyticsService.checkNow()` call made after the popup is saved.

- [ ] **Step 1: Write the failing test.** In `WhatsNewDecisionTests` add `testPrivacyShowsWhenNeverSeen`, `testPrivacyHiddenWhenSeenCurrent` and `testPrivacyShowsAfterRevisionBump`.
- [ ] **Step 2: Run, implement, then run again.** Expected: FAIL, then PASS.
- [ ] **Step 3: Build the popup.**
  - Use a small window with two `Toggle`s (checkbox style) bound to local state. Defaults: check-in on, details off.
  - The details toggle is `.disabled` while the check-in toggle is off.
  - Use the exact copy from Global Constraints. "What gas sends" links to `https://github.com/gilador/gas/blob/main/docs/telemetry.md`.
  - **Done** writes `analyticsDisabled = !checkIn`, `analyticsDetailsEnabled = details` and `privacyNoticeSeenRevision = PrivacyNotice.revision`, then calls `checkNow()`.
  - Closing the window writes the defaults and the seen revision.
- [ ] **Step 4: Set the order.**
  - **Fresh install:** the popup shows when setup finishes.
  - **Update:** the popup shows at launch if `PrivacyNoticeDecision.shouldShow` is true. The What's new dot is only marked after the popup closes.
  - **`GAS_DEBUG_PRIVACY=1`:** forces the popup for demos, matching `GAS_DEBUG_WHATSNEW`.
- [ ] **Step 5: Add Settings → Privacy.**
  - Toggle "Send an anonymous daily check-in", bound inverted to `analyticsDisabled`.
  - Toggle "Share anonymous usage details", bound to `analyticsDetailsEnabled` and `.disabled` while the check-in is off.
  - The "What gas sends" link.
- [ ] **Step 6: Build, then run Debug with `GAS_DEBUG_PRIVACY=1`, and screenshot the popup and Settings.**
  - Expected: the copy matches, and the details toggle greys out when the check-in is unticked.
  - Check the stored values with `defaults read com.gilad.agentusage analyticsDisabled`.
- [ ] **Step 7: Commit** `feat(privacy): privacy popup and Settings section`.

### Task 8: Feedback buttons and What's new

**Files:**
- Modify:
  - `App/PreferencesView.swift:125-141`, the About section
  - `App/WhatsNew.swift`
  - `App/WhatsNewView.swift`

- [ ] **Step 1: Add buttons to About, below the GitHub link.**
  - Three `.link` buttons: "Report a problem", "Suggest a feature", "★ Star on GitHub".
  - Each opens `FeedbackLinks.bug`, `FeedbackLinks.feature` or `FeedbackLinks.repo` with `NSWorkspace.shared.open`, then calls `AnalyticsService.shared.recordFeedback`.
  - The OS string comes from `AnalyticsPayload.osString`.
- [ ] **Step 2: Update What's new.**
  - Set `WhatsNew.revision = 2`.
  - Replace `items` with:
    - `bubble.left.and.exclamationmark.bubble.right` / "Feedback from Settings" / "Report a problem or suggest a feature, straight to GitHub."
    - `chart.bar` / "Anonymous check-in" / "Choose what gas shares in Settings → Privacy."
  - Add a "★ Star on GitHub" button to `WhatsNewView` that opens `FeedbackLinks.repo` and records `.star`.
- [ ] **Step 3: Build and screenshot** Settings → About and What's new (`GAS_DEBUG_WHATSNEW=1`). Expected: the buttons open the right GitHub pages.
- [ ] **Step 4: Commit** `feat(feedback): report, suggest and star buttons`.

### Task 9: Release key, docs

**Files:**
- Modify:
  - `scripts/build-release.sh`, after the `ditto` into `$STAGE`
  - `.gitignore`, to add `scripts/posthog-key.local`
  - `README.md`, to add a short "Privacy" section
- Create: `docs/telemetry.md`

- [ ] **Step 1: Inject the key.**
  - Set `KEY="${GAS_POSTHOG_KEY:-$(cat scripts/posthog-key.local 2>/dev/null || true)}"`.
  - If the key is empty, print `PostHog key missing: set GAS_POSTHOG_KEY or scripts/posthog-key.local` and `exit 1`.
  - Otherwise write it to the staged app's `Info.plist` with `/usr/libexec/PlistBuddy -c "Add :GASAnalyticsKey string $KEY"`, before `codesign`.
  - Never echo the key.
- [ ] **Step 2: Verify the script.**
  - `GAS_POSTHOG_KEY= SIGN_IDENTITY=- scripts/build-release.sh` should exit 1 with the message.
  - `GAS_POSTHOG_KEY=phc_test SIGN_IDENTITY=- scripts/build-release.sh`, then `/usr/libexec/PlistBuddy -c "Print :GASAnalyticsKey" dist/stage/gas.app/Contents/Info.plist`, should print `phc_test`.
  - `codesign --verify dist/stage/gas.app` should pass.
- [ ] **Step 3: Write `docs/telemetry.md`.** Cover:
  - both events with every property and an example payload
  - what is never sent, copied from the spec's anti-goals
  - the three off switches
  - the PostHog settings: EU, IP discarded for the whole project, no person profiles, and gas events tagged `app: "gas"` in a project shared with another app
  - that source builds send nothing
- [ ] **Step 4: Add the README Privacy section.** Two or three sentences that link to `docs/telemetry.md` and to Settings → Privacy.
- [ ] **Step 5: Run** `swift test` and the app build. Expected: all pass, `BUILD SUCCEEDED`.
- [ ] **Step 6: Commit** `build(release): inject PostHog key; docs(telemetry): what gas sends`.
