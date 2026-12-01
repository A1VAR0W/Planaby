import Foundation
import Testing

@Suite("El día por horas")
struct DayLayoutTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    /// Miércoles 2 de diciembre de 2026.
    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false) -> DayLayout.Entry {
        DayLayout.Entry(id: id, start: start, end: end, isAllDay: allDay)
    }

    /// Otro día que no es hoy, para que la hora actual no cuente.
    private func layout(_ entries: [DayLayout.Entry], day: Date? = nil, now: Date? = nil) -> DayLayout {
        DayLayout(entries, day: day ?? at(2, 12), now: now ?? at(1, 10), calendar: calendar)
    }

    private func place(_ layout: DayLayout, _ id: String) throws -> DayLayout.Slot {
        try #require(layout.slots.first { $0.id == id })
    }

    // MARK: Columnas

    @Test func touchingEventsKeepTheFullWidth() throws {
        let day = layout([entry("a", at(2, 10), at(2, 11)), entry("b", at(2, 11), at(2, 12))])
        #expect(day.slots.map(\.columns) == [1, 1])
        #expect(day.slots.map(\.start) == [600, 660])
        #expect(day.slots.map(\.height) == [60, 60])
    }

    @Test func overlapsGoSideBySide() throws {
        let day = layout([
            entry("a", at(2, 10), at(2, 12)), entry("b", at(2, 10, 30), at(2, 11)),
            entry("c", at(2, 11, 30), at(2, 13)), entry("d", at(2, 15), at(2, 16)),
        ])
        #expect(try place(day, "a").column == 0)
        #expect(try place(day, "b").column == 1)
        // «c» reutiliza la columna que «b» dejó libre.
        #expect(try place(day, "c").column == 1)
        #expect(try place(day, "a").columns == 2)
        #expect(try place(day, "c").columns == 2)
        #expect(try place(day, "d").columns == 1)
    }

    @Test func threeAtOnceNeedThreeColumns() {
        let day = layout(["a", "b", "c"].map { entry($0, at(2, 10), at(2, 11)) })
        #expect(day.slots.map(\.column) == [0, 1, 2])
        #expect(day.slots.allSatisfy { $0.columns == 3 })
    }

    /// Nunca se pisan dos bloques en la misma columna, tampoco los que se agrandan.
    @Test func nothingOverlapsInTheSameColumn() {
        var entries: [DayLayout.Entry] = []
        for index in 0..<40 {
            let start = at(2, 8).addingTimeInterval(TimeInterval((index * 37) % 600 * 60))
            let length = TimeInterval((5 + (index * 23) % 120) * 60)
            entries.append(entry("\(index)", start, start.addingTimeInterval(length)))
        }
        let slots = layout(entries).slots
        #expect(slots.count == 40)
        for (index, first) in slots.enumerated() {
            #expect(first.column < first.columns)
            for second in slots.dropFirst(index + 1) where first.column == second.column {
                #expect(first.start + first.height <= second.start || second.start + second.height <= first.start)
            }
        }
    }

    @Test func shortEventsCanBeTapped() throws {
        let day = layout([entry("daily", at(2, 9), at(2, 9, 10)), entry("next", at(2, 9, 10), at(2, 10))])
        #expect(try place(day, "daily").height == DayLayout.minHeight)
        #expect(try place(day, "daily").columns == 2)
        // Justo antes de medianoche tampoco se sale del día.
        let late = try place(layout([entry("late", at(2, 23, 55), at(3, 0))]), "late")
        #expect(late.start + late.height == 24 * 60 && late.height == DayLayout.minHeight)
    }

    // MARK: Todo el día, varios días y medianoche

    @Test func allDayGoesApart() {
        let day = layout([
            entry("outlook", at(2), at(3), allDay: true), entry("plan", at(2), at(2, 23, 59)),
            entry("viaje", at(1, 9), at(4, 20)), entry("cena", at(2, 21), at(2, 22)),
        ])
        #expect(day.allDay == ["outlook", "plan", "viaje"])
        #expect(day.slots.map(\.id) == ["cena"])
    }

    @Test func eventsAcrossMidnightAreCutToTheDay() throws {
        let party = entry("fiesta", at(2, 22), at(3, 2))
        let first = try place(layout([party]), "fiesta")
        #expect(first.start == 22 * 60 && first.height == 120)
        let second = try place(layout([party], day: at(3)), "fiesta")
        #expect(second.start == 0 && second.height == 120)
        // Termina justo a medianoche: al día siguiente ya no está.
        #expect(layout([entry("cine", at(2, 22), at(3))], day: at(3)).slots.isEmpty)
        #expect(layout([entry("otro", at(4, 10), at(4, 11))]).slots.isEmpty)
    }

    // MARK: Horas y huecos

    @Test func hoursGrowWithTheEvents() {
        #expect(layout([]).range == 480..<1260)
        let day = layout([entry("a", at(2, 6, 30), at(2, 7)), entry("b", at(2, 22), at(2, 23, 15))])
        #expect(day.range == 360..<1440)
        #expect(day.hours.first == 360 && day.hours.last == 1440)
    }

    @Test func todayStartsAroundNow() {
        let empty = layout([], now: at(2, 16, 20))
        #expect(empty.range == 900..<1260)
        #expect(empty.gaps == [.init(start: 990, minutes: 270)])
        // Lo de esta mañana sigue a la vista.
        let busy = layout([entry("a", at(2, 9), at(2, 10))], now: at(2, 16, 20))
        #expect(busy.range.lowerBound == 540)
        // A última hora no se sale del día.
        let late = layout([], now: at(2, 23, 50))
        #expect(late.range.upperBound == 1440)
        #expect(late.gaps.isEmpty)
    }

    @Test func gapsSkipWhatIsBusyAndWhatIsShort() {
        let day = layout([
            entry("a", at(2, 9), at(2, 11)), entry("dentro", at(2, 9, 30), at(2, 10)),
            entry("b", at(2, 11, 45), at(2, 13)), entry("c", at(2, 14), at(2, 21)),
        ])
        #expect(day.gaps == [.init(start: 480, minutes: 60), .init(start: 780, minutes: 60)])
        // Un día que ya pasó no ofrece huecos.
        #expect(layout([], now: at(5, 10)).gaps.isEmpty)
    }

    // MARK: Cambios de hora

    @Test func dayWith25Hours() throws {
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25)))
        let lunch = EventSchedule.at(14 * 60, on: day, calendar: calendar)
        let layout = layout([entry("comida", lunch, lunch.addingTimeInterval(3600))], day: day)
        #expect(layout.length == 1500)
        let slot = try place(layout, "comida")
        #expect(slot.start == 15 * 60 && slot.height == 60)
        #expect(calendar.component(.hour, from: layout.date(at: slot.start)) == 14)
        #expect(calendar.component(.hour, from: layout.date(at: layout.range.lowerBound)) == 8)
    }

    @Test func dayWith23Hours() throws {
        let day = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28)))
        let lunch = EventSchedule.at(14 * 60, on: day, calendar: calendar)
        let layout = layout([entry("comida", lunch, lunch.addingTimeInterval(3600))], day: day)
        #expect(layout.length == 1380)
        #expect(try place(layout, "comida").start == 13 * 60)
        #expect(calendar.component(.hour, from: layout.date(at: layout.range.lowerBound)) == 8)
    }

    // MARK: Arrastrar y dar hueco

    @Test func dropsSnapTo15MinutesInsideTheDay() {
        let day = layout([])
        #expect(day.snapped(607) == 600)
        #expect(day.snapped(608) == 615)
        #expect(day.snapped(-40) == 480)
        #expect(day.snapped(5000) == 1245)
        #expect(day.snapped(.nan) == 480)
        #expect(day.date(at: day.snapped(607)) == at(2, 10))
    }

    @Test func taskBlocksUseTheUsualLength() {
        #expect(DayLayout.blockMinutes(usual: 50, estimated: 120, placed: 0) == 50)
        #expect(DayLayout.blockMinutes(usual: 50, estimated: 120, placed: 90) == 30)
        #expect(DayLayout.blockMinutes(usual: 50, estimated: 120, placed: 120) == 50)
        #expect(DayLayout.blockMinutes(usual: 50, estimated: 120, placed: 300) == 50)
        #expect(DayLayout.blockMinutes(usual: 50, estimated: 65, placed: 60) == DayLayout.step)
    }

    @Test func firstGapFindsRoom() {
        let window = DateInterval(start: at(2, 9), end: at(2, 18))
        let busy = [
            DateInterval(start: at(2, 9, 30), end: at(2, 11, 5)), DateInterval(start: at(2, 12), end: at(2, 13)),
            DateInterval(start: at(2, 8), end: at(2, 9, 10)),
        ]
        func first(_ minutes: Int, _ window: DateInterval, _ busy: [DateInterval]) -> Date? {
            DayLayout.firstGap(of: minutes, in: window, busy: busy, calendar: calendar)
        }
        #expect(first(15, window, busy) == at(2, 9, 15))
        #expect(first(45, window, busy) == at(2, 11, 15))
        #expect(first(60, window, busy) == at(2, 13))
        #expect(first(600, window, []) == nil)
        #expect(first(60, window, [window]) == nil)
        // Desde las 10:07 se empieza a y cuarto.
        #expect(first(30, DateInterval(start: at(2, 10, 7).addingTimeInterval(20), end: at(2, 18)), []) == at(2, 10, 15))
    }
}

@Suite("Añadir en una frase")
struct QuickChoicesTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func read(_ text: String) -> SimpleRequest {
        SimpleRequest.read(text, profile: FocusProfile(), now: at(2, 10), calendar: calendar)
    }

    private func apply(_ choices: QuickChoices, to text: String) -> SimpleRequest {
        choices.applied(to: read(text), day: at(9), mode: .work, calendar: calendar)
    }

    @Test func writtenTextIsUsedAsIs() {
        let result = apply(QuickChoices(), to: "Dentista el jueves a las 17:00, 45 min")
        #expect(result.title == "Dentista" && result.mode == .personal)
        #expect(result.times(calendar: calendar) == EventTimes(start: at(3, 17), end: at(3, 17, 45)))
    }

    /// Sin día escrito, el que se está viendo. La hora no se inventa.
    @Test func missingDayIsTheOneOnScreen() {
        let result = apply(QuickChoices(), to: "Comprar pan")
        #expect(result.title == "Comprar pan" && result.day == at(9) && result.mode == .work)
        #expect(result.startMinute == nil && result.times(calendar: calendar) == nil)
    }

    @Test func tappedChoicesWinOverTheText() {
        let choices = QuickChoices(day: at(4), startMinute: 9 * 60, minutes: 30, mode: .work)
        let result = apply(choices, to: "Dentista el jueves de 17:00 a 18:00")
        #expect(result.mode == .work)
        #expect(result.times(calendar: calendar) == EventTimes(start: at(4, 9), end: at(4, 9, 30)))
    }

    /// Al tocar un hueco, su hora vale hasta que se escribe o se elige otra.
    @Test func writtenTimeWinsOverTheTappedGap() {
        func result(_ text: String, _ choices: QuickChoices = QuickChoices()) -> EventTimes? {
            choices.applied(to: read(text), day: at(9), start: 10 * 60, mode: .work, calendar: calendar)
                .times(calendar: calendar)
        }
        #expect(result("Comprar pan") == EventTimes(start: at(9, 10), end: at(9, 11)))
        #expect(result("Comprar pan hasta las 12:00") == EventTimes(start: at(9, 10), end: at(9, 12)))
        #expect(result("Dentista 17:00, 45 min") == EventTimes(start: at(9, 17), end: at(9, 17, 45)))
        #expect(result("Dentista 17:00", QuickChoices(startMinute: 18 * 60)) == EventTimes(start: at(9, 18), end: at(9, 19)))
    }

    /// Al cambiar solo el inicio se conserva lo que dura, también si cruza la medianoche.
    @Test func movingTheStartKeepsTheLength() {
        let moved = apply(QuickChoices(startMinute: 9 * 60), to: "Reunión el jueves de 17:00 a 18:30")
        #expect(moved.times(calendar: calendar) == EventTimes(start: at(3, 9), end: at(3, 10, 30)))
        let party = apply(QuickChoices(startMinute: 20 * 60), to: "Fiesta el sábado de 22:00 a 02:00 del día siguiente")
        #expect(party.times(calendar: calendar)?.minutes == 240)
    }
}
