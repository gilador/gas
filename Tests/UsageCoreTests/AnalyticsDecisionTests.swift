import XCTest
@testable import UsageCore

final class AnalyticsDecisionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func gate(
        hasKey: Bool = true,
        disabled: Bool = false,
        doNotTrack: String? = nil,
        noticeSeenRevision: Int? = 1,
        noticeRevision: Int = 1,
        detailsEnabled: Bool = false,
        lastSend: Date? = nil
    ) -> AnalyticsGate {
        AnalyticsGate(
            hasKey: hasKey,
            disabled: disabled,
            doNotTrack: doNotTrack,
            noticeSeenRevision: noticeSeenRevision,
            noticeRevision: noticeRevision,
            detailsEnabled: detailsEnabled,
            lastSend: lastSend
        )
    }

    func testSkipsWithoutKey() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(hasKey: false), now: now), .skip)
    }

    func testSkipsWhenDisabledEvenIfDetailsOn() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(disabled: true, detailsEnabled: true), now: now), .skip)
    }

    func testSkipsForDoNotTrack1() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(doNotTrack: "1"), now: now), .skip)
        XCTAssertEqual(AnalyticsDecision.plan(gate(doNotTrack: "true"), now: now), .skip)
        for value in ["0", "", nil] as [String?] {
            XCTAssertEqual(AnalyticsDecision.plan(gate(doNotTrack: value), now: now), .activeOnly)
        }
    }

    func testSkipsBeforeNoticeSeen() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(noticeSeenRevision: nil), now: now), .skip)
        XCTAssertEqual(AnalyticsDecision.plan(gate(noticeSeenRevision: 0), now: now), .skip)
    }

    func testDueWhenNeverSent() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(lastSend: nil), now: now), .activeOnly)
    }

    func testNotDueAt23h59m() {
        let last = now.addingTimeInterval(-(86_400 - 60))
        XCTAssertEqual(AnalyticsDecision.plan(gate(lastSend: last), now: now), .skip)
    }

    func testDueAt24h() {
        let last = now.addingTimeInterval(-86_400)
        XCTAssertEqual(AnalyticsDecision.plan(gate(lastSend: last), now: now), .activeOnly)
    }

    func testDueWhenLastSendInFuture() {
        let last = now.addingTimeInterval(3_600)
        XCTAssertEqual(AnalyticsDecision.plan(gate(lastSend: last), now: now), .activeOnly)
    }

    func testDetailsOnlyWhenEnabled() {
        XCTAssertEqual(AnalyticsDecision.plan(gate(detailsEnabled: true), now: now), .activeAndDetails)
        XCTAssertEqual(AnalyticsDecision.plan(gate(detailsEnabled: false), now: now), .activeOnly)
    }

    func testCollectsDetailsOnlyWhenCheckInAndDetailsAreOnWithoutDoNotTrack() {
        XCTAssertTrue(AnalyticsDecision.collectsDetails(disabled: false, detailsEnabled: true, doNotTrack: nil))
        XCTAssertTrue(AnalyticsDecision.collectsDetails(disabled: false, detailsEnabled: true, doNotTrack: "0"))
        XCTAssertFalse(AnalyticsDecision.collectsDetails(disabled: false, detailsEnabled: false, doNotTrack: nil))
        XCTAssertFalse(AnalyticsDecision.collectsDetails(disabled: true, detailsEnabled: true, doNotTrack: nil))
        XCTAssertFalse(AnalyticsDecision.collectsDetails(disabled: false, detailsEnabled: true, doNotTrack: "1"))
    }
}
