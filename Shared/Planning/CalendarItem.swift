import Foundation

/// Algo que se ve en el calendario, venga de donde venga: un evento de iOS (iCloud, Google, la
/// empresa), un enlace ICS, algo guardado solo en Planaby o un evento de la 1.2 sin pasar.
struct CalendarItem: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// `eventID` es el `eventIdentifier` de EventKit; `occurrence`, el inicio de esta repetición.
        case eventKit(eventID: String, occurrence: Date)
        case subscription(UUID)
        /// De la 1.2, solo para leer hasta que se pase a un calendario.
        case legacy
        /// Guardado solo en Planaby (`CalendarEvent.uid`); `occurrence`, el inicio de esta repetición.
        case planaby(uid: UUID, occurrence: Date)
    }

    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var colorHex: String
    var spaceName: String
    var calendarTitle: String
    var isRoutine: Bool
    /// Pasa la puerta de escritura: es de la casa de un espacio.
    var isEditable: Bool
    var source: Source
    /// Las notas del evento (las mismas que en el Calendario del iPhone).
    var notes = ""

    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

enum CalendarMerge {
    /// Cada cosa una sola vez, por orden. Lo que llega por dos caminos (Outlook en iOS y su enlace
    /// ICS) se reconoce por título y horas; gana lo que se puede editar.
    ///
    /// Dos iguales que se pueden editar en el mismo calendario son dos de verdad (una rutina creada
    /// dos veces): se ven las dos, para poder borrar la que sobra.
    static func unique(_ items: [CalendarItem]) -> [CalendarItem] {
        var seen: [String: Int] = [:]
        var result: [CalendarItem] = []
        for item in items {
            let key = Self.key(item.title, item.start, item.end, isAllDay: item.isAllDay)
            if seen[item.id] == nil, let index = seen[key], item.isEditable, result[index].isEditable,
               item.spaceName == result[index].spaceName, item.calendarTitle == result[index].calendarTitle {
                seen[item.id] = result.count
                result.append(item)
                continue
            }
            if let index = seen[item.id] ?? seen[key] {
                if item.isEditable, !result[index].isEditable {
                    result[index] = item
                    seen[item.id] = index
                }
                continue
            }
            seen[item.id] = result.count
            seen[key] = result.count
            result.append(item)
        }
        return result.sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    /// Mismo título y mismas horas.
    private static func key(_ title: String, _ start: Date, _ end: Date, isAllDay: Bool) -> String {
        [
            title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            "\(start.timeIntervalSinceReferenceDate)", "\(end.timeIntervalSinceReferenceDate)", isAllDay ? "allday" : "",
        ].joined(separator: "|")
    }

    /// Lo que ya hay igual que algo nuevo, para avisar antes de crearlo otra vez.
    static func twin(title: String, start: Date, end: Date, isAllDay: Bool, in items: [CalendarItem]) -> CalendarItem? {
        let wanted = key(title, start, end, isAllDay: isAllDay)
        return items.first { key($0.title, $0.start, $0.end, isAllDay: $0.isAllDay) == wanted }
    }

    /// Lo que toca un día (lo de todo el día y lo que cruza la medianoche también).
    static func items(_ items: [CalendarItem], on day: Date, calendar: Calendar = .current) -> [CalendarItem] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return [] }
        return items.filter { $0.start < interval.end && ($0.end > interval.start || $0.start == interval.start) }
    }
}
