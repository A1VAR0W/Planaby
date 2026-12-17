import Foundation
import Testing

/// Vacaciones, festivos y descansos: el saldo, importar sin repetir y leer lo que da otra IA,
/// una foto o un `.ics`.
@Suite("Días libres")
struct DaysOffTests {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func day(_ key: String) -> Date { DaysOffImport.date(key, calendar: calendar)! }

    // MARK: - JSON de otra IA

    @Test func readsTheAIReplyWithFencesAndProse() {
        let reply = """
        ¡Claro! Aquí tienes:
        ```json
        {"planaby": "dias-libres", "version": 1, "año": 2027, "vacaciones_al_año": 22,
         "dias": [
          {"fecha": "2027-01-01", "tipo": "festivo", "nombre": "Año Nuevo"},
          {"desde": "2027-08-02", "hasta": "2027-08-13", "tipo": "vacaciones", "nombre": "Verano"},
          {"fecha": "2027-08-16", "tipo": "vacaciones", "dudoso": true}
         ]}
        ```
        Avísame si necesitas algo más.
        """
        let result = DaysOffImport.parseJSON(reply, calendar: calendar)
        #expect(result.problems.isEmpty)
        #expect(result.entries.map(\.start) == ["2027-01-01", "2027-08-02", "2027-08-16"])
        #expect(result.entries[1].end == "2027-08-13")
        #expect(result.entries[2].doubtful && result.entries[2].name == "Vacaciones")
        #expect(result.allowance?.year == 2027 && result.allowance?.days == 22)
    }

    @Test func badDaysAreReportedAndTheRestKept() {
        let reply = #"{"dias": [{"fecha": "2027-02-30", "tipo": "festivo"}, {"desde": "2027-08-13", "hasta": "2027-08-02", "tipo": "vacaciones"}, {"fecha": "2027-03-19", "tipo": "puente"}, {"fecha": "2027-12-08", "tipo": "festivo", "nombre": "Inmaculada"}]}"#
        let result = DaysOffImport.parseJSON(reply, calendar: calendar)
        #expect(result.problems.count == 3)
        #expect(result.entries.map(\.name) == ["Inmaculada"])
        #expect(DaysOffImport.parseJSON("no hay nada", calendar: calendar).problems.count == 1)
    }

    // MARK: - Saldo e importar

    @Test func balanceCountsOnlyWorkingDays() {
        var rules = Availability.work
        rules.vacationAllowance = ["2027": 22]
        rules.addDaysOff([
            DaysOffEntry(start: "2027-08-02", end: "2027-08-13", kind: .vacation, name: "Verano"),
            DaysOffEntry(start: "2027-03-01", end: "2027-03-02", kind: .vacation, name: "Marzo"),
            DaysOffEntry(start: "2027-01-01", end: "2027-01-01", kind: .holiday, name: "Año Nuevo"),
        ], calendar: calendar)
        let balance = rules.vacationBalance(year: 2027, today: day("2027-06-01"), calendar: calendar)
        #expect(balance.taken == 2)
        #expect(balance.planned == 10)
        #expect(balance.left == 10)
        #expect(rules.workingDays(in: DaysOffEntry(start: "2027-08-02", end: "2027-08-13", kind: .vacation, name: ""), calendar: calendar) == 10)
    }

    @Test func importingTwiceChangesNothingAndKeepsHandSetHours() {
        var rules = Availability.work
        let key = "2027-08-04"
        rules.dates = [key: .init(hours: .init(startMinute: 9 * 60, endMinute: 11 * 60))]
        let entries = [DaysOffEntry(start: "2027-08-02", end: "2027-08-06", kind: .vacation, name: "Verano")]
        #expect(rules.addDaysOff(entries, calendar: calendar) == 4)
        #expect(rules.addDaysOff(entries, calendar: calendar) == 0)
        #expect(rules.dates?[key]?.hours?.endMinute == 11 * 60)
        #expect(rules.hours(on: day("2027-08-03"), calendar: calendar) == nil)
        #expect(rules.isDayOff(day("2027-08-03"), calendar: calendar))
    }

    @Test func listJoinsDaysInARowAndRemovesThemTogether() {
        var rules = Availability.work
        rules.addDaysOff([
            DaysOffEntry(start: "2027-08-02", end: "2027-08-13", kind: .vacation, name: "Verano"),
            DaysOffEntry(start: "2027-08-15", end: "2027-08-15", kind: .holiday, name: "Asunción"),
        ], calendar: calendar)
        let list = rules.daysOff(calendar: calendar)
        #expect(list.map { "\($0.start)…\($0.end)" } == ["2027-08-02…2027-08-13", "2027-08-15…2027-08-15"])
        rules.removeDaysOff(list[0], calendar: calendar)
        #expect(rules.daysOff(calendar: calendar).count == 1)
    }

    // MARK: - Texto de una foto o un PDF

    @Test func readsDatesFromTheTextOfAPhoto() {
        let text = """
        CALENDARIO LABORAL 2027
        1 de enero Año Nuevo
        06/01 Reyes
        Del 2 al 13 de agosto: vacaciones de verano
        15 ago
        Lunes Martes Miércoles
        """
        let entries = DaysOffImport.parseText(text, defaultYear: 2026, calendar: calendar)
        #expect(entries.map(\.start) == ["2027-01-01", "2027-01-06", "2027-08-02", "2027-08-15"])
        #expect(entries[0].name == "Año Nuevo" && entries[0].kind == .holiday)
        #expect(entries[1].name == "Reyes")
        #expect(entries[2].end == "2027-08-13" && entries[2].kind == .vacation)
        #expect(entries[3].doubtful)
    }

    @Test func readsAllDayEventsFromAnICS() {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:1
        SUMMARY:Fiesta local
        DTSTART;VALUE=DATE:20270624
        DTEND;VALUE=DATE:20270625
        END:VEVENT
        BEGIN:VEVENT
        UID:2
        SUMMARY:Vacaciones de Navidad
        DTSTART;VALUE=DATE:20271223
        DTEND;VALUE=DATE:20280108
        END:VEVENT
        END:VCALENDAR
        """
        let entries = DaysOffImport.fromICS(ics, calendar: .current)
        #expect(entries.map { "\($0.start)…\($0.end)" } == ["2027-06-24…2027-06-24", "2027-12-23…2028-01-07"])
        #expect(entries[1].kind == .vacation)
    }
}
