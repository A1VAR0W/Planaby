import Foundation

/// Cómo se repite una rutina, con las opciones del Calendario del iPhone. Las excepciones («solo
/// este día») las guarda iOS en el propio calendario: Planaby no las lleva aparte.
struct RoutineRule: Equatable, Hashable, Sendable {
    enum Frequency: String, Sendable { case daily, weekly, monthly, yearly }

    var frequency: Frequency
    var interval = 1
    /// Para `.weekly`: días como en `Calendar` (1 domingo … 7 sábado). Vacío: el día del inicio.
    var weekdays: Set<Int> = []
    /// Último día en que puede empezar. nil: nunca termina.
    var end: Date?

    static let workdays: Set<Int> = [2, 3, 4, 5, 6]

    /// Lo que se elige en el editor, de lo más común a lo menos.
    enum Choice: String, CaseIterable, Identifiable, Sendable {
        case never, daily, workdays, weekly, monthly, yearly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .never: "No se repite"
            case .daily: "Cada día"
            case .workdays: "De lunes a viernes"
            case .weekly: "Cada semana"
            case .monthly: "Cada mes"
            case .yearly: "Cada año"
            }
        }
    }

    var choice: Choice {
        switch frequency {
        case .daily: .daily
        case .weekly: weekdays == Self.workdays && interval == 1 ? .workdays : .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
    }

    /// La regla de una opción del editor. «Cada semana» empieza con el día del inicio.
    static func make(_ choice: Choice, start: Date, calendar: Calendar = .current) -> RoutineRule? {
        switch choice {
        case .never: nil
        case .daily: RoutineRule(frequency: .daily)
        case .workdays: RoutineRule(frequency: .weekly, weekdays: workdays)
        case .weekly: RoutineRule(frequency: .weekly, weekdays: [calendar.component(.weekday, from: start)])
        case .monthly: RoutineRule(frequency: .monthly)
        case .yearly: RoutineRule(frequency: .yearly)
        }
    }

    /// Las repeticiones de la 1.2.
    init?(_ legacy: Recurrence, start: Date, calendar: Calendar = .current) {
        switch legacy {
        case .none: return nil
        case .daily: self.init(frequency: .daily)
        case .weekdays: self.init(frequency: .weekly, weekdays: Self.workdays)
        case .weekly: self.init(frequency: .weekly, weekdays: [calendar.component(.weekday, from: start)])
        }
    }

    init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], end: Date? = nil) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.weekdays = weekdays
        self.end = end
    }

    private static let dayNames = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]

    /// «Cada día», «De lunes a viernes», «Lunes, miércoles y viernes», «Cada 2 semanas: jueves».
    func summary(start: Date, calendar: Calendar = .current) -> String {
        var text: String
        switch frequency {
        case .daily:
            text = interval == 1 ? "Cada día" : "Cada \(interval) días"
        case .weekly:
            let days = weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : Array(weekdays)
            if Set(days) == Self.workdays, interval == 1 {
                text = "De lunes a viernes"
            } else {
                // De lunes a domingo, como se lee una semana en España.
                let names = days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { Self.dayNames[($0 - 1) % 7] }
                let list = names.count == 1 ? names[0]
                    : names.dropLast().joined(separator: ", ") + " y " + names[names.count - 1]
                if interval > 1 {
                    text = "Cada \(interval) semanas: \(list)"
                } else if names.count == 1 {
                    text = "Cada \(list)"
                } else {
                    text = list.prefix(1).uppercased() + list.dropFirst()
                }
            }
        case .monthly:
            let day = calendar.component(.day, from: start)
            text = (interval == 1 ? "Cada mes" : "Cada \(interval) meses") + ", el día \(day)"
        case .yearly:
            text = interval == 1 ? "Cada año" : "Cada \(interval) años"
        }
        if let end {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "es_ES")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "d 'de' MMMM"
            text += ", hasta el \(formatter.string(from: end))"
        }
        return text
    }
}
