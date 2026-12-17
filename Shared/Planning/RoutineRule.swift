import Foundation

/// Cómo se repite una rutina, con las opciones del Calendario del iPhone. En un calendario del
/// iPhone las excepciones («solo este día») las guarda iOS; en lo guardado solo en Planaby, el
/// propio evento (`CalendarEvent.skippedDays`).
struct RoutineRule: Codable, Equatable, Hashable, Sendable {
    enum Frequency: String, Codable, Sendable { case daily, weekly, monthly, yearly }

    var frequency: Frequency
    var interval = 1
    /// Para `.weekly`: días como en `Calendar` (1 domingo … 7 sábado). Vacío: el día del inicio.
    var weekdays: Set<Int> = []
    /// Último día en que puede empezar. nil: nunca termina.
    var end: Date?
    /// Para `.weekly`: otra hora según el día (lunes 18:00, miércoles 7:00). Un día sin hora usa
    /// la del inicio. Solo en Planaby: en el iPhone se guarda una rutina por cada hora.
    var times: [Int: DayTime]? = nil

    struct DayTime: Codable, Equatable, Hashable, Sendable {
        var startMinute: Int
        var minutes: Int
    }

    /// Los días de la semana agrupados por su hora, para guardarlos en el iPhone como rutinas
    /// aparte. Sin horas distintas: un solo grupo con la hora del inicio.
    func timeGroups(start: Date, duration: TimeInterval, calendar: Calendar = .current) -> [(weekdays: Set<Int>, time: DayTime)] {
        let parts = calendar.dateComponents([.hour, .minute], from: start)
        let base = DayTime(startMinute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), minutes: max(0, Int(duration / 60)))
        let days = weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays
        var groups: [DayTime: Set<Int>] = [:]
        for day in days { groups[times?[day] ?? base, default: []].insert(day) }
        return groups.map { (weekdays: $0.value, time: $0.key) }.sorted { $0.time.startMinute < $1.time.startMinute }
    }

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

    /// Las veces que cae dentro de `interval` algo que empieza en `start` y dura `duration` (lo que
    /// hace iOS con sus rutinas; aquí, para lo guardado solo en Planaby). Un mes sin ese día se salta.
    func occurrences(start: Date, duration: TimeInterval, in interval: DateInterval, calendar: Calendar = .current) -> [DateInterval] {
        let length = max(0, duration)
        let dayTimes = frequency == .weekly ? (times ?? [:]) : [:]
        let longest = dayTimes.values.map { TimeInterval($0.minutes * 60) }.reduce(length, max)
        let firstDay = calendar.startOfDay(for: start)
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)
        let days = weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays
        let firstWeek = calendar.dateInterval(of: .weekOfYear, for: firstDay)?.start ?? firstDay
        let startParts = calendar.dateComponents([.year, .month, .day], from: firstDay)
        let lastDay = end.map { calendar.startOfDay(for: $0) }
        var day = max(firstDay, calendar.startOfDay(for: interval.start.addingTimeInterval(-longest)))
        var result: [DateInterval] = []
        while day <= interval.end {
            if let lastDay, day > lastDay { break }
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            let matches: Bool
            switch frequency {
            case .daily:
                matches = (calendar.dateComponents([.day], from: firstDay, to: day).day ?? 0) % self.interval == 0
            case .weekly:
                let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
                let weeks = ((calendar.dateComponents([.day], from: firstWeek, to: week).day ?? 0) + 3) / 7
                matches = days.contains(parts.weekday ?? 0) && weeks % self.interval == 0
            case .monthly:
                let months = calendar.dateComponents([.month], from: firstDay, to: day).month ?? 0
                matches = parts.day == startParts.day && months % self.interval == 0
            case .yearly:
                let years = (parts.year ?? 0) - (startParts.year ?? 0)
                matches = parts.month == startParts.month && parts.day == startParts.day && years % self.interval == 0
            }
            if matches, let own = dayTimes[parts.weekday ?? 0],
               let begin = calendar.date(byAdding: .minute, value: own.startMinute, to: day), begin >= firstDay {
                let occurrence = DateInterval(start: begin, duration: TimeInterval(max(0, own.minutes) * 60))
                if occurrence.intersects(interval) { result.append(occurrence) }
            } else if matches,
               let begin = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day),
               begin >= start {
                let occurrence = DateInterval(start: begin, duration: length)
                if occurrence.intersects(interval) { result.append(occurrence) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// La repetición de la 1.2 más parecida, para lo que aún va por planes. nil: no hay equivalente.
    var legacy: Recurrence? {
        guard interval == 1, end == nil, times == nil else { return nil }
        switch frequency {
        case .daily: return .daily
        case .weekly:
            if weekdays == Self.workdays { return .weekdays }
            return weekdays.count <= 1 ? .weekly : nil
        case .monthly, .yearly: return nil
        }
    }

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
        if frequency == .weekly, times?.isEmpty == false { text += ", a horas distintas" }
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
