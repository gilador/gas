import XCTest
import Foundation
@testable import UsageCore

final class LowFuelEvaluatorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func limit(_ pct: Double, id: String = "session", resetsAt: Date?) -> UsageLimit {
        UsageLimit(id: id, label: id, percentUsed: pct, resetsAt: resetsAt, severity: .normal)
    }
    private func snap(_ limits: [UsageLimit], _ minutes: Double) -> UsageSnapshot {
        UsageSnapshot(provider: .claude, fetchedAt: at(minutes), limits: limits, status: .ok)
    }

    private func run(_ readings: [(Double, Double)], id: String = "session", reset: Date?,
                     history: inout UsageHistory, state: inout NotificationState) -> [LowFuelWarning] {
        var warnings: [LowFuelWarning] = []
        for (minutes, pct) in readings {
            let snapshot = snap([limit(pct, id: id, resetsAt: reset)], minutes)
            history.record(snapshot, now: at(minutes))
            warnings += LowFuelEvaluator.evaluate(snapshot, history: history, state: &state, now: at(minutes))
        }
        return warnings
    }

    func testFiresOncePerWindow() {
        var history = UsageHistory()
        var state = NotificationState()
        let reset = at(120)
        let warnings = run([(0, 80), (10, 90), (12, 92)], reset: reset, history: &history, state: &state)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warnings.first?.provider, .claude)
        XCTAssertEqual(warnings.first?.limit.id, "session")
        XCTAssertEqual(warnings.first?.emptyAt, at(20))
    }

    func testFiresAgainAfterTheResetChanges() {
        var history = UsageHistory()
        var state = NotificationState()
        _ = run([(0, 80), (10, 90)], reset: at(120), history: &history, state: &state)
        let again = run([(20, 80), (30, 90)], reset: at(420), history: &history, state: &state)
        XCTAssertEqual(again.count, 1)
    }

    func testNeverForPerModelLimits() {
        var history = UsageHistory()
        var state = NotificationState()
        let warnings = run([(0, 80), (10, 90)], id: "weekly_scoped#x", reset: at(120),
                           history: &history, state: &state)
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertTrue(state.fired.isEmpty)
    }

    func testStateKeyDoesNotCollideWithThresholdKeys() {
        var history = UsageHistory()
        var state = NotificationState()
        let reset = at(120)
        let snapshot = snap([limit(90, resetsAt: reset)], 10)
        XCTAssertEqual(ThresholdEvaluator.evaluate(snapshot, state: &state, warning: 80, critical: 95).count, 1)
        XCTAssertEqual(run([(0, 80), (10, 90)], reset: reset, history: &history, state: &state).count, 1)
        XCTAssertEqual(Set(state.fired.keys), ["claude#session#warning", "claude#session#lowfuel"])
        XCTAssertNil(state.firedThresholds["claude#session#lowfuel"])
        XCTAssertTrue(ThresholdEvaluator.evaluate(snapshot, state: &state, warning: 80, critical: 95).isEmpty)
    }
}
