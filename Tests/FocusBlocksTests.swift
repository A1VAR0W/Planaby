import Foundation
import Testing

@Suite("FocusBlocks")
struct FocusBlocksTests {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var planner: WorkloadPlanner { WorkloadPlanner(calendar: calendar) }

    /// Lunes 2 de noviembre de 2026.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private let task = UUID()

    private func need(_ minutes: Int, deadline: Date) -> FocusBlocks.Need {
        FocusBlocks.Need(taskID: task, deadline: deadline, minutes: minutes, availability: .work, capGroup: "work")
    }

    private func block(_ id: String, _ start: Date, minutes: Int, task: UUID? = nil) -> FocusBlocks.Block {
        FocusBlocks.Block(id: id, taskID: task ?? self.task, interval: DateInterval(start: start, duration: TimeInterval(minutes * 60)))
    }

    @Test func placesTheWholeTaskAndThenChangesNothing() {
        let first = FocusBlocks.plan([need(180, deadline: date(5, 18))], existing: [], busy: [], planner: planner, now: date(2, 8))
        #expect(first.remove.isEmpty)
        #expect(first.create.reduce(0) { $0 + $1.minutes } == 180)
        #expect(first.create.allSatisfy { $0.end <= date(5, 18) })

        // Con esos bloques ya en el calendario, volver a calcular no escribe nada.
        let saved = first.create.enumerated().map { index, item in
            FocusBlocks.Block(id: "\(index)", taskID: task, interval: DateInterval(start: item.start, end: item.end))
        }
        let again = FocusBlocks.plan([need(180, deadline: date(5, 18))], existing: saved, busy: [], planner: planner, now: date(2, 8))
        #expect(again.isEmpty)
    }

    @Test func aMeetingOnTopMovesOnlyThatBlock() {
        let kept = block("a", date(3, 9), minutes: 60)
        let hit = block("b", date(4, 9), minutes: 60)
        let meeting = DateInterval(start: date(4, 9, 30), duration: 3600)
        let change = FocusBlocks.plan(
            [need(120, deadline: date(6, 18))], existing: [kept, hit], busy: [meeting], planner: planner, now: date(2, 8)
        )
        #expect(change.remove == ["b"])
        #expect(change.create.reduce(0) { $0 + $1.minutes } == 60)
        #expect(change.create.allSatisfy { !$0.overlaps(meeting) && !$0.overlaps(kept.interval) })
    }

    @Test func doneOrDeletedTasksFreeTheirFutureBlocksButKeepThePast() {
        let past = block("past", date(2, 9), minutes: 60)
        let future = block("future", date(3, 9), minutes: 60)
        let change = FocusBlocks.plan([], existing: [past, future], busy: [], planner: planner, now: date(2, 12))
        #expect(change.remove == ["future"])
        #expect(change.create.isEmpty)
    }

    @Test func workAlreadyDoneCountsAndASmallerEstimateDropsTheExtra() {
        let past = block("past", date(2, 9), minutes: 60)
        let first = block("first", date(3, 9), minutes: 60)
        let second = block("second", date(4, 9), minutes: 60)
        // Ahora la tarea necesita 2 h en total: 1 h hecha + 1 h que ya está colocada.
        let change = FocusBlocks.plan(
            [need(120, deadline: date(6, 18))], existing: [past, first, second], busy: [], planner: planner, now: date(2, 12)
        )
        #expect(change.remove == ["second"])
        #expect(change.create.isEmpty)
    }

    @Test func aBlockPastTheNewDeadlineIsReplacedBeforeIt() {
        let late = block("late", date(5, 9), minutes: 60)
        let change = FocusBlocks.plan([need(60, deadline: date(4, 12))], existing: [late], busy: [], planner: planner, now: date(2, 8))
        #expect(change.remove == ["late"])
        // El planificador decide en cuántos bloques: lo que cuenta es la hora entera antes del límite.
        #expect(change.create.reduce(0) { $0 + $1.minutes } == 60)
        #expect(change.create.allSatisfy { $0.end <= date(4, 12) })
    }

    @Test func noRoomReportsWhatIsMissing() {
        let allDay = DateInterval(start: date(2, 0), end: date(3, 0))
        let change = FocusBlocks.plan([need(60, deadline: date(2, 18))], existing: [], busy: [allDay], planner: planner, now: date(2, 8))
        #expect(change.create.isEmpty)
        #expect(change.shortfalls[task] == 60)
    }
}

private extension PlannedBlock {
    func overlaps(_ other: DateInterval) -> Bool { start < other.end && other.start < end }
}
