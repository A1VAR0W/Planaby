import Foundation
import Testing

/// Espacios «Solo en Planaby»: sus rutinas se calculan aquí (no las calcula iOS) y la migración
/// no los toca.
@Suite("Guardado en Planaby")
struct PlanabyStorageTests {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Lunes 2 de noviembre de 2026.
    private func date(_ month: Int, _ day: Int, _ hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func starts(_ rule: RoutineRule, from start: Date, until end: Date) -> [Date] {
        rule.occurrences(start: start, duration: 3600, in: DateInterval(start: start, end: end), calendar: calendar).map(\.start)
    }

    @Test func weeklyOnChosenDays() {
        let rule = RoutineRule(frequency: .weekly, weekdays: [2, 4, 6])
        #expect(starts(rule, from: date(11, 2), until: date(11, 8, 23)) == [date(11, 2), date(11, 4), date(11, 6)])
    }

    @Test func everyOtherWeekSkipsTheWeekBetween() {
        let rule = RoutineRule(frequency: .weekly, interval: 2, weekdays: [4])
        #expect(starts(rule, from: date(11, 2), until: date(11, 30, 23)) == [date(11, 4), date(11, 18)])
    }

    @Test func monthlyOnThe31stSkipsShortMonths() {
        let rule = RoutineRule(frequency: .monthly)
        let first = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 9))!
        let next = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9))!
        #expect(starts(rule, from: first, until: date(12, 31, 23)) == [first, next])
    }

    @Test func endDateAndEveryOtherDay() {
        let rule = RoutineRule(frequency: .daily, interval: 2, end: date(11, 7, 0))
        #expect(starts(rule, from: date(11, 2), until: date(11, 30)) == [date(11, 2), date(11, 4), date(11, 6)])
    }

    @Test func skippedDaysAndFullRuleOnAPlanabyEvent() throws {
        let event = CalendarEvent(title: "Gimnasio", start: date(11, 2), end: date(11, 2, 19), mode: .personal, kind: .event)
        event.ruleData = try JSONEncoder().encode(RoutineRule(frequency: .weekly, weekdays: [2, 4]))
        event.skippedDays = [calendar.startOfDay(for: date(11, 4))]
        let found = event.occurrences(in: DateInterval(start: date(11, 2, 0), end: date(11, 10, 0)), calendar: calendar).map(\.start)
        #expect(found == [date(11, 2), date(11, 9)])
    }

    @Test func legacyRepeatIsTheClosestOrNone() {
        #expect(RoutineRule(frequency: .weekly, weekdays: RoutineRule.workdays).legacy == .weekdays)
        #expect(RoutineRule(frequency: .weekly, weekdays: [3]).legacy == .weekly)
        #expect(RoutineRule(frequency: .weekly, weekdays: [2, 4]).legacy == nil)
        #expect(RoutineRule(frequency: .daily, end: date(12, 1)).legacy == nil)
    }

    @Test func aPlanabySpaceCanAlwaysCreate() {
        let personal = CalendarSpace(name: "Personal", colorHex: "#FF7A1A", homeCalendarID: "icloud", mode: .personal)
        let work = CalendarSpace(name: "Trabajo", colorHex: "#5AA9FF", readCalendarIDs: ["outlook"], mode: .work)
        let set = SpaceSet(spaces: [personal, work], readOnlyCalendarIDs: ["outlook"])
        // Sin permiso para el iPhone, Trabajo sigue pudiendo crear; Outlook nunca.
        #expect(set.writableSpaces(modifiable: []).map(\.name) == ["Trabajo"])
        #expect(SpaceSet.planabySpaceID(work.storeID) == work.id)
        #expect(SpaceSet.planabySpaceID(personal.storeID) == nil)
        #expect(!set.canWrite(to: "outlook", modifiable: ["outlook"]))
    }

    @Test func migrationLeavesPlanabySpacesAlone() {
        let legacy = [
            LegacyMigrationPlan.Legacy(title: "Cena", start: date(11, 3), end: date(11, 3, 20), mode: .personal),
            LegacyMigrationPlan.Legacy(title: "Reunión", start: date(11, 3, 10), end: date(11, 3, 11), mode: .work),
        ]
        let items = LegacyMigrationPlan.items(legacy, keeping: [.work], calendar: calendar)
        #expect(items.map(\.title) == ["Cena"])
    }
}
