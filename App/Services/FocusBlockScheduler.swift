import Foundation
import Observation
import SwiftData

/// Pone al día los bloques de concentración de las tareas en el calendario de su espacio. Lo que
/// decide está en `FocusBlocks` (lógica pura); aquí solo se lee, se escribe y se recuerda.
@MainActor
enum FocusBlockScheduler {
    static let blockReminder = 5

    /// Tareas con tiempo de concentración que no tienen dónde guardar sus bloques, y lo que falta
    /// por colocar. Lo enseña la pestaña Tareas.
    /// Lo que la pantalla enseña de cada tarea; observable para que se vea al momento.
    @MainActor @Observable final class Status {
        var homeless: Set<UUID> = []
        var shortfalls: [UUID: Int] = [:]
        /// El último guardado en el calendario falló (se reintenta al volver a la app).
        var problem: String?
    }

    static let status = Status()
    static var homeless: Set<UUID> { status.homeless }
    static var shortfalls: [UUID: Int] { status.shortfalls }

    static func run(context: ModelContext, now: Date = .now) {
        let external = ExternalCalendars.shared
        guard external.isAuthorized else { return }
        let spaces = CalendarSpaces.shared
        let store = external.store

        // El calendario manda: un bloque borrado o movido en el iPhone o en Google se respeta.
        var live: [ScheduledBlock] = []
        for block in (try? context.fetch(FetchDescriptor<ScheduledBlock>())) ?? [] {
            guard let event = store.event(withIdentifier: block.eventID) else {
                context.delete(block)
                continue
            }
            if block.start != event.startDate { block.start = event.startDate }
            if block.end != event.endDate { block.end = event.endDate }
            live.append(block)
        }

        let tasks = ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? [])
            .filter { $0.schedulesBlocks && !$0.isDone && $0.deletedAt == nil && $0.estimatedMinutes > 0 }
        var homes: [UUID: String] = [:]
        var homeless: Set<UUID> = []
        for task in tasks {
            if let id = spaces.blockCalendarID(spaceID: task.spaceID, mode: task.mode) {
                homes[task.stableID] = id
            } else {
                homeless.insert(task.stableID)
            }
        }
        status.homeless = homeless

        let modes = ModeController.shared
        let needs = tasks.filter { homes[$0.stableID] != nil }.map { task in
            FocusBlocks.Need(
                taskID: task.stableID, deadline: task.deadline, minutes: task.estimatedMinutes, priority: task.priority,
                difficulty: task.difficulty, availability: modes.availability(for: task.mode), capGroup: task.mode.rawValue
            )
        }
        // Sin casa no se puede recolocar: sus bloques se quedan como están.
        let existing = live.filter { !homeless.contains($0.taskUID) }.map {
            FocusBlocks.Block(id: $0.eventID, taskID: $0.taskUID, interval: $0.interval)
        }

        let horizon = min(needs.map(\.deadline).max() ?? now, now.addingTimeInterval(90 * 24 * 3600))
        let range = DateInterval(start: now, end: max(now, horizon))
        let legacy = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        // Solo se apartan los bloques que se vuelven a repartir: los de tareas sin casa siguen ocupando.
        let busy = spaces.busyIntervals(in: range, excluding: Set(existing.map(\.id)), legacy: legacy)

        let profile = PersonalProfile.shared
        profile.refresh(context: context, now: now)
        let change = FocusBlocks.plan(needs, existing: existing, busy: busy, planner: profile.planner(), now: now)
        status.shortfalls = change.shortfalls
        guard !change.isEmpty else {
            try? context.save()
            return
        }

        let titles = Dictionary(tasks.map { ($0.stableID, $0.title) }, uniquingKeysWith: { first, _ in first })
        let drafts = change.create.map { block in
            EventStoreWriter.Draft(
                title: titles[block.itemID] ?? "Concentración", notes: "Bloque de concentración de Planaby.",
                start: block.start, end: block.end, calendarID: homes[block.itemID], alarmMinutes: blockReminder
            )
        }
        do {
            let ids = try EventStoreWriter.applyBlocks(create: drafts, remove: change.remove)
            let removed = Set(change.remove)
            for block in live where removed.contains(block.eventID) { context.delete(block) }
            for (block, id) in zip(change.create, ids) where !id.isEmpty {
                context.insert(ScheduledBlock(taskUID: block.itemID, eventID: id, start: block.start, end: block.end))
            }
            status.problem = nil
        } catch {
            // No se ha guardado nada en el calendario: se intentará al volver a abrir la app.
            status.problem = error.localizedDescription
        }
        try? context.save()
    }

    /// Los bloques de una tarea, del primero al último.
    static func blocks(of task: PlanTask, context: ModelContext) -> [ScheduledBlock] {
        let uid = task.stableID
        let descriptor = FetchDescriptor<ScheduledBlock>(predicate: #Predicate { $0.taskUID == uid }, sortBy: [SortDescriptor(\.start)])
        return (try? context.fetch(descriptor)) ?? []
    }
}
