import XCTest
@testable import UsageCore

final class AnalyticsEventTests: XCTestCase {
    private let os = OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 1)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func details() -> AnalyticsDetails {
        AnalyticsDetails(
            providersEnabled: [.claude, .openai],
            providersSignedOut: [.xai],
            errorCategories: [.openai: ["rate_limited": 2]],
            menuOpens: 5,
            lowFuelWarnings: 1,
            resetNotifications: 6,
            resetsUsed: 7,
            feedbackBugClicks: 2,
            feedbackFeatureClicks: 3,
            starClicks: 4,
            floatingPanel: true,
            forecast: false,
            resetCountdown: true,
            doubleBars: false,
            horizontalPanel: true,
            launchAtLogin: false,
            autoUpdate: true,
            renewClaudeToken: false,
            notifications: true,
            displayMode: "used",
            language: "en"
        )
    }

    private func decode(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func batch(_ body: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(body["batch"] as? [[String: Any]])
    }

    func testActiveOnlyHasExactKeys() throws {
        let data = try AnalyticsPayload.batch(apiKey: "k", installID: "id", appVersion: "1.0.37", osVersion: os, details: nil, now: now)
        let body = try decode(data)
        XCTAssertEqual(body["api_key"] as? String, "k")
        let items = try batch(body)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0]["event"] as? String, "gas_active")
        XCTAssertEqual(items[0]["distinct_id"] as? String, "id")
        XCTAssertNotNil(items[0]["timestamp"] as? String)
        let props = try XCTUnwrap(items[0]["properties"] as? [String: Any])
        XCTAssertEqual(Set(props.keys), ["app", "app_version", "os_version", "$process_person_profile", "$geoip_disable"])
        XCTAssertEqual(props["os_version"] as? String, "15.2")
        XCTAssertEqual(props["app"] as? String, "gas")
        XCTAssertEqual(props["$process_person_profile"] as? Bool, false)
        XCTAssertEqual(props["$geoip_disable"] as? Bool, true)
    }

    func testDetailsAddsSecondEventWithExactKeys() throws {
        let data = try AnalyticsPayload.batch(apiKey: "k", installID: "id", appVersion: "1.0.37", osVersion: os, details: details(), now: now)
        let items = try batch(try decode(data))
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1]["event"] as? String, "gas_details")
        let props = try XCTUnwrap(items[1]["properties"] as? [String: Any])
        let expected: Set<String> = [
            "providers_enabled", "providers_signed_out", "provider_error_categories", "menu_opens",
            "floating_panel", "forecast", "reset_countdown", "double_bars", "horizontal_panel",
            "launch_at_login", "auto_update", "renew_claude_token", "display_mode", "notifications",
            "low_fuel_warnings", "reset_notifications", "resets_used", "language", "feedback_bug_clicks", "feedback_feature_clicks", "star_clicks",
            "app", "$process_person_profile", "$geoip_disable"
        ]
        XCTAssertEqual(Set(props.keys), expected)
        XCTAssertEqual(props["providers_enabled"] as? [String], ["claude", "openai"])
        XCTAssertEqual(props["providers_signed_out"] as? [String], ["xai"])
        XCTAssertEqual(props["provider_error_categories"] as? [String: [String: Int]], ["openai": ["rate_limited": 2]])
        XCTAssertEqual(props["menu_opens"] as? Int, 5)
        XCTAssertEqual(props["reset_notifications"] as? Int, 6)
        XCTAssertEqual(props["resets_used"] as? Int, 7)
        XCTAssertEqual(props["display_mode"] as? String, "used")
    }

    func testNoDetailsWhenNil() throws {
        let data = try AnalyticsPayload.batch(apiKey: "k", installID: "id", appVersion: "1", osVersion: os, details: nil, now: now)
        XCTAssertEqual(try batch(try decode(data)).count, 1)
    }

    func testBodyHasNoMachineOrUserValues() throws {
        let data = try AnalyticsPayload.batch(apiKey: "k", installID: "id", appVersion: "1.0.37", osVersion: os, details: details(), now: now)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        for value in [ProcessInfo.processInfo.hostName, NSUserName(), NSFullUserName(), NSHomeDirectory()] where !value.isEmpty {
            XCTAssertFalse(text.contains(value), "body leaks \(value)")
        }
    }

    func testOSString() {
        XCTAssertEqual(AnalyticsPayload.osString(os), "15.2")
    }
}
