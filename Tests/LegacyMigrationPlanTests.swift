import Foundation
import Testing

@Suite("LegacyMigrationPlan")
struct LegacyMigrationPlanTests {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Lunes 2 de noviembre de 2026.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func legacy(
        _ title: String, _ start: Date, minutes: Int = 60, mode: PlanMode = .personal, kind: EventKind = .event,
        recurrence: Recurrence = .none, task: UUID? = nil
    ) -> LegacyMigrationPlan.Legacy {
        LegacyMigrationPlan.Legacy(
            title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
            mode: mode, kind: kind, recurrence: recurrence, reminderMinutes: 10, taskUID: task
        )
    }

    @Test func repeatsBecomeRoutinesOnTheSameDays() {
        let items = LegacyMigrationPlan.items([
            legacy("Gimnasio", date(2, 18), recurrence: .weekly),
            legacy("Inglés", date(3, 9), recurrence: .weekdays),
            legacy("Leer", date(4, 22), recurrence: .daily),
            legacy("Dentista", date(5, 10)),
        ], calendar: calendar)
        #expect(items.map(\.rule) == [
            RoutineRule(frequency: .weekly, weekdays: [2]),
            RoutineRule(frequency: .weekly, weekdays: RoutineRule.workdays),
            RoutineRule(frequency: .daily),
            nil,
        ])
        #expect(items.allSatisfy { $0.alarmMinutes == 10 })
    }

    @Test func workBlocksStayWithTheirTaskAndNeverRepeat() {
        let task = UUID()
        let items = LegacyMigrationPlan.items([
            legacy("Informe", date(2, 9), mode: .work, kind: .workBlock, recurrence: .daily, task: task),
            // Un bloque sin tarea es un evento más.
            legacy("Suelto", date(2, 12), kind: .workBlock),
        ], calendar: calendar)
        #expect(items[0].blockOf == task)
        #expect(items[0].rule == nil)
        #expect(items[1].blockOf == nil)
        let summary = LegacyMigrationPlan.summary(items)
        #expect(summary.blocks == 1 && summary.events == 1)
        #expect(summary.byMode == [.work: 1, .personal: 1])
    }

    @Test func exactDuplicatesAreWrittenOnce() {
        let items = LegacyMigrationPlan.items([
            legacy("Clase", date(2, 16)),
            legacy("clase ", date(2, 16)),
            legacy("Clase", date(2, 16), mode: .work),
            legacy("Clase", date(9, 16)),
        ], calendar: calendar)
        #expect(items.count == 3)
    }

    @Test func emptyTitlesAndZeroLengthEventsStillPass() {
        let items = LegacyMigrationPlan.items([legacy("  ", date(2, 10), minutes: 0)], calendar: calendar)
        #expect(items[0].title == "Sin título")
        #expect(items[0].end == date(2, 10, 15))
    }

    @Test func summaryReadsNaturally() {
        #expect(LegacyMigrationPlan.text(.init(events: 12, routines: 3, blocks: 20)) == "12 eventos, 3 rutinas y 20 bloques de concentración")
        #expect(LegacyMigrationPlan.text(.init(events: 1)) == "1 evento")
        #expect(LegacyMigrationPlan.text(.init()) == "Nada")
    }
}
