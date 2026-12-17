import Foundation
import SwiftData

/// Cambios del calendario que hace la persona. Se guarda una vez y se ponen al día los avisos; si
/// no se puede guardar, todo queda como estaba.
@MainActor
enum EventActions {
    static func save(_ context: ModelContext) -> Bool {
        do {
            try context.save()
        } catch {
            context.rollback()
            return false
        }
        ReminderScheduler.shared.reschedule()
        return true
    }

    static func move(_ event: CalendarEvent, to times: EventTimes, context: ModelContext) -> Bool {
        event.start = times.start
        event.end = times.end
        return save(context)
    }

    /// Un bloque para trabajar en la tarea. nil si no se ha podido guardar.
    static func addBlock(for task: PlanTask, at times: EventTimes, context: ModelContext) -> CalendarEvent? {
        let block = CalendarEvent(
            title: task.title, start: times.start, end: times.end, mode: task.mode, kind: .workBlock,
            reminderMinutes: PlanBuilder.blockReminder
        )
        context.insert(block)
        block.task = task
        return save(context) ? block : nil
    }

    static func delete(_ event: CalendarEvent, context: ModelContext) -> Bool {
        context.delete(event)
        return save(context)
    }
}

/// Acciones sobre tareas que tocan más de un sitio (bloques, adjuntos y avisos).
@MainActor
enum TaskActions {
    /// Marca la tarea como hecha y libera los bloques que aún no han empezado.
    static func complete(_ task: PlanTask, context: ModelContext, now: Date = .now) {
        task.setDone(true)
        for block in task.blocks where block.start > now {
            context.delete(block)
        }
        task.updatedAt = now
        try? context.save()
        ReminderScheduler.shared.reschedule()
        FocusBlockScheduler.run(context: context, now: now)
    }

    static func reopen(_ task: PlanTask, context: ModelContext) {
        task.setDone(false)
        task.updatedAt = .now
        try? context.save()
        FocusBlockScheduler.run(context: context)
    }

    /// Borra la tarea, sus bloques y los archivos adjuntos.
    static func delete(_ task: PlanTask, context: ModelContext) {
        task.attachments.forEach { AttachmentStore.delete($0.fileName) }
        context.delete(task)
        try? context.save()
        ReminderScheduler.shared.reschedule()
        // Sus bloques del calendario se quitan: ya no tienen tarea.
        FocusBlockScheduler.run(context: context)
    }
}
