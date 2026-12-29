import Foundation
import SwiftData

/// Busca lo que necesita cada pregunta, en todos los espacios (lo mismo que se ve en General).
@MainActor
enum SecretaryService {
    /// Lo que se añade cuando no hay nada y no se ha podido mirar el Calendario del iPhone.
    static var emptyNote: String { ExternalCalendars.shared.isAuthorized ? "" : SecretaryReply.onlyPlanaby }

    static func answer(
        _ question: SecretaryQuestion, context: ModelContext, emptyNote: String, now: Date = .now
    ) -> String {
        switch question {
        case .agenda(let interval, let label):
            return SecretaryReply.agenda(
                agenda(in: interval, context: context), in: interval, label: label, emptyNote: emptyNote, now: now
            )
        case .free(let interval, let label):
            return SecretaryReply.free(agenda(in: interval, context: context), in: interval, label: label, emptyNote: emptyNote, now: now)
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
        items(in: interval, context: context).map {
            AgendaItem(title: $0.title, start: $0.start, end: $0.end, modeRaw: PlanMode.personal.rawValue,
                       kindRaw: EventKind.event.rawValue, isAllDay: $0.isAllDay)
        }
    }

    static func items(in interval: DateInterval, context: ModelContext) -> [CalendarItem] {
        CalendarSpaces.shared.items(
            in: interval, legacy: (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? [], filter: .general
        )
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
        openTasks(context: context).map { SecretaryReply.Task(title: $0.title, deadline: $0.deadline) }
    }

    static func openTasks(context: ModelContext) -> [PlanTask] {
        ((try? context.fetch(FetchDescriptor<PlanTask>(predicate: #Predicate { !$0.isDone }))) ?? [])
            .filter { $0.deletedAt == nil }
    }

    /// La 2.0 ya no recoge mensajes ni correo: se dice claro en vez de contestar con la agenda.
    private static func messages() -> String {
        "Planaby ya no lee tus mensajes ni tu correo. Mira en cada app."
    }
}
