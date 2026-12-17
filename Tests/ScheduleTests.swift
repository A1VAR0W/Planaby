import Foundation
import Testing

/// Tu horario: cada día con sus horas, la oficina con trayecto y los días sueltos. Y las rutinas
/// con otra hora según el día.
@Suite("Horario de cada día")
struct ScheduleTests {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "es_ES")
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Lunes 2 de noviembre de 2026.
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// Lunes a viernes de 9 a 17; el viernes hasta las 15; el martes en la oficina con 40 min de trayecto.
    private var week: Availability {
        var rules = Availability.work
        rules.startMinute = 9 * 60
        rules.endMinute = 17 * 60
        rules.dayHours = [
            6: .init(startMinute: 8 * 60, endMinute: 15 * 60),
            3: .init(startMinute: 9 * 60, endMinute: 17 * 60, place: .office, commuteMinutes: 40),
        ]
        return rules
    }

    @Test func summaryReadsLikeASentence() {
        #expect(week.summary(calendar: calendar) == "De lunes a jueves 9:00–17:00, el viernes 8:00–15:00. Los martes, en la oficina.")
        var plain = Availability.work
        plain.startMinute = 9 * 60
        plain.endMinute = 17 * 60
        #expect(plain.summary(calendar: calendar) == "De lunes a viernes 9:00–17:00.")
    }

    @Test func aDateOverrideBeatsTheWeekday() {
        var rules = week
        rules.dates = [Availability.dayKey(date(5), calendar: calendar): .init(hours: nil)]
        #expect(rules.hours(on: date(5), calendar: calendar) == nil)
        #expect(rules.isDayOff(date(5), calendar: calendar))
        // Un sábado no se trabaja, pero no es un «día libre» marcado.
        #expect(rules.hours(on: date(7), calendar: calendar) == nil)
        #expect(!rules.isDayOff(date(7), calendar: calendar))
        #expect(rules.hours(on: date(6), calendar: calendar)?.endMinute == 15 * 60)
    }

    @Test func officeDaysHaveACommuteAndHomeDaysDoNot() {
        #expect(week.commute(on: date(3), calendar: calendar)
            == [DateInterval(start: date(3, 8, 20), end: date(3, 9)), DateInterval(start: date(3, 17), end: date(3, 17, 40))])
        #expect(week.commute(on: date(2), calendar: calendar).isEmpty)
        var rules = week
        var home = week.hours(onWeekday: 3)
        home.place = .home
        rules.dates = [Availability.dayKey(date(10), calendar: calendar): .init(hours: home)]
        #expect(rules.commute(on: date(10), calendar: calendar).isEmpty)
    }

    @Test func plannerUsesEverySpanAndSkipsDaysOff() {
        var rules = week
        rules.dayHours?[2] = .init(startMinute: 9 * 60, endMinute: 10 * 60, more: [.init(startMinute: 16 * 60, endMinute: 17 * 60)])
        rules.dates = [Availability.dayKey(date(3), calendar: calendar): .init(hours: nil)]
        rules.minBlockMinutes = 30
        rules.maxBlockMinutes = 60
        rules.breakMinutes = 0
        let item = WorkItem(id: UUID(), deadline: date(4, 0), minutes: 120, priority: 1, availability: rules, capGroup: "work")
        var planner = WorkloadPlanner(calendar: calendar)
        planner.finishesEarly = true
        let result = planner.plan([item], busy: [], from: date(2, 8))
        // El lunes: 9–10 y 16–17; el martes es libre, así que no hay más.
        #expect(result.blocks.map(\.start) == [date(2, 9), date(2, 16)])
        #expect(result.shortfalls.isEmpty)
    }

    @Test func aBlockOnANewDayOffIsMoved() {
        var rules = week
        rules.dates = [Availability.dayKey(date(4), calendar: calendar): .init(hours: nil)]
        let task = UUID()
        let need = FocusBlocks.Need(taskID: task, deadline: date(6, 23), minutes: 60, availability: rules, capGroup: "work")
        let placed = FocusBlocks.Block(id: "b1", taskID: task, interval: DateInterval(start: date(4, 10), end: date(4, 11)))
        let change = FocusBlocks.plan([need], existing: [placed], busy: [], planner: WorkloadPlanner(calendar: calendar), now: date(2, 8))
        #expect(change.remove == ["b1"])
        #expect(change.create.allSatisfy { !calendar.isDate($0.start, inSameDayAs: date(4)) })
    }

    @Test func oldSchedulesStillDecode() throws {
        let old = #"{"weekdays":[2,3],"startMinute":540,"endMinute":1020,"minBlockMinutes":30,"maxBlockMinutes":90,"breakMinutes":15,"dailyCapMinutes":360,"dayHours":{"6":{"startMinute":480,"endMinute":900}}}"#
        let rules = try JSONDecoder().decode(Availability.self, from: Data(old.utf8))
        #expect(rules.hours(onWeekday: 6).endMinute == 900)
        #expect(rules.dates == nil)
    }

    // MARK: - Rutina con hora según el día

    @Test func routineUsesTheTimeOfEachDay() {
        var rule = RoutineRule(frequency: .weekly, weekdays: [2, 4, 6])
        rule.times = [4: .init(startMinute: 7 * 60, minutes: 60), 6: .init(startMinute: 18 * 60 + 30, minutes: 60)]
        let start = date(2, 18)
        let found = rule.occurrences(start: start, duration: 3600, in: DateInterval(start: start, end: date(8, 23)), calendar: calendar)
        #expect(found.map(\.start) == [date(2, 18), date(4, 7), date(6, 18, 30)])
        #expect(rule.legacy == nil)
    }

    @Test func iPhoneGetsOneRoutinePerTime() {
        var rule = RoutineRule(frequency: .weekly, weekdays: [2, 4, 6])
        rule.times = [4: .init(startMinute: 7 * 60, minutes: 60)]
        let groups = rule.timeGroups(start: date(2, 18), duration: 3600, calendar: calendar)
        #expect(groups.count == 2)
        #expect(groups[0].weekdays == [4] && groups[0].time.startMinute == 7 * 60)
        #expect(groups[1].weekdays == [2, 6] && groups[1].time.startMinute == 18 * 60)
    }
}
