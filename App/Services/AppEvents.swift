import EventKit
import Foundation
import SwiftData

/// Lo que se guarda solo en Planaby (los espacios sin calendario del iPhone): crear, cambiar y
/// borrar, con rutinas, «solo este día» y «este y los siguientes» como en el Calendario del iPhone.
/// Vive en `CalendarEvent`, la misma tabla de la 1.2. No sale del iPhone (hasta la sincronización
/// de la fase 7, la copia de seguridad es su única copia) y sus avisos los da Planaby.
@MainActor
enum AppEvents {
    /// `ScheduledBlock.eventID` de un bloque guardado en Planaby.
    /// Las rutinas de un modo no salen en sus días libres (vacaciones, festivos, un día suelto).
    /// Lo puesto a mano para ese día sí; lo de Outlook no pasa por aquí.
    static func occurrences(of event: CalendarEvent, in range: DateInterval) -> [DateInterval] {
        let all = event.occurrences(in: range)
        guard event.spaceID != nil, event.recurrence != .none || event.ruleData != nil else { return all }
        let rules = ModeController.shared.availability(for: event.mode)
        guard rules.dates != nil else { return all }
        return all.filter { !rules.isDayOff($0.start) }
    }

    static let blockPrefix = "planaby:"

    static func blockID(_ event: CalendarEvent) -> String {
        event.uid.map { blockPrefix + $0.uuidString } ?? ""
    }

    static func uid(fromBlockID id: String) -> UUID? {
        id.hasPrefix(blockPrefix) ? UUID(uuidString: String(id.dropFirst(blockPrefix.count))) : nil
    }

    private static var context: ModelContext { PlanabyStore.container.mainContext }

    /// Los eventos de la 1.2 sin identificador lo reciben, para poder editarlos.
    static func prepare(context: ModelContext) {
        let missing = ((try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []).filter { $0.uid == nil }
        guard !missing.isEmpty else { return }
        for event in missing { event.uid = UUID() }
        try? context.save()
    }

    static func create(_ draft: EventStoreWriter.Draft, in spaceID: UUID) throws {
        let event = CalendarEvent(title: "", start: draft.start, end: draft.end, mode: .personal, kind: .event)
        try apply(draft, to: event, spaceID: spaceID)
        context.insert(event)
        try finish()
    }

    static func draft(for item: CalendarItem) throws -> EventStoreWriter.Draft {
        let (event, occurrence) = try resolve(item)
        return EventStoreWriter.Draft(
            // La duración de ese día: una rutina puede durar distinto según el día.
            title: event.title, notes: event.notes, start: occurrence, end: occurrence.addingTimeInterval(max(0, item.end.timeIntervalSince(item.start))),
            isAllDay: event.isAllDay, calendarID: CalendarSpaces.shared.space(of: event)?.storeID,
            rule: event.rule, alarmMinutes: event.reminderMinutes
        )
    }

    static func update(_ item: CalendarItem, to draft: EventStoreWriter.Draft, span: EKSpan) throws {
        let (event, occurrence) = try resolve(item)
        let whole = event.rule == nil || (span == .futureEvents && isFirst(occurrence, of: event))

        // A un espacio del iPhone: se crea allí y deja de estar aquí (desde este día).
        guard let spaceID = SpaceSet.planabySpaceID(draft.calendarID) else {
            try EventStoreWriter.create(draft)
            if whole {
                context.delete(event)
            } else if span == .thisEvent {
                event.skippedDays.append(Calendar.current.startOfDay(for: occurrence))
            } else {
                stop(event, before: occurrence)
            }
            try finish()
            return
        }
        if whole {
            try apply(draft, to: event, spaceID: spaceID)
        } else {
            // Solo este día: se salta en la rutina y queda suelto. Este y los siguientes: la rutina
            // acaba el día antes y sigue otra nueva con los cambios.
            var copy = draft
            if span == .thisEvent {
                event.skippedDays.append(Calendar.current.startOfDay(for: occurrence))
                event.updatedAt = .now
                copy.rule = nil
            } else {
                stop(event, before: occurrence)
            }
            let next = CalendarEvent(title: "", start: copy.start, end: copy.end, mode: event.mode, kind: event.kind)
            try apply(copy, to: next, spaceID: spaceID)
            context.insert(next)
        }
        try finish()
    }

    static func delete(_ item: CalendarItem, span: EKSpan) throws {
        let (event, occurrence) = try resolve(item)
        if event.rule == nil || (span == .futureEvents && isFirst(occurrence, of: event)) {
            context.delete(event)
        } else if span == .thisEvent {
            event.skippedDays.append(Calendar.current.startOfDay(for: occurrence))
            event.updatedAt = .now
        } else {
            stop(event, before: occurrence)
        }
        try finish()
    }

    private static func resolve(_ item: CalendarItem) throws -> (CalendarEvent, Date) {
        guard case .planaby(let uid, let occurrence) = item.source else { throw EventStoreWriter.WriteError.readOnly }
        guard let event = ((try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []).first(where: { $0.uid == uid }) else {
            throw EventStoreWriter.WriteError.missing
        }
        return (event, occurrence)
    }

    private static func apply(_ draft: EventStoreWriter.Draft, to event: CalendarEvent, spaceID: UUID) throws {
        guard let space = CalendarSpaces.shared.spaceSet.spaces.first(where: { $0.id == spaceID }) else {
            throw EventStoreWriter.WriteError.missing
        }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        event.title = title.isEmpty ? "Sin título" : title
        event.notes = draft.notes
        event.isAllDay = draft.isAllDay
        event.start = draft.start
        event.end = max(draft.end, draft.isAllDay ? draft.start : draft.start.addingTimeInterval(15 * 60))
        event.rule = draft.rule
        event.reminderMinutes = draft.alarmMinutes
        event.spaceID = spaceID
        event.mode = space.mode
        event.updatedAt = .now
    }

    /// No hay ninguna repetición antes de esta.
    private static func isFirst(_ occurrence: Date, of event: CalendarEvent) -> Bool {
        guard occurrence > event.start else { return true }
        return !event.occurrences(in: DateInterval(start: event.start, end: occurrence)).contains { $0.start < occurrence }
    }

    /// La rutina acaba el día antes de `occurrence`.
    private static func stop(_ event: CalendarEvent, before occurrence: Date) {
        let calendar = Calendar.current
        var rule = event.rule
        rule?.end = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: occurrence))
        event.rule = rule
        event.updatedAt = .now
    }

    private static func finish() throws {
        try context.save()
        ReminderScheduler.shared.reschedule()
        ExternalCalendars.shared.noteChange()
    }
}
