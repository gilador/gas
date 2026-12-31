import XCTest
@testable import UsageCore

final class SeasonalThemeTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
                      in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    func testNoThemeOnDecember16() {
        let cal = calendar("Europe/Berlin")
        XCTAssertNil(SeasonalTheme.current(on: date(2026, 12, 16, 23, 59, 59, in: cal), calendar: cal))
    }

    func testChristmasStartsAtMidnightOnDecember17() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.current(on: date(2026, 12, 17, in: cal), calendar: cal), .christmas)
    }

    func testChristmasOnChristmasDay() {
        let cal = calendar("America/New_York")
        XCTAssertEqual(SeasonalTheme.current(on: date(2026, 12, 25, 12, in: cal), calendar: cal), .christmas)
    }

    func testChristmasLastMomentOnDecember30() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.current(on: date(2026, 12, 30, 23, 59, 59, in: cal), calendar: cal), .christmas)
    }

    func testNewYearStartsAtMidnightOnDecember31() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.current(on: date(2026, 12, 31, in: cal), calendar: cal), .newYear)
    }

    func testNewYearStaysOnThroughMidnightOnJanuary1() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.current(on: date(2026, 12, 31, 23, 59, 59, in: cal), calendar: cal), .newYear)
        XCTAssertEqual(SeasonalTheme.current(on: date(2027, 1, 1, in: cal), calendar: cal), .newYear)
    }

    func testNewYearLastMomentOnJanuary1() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.current(on: date(2027, 1, 1, 23, 59, 59, in: cal), calendar: cal), .newYear)
    }

    func testNoThemeOnJanuary2() {
        let cal = calendar("Europe/Berlin")
        XCTAssertNil(SeasonalTheme.current(on: date(2027, 1, 2, in: cal), calendar: cal))
    }

    func testNoThemeOutOfSeason() {
        let cal = calendar("UTC")
        XCTAssertNil(SeasonalTheme.current(on: date(2027, 2, 15, 9, in: cal), calendar: cal))
        XCTAssertNil(SeasonalTheme.current(on: date(2027, 7, 1, in: cal), calendar: cal))
        XCTAssertNil(SeasonalTheme.current(on: date(2027, 11, 30, in: cal), calendar: cal))
    }

    func testRepeatsEveryYear() {
        let cal = calendar("UTC")
        XCTAssertEqual(SeasonalTheme.current(on: date(2030, 12, 20, in: cal), calendar: cal), .christmas)
        XCTAssertEqual(SeasonalTheme.current(on: date(2031, 1, 1, 8, in: cal), calendar: cal), .newYear)
    }

    func testFollowsTheLocalDateNotUTC() {
        let tokyo = calendar("Asia/Tokyo")
        let losAngeles = calendar("America/Los_Angeles")
        let instant = date(2026, 12, 30, 16, in: calendar("UTC"))
        XCTAssertEqual(SeasonalTheme.current(on: instant, calendar: tokyo), .newYear)
        XCTAssertEqual(SeasonalTheme.current(on: instant, calendar: losAngeles), .christmas)
        let early = date(2026, 12, 16, 20, in: calendar("UTC"))
        XCTAssertEqual(SeasonalTheme.current(on: early, calendar: tokyo), .christmas)
        XCTAssertNil(SeasonalTheme.current(on: early, calendar: losAngeles))
    }

    func testNextChangeIsTheNextLocalMidnight() {
        let cal = calendar("Europe/Berlin")
        XCTAssertEqual(SeasonalTheme.nextChange(after: date(2026, 12, 17, 15, 30, in: cal), calendar: cal),
                       date(2026, 12, 18, in: cal))
        XCTAssertEqual(SeasonalTheme.nextChange(after: date(2026, 12, 31, 23, 59, 59, in: cal), calendar: cal),
                       date(2027, 1, 1, in: cal))
    }

    func testNextChangeAtMidnightIsTheFollowingMidnight() {
        let cal = calendar("UTC")
        XCTAssertEqual(SeasonalTheme.nextChange(after: date(2027, 1, 1, in: cal), calendar: cal),
                       date(2027, 1, 2, in: cal))
    }

    func testNextChangeSkipsADaylightSavingShift() {
        let cal = calendar("America/New_York")
        XCTAssertEqual(SeasonalTheme.nextChange(after: date(2027, 3, 14, 1, in: cal), calendar: cal),
                       date(2027, 3, 15, in: cal))
    }
}
