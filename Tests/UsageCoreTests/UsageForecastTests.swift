import XCTest
import Foundation
@testable import UsageCore

final class UsageForecastTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func limit(_ pct: Double, id: String = "session", resetsAt: Date? = nil) -> UsageLimit {
        UsageLimit(id: id, label: id, percentUsed: pct, resetsAt: resetsAt, severity: .normal)
    }
    private func sample(_ pct: Double, _ minutes: Double, id: String = "session",
                        provider: ProviderID = .claude) -> UsageSample {
        UsageSample(provider: provider, limitID: id, percentUsed: pct, resetsAt: nil, at: at(minutes))
    }
    private func steady() -> [UsageSample] { [sample(40, 0), sample(42, 5), sample(44, 10)] }

    func testSteadyRiseGivesRunOutTime() {
        let result = UsageForecast.emptyAt(limit: limit(44, resetsAt: at(300)), samples: steady(), now: at(10))
        XCTAssertEqual(result, at(150))
    }

    func testNoForecastWhenSpanIsTooShort() {
        let samples = [sample(40, 0), sample(45, 3)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(45), samples: samples, now: at(3)))
    }

    func testNoForecastWhenRiseIsTooSmall() {
        let samples = [sample(40, 0), sample(40.5, 10)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(40.5), samples: samples, now: at(10)))
    }

    func testNoForecastWhenFlatForTheWholeWindow() {
        let samples = [sample(40, 0), sample(44, 5), sample(44, 10), sample(44, 15), sample(44, 20)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(44), samples: samples, now: at(20)))
    }

    func testNoForecastWhenAlreadyFull() {
        let samples = [sample(90, 0), sample(100, 10)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(100), samples: samples, now: at(10)))
    }

    func testNoForecastWhenTheLimitResetsFirst() {
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(44, resetsAt: at(60)), samples: steady(), now: at(10)))
    }

    func testNoForecastBeyondTheHorizon() {
        let samples = [sample(10, 0), sample(11, 15)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(11), samples: samples, now: at(15)))
    }

    func testNoForecastOnceTheMomentHasPassed() {
        let samples = [sample(80, 0), sample(90, 10)]
        XCTAssertNotNil(UsageForecast.emptyAt(limit: limit(90), samples: samples, now: at(10)))
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(90), samples: samples, now: at(20.5)))
    }

    func testSamplesOlderThanWindowAreIgnored() {
        let samples = [sample(40, 0), sample(45, 5)]
        XCTAssertNil(UsageForecast.emptyAt(limit: limit(45), samples: samples, now: at(180)))
    }

    func testOutOfOrderAndDuplicateTimesAreSafe() {
        let lim = limit(44, resetsAt: at(300))
        let expected = UsageForecast.emptyAt(limit: lim, samples: steady(), now: at(10))
        XCTAssertNotNil(expected)
        XCTAssertEqual(UsageForecast.emptyAt(limit: lim, samples: steady().reversed(), now: at(10)), expected)
        XCTAssertEqual(UsageForecast.emptyAt(limit: lim, samples: [steady()[2], steady()[0], steady()[1]], now: at(10)),
                       expected)
        XCTAssertNil(UsageForecast.emptyAt(limit: lim, samples: [sample(40, 10), sample(44, 10)], now: at(10)))
        XCTAssertEqual(UsageForecast.emptyAt(limit: lim, samples: steady() + [sample(99, 12)], now: at(10)), expected)
    }

    func testLowFuel() {
        XCTAssertTrue(UsageForecast.isLowFuel(at(29), now: t0))
        XCTAssertFalse(UsageForecast.isLowFuel(at(31), now: t0))
        XCTAssertFalse(UsageForecast.isLowFuel(at(-1), now: t0))
    }

    func testTextFormats() {
        XCTAssertEqual(UsageForecast.text(until: at(130), now: t0), "2h 10m")
        XCTAssertEqual(UsageForecast.text(until: at(120), now: t0), "2h 0m")
        XCTAssertEqual(UsageForecast.text(until: at(25), now: t0), "25m")
        XCTAssertEqual(UsageForecast.text(until: t0.addingTimeInterval(40), now: t0), "<1m")
    }

    private func history(_ samples: [UsageSample]) -> UsageHistory {
        var history = UsageHistory()
        for sample in samples {
            let snapshot = UsageSnapshot(provider: sample.provider, fetchedAt: sample.at,
                                         limits: [limit(sample.percentUsed, id: sample.limitID)], status: .ok)
            history.record(snapshot, now: sample.at)
        }
        return history
    }
    private func snap(_ limits: [UsageLimit], status: FetchStatus = .ok) -> UsageSnapshot {
        UsageSnapshot(provider: .claude, fetchedAt: at(10), limits: limits, status: status)
    }

    func testUrgentWhenAProviderWideLimitIsLowFuel() {
        let h = history([sample(80, 0, id: "weekly_all"), sample(90, 10, id: "weekly_all")])
        let snapshot = snap([limit(90, id: "weekly_all")])
        XCTAssertNotNil(UsageForecast.lowFuelTime(for: snapshot, history: h, now: at(10)))
        XCTAssertTrue(UsageForecast.isUrgent(snapshot, history: h, now: at(10)))
    }

    func testUrgentIgnoresPerModelLimits() {
        let id = "weekly_scoped#x"
        let h = history([sample(80, 0, id: id), sample(90, 10, id: id)])
        let snapshot = snap([limit(90, id: id)])
        XCTAssertNotNil(UsageForecast.forecasts(for: snapshot, history: h, now: at(10))[id])
        XCTAssertNil(UsageForecast.lowFuelTime(for: snapshot, history: h, now: at(10)))
        XCTAssertFalse(UsageForecast.isUrgent(snapshot, history: h, now: at(10)))
    }

    func testUrgentWhenSessionIsLowAndRising() {
        let h = history([sample(86, 0), sample(88, 10)])
        XCTAssertTrue(UsageForecast.isUrgent(snap([limit(88)]), history: h, now: at(10)))
    }

    func testWeeklyCloseToFullWithoutLowFuelIsNotUrgent() {
        let h = history([sample(88, 0, id: "weekly_all"), sample(90, 10, id: "weekly_all")])
        let snapshot = snap([limit(90, id: "weekly_all")])
        XCTAssertNil(UsageForecast.lowFuelTime(for: snapshot, history: h, now: at(10)))
        XCTAssertFalse(UsageForecast.isUrgent(snapshot, history: h, now: at(10)))
    }

    func testStaleSnapshotIsNotUrgentAndHasNoForecast() {
        let h = history([sample(80, 0, id: "weekly_all"), sample(90, 10, id: "weekly_all")])
        let snapshot = snap([limit(90, id: "weekly_all")], status: .stale(reason: "offline"))
        XCTAssertTrue(UsageForecast.forecasts(for: snapshot, history: h, now: at(10)).isEmpty)
        XCTAssertFalse(UsageForecast.isUrgent(snapshot, history: h, now: at(10)))
    }

    func testPausedProviderIsNotUrgent() {
        var h = history([sample(80, 0, id: "weekly_all"), sample(90, 10, id: "weekly_all")])
        h.record(UsageSnapshot(provider: .claude, fetchedAt: at(5), limits: [],
                               status: .rateLimited(until: at(20), wait: 900)), now: at(10))
        XCTAssertFalse(UsageForecast.isUrgent(snap([limit(90, id: "weekly_all")]), history: h, now: at(10)))
    }
}
