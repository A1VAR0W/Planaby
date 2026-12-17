import Foundation
import Observation
import SwiftData

/// Pone al día los bloques de concentración de las tareas en su espacio (su calendario del iPhone o
/// Planaby). Lo que
/// decide está en `FocusBlocks` (lógica pura); aquí solo se lee, se escribe y se recuerda.
@MainActor
enum FocusBlockScheduler {
    static let blockReminder = 5

    /// Tareas cuyo calendario ya no se puede usar y lo que falta por colocar. Lo enseña la pestaña
    /// Tareas; observable para que se vea al momento.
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

    /// Un bloque es un rato para hacer la tarea, no la tarea: «Realizar «Informe»».
    static func blockTitle(_ task: String?) -> String {
        let name = (task ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Realizar una tarea" : "Realizar «\(name)»"
    }

    static func run(context: ModelContext, now: Date = .now) {
        let external = ExternalCalendars.shared
        // Sin permiso no se ve el calendario del iPhone: solo se reparte lo de los espacios de Planaby.
        let sees = external.isAuthorized
        let spaces = CalendarSpaces.shared
        let store = external.store
        let appEvents = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        let appByUID = Dictionary(appEvents.compactMap { event in event.uid.map { ($0, event) } }, uniquingKeysWith: { first, _ in first })

        // Donde estén, manda lo guardado: un bloque borrado o movido (en el iPhone, en Google o en
        // Planaby) se respeta.
        var live: [ScheduledBlock] = []
        // Dónde está cada bloque y cómo se llama: si su tarea cambia de espacio o de nombre, se rehace.
        var placed: [String: (home: String?, title: String)] = [:]
        for block in (try? context.fetch(FetchDescriptor<ScheduledBlock>())) ?? [] {
            let interval: DateInterval?
            if let uid = AppEvents.uid(fromBlockID: block.eventID) {
                let event = appByUID[uid]
                interval = event.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
                if let event { placed[block.eventID] = (event.spaceID.map { CalendarSpace.planabyPrefix + $0.uuidString }, event.title) }
            } else if sees {
                let event = store.event(withIdentifier: block.eventID)
                interval = event.map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
                if let event { placed[block.eventID] = (event.calendar?.calendarIdentifier, event.title ?? "") }
            } else {
                continue
            }
            guard let interval else {
                context.delete(block)
                continue
            }
            if block.start != interval.start { block.start = interval.start }
            if block.end != interval.end { block.end = interval.end }
            live.append(block)
        }

        let tasks = ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? [])
            .filter { $0.schedulesBlocks && !$0.isDone && $0.deletedAt == nil && $0.estimatedMinutes > 0 }
        var homes: [UUID: String] = [:]
        var homeless: Set<UUID> = []
        for task in tasks {
            if let id = spaces.blockCalendarID(spaceID: task.spaceID, mode: task.mode), sees || SpaceSet.planabySpaceID(id) != nil {
                homes[task.stableID] = id
            } else {
                homeless.insert(task.stableID)
            }
        }
        status.homeless = sees ? homeless : []

        let byID = Dictionary(tasks.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first })
        // Lo que aún no ha empezado y está en otro espacio o con otro nombre: se quita y se vuelve a poner.
        let misplaced = Set(live.filter { block in
            guard block.start > now, let home = homes[block.taskUID], let task = byID[block.taskUID], let spot = placed[block.eventID] else { return false }
            return spot.home != home || spot.title != Self.blockTitle(task.title)
        }.map(\.eventID))

        let modes = ModeController.shared
        let needs = tasks.filter { homes[$0.stableID] != nil }.map { task in
            FocusBlocks.Need(
                taskID: task.stableID, deadline: task.deadline, minutes: task.estimatedMinutes, priority: task.priority,
                difficulty: task.difficulty, availability: modes.availability(for: task.mode), capGroup: task.mode.rawValue
            )
        }
        // Sin sitio no se puede recolocar: sus bloques se quedan como están.
        let existing = live.filter { !homeless.contains($0.taskUID) && !misplaced.contains($0.eventID) }.map {
            FocusBlocks.Block(id: $0.eventID, taskID: $0.taskUID, interval: $0.interval)
        }

        let horizon = min(needs.map(\.deadline).max() ?? now, now.addingTimeInterval(90 * 24 * 3600))
        let range = DateInterval(start: now, end: max(now, horizon))
        // Solo se apartan los bloques que se vuelven a repartir: los de tareas sin sitio siguen ocupando.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // El trayecto a la oficina también está ocupado, para cualquier modo.
        let commutes = PlanMode.allCases.flatMap { mode in
            let rules = modes.availability(for: mode)
            return (0...Int(range.duration / 86_400) + 1).flatMap { offset in
                calendar.date(byAdding: .day, value: offset, to: today).map { rules.commute(on: $0) } ?? []
            }
        }
        let busy = spaces.busyIntervals(in: range, excluding: Set(existing.map(\.id)).union(misplaced), legacy: appEvents) + commutes

        let profile = PersonalProfile.shared
        profile.refresh(context: context, now: now)
        var change = FocusBlocks.plan(needs, existing: existing, busy: busy, planner: profile.planner(), now: now)
        change.remove += misplaced.sorted()
        status.shortfalls = change.shortfalls
        guard !change.isEmpty else {
            try? context.save()
            return
        }

        let removed = Set(change.remove)
        let inPlanaby = change.create.filter { SpaceSet.planabySpaceID(homes[$0.itemID]) != nil }
        let inPhone = change.create.filter { SpaceSet.planabySpaceID(homes[$0.itemID]) == nil }

        // Lo de los espacios de Planaby: se quitan y se añaden aquí mismo.
        for id in change.remove {
            if let uid = AppEvents.uid(fromBlockID: id), let event = appByUID[uid] { context.delete(event) }
        }
        for block in inPlanaby {
            guard let spaceID = SpaceSet.planabySpaceID(homes[block.itemID]) else { continue }
            let task = byID[block.itemID]
            let event = CalendarEvent(
                title: Self.blockTitle(task?.title), notes: "Bloque de concentración de Planaby.", start: block.start, end: block.end,
                mode: task?.mode ?? .work, kind: .workBlock, reminderMinutes: blockReminder
            )
            event.spaceID = spaceID
            event.task = task
            context.insert(event)
            context.insert(ScheduledBlock(taskUID: block.itemID, eventID: AppEvents.blockID(event), start: block.start, end: block.end))
        }
        for block in live where removed.contains(block.eventID) && AppEvents.uid(fromBlockID: block.eventID) != nil {
            context.delete(block)
        }

        // Lo de los calendarios del iPhone: en un solo guardado.
        let phoneRemove = change.remove.filter { AppEvents.uid(fromBlockID: $0) == nil }
        if sees, !inPhone.isEmpty || !phoneRemove.isEmpty {
            let drafts = inPhone.map { block in
                EventStoreWriter.Draft(
                    title: Self.blockTitle(byID[block.itemID]?.title), notes: "Bloque de concentración de Planaby.",
                    start: block.start, end: block.end, calendarID: homes[block.itemID], alarmMinutes: blockReminder
                )
            }
            do {
                let ids = try EventStoreWriter.applyBlocks(create: drafts, remove: phoneRemove)
                for block in live where phoneRemove.contains(block.eventID) { context.delete(block) }
                for (block, id) in zip(inPhone, ids) where !id.isEmpty {
                    context.insert(ScheduledBlock(taskUID: block.itemID, eventID: id, start: block.start, end: block.end))
                }
                status.problem = nil
            } catch {
                // No se ha guardado nada en el calendario: se intentará al volver a abrir la app.
                status.problem = error.localizedDescription
            }
        } else {
            status.problem = nil
        }
        try? context.save()
        if !inPlanaby.isEmpty || change.remove.contains(where: { AppEvents.uid(fromBlockID: $0) != nil }) {
            ReminderScheduler.shared.reschedule()
        }
    }

    /// Los bloques de una tarea, del primero al último.
    static func blocks(of task: PlanTask, context: ModelContext) -> [ScheduledBlock] {
        let uid = task.stableID
        let descriptor = FetchDescriptor<ScheduledBlock>(predicate: #Predicate { $0.taskUID == uid }, sortBy: [SortDescriptor(\.start)])
        return (try? context.fetch(descriptor)) ?? []
    }
}
