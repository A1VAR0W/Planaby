import Foundation
import Testing

private let madrid: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
    calendar.firstWeekday = 2
    return calendar
}()

private func at(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

@Suite("Espacios y la puerta de escritura")
struct SpaceSetTests {
    private let personal = CalendarSpace(name: "Personal", colorHex: "#FF7A1A", homeCalendarID: "icloud", readCalendarIDs: ["ics:x"], mode: .personal)
    private let work = CalendarSpace(name: "Trabajo", colorHex: "#5AA9FF", homeCalendarID: "google", readCalendarIDs: ["outlook"], mode: .work)

    private var set: SpaceSet { SpaceSet(spaces: [personal, work], readOnlyCalendarIDs: ["outlook"]) }

    @Test func writesOnlyToHomesThatIOSAllows() {
        let modifiable: Set = ["icloud", "google", "outlook", "other"]
        #expect(set.canWrite(to: "icloud", modifiable: modifiable))
        #expect(set.canWrite(to: "google", modifiable: modifiable))
        // La empresa: iOS dice que se puede, pero es de solo lectura.
        #expect(!set.canWrite(to: "outlook", modifiable: modifiable))
        // Un calendario que no es la casa de ningún espacio.
        #expect(!set.canWrite(to: "other", modifiable: modifiable))
        // Una casa que iOS no deja cambiar.
        #expect(!set.canWrite(to: "google", modifiable: ["icloud"]))
        #expect(!set.canWrite(to: "desconocido", modifiable: modifiable))
    }

    @Test func aRemovedOrRepointedSpaceNoLongerWrites() {
        var changed = set
        changed.spaces.removeAll { $0.name == "Trabajo" }
        #expect(!changed.canWrite(to: "google", modifiable: ["google"]))
        changed.spaces[0].homeCalendarID = "nuevo"
        #expect(!changed.canWrite(to: "icloud", modifiable: ["icloud", "nuevo"]))
        #expect(changed.canWrite(to: "nuevo", modifiable: ["icloud", "nuevo"]))
        // Aunque alguien ponga la empresa como casa, sigue sin poder escribirse.
        changed.spaces[0].homeCalendarID = "outlook"
        changed.readOnlyCalendarIDs = ["outlook"]
        #expect(!changed.canWrite(to: "outlook", modifiable: ["outlook"]))
        #expect(changed.writableSpaces(modifiable: ["outlook"]).isEmpty)
    }

    @Test func generalIsEverythingAndEachSpaceItsOwn() {
        #expect(set.calendarIDs(for: .general) == ["icloud", "ics:x", "google", "outlook"])
        #expect(set.calendarIDs(for: .space(work.id)) == ["google", "outlook"])
        #expect(set.space(showing: "outlook")?.name == "Trabajo")
        #expect(set.space(showing: "ics:x")?.name == "Personal")
        #expect(set.space(showing: "nada") == nil)
    }

    @Test func theHomeIsListedOnceEvenIfAlsoRead() {
        var space = personal
        space.readCalendarIDs = ["icloud", "ics:x"]
        #expect(space.calendarIDs == ["icloud", "ics:x"])
    }

    @Test func plansFrom12BecomeSpaces() {
        let subscription = UUID()
        let legacy = SpaceSet.legacy(
            selection: ["icloud": .personal, "familia": .personal, "outlook": .work],
            subscriptions: [(subscription, .work)], defaultCalendarID: "icloud", companyCalendarIDs: ["outlook"]
        )
        #expect(legacy.spaces.map(\.name) == ["Personal", "Trabajo"])
        #expect(legacy.spaces[0].homeCalendarID == "icloud")
        #expect(legacy.spaces[0].readCalendarIDs == ["familia"])
        #expect(legacy.spaces[0].mode == .personal)
        #expect(legacy.spaces[1].homeCalendarID == nil)
        #expect(legacy.spaces[1].readCalendarIDs == ["outlook", SpaceSet.icsID(subscription)])
        #expect(legacy.readOnlyCalendarIDs == ["outlook"])
        // Si el calendario por defecto del iPhone es el de la empresa, Personal se queda sin casa.
        let company = SpaceSet.legacy(selection: [:], subscriptions: [], defaultCalendarID: "outlook", companyCalendarIDs: ["outlook"])
        #expect(company.spaces[0].homeCalendarID == nil)
    }

    /// La 2.0.87 creaba los espacios antes de que «Conectar» eligiera los calendarios: quedaban
    /// vacíos. Lo elegido después llega al espacio de su plan, sin repetir lo que ya está.
    @Test func calendarsChosenLaterReachTheirSpace() {
        var set = SpaceSet.legacy(selection: [:], subscriptions: [], defaultCalendarID: nil, companyCalendarIDs: [])
        set.spaces[0].homeCalendarID = "trabajo-icloud"
        let adopted = set.adopt(["trabajo-icloud": .personal, "casa": .personal, "outlook": .work, "ics:x": .work])
        #expect(adopted)
        #expect(set.spaces[0].calendarIDs == ["trabajo-icloud", "casa"])
        #expect(set.spaces[1].readCalendarIDs == ["ics:x", "outlook"])
        let again = set.adopt(["casa": .personal, "outlook": .work])
        #expect(!again)
        // Sin espacio de ese plan, al primero.
        var personalOnly = SpaceSet(spaces: SpacePreset.personal.spaces())
        let fallback = personalOnly.adopt(["outlook": .work])
        #expect(fallback)
        #expect(personalOnly.spaces[0].readCalendarIDs == ["outlook"])
    }

    @Test func presets() {
        #expect(SpacePreset.personal.spaces().map(\.name) == ["Personal"])
        #expect(SpacePreset.workAndPersonal.spaces().map(\.name) == ["Personal", "Trabajo"])
        #expect(SpacePreset.workStudiesPersonal.spaces().map(\.name) == ["Personal", "Trabajo", "Estudios"])
        #expect(Set(SpacePreset.workStudiesPersonal.spaces().map(\.colorHex)).count == 3)
    }
}

@Suite("General sin repetidos")
struct CalendarMergeTests {
    private func item(_ id: String, _ title: String, _ hour: Int, editable: Bool = false, allDay: Bool = false) -> CalendarItem {
        CalendarItem(
            id: id, title: title, start: at(12, 16, hour), end: at(12, 16, hour + 1), isAllDay: allDay,
            colorHex: "#FFFFFF", spaceName: "", calendarTitle: "", isRoutine: false, isEditable: editable, source: .legacy
        )
    }

    @Test func theSameEventByTwoPathsShowsOnceAndKeepsTheEditableOne() {
        let merged = CalendarMerge.unique([
            item("ics-1", "Revisión Q4", 18),
            item("ek-1", " revisión q4 ", 18, editable: true),
            item("ek-1", "Revisión Q4", 18, editable: true),
            item("ek-2", "Gimnasio", 18, editable: true),
        ])
        #expect(merged.count == 2)
        #expect(merged.first { $0.title.lowercased().contains("revisión") }?.id == "ek-1")
    }

    @Test func everyRepetitionOfARoutineStays() {
        var monday = item("ek-rutina-1", "Gimnasio", 18, editable: true)
        var wednesday = monday
        wednesday.id = "ek-rutina-3"
        wednesday.start = at(12, 18, 18)
        wednesday.end = at(12, 18, 19)
        monday.isRoutine = true
        #expect(CalendarMerge.unique([monday, wednesday]).count == 2)
    }

    /// «Gimnasio» dos veces en el mismo calendario: se escondía una y no se podía borrar.
    @Test func twoRealCopiesInTheSameCalendarAreBothShown() {
        let one = item("ek-1", "Gimnasio", 21, editable: true)
        var two = item("ek-2", "Gimnasio", 21, editable: true)
        #expect(CalendarMerge.unique([one, two, one]).map(\.id) == ["ek-1", "ek-2"])
        two.calendarTitle = "Otro"
        #expect(CalendarMerge.unique([one, two]).count == 1)
    }

    @Test func aNewEventFindsItsTwin() {
        let items = [item("ek-1", "Gimnasio", 21, editable: true)]
        func twin(_ title: String, _ hour: Int) -> CalendarItem? {
            CalendarMerge.twin(title: title, start: at(12, 16, hour), end: at(12, 16, hour + 1), isAllDay: false, in: items)
        }
        #expect(twin(" gimnasio ", 21)?.id == "ek-1")
        #expect(twin("Gimnasio", 20) == nil)
        #expect(twin("Clase", 21) == nil)
    }

    @Test func differentTimesAreDifferentAndAllDayGoesFirst() {
        let merged = CalendarMerge.unique([item("a", "Clase", 10), item("b", "Clase", 16), item("c", "Festivo", 0, allDay: true)])
        #expect(merged.map(\.id) == ["c", "a", "b"])
    }

    @Test func itemsOfADayIncludeWhatCrossesMidnight() {
        var late = item("tarde", "Fiesta", 23)
        late.end = at(12, 17, 2)
        let day = CalendarMerge.items([late, item("hoy", "Clase", 10)], on: at(12, 17, 12), calendar: madrid)
        #expect(day.map(\.id) == ["tarde"])
    }
}

@Suite("Rutinas")
struct RoutineRuleTests {
    /// Miércoles 16 de diciembre de 2026.
    private let wednesday = at(12, 16, 18)

    @Test func choicesMatchTheIPhoneCalendar() {
        #expect(RoutineRule.make(.never, start: wednesday, calendar: madrid) == nil)
        #expect(RoutineRule.make(.weekly, start: wednesday, calendar: madrid)?.weekdays == [4])
        #expect(RoutineRule.make(.workdays, start: wednesday, calendar: madrid)?.choice == .workdays)
        #expect(RoutineRule(frequency: .weekly, weekdays: [2, 4, 6]).choice == .weekly)
        #expect(RoutineRule(frequency: .weekly, interval: 2, weekdays: RoutineRule.workdays).choice == .weekly)
        #expect(RoutineRule(frequency: .daily, interval: 0).interval == 1)
    }

    @Test func summariesReadNaturally() {
        func text(_ rule: RoutineRule) -> String { rule.summary(start: wednesday, calendar: madrid) }
        #expect(text(RoutineRule(frequency: .daily)) == "Cada día")
        #expect(text(RoutineRule(frequency: .daily, interval: 3)) == "Cada 3 días")
        #expect(text(RoutineRule(frequency: .weekly, weekdays: RoutineRule.workdays)) == "De lunes a viernes")
        #expect(text(RoutineRule(frequency: .weekly)) == "Cada miércoles")
        // Domingo al final, como se lee la semana en España.
        #expect(text(RoutineRule(frequency: .weekly, weekdays: [1, 6, 2, 4])) == "Lunes, miércoles, viernes y domingo")
        #expect(text(RoutineRule(frequency: .weekly, interval: 2, weekdays: [5])) == "Cada 2 semanas: jueves")
        #expect(text(RoutineRule(frequency: .monthly)) == "Cada mes, el día 16")
        #expect(text(RoutineRule(frequency: .yearly)) == "Cada año")
        #expect(text(RoutineRule(frequency: .daily, end: at(6, 30))) == "Cada día, hasta el 30 de junio")
    }

    @Test func repetitionsFrom12() {
        #expect(RoutineRule(.none, start: wednesday, calendar: madrid) == nil)
        #expect(RoutineRule(.daily, start: wednesday, calendar: madrid) == RoutineRule(frequency: .daily))
        #expect(RoutineRule(.weekdays, start: wednesday, calendar: madrid)?.choice == .workdays)
        #expect(RoutineRule(.weekly, start: wednesday, calendar: madrid)?.weekdays == [4])
    }
}

@Suite("Mes y semana")
struct CalendarGridTests {
    @Test func december2026StartsOnTuesday() throws {
        let weeks = CalendarGrid.month(of: at(12, 16), calendar: madrid)
        #expect(weeks.count == 5)
        #expect(weeks.allSatisfy { $0.count == 7 })
        #expect(weeks[0][0] == nil)
        #expect(weeks[0][1] == at(12, 1))
        #expect(weeks[2][2] == at(12, 16))
        #expect(weeks[4][3] == at(12, 31))
        #expect(weeks[4][4] == nil)
        #expect(weeks.joined().compactMap { $0 }.count == 31)
    }

    @Test func theHoursOpenWhereItMatters() {
        func minute(_ days: [Date], _ starts: [Date] = [], saved: Date? = nil) -> Int {
            CalendarGrid.openingMinute(days: days, starts: starts, saved: saved, now: at(12, 22, 14, 30), calendar: madrid)
        }
        // Lo recién guardado manda, también hoy; si es de otro día que no se ve, no cuenta.
        #expect(minute([at(12, 22)], saved: at(12, 22, 21)) == 20 * 60)
        #expect(minute([at(12, 22)], saved: at(12, 24, 21)) == 13 * 60 + 30)
        // Otro día: lo primero con hora de ese día; sin nada, las 8:00.
        #expect(minute([at(12, 24)], [at(12, 23, 7), at(12, 24, 21), at(12, 24, 16)]) == 15 * 60)
        #expect(minute([at(12, 24)]) == 7 * 60)
        #expect(minute([at(12, 24)], [at(12, 24, 0, 30)]) == 0)
    }

    @Test func aMonthThatStartsOnMonday() {
        // Febrero de 2027 empieza en lunes y tiene 28 días: cuatro semanas justas.
        let weeks = CalendarGrid.month(of: madrid.date(from: DateComponents(year: 2027, month: 2, day: 10))!, calendar: madrid)
        #expect(weeks.count == 4)
        #expect(weeks[0][0] != nil)
    }

    @Test func weekFromMondayAcrossTheTimeChange() {
        // 29 de marzo de 2026: en España el día tiene 23 horas.
        let week = CalendarGrid.week(of: at(3, 29, 15), calendar: madrid)
        #expect(week.count == 7)
        #expect(week.first == at(3, 23))
        #expect(week.last == at(3, 29))
        #expect(week.allSatisfy { madrid.component(.hour, from: $0) == 0 })
        let span = CalendarGrid.span(of: week, calendar: madrid)
        #expect(span?.end == at(3, 30))
        #expect(span?.duration == TimeInterval((7 * 24 - 1) * 3600))
    }

    @Test func wednesdayIsX() {
        #expect(CalendarGrid.initial(of: at(12, 16), calendar: madrid) == "X")
        #expect(CalendarGrid.initial(of: at(12, 20), calendar: madrid) == "D")
    }

    @Test func initialsFollowTheFirstWeekday() {
        #expect(CalendarGrid.initials(calendar: madrid) == ["L", "M", "X", "J", "V", "S", "D"])
        var sunday = madrid
        sunday.firstWeekday = 1
        #expect(CalendarGrid.initials(calendar: sunday).first == "D")
    }
}
