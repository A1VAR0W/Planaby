import Foundation
import Testing

struct CalendarDragTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func snapsToQuarterHours() {
        // 9:05 bajado 50 min: 9:55 encaja en 10:00.
        #expect(CalendarDrag.moved(start: date(17, 9, 5), end: date(17, 10, 5), minutes: 50, days: 0, calendar: calendar) == date(17, 10))
        #expect(CalendarDrag.moved(start: date(17, 12), end: date(17, 13), minutes: -44, days: 0, calendar: calendar) == date(17, 11, 15))
    }

    @Test func aTouchDoesNotMoveIt() {
        #expect(CalendarDrag.moved(start: date(17, 9, 5), end: date(17, 10), minutes: 4, days: 0, calendar: calendar) == nil)
        #expect(CalendarDrag.moved(start: date(17, 9), end: date(17, 10), minutes: 0, days: 0, calendar: calendar) == nil)
    }

    @Test func staysInsideTheDay() {
        #expect(CalendarDrag.moved(start: date(17, 22), end: date(17, 23), minutes: 300, days: 0, calendar: calendar) == date(17, 23))
        #expect(CalendarDrag.moved(start: date(17, 1), end: date(17, 2), minutes: -300, days: 0, calendar: calendar) == date(17, 0))
    }

    @Test func movesToAnotherDayAtTheSameTime() {
        #expect(CalendarDrag.moved(start: date(17, 11), end: date(17, 12), minutes: 0, days: 1, calendar: calendar) == date(18, 11))
        // El día del cambio de hora sigue siendo a las 10:00, no a las 11:00.
        let before = calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 10))!
        let after = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 10))!
        #expect(CalendarDrag.moved(start: before, end: before.addingTimeInterval(3600), minutes: 0, days: 1, calendar: calendar) == after)
    }
}
