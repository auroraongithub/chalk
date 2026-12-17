import XCTest
@testable import Chalk

final class TimetableTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Manila")!
        return c
    }()

    /// Monday, December 21, 2026 at the given time, Manila.
    private func monday(_ h: Int, _ m: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: h, minute: m))!
    }

    private let items: [(String, [ClassTime])] = [
        ("IT 212", [ClassTime(weekday: 2, start: 570, end: 660), ClassTime(weekday: 5, start: 780, end: 870)]),
        ("Physics", [ClassTime(weekday: 2, start: 780, end: 870)]),
    ]

    func testOnNowIncludesSlack() {
        XCTAssertEqual(Timetable.now(items, at: monday(9, 20), calendar: cal)?.0, "IT 212")
        XCTAssertEqual(Timetable.now(items, at: monday(10, 30), calendar: cal)?.0, "IT 212")
        XCTAssertEqual(Timetable.now(items, at: monday(11, 14), calendar: cal)?.0, "IT 212")
        XCTAssertNil(Timetable.now(items, at: monday(11, 30), calendar: cal))
        XCTAssertEqual(Timetable.now(items, at: monday(12, 50), calendar: cal)?.0, "Physics")
    }

    func testNext() {
        let n = Timetable.next(items, after: monday(11, 30), calendar: cal)
        XCTAssertEqual(n?.0, "Physics")
        XCTAssertEqual(cal.component(.hour, from: n!.1), 13)
        let late = Timetable.next(items, after: monday(15, 0), calendar: cal)
        XCTAssertEqual(late?.0, "IT 212")
        XCTAssertEqual(cal.component(.weekday, from: late!.1), 5)
    }

    func testSummaryIsMondayFirst() {
        let t = [ClassTime(weekday: 1, start: 0, end: 60), ClassTime(weekday: 2, start: 0, end: 60)]
        XCTAssertEqual(Timetable.summary(t), Calendar.current.shortWeekdaySymbols[1] + ", " + Calendar.current.shortWeekdaySymbols[0])
    }
}
