import XCTest
@testable import UsageCore

final class SectionHighlightTests: XCTestCase {
    private let sections = ["general", "display", "providers", "privacy", "about"]
    private let tops: [String: Double] = ["general": 0, "display": 200, "providers": 500, "privacy": 900, "about": 1000]

    private func page(_ offset: Double, tops: [String: Double]? = nil, viewport: Double = 400,
                      content: Double = 1200) -> ScrollPage<String> {
        ScrollPage(tops: tops ?? self.tops, offset: offset, viewport: viewport, content: content)
    }

    func testStartsAtTheFirstSection() {
        XCTAssertEqual(SectionHighlight(sections).current(on: page(0)), "general")
    }

    func testFollowsTheSectionAtTheTop() {
        let highlight = SectionHighlight(sections)
        XCTAssertEqual(highlight.current(on: page(150)), "general")
        XCTAssertEqual(highlight.current(on: page(200)), "display")
        XCTAssertEqual(highlight.current(on: page(499 - SectionHighlight<String>.topMargin)), "display")
        XCTAssertEqual(highlight.current(on: page(500 - SectionHighlight<String>.topMargin)), "providers")
    }

    func testPulledPastTheTopIsStillTheFirstSection() {
        XCTAssertEqual(SectionHighlight(sections).current(on: page(-60)), "general")
    }

    func testEndOfThePageIsTheLastSection() {
        let highlight = SectionHighlight(sections)
        XCTAssertEqual(highlight.current(on: page(790)), "providers")
        XCTAssertEqual(highlight.current(on: page(799.5)), "about")
        XCTAssertEqual(highlight.current(on: page(800)), "about")
        XCTAssertEqual(highlight.current(on: page(840)), "about")
    }

    func testAClickedSectionThatCannotReachTheTopStaysHighlighted() {
        var highlight = SectionHighlight(sections)
        highlight.click("privacy")
        XCTAssertEqual(highlight.current(on: page(300)), "privacy")
        XCTAssertEqual(highlight.current(on: page(800)), "privacy")
    }

    func testScrollingByHandAfterAClickFollowsThePageAgain() {
        var highlight = SectionHighlight(sections)
        highlight.click("privacy")
        highlight.scrolledByHand()
        XCTAssertEqual(highlight.current(on: page(800)), "about")
        XCTAssertEqual(highlight.current(on: page(600)), "providers")
    }

    func testTheLastClickWins() {
        var highlight = SectionHighlight(sections)
        highlight.click("privacy")
        highlight.click("display")
        XCTAssertEqual(highlight.current(on: page(800)), "display")
    }

    func testClickingAnUnknownSectionChangesNothing() {
        var highlight = SectionHighlight(sections)
        highlight.click("display")
        highlight.click("updates")
        XCTAssertEqual(highlight.current(on: page(0)), "display")
    }

    func testAPageShorterThanTheWindowIsAtItsTop() {
        var highlight = SectionHighlight(sections)
        XCTAssertEqual(highlight.current(on: page(0, viewport: 1300)), "general")
        XCTAssertEqual(highlight.current(on: page(0, viewport: 1200)), "general")
        highlight.click("about")
        XCTAssertEqual(highlight.current(on: page(0, viewport: 1300)), "about")
    }

    func testSectionsWithoutAPositionAreSkipped() {
        let highlight = SectionHighlight(sections)
        XCTAssertEqual(highlight.current(on: page(550, tops: ["general": 0, "display": 200])), "display")
        XCTAssertEqual(highlight.current(on: page(0, tops: ["providers": 500])), "general")
        XCTAssertEqual(highlight.current(on: page(0, tops: [:], content: 0)), "general")
        XCTAssertEqual(highlight.current(on: page(800, tops: [:])), "about")
    }

    func testNoSectionsHaveNoHighlight() {
        XCTAssertNil(SectionHighlight<String>([]).current(on: page(0)))
    }
}
