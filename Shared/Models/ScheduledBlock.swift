import Foundation
import SwiftData

/// Un bloque de concentración de una tarea, guardado como evento en el calendario de su espacio.
/// El evento manda: si ya no está en el calendario, este registro se olvida.
@Model
final class ScheduledBlock {
    var uid: UUID = UUID()
    /// `PlanTask.uid` (sin relación de SwiftData: el esquema de la 1.2 no cambia).
    var taskUID: UUID = UUID()
    /// `eventIdentifier` de EventKit.
    var eventID: String = ""
    var start: Date = Date.now
    var end: Date = Date.now
    var created: Date = Date.now

    init(taskUID: UUID, eventID: String, start: Date, end: Date) {
        self.taskUID = taskUID
        self.eventID = eventID
        self.start = start
        self.end = end
    }

    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}
