import Foundation

/// Qué se escribe en el calendario al pasar los eventos de la 1.2 (guardados en Planaby) a la
/// 2.0. Lógica pura: no lee ni escribe nada.
///
/// - Cada evento va al calendario del espacio de su plan; las repeticiones pasan a rutinas.
/// - Un bloque de trabajo sigue siendo de su tarea (para no repartir otra vez lo ya hecho).
/// - Los repetidos exactos (mismo título, horas, repetición y plan) se escriben una sola vez.
enum LegacyMigrationPlan {
    struct Legacy: Sendable {
        var title: String
        var notes = ""
        var start: Date
        var end: Date
        var isAllDay = false
        var mode: PlanMode
        var kind: EventKind = .event
        var recurrence: Recurrence = .none
        var reminderMinutes: Int?
        /// `PlanTask.uid` del bloque, si lo es.
        var taskUID: UUID?
    }

    struct Item: Equatable, Sendable {
        var title: String
        var notes: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var mode: PlanMode
        var rule: RoutineRule?
        var alarmMinutes: Int?
        /// Bloque de concentración de esta tarea.
        var blockOf: UUID?
    }

    struct Summary: Equatable, Sendable {
        var events = 0
        var routines = 0
        var blocks = 0
        var byMode: [PlanMode: Int] = [:]

        var total: Int { events + routines + blocks }
    }

    /// `keeping`: los planes cuyo espacio guarda solo en Planaby. Lo suyo ya está en su sitio y no se toca.
    static func items(_ legacy: [Legacy], keeping: Set<PlanMode> = [], calendar: Calendar = .current) -> [Item] {
        var seen = Set<String>()
        var result: [Item] = []
        for event in legacy.sorted(by: { $0.start < $1.start }) where !keeping.contains(event.mode) {
            let isBlock = event.kind == .workBlock && event.taskUID != nil
            let rule = isBlock ? nil : RoutineRule(event.recurrence, start: event.start, calendar: calendar)
            let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = [
                title.lowercased(), "\(event.start.timeIntervalSinceReferenceDate)", "\(event.end.timeIntervalSinceReferenceDate)",
                event.recurrence.rawValue, event.mode.rawValue, event.taskUID?.uuidString ?? "",
            ].joined(separator: "|")
            guard seen.insert(key).inserted else { continue }
            result.append(Item(
                title: title.isEmpty ? "Sin título" : title, notes: event.notes, start: event.start,
                // Un evento sin duración (o al revés) pasa con un cuarto de hora, como en el editor.
                end: event.end > event.start || event.isAllDay ? event.end : event.start.addingTimeInterval(15 * 60),
                isAllDay: event.isAllDay, mode: event.mode, rule: rule, alarmMinutes: event.reminderMinutes,
                blockOf: isBlock ? event.taskUID : nil
            ))
        }
        return result
    }

    static func summary(_ items: [Item]) -> Summary {
        var summary = Summary()
        for item in items {
            if item.blockOf != nil {
                summary.blocks += 1
            } else if item.rule != nil {
                summary.routines += 1
            } else {
                summary.events += 1
            }
            summary.byMode[item.mode, default: 0] += 1
        }
        return summary
    }

    /// «12 eventos, 3 rutinas y 20 bloques de concentración».
    static func text(_ summary: Summary) -> String {
        var parts: [String] = []
        if summary.events > 0 { parts.append(summary.events == 1 ? "1 evento" : "\(summary.events) eventos") }
        if summary.routines > 0 { parts.append(summary.routines == 1 ? "1 rutina" : "\(summary.routines) rutinas") }
        if summary.blocks > 0 {
            parts.append(summary.blocks == 1 ? "1 bloque de concentración" : "\(summary.blocks) bloques de concentración")
        }
        guard let last = parts.popLast() else { return "Nada" }
        return parts.isEmpty ? last : parts.joined(separator: ", ") + " y " + last
    }
}
