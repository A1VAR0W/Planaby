import Foundation

/// Las fechas de las vistas de mes y semana. La semana empieza en `calendar.firstWeekday` (el lunes
/// en España) y los días se suman como días, no como 24 horas, para que el cambio de hora no mueva nada.
enum CalendarGrid {
    /// La semana empieza en lunes, como en el resto de Planaby, aunque el iPhone esté en inglés.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    /// «X» para el miércoles, como en España (`.narrow` daría «M» para martes y miércoles).
    static func initial(of date: Date, calendar: Calendar = .current) -> String {
        ["D", "L", "M", "X", "J", "V", "S"][calendar.component(.weekday, from: date) - 1]
    }

    /// Las semanas del mes, con nil en los huecos de antes y después.
    static func month(of date: Date, calendar: Calendar = CalendarGrid.calendar) -> [[Date?]] {
        guard let first = calendar.dateInterval(of: .month, for: date)?.start,
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        cells += (0..<count).map { calendar.date(byAdding: .day, value: $0, to: first) }
        cells += Array(repeating: nil, count: (7 - cells.count % 7) % 7)
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// Los siete días de la semana de `date`, a medianoche.
    static func week(of date: Date, calendar: Calendar = CalendarGrid.calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
        guard let start = calendar.date(byAdding: .day, value: -back, to: day) else { return [day] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// L M X J V S D, en el orden de la cuadrícula.
    static func initials(calendar: Calendar = CalendarGrid.calendar) -> [String] {
        let letters = ["D", "L", "M", "X", "J", "V", "S"]
        return (0..<7).map { letters[(calendar.firstWeekday - 1 + $0) % 7] }
    }

    /// Desde el primer día a medianoche hasta el día siguiente al último.
    static func span(of days: [Date], calendar: Calendar = .current) -> DateInterval? {
        guard let first = days.min(), let last = days.max(),
              let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) else { return nil }
        return DateInterval(start: calendar.startOfDay(for: first), end: end)
    }
}
