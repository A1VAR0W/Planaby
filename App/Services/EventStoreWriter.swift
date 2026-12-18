import EventKit
import Foundation
import SwiftUI

/// El único sitio de la app que guarda o borra en el Calendario de iOS (CI lo comprueba). Antes de
/// cada cambio mira el evento tal y como está ahora: solo se escribe en la casa de un espacio y
/// nunca en el calendario de la empresa. Lo de un espacio «Solo en Planaby» lo pasa a `AppEvents`,
/// así las pantallas tienen una sola puerta.
@MainActor
enum EventStoreWriter {
    struct Draft: Equatable {
        var title = ""
        var notes = ""
        var start: Date
        var end: Date
        var isAllDay = false
        var calendarID: String?
        var rule: RoutineRule?
        /// La repetición se puede cambiar aquí: Planaby sabe escribirla igual que estaba.
        var ruleIsSimple = true
        /// Minutos de antelación del aviso; nil: sin aviso.
        var alarmMinutes: Int?
    }

    enum WriteError: LocalizedError {
        case readOnly, missing

        var errorDescription: String? {
            switch self {
            case .readOnly: "Ese calendario es solo para leer. Elige en Espacios dónde se guardan tus eventos."
            case .missing: "Ya no está en el calendario. Puede que se haya cambiado en otro dispositivo."
            }
        }
    }

    private static var store: EKEventStore { ExternalCalendars.shared.store }
    private static var spaces: CalendarSpaces { CalendarSpaces.shared }

    /// Un calendario nuevo para un espacio: en iCloud si hay (llega al Mac y al iPad), si no en el
    /// iPhone. Devuelve su identificador.
    static func createCalendar(title: String, colorHex: String) throws -> String {
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        calendar.cgColor = UIColor(Color(hex: colorHex)).cgColor
        let sources = store.sources
        calendar.source = sources.first { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud") }
            ?? store.defaultCalendarForNewEvents?.source
            ?? sources.first { $0.sourceType == .local }
        guard calendar.source != nil else { throw WriteError.readOnly }
        try store.saveCalendar(calendar, commit: true)
        ExternalCalendars.shared.noteChange()
        return calendar.calendarIdentifier
    }

    static func create(_ draft: Draft) throws {
        if let spaceID = SpaceSet.planabySpaceID(draft.calendarID) {
            try AppEvents.create(draft, in: spaceID)
            return
        }
        // iOS repite una rutina siempre a la misma hora: una rutina por cada hora distinta.
        if let rule = draft.rule, rule.frequency == .weekly, rule.times?.isEmpty == false {
            _ = try createAll(splitByTime(draft, rule: rule))
            return
        }
        guard let id = draft.calendarID, let calendar = store.calendar(withIdentifier: id), spaces.canWrite(calendar) else {
            throw WriteError.readOnly
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        apply(draft, to: event, rewritesRule: true, rewritesAlarm: true)
        try store.save(event, span: .thisEvent, commit: true)
        ExternalCalendars.shared.noteChange()
    }

    /// Cada grupo empieza el primer día suyo desde el inicio, a su hora.
    static func splitByTime(_ draft: Draft, rule: RoutineRule, calendar: Calendar = .current) -> [Draft] {
        let firstDay = calendar.startOfDay(for: draft.start)
        return rule.timeGroups(start: draft.start, duration: draft.end.timeIntervalSince(draft.start), calendar: calendar).compactMap { group in
            guard let day = (0..<7).lazy.compactMap({ calendar.date(byAdding: .day, value: $0, to: firstDay) })
                .first(where: { group.weekdays.contains(calendar.component(.weekday, from: $0)) }),
                  let start = calendar.date(byAdding: .minute, value: group.time.startMinute, to: day) else { return nil }
            var part = draft
            part.start = start
            part.end = start.addingTimeInterval(TimeInterval(group.time.minutes * 60))
            part.rule = RoutineRule(frequency: .weekly, interval: rule.interval, weekdays: group.weekdays, end: rule.end)
            return part
        }
    }

    /// Importar a un espacio: en uno «Solo en Planaby» uno a uno; en el iPhone, todos o ninguno.
    static func createMany(_ drafts: [Draft]) throws {
        guard let first = drafts.first else { return }
        if SpaceSet.planabySpaceID(first.calendarID) != nil {
            for draft in drafts { try create(draft) }
        } else {
            _ = try createAll(drafts)
        }
    }

    /// Varios eventos nuevos en un solo guardado (pasar la 1.2): o todos o ninguno.
    static func createAll(_ drafts: [Draft]) throws -> [String] {
        try applyBlocks(create: drafts, remove: [])
    }

    /// Bloques de concentración: se quitan y se crean en un solo guardado. Si algo falla no se
    /// guarda nada (ni medio reparto). Devuelve los identificadores de los creados, en orden.
    static func applyBlocks(create drafts: [Draft], remove ids: [String]) throws -> [String] {
        var created: [EKEvent] = []
        do {
            for id in ids {
                guard let event = store.event(withIdentifier: id) else { continue }
                guard spaces.canWrite(event.calendar) else { throw WriteError.readOnly }
                try store.remove(event, span: .thisEvent, commit: false)
            }
            for draft in drafts {
                guard let id = draft.calendarID, let calendar = store.calendar(withIdentifier: id), spaces.canWrite(calendar) else {
                    throw WriteError.readOnly
                }
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                apply(draft, to: event, rewritesRule: true, rewritesAlarm: true)
                try store.save(event, span: .thisEvent, commit: false)
                created.append(event)
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
        ExternalCalendars.shared.noteChange()
        return created.map { $0.eventIdentifier ?? "" }
    }

    /// `span`: `.thisEvent` cambia solo ese día de una rutina (iOS guarda la excepción) y
    /// `.futureEvents`, ese y los siguientes.
    static func update(_ item: CalendarItem, to draft: Draft, from original: Draft, span: EKSpan) throws {
        if case .planaby = item.source {
            try AppEvents.update(item, to: draft, span: span)
            return
        }
        let event = try resolve(item)
        // De un espacio del iPhone a uno de Planaby: se guarda allí y se quita del calendario.
        if let spaceID = SpaceSet.planabySpaceID(draft.calendarID) {
            try AppEvents.create(draft, in: spaceID)
            try store.remove(event, span: span, commit: true)
            ExternalCalendars.shared.noteChange()
            return
        }
        if let id = draft.calendarID, id != event.calendar?.calendarIdentifier {
            guard let target = store.calendar(withIdentifier: id), spaces.canWrite(target) else { throw WriteError.readOnly }
            event.calendar = target
        }
        // Solo si se ha cambiado: una repetición hecha en Google o en el iPhone se queda como estaba.
        apply(draft, to: event, rewritesRule: draft.rule != original.rule, rewritesAlarm: draft.alarmMinutes != original.alarmMinutes)
        try store.save(event, span: span, commit: true)
        ExternalCalendars.shared.noteChange()
    }

    /// Con `.thisEvent` en una rutina: saltar solo ese día.
    static func delete(_ item: CalendarItem, span: EKSpan) throws {
        if case .planaby = item.source {
            try AppEvents.delete(item, span: span)
            return
        }
        try store.remove(try resolve(item), span: span, commit: true)
        ExternalCalendars.shared.noteChange()
    }

    /// Lo que se abre en el editor, leído del calendario.
    static func draft(for item: CalendarItem) throws -> Draft {
        if case .planaby = item.source { return try AppEvents.draft(for: item) }
        let event = try resolve(item)
        let rules = event.recurrenceRules ?? []
        let simple = rules.count <= 1 && rules.allSatisfy { rule in
            rule.daysOfTheMonth == nil && rule.monthsOfTheYear == nil && rule.weeksOfTheYear == nil
                && rule.daysOfTheYear == nil && rule.setPositions == nil && (rule.recurrenceEnd?.occurrenceCount ?? 0) == 0
                && (rule.daysOfTheWeek ?? []).allSatisfy { $0.weekNumber == 0 }
        }
        return Draft(
            title: event.title ?? "", notes: event.notes ?? "", start: event.startDate, end: event.endDate,
            isAllDay: event.isAllDay, calendarID: event.calendar?.calendarIdentifier,
            rule: rules.first.map(routine), ruleIsSimple: simple,
            alarmMinutes: event.alarms?.first.flatMap { $0.absoluteDate == nil ? Int((-$0.relativeOffset / 60).rounded()) : nil }
        )
    }

    /// La repetición que se tocó, no la primera de la serie (`event(withIdentifier:)` da la primera).
    private static func resolve(_ item: CalendarItem) throws -> EKEvent {
        guard case .eventKit(let eventID, let occurrence) = item.source else { throw WriteError.readOnly }
        let predicate = store.predicateForEvents(
            withStart: occurrence.addingTimeInterval(-60), end: occurrence.addingTimeInterval(60), calendars: nil
        )
        let match = store.events(matching: predicate).first { $0.eventIdentifier == eventID && $0.startDate == occurrence }
            ?? store.event(withIdentifier: eventID).flatMap { $0.hasRecurrenceRules ? nil : $0 }
        guard let event = match else { throw WriteError.missing }
        guard spaces.canWrite(event.calendar) else { throw WriteError.readOnly }
        return event
    }

    private static func apply(_ draft: Draft, to event: EKEvent, rewritesRule: Bool, rewritesAlarm: Bool) {
        event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        event.notes = draft.notes.isEmpty ? nil : draft.notes
        event.isAllDay = draft.isAllDay
        event.startDate = draft.start
        event.endDate = max(draft.end, draft.isAllDay ? draft.start : draft.start.addingTimeInterval(15 * 60))
        if rewritesRule { event.recurrenceRules = draft.rule.map { [recurrence($0)] } }
        if rewritesAlarm { event.alarms = draft.alarmMinutes.map { [EKAlarm(relativeOffset: TimeInterval(-$0 * 60))] } }
    }

    static func recurrence(_ rule: RoutineRule) -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency = switch rule.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        let days = rule.frequency == .weekly && !rule.weekdays.isEmpty
            ? rule.weekdays.sorted().compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } }
            : nil
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: rule.interval, daysOfTheWeek: days, daysOfTheMonth: nil,
            monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil,
            end: rule.end.map { EKRecurrenceEnd(end: $0) }
        )
    }

    static func routine(_ rule: EKRecurrenceRule) -> RoutineRule {
        let frequency: RoutineRule.Frequency = switch rule.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        @unknown default: .daily
        }
        return RoutineRule(
            frequency: frequency, interval: rule.interval,
            weekdays: Set(rule.daysOfTheWeek?.map(\.dayOfTheWeek.rawValue) ?? []), end: rule.recurrenceEnd?.endDate
        )
    }
}
