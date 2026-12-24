import XCTest
@testable import UsageCore

final class ReleaseNotesTests: XCTestCase {
    private typealias Notes = ReleaseNotes<String>

    private func notes(latest: [String] = ["new"], _ history: [(String, [String])]) -> Notes {
        Notes(latest: latest, history: history.map { Notes.Release(version: $0.0, items: $0.1) })
    }

    func testAGoodListHasNoProblems() {
        XCTAssertEqual(notes([("1.0.10", ["a"]), ("1.0.9", ["b"]), ("0.9.0", ["c"])]).problems, [])
        XCTAssertEqual(notes([]).problems, [])
    }

    func testAnEmptyLatestIsAProblem() {
        XCTAssertEqual(notes(latest: [], [("1.0.0", ["a"])]).problems, ["latest has no items"])
    }

    func testAReleaseWithoutItemsIsAProblem() {
        XCTAssertEqual(notes([("1.0.1", []), ("1.0.0", ["a"])]).problems, ["release 1.0.1 has no items"])
    }

    func testAVersionThatIsNotThreeNumbersIsAProblem() {
        for version in ["1.0", "1.0.0.1", "v1.0.0", "1.0.x", "1..0", " 1.0.0", ""] {
            XCTAssertEqual(notes([(version, ["a"])]).problems, ["version '\(version)' is not N.N.N"], version)
        }
    }

    func testVersionsMustBeStrictlyNewestFirst() {
        XCTAssertEqual(notes([("1.0.9", ["a"]), ("1.0.10", ["b"])]).problems, ["version 1.0.10 is not older than 1.0.9"])
        XCTAssertEqual(notes([("1.0.9", ["a"]), ("1.0.9", ["b"])]).problems, ["version 1.0.9 is not older than 1.0.9"])
    }
}
