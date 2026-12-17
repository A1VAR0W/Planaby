import Foundation
import SwiftData

/// Busca lo que necesita cada pregunta. Enseña lo mismo que la pestaña Plan: los planes visibles
/// y los calendarios externos del plan actual.
@MainActor
enum SecretaryService {
    /// Si el plan actual no lee calendarios externos, lo que se añade cuando no hay nada.
    static var emptyNote: String {
        let mode = ModeController.shared.mode
        return ExternalCalendars.shared.reads(mode) ? "" : SecretaryReply.onlyPlanaby(mode)
    }

    static func answer(
        _ question: SecretaryQuestion, context: ModelContext, emptyNote: String, now: Date = .now
    ) -> String {
        switch question {
        case .agenda(let interval, let label):
            return SecretaryReply.agenda(
                agenda(in: interval, context: context), in: interval, label: label, emptyNote: emptyNote, now: now
            )
        case .next(let words, let eventsOnly):
            let range = DateInterval(start: now, duration: 60 * 24 * 3600)
            return SecretaryReply.next(
                words, items: agenda(in: range, context: context), tasks: tasks(context: context), eventsOnly: eventsOnly,
                emptyNote: emptyNote, now: now
            )
        case .tasks(let interval, let label):
            return SecretaryReply.tasks(tasks(context: context), in: interval, label: label, now: now)
        case .messages:
            return messages()
        case .briefing:
            guard let today = Calendar.current.dateInterval(of: .day, for: now) else { return SecretaryReply.unsupported }
            return [
                SecretaryReply.agenda(
                    agenda(in: today, context: context), in: today, label: "Hoy", emptyNote: emptyNote, now: now
                ),
                SecretaryReply.tasks(tasks(context: context), in: today, label: "Hoy", now: now),
            ].joined(separator: "\n")
        case .unsupported:
            return SecretaryReply.unsupported
        }
    }

    private static func agenda(in interval: DateInterval, context: ModelContext) -> [AgendaItem] {
        agenda(of: (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? [], in: interval)
    }

    static func agenda(of events: [CalendarEvent], in interval: DateInterval) -> [AgendaItem] {
        let mode = ModeController.shared.mode
        let own = events
            .filter { mode.visibleModes.contains($0.mode) }
            .flatMap { event in
                AppEvents.occurrences(of: event, in: interval).map {
                    AgendaItem(title: event.title, start: $0.start, end: $0.end, modeRaw: event.modeRaw,
                               kindRaw: event.kindRaw, isAllDay: event.isAllDay)
                }
            }
        let external = ExternalCalendars.shared.events(in: interval)
            .filter { $0.mode == mode }
            .map {
                AgendaItem(title: $0.title, start: $0.start, end: $0.end, modeRaw: $0.mode.rawValue,
                           kindRaw: EventKind.event.rawValue, isAllDay: $0.isAllDay)
            }
        return own + external
    }

    private static func tasks(context: ModelContext) -> [SecretaryReply.Task] {
        let visible = ModeController.shared.mode.visibleModes
        return ((try? context.fetch(FetchDescriptor<PlanTask>(predicate: #Predicate { !$0.isDone }))) ?? [])
            .filter { visible.contains($0.mode) }
            .map { SecretaryReply.Task(title: $0.title, deadline: $0.deadline) }
    }

    /// La 2.0 ya no recoge mensajes ni correo: se dice claro en vez de contestar con la agenda.
    private static func messages() -> String {
        "Planaby ya no lee tus mensajes ni tu correo. Mira en cada app."
    }
}
