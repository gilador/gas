import XCTest
@testable import UsageCore

final class FeedbackLinksTests: XCTestCase {
    private func items(_ url: URL) -> [(String, String?)] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value) }
    }

    func testBugURL() {
        let url = FeedbackLinks.bug(appVersion: "1.0.33", os: "macOS 26.1")
        XCTAssertEqual(url.absoluteString.prefix(41), "https://github.com/gilador/gas/issues/new")
        let q = items(url)
        XCTAssertEqual(q.map(\.0), ["template", "version", "os"])
        XCTAssertEqual(q.map(\.1), ["bug_report.yml", "1.0.33", "macOS 26.1"])
    }

    func testFeatureURL() {
        let q = items(FeedbackLinks.feature(appVersion: "1.0.33", os: "macOS 26.1"))
        XCTAssertEqual(q.first?.1, "feature_request.yml")
    }

    func testEncodesSpaceAndAmpersand() {
        let url = FeedbackLinks.bug(appVersion: "1 0&x", os: "a b")
        XCTAssertTrue(url.absoluteString.contains("version=1%200%26x"))
        XCTAssertEqual(items(url)[1].1, "1 0&x")
    }

    func testRepo() {
        XCTAssertEqual(FeedbackLinks.repo.absoluteString, "https://github.com/gilador/gas")
    }

    func testHomepage() {
        XCTAssertEqual(FeedbackLinks.homepage.absoluteString, "https://gas.gor84.com/")
    }
}
