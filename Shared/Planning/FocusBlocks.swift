import Foundation

/// Reparto de los bloques de concentración de las tareas: qué bloques se quedan, cuáles se crean y
/// cuáles se quitan. Lógica pura: no lee ni escribe el calendario.
///
/// - Un bloque futuro que sigue cabiendo se queda donde está (no se mueve nada sin motivo).
/// - Se quita si ahora coincide con algo, si pasa de la fecha límite, si sobra porque la tarea
///   necesita menos o si la tarea está hecha o ya no existe.
/// - Lo que falta se coloca con `WorkloadPlanner` en los huecos libres.
/// - Con todo en su sitio no cambia nada: volver a calcular no escribe otra vez.
enum FocusBlocks {
    struct Need: Sendable {
        let taskID: UUID
        let deadline: Date
        /// Tiempo de concentración total de la tarea (lo ya hecho incluido).
        let minutes: Int
        var priority = 1
        var difficulty = 3
        let availability: Availability
        /// Las tareas del mismo grupo comparten el tope diario.
        let capGroup: String
    }

    struct Block: Equatable, Sendable {
        /// `eventIdentifier` del evento.
        let id: String
        let taskID: UUID
        let interval: DateInterval

        var minutes: Int { Int(interval.duration / 60) }
    }

    struct Change: Equatable, Sendable {
        var create: [PlannedBlock] = []
        /// Identificadores de los eventos que se quitan.
        var remove: [String] = []
        /// Minutos que no caben antes de la fecha límite, por tarea.
        var shortfalls: [UUID: Int] = [:]

        var isEmpty: Bool { create.isEmpty && remove.isEmpty }
    }

    /// `needs`: solo las tareas pendientes con tiempo de concentración. `busy`: lo ocupado en los
    /// calendarios, sin los propios bloques.
    static func plan(
        _ needs: [Need], existing: [Block], busy: [DateInterval], planner: WorkloadPlanner, now: Date
    ) -> Change {
        var change = Change()
        let wanted = Dictionary(needs.map { ($0.taskID, $0) }, uniquingKeysWith: { first, _ in first })
        var kept: [Block] = []
        var done: [UUID: Int] = [:]

        for block in existing.sorted(by: { $0.interval.start < $1.interval.start }) {
            // Lo empezado es historia: cuenta como hecho y no se toca.
            if block.interval.start <= now {
                done[block.taskID, default: 0] += block.minutes
                continue
            }
            guard let need = wanted[block.taskID] else {
                change.remove.append(block.id)
                continue
            }
            let used = done[need.taskID, default: 0] + kept.filter { $0.taskID == need.taskID }.reduce(0) { $0 + $1.minutes }
            let clashes = busy.contains { $0.start < block.interval.end && block.interval.start < $0.end }
            // En un día que ahora es libre (vacaciones, festivo) se recoloca. Un bloque movido a mano
            // a otra hora de un día de trabajo se respeta.
            let outside = need.availability.windows(on: block.interval.start, calendar: planner.calendar).isEmpty
            if clashes || outside || block.interval.end > need.deadline || used + block.minutes > need.minutes {
                change.remove.append(block.id)
            } else {
                kept.append(block)
            }
        }

        var used: [String: Int] = [:]
        for block in kept {
            guard let need = wanted[block.taskID] else { continue }
            let key = WorkloadPlanner.capKey(group: need.capGroup, day: planner.calendar.startOfDay(for: block.interval.start))
            used[key, default: 0] += block.minutes
        }

        let items = needs.compactMap { need -> WorkItem? in
            let placed = done[need.taskID, default: 0] + kept.filter { $0.taskID == need.taskID }.reduce(0) { $0 + $1.minutes }
            let remaining = need.minutes - placed
            // Menos que un paso del planificador no merece un bloque.
            guard remaining >= planner.granularity else { return nil }
            return WorkItem(
                id: need.taskID, deadline: need.deadline, minutes: remaining, priority: need.priority,
                availability: need.availability, capGroup: need.capGroup, difficulty: need.difficulty
            )
        }
        guard !items.isEmpty else { return change }
        let result = planner.plan(items, busy: busy + kept.map(\.interval), from: now, used: used)
        change.create = result.blocks
        change.shortfalls = result.shortfalls
        return change
    }
}
