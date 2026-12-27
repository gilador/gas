import XCTest
@testable import UsageCore

final class DemoProviderTests: XCTestCase {
    func testDemoProvidersReturnTheCannedNumbersWithoutTheNetwork() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let demo = DemoProvider.all(clock: { now })
        XCTAssertEqual(demo.map(\.id), [.claude, .openai, .xai, .gemini])
        var outcomes: [FetchOutcome] = []
        for provider in demo { outcomes.append(try await provider.fetch()) }
        XCTAssertEqual(outcomes.map(\.requestSent), [false, false, false, false])
        XCTAssertEqual(outcomes.map { $0.snapshot.limits.map(\.percentUsed) }, [[72, 41], [91, 88], [23], [18, 52]])
        XCTAssertEqual(outcomes[0].snapshot.limits.map(\.severity), [.warning, .normal])
        XCTAssertEqual(outcomes[1].snapshot.limits.map(\.severity), [.critical, .critical])
    }

    func testOnlyTheAskedProvidersAreReturned() {
        XCTAssertEqual(DemoProvider.all(providers: [.gemini, .claude]).map(\.id), [.claude, .gemini])
        XCTAssertTrue(DemoProvider.all(providers: []).isEmpty)
    }
}
