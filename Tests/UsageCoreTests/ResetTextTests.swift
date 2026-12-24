import XCTest
@testable import UsageCore

final class ResetTextTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let december26 = Date(timeIntervalSince1970: 1_798_286_400)

    private func row(_ available: Int, _ expiry: Date? = nil, isNew: Bool = false) -> String? {
        ResetText.row(available: available, firstExpiry: expiry, isNew: isNew, calendar: calendar)
    }

    func testRow() {
        XCTAssertNil(row(0, december26, isNew: true))
        XCTAssertEqual(row(1, december26), "1 reset available · use by Dec 26")
        XCTAssertEqual(row(2, december26), "1+ resets available · first expires Dec 26")
        XCTAssertEqual(row(1), "1 reset available")
        XCTAssertEqual(row(5), "1+ resets available")
        XCTAssertEqual(row(1, december26, isNew: true), "New: 1 reset available · use by Dec 26")
        XCTAssertEqual(row(3, isNew: true), "New: 1+ resets available")
    }

    func testBadgeHelp() {
        XCTAssertNil(ResetText.badgeHelp(available: -1))
        XCTAssertNil(ResetText.badgeHelp(available: 0))
        XCTAssertEqual(ResetText.badgeHelp(available: 1), "1 reset is available")
        XCTAssertEqual(ResetText.badgeHelp(available: 2), "More than 1 reset is available")
        XCTAssertEqual(ResetText.badgeHelp(available: 7), "More than 1 reset is available")
        XCTAssertNil(ResetText.badgeHelp(available: 0, clickable: true))
        XCTAssertEqual(ResetText.badgeHelp(available: 1, clickable: true), "1 reset is available. Click to use it.")
        XCTAssertEqual(ResetText.badgeHelp(available: 2, clickable: true), "More than 1 reset is available. Click to use it.")
    }

    func testConfirmation() {
        XCTAssertEqual(ResetText.confirmationTitle(.openai), "Use a Codex reset?")
        XCTAssertEqual(ResetText.confirmationDetail(.openai), "It refills your Codex limits now. This can't be undone.")
        XCTAssertEqual(ResetText.confirmationTitle(.gemini), "Use a Gemini reset?")
        XCTAssertEqual(ResetText.use, "Use reset")
        XCTAssertEqual(ResetText.checking, "Checking your limits…")
        XCTAssertEqual(ResetText.openPage(.openai), "Open Codex")
    }

    func testResultOfEachOutcome() {
        let reset = ResetResult(text: "Your Codex limits were reset.", pageURL: nil)
        XCTAssertEqual(ResetText.result(.reset, for: .openai), reset)
        XCTAssertEqual(ResetText.result(.alreadyRedeemed, for: .openai), reset)
        let waiting = ResetResult(text: "Your Codex limits were reset. The numbers update in about a minute.", pageURL: nil)
        XCTAssertEqual(ResetText.result(.reset, for: .openai, awaitingData: true), waiting)
        XCTAssertEqual(ResetText.result(.alreadyRedeemed, for: .openai, awaitingData: true), waiting)
        for outcome in [ResetOutcome.nothingToReset, .noCredit, .unconfirmed, .failed] {
            XCTAssertEqual(ResetText.result(outcome, for: .openai, awaitingData: true),
                           ResetText.result(outcome, for: .openai), "\(outcome)")
        }
        XCTAssertEqual(ResetText.result(.nothingToReset, for: .openai),
                       ResetResult(text: "Your Codex limits don't need a reset right now. Your reset is kept.", pageURL: nil))
        XCTAssertEqual(ResetText.result(.noCredit, for: .openai),
                       ResetResult(text: "No reset is available any more.", pageURL: nil))
        XCTAssertEqual(ResetText.result(.unconfirmed, for: .openai),
                       ResetResult(text: "Couldn't confirm the reset. Checking your limits.", pageURL: nil))
        XCTAssertEqual(ResetText.result(.failed, for: .openai),
                       ResetResult(text: "Couldn't use the reset from gas.",
                                   pageURL: URL(string: "https://chatgpt.com/codex/settings/usage")))
    }

    func testNotice() {
        XCTAssertEqual(ResetText.notice(ResetArrival(provider: .openai, kind: nil, expiresAt: december26), calendar: calendar),
                       ResetNotice(provider: .openai, title: "You just got a reset on Codex",
                                   body: "Use it from the gas menu when you run low. Use by Dec 26."))
        XCTAssertEqual(ResetText.notice(ResetArrival(provider: .claude, kind: "Fable", expiresAt: nil), calendar: calendar),
                       ResetNotice(provider: .claude, title: "You just got a Fable reset on Claude",
                                   body: "Use it from the gas menu when you run low."))
    }
}
