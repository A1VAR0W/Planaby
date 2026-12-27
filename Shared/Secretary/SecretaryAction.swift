import Foundation

/// Un cambio que ha pedido el modelo, ya comprobado y sin hacer todavía. Lo que se le dice a la
/// persona sale de aquí y no del modelo: así nunca oye «hecho» si no se ha hecho.
enum SecretaryAction: Equatable, Sendable {
    case createEvent(title: String, start: Date, end: Date, spaceID: UUID?)
    case moveEvent(CalendarItem, start: Date, end: Date)
    case deleteEvent(CalendarItem)
    case createTask(title: String, deadline: Date)
    case completeTask(id: UUID, title: String)

    var isHardToUndo: Bool { if case .deleteEvent = self { true } else { false } }

    private var isEditable: Bool {
        switch self {
        case .moveEvent(let item, _, _), .deleteEvent(let item): item.isEditable
        case .createEvent, .createTask, .completeTask: true
        }
    }

    static func decide(_ actions: [SecretaryAction], usedWeb: Bool, isSpoken: Bool) -> ActionPolicy.Decision {
        ActionPolicy.decide(.init(
            changes: actions.count, isEditable: actions.allSatisfy(\.isEditable), usedWeb: usedWeb,
            isHardToUndo: actions.contains(where: \.isHardToUndo), isSpoken: isSpoken
        ))
    }

    /// «Añadir «Dentista», mañana, de 17:00 a 18:00» antes; «Añadido…» después.
    func text(done: Bool, now: Date, calendar: Calendar = .current) -> String {
        func when(_ start: Date, _ end: Date) -> String {
            SecretaryReply.day(start, now: now, calendar: calendar) + ", de \(Self.clock(start, calendar)) a \(Self.clock(end, calendar))"
        }
        return switch self {
        case .createEvent(let title, let start, let end, _): "\(done ? "Añadido" : "Añadir") «\(title)», \(when(start, end))"
        case .moveEvent(let item, let start, let end): "\(done ? "Movido" : "Mover") «\(item.title)» a \(when(start, end))".replacingOccurrences(of: "» a el ", with: "» al ")
        case .deleteEvent(let item): "\(done ? "Borrado" : "Borrar") «\(item.title)», \(when(item.start, item.end))"
        case .createTask(let title, let deadline):
            "\(done ? "Apuntada" : "Apuntar") la tarea «\(title)», para \(SecretaryReply.day(deadline, now: now, calendar: calendar))"
        case .completeTask(_, let title): "\(done ? "Hecha" : "Marcar como hecha") la tarea «\(title)»"
        }
    }

    private static func clock(_ date: Date, _ calendar: Calendar) -> String {
        ProposalFormat.clock(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }

    /// El modelo dice que ha cambiado algo. Si no ha pedido ningún cambio, es mentira y no se enseña.
    /// `aboutWeb`: cuenta algo que ha buscado, y «el partido está programado para el sábado» es verdad.
    static func claimsChange(_ text: String, aboutWeb: Bool = false) -> Bool {
        let verbs = "anadido|creado|movido|cambiado|borrado|eliminado|apuntado|guardado|programado|agendado|marcado|completado|reservado"
        let who = aboutWeb ? "he|hemos" : "he|hemos|queda|ha sido|esta"
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: ProposalFormat.spanish)
        return plain.range(
            of: #"\b(\#(who)) (ya )?(\#(verbs))\b|^\W*(hecho|listo|\#(verbs))\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Inicio y fin de lo que pide el modelo («2026-12-23 17:00»). nil si falta la hora o no se entiende.
    static func times(start: String?, end: String?, calendar: Calendar = .current) -> (start: Date, end: Date)? {
        func date(_ text: String?) -> Date? {
            // Solo el día no basta: no se inventa la hora.
            guard let text = text?.trimmingCharacters(in: .whitespaces), text.count >= 16,
                  ProposalFormat.minute(String(text.dropFirst(11).prefix(5))) != nil else { return nil }
            return ProposalFormat.dateTime(text, calendar: calendar)
        }
        guard let start = date(start) else { return nil }
        guard let end = date(end) else { return (start, start.addingTimeInterval(3600)) }
        // El calendario no guarda nada de menos de un cuarto de hora.
        return end > start ? (start, max(end, start.addingTimeInterval(15 * 60))) : nil
    }
}
