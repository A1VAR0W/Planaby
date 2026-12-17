import Foundation
import SwiftData

/// Los dos planes de Planaby. En modo Normal se silencian los recordatorios de Trabajo;
/// en modo Trabajo suenan los de ambos.
enum PlanMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case work, personal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: "Trabajo"
        case .personal: "Normal"
        }
    }

    var symbol: String {
        switch self {
        case .work: "briefcase.fill"
        case .personal: "house.fill"
        }
    }

    /// Qué planes se ven y avisan en este modo.
    var visibleModes: Set<PlanMode> {
        switch self {
        case .work: [.work, .personal]
        case .personal: [.personal]
        }
    }
}

enum EventKind: String, Codable, Sendable {
    /// Cita con hora fija.
    case event
    /// Bloque de trabajo repartido por el planificador para una tarea.
    case workBlock
    /// Hábito recurrente.
    case habit

    var symbol: String {
        switch self {
        case .event: "calendar"
        case .workBlock: "square.stack.3d.up.fill"
        case .habit: "repeat"
        }
    }
}

enum Recurrence: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, daily, weekdays, weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "No se repite"
        case .daily: "Cada día"
        case .weekdays: "De lunes a viernes"
        case .weekly: "Cada semana"
        }
    }
}

@Model
final class CalendarEvent {
    var title: String
    var notes: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var modeRaw: String
    var kindRaw: String
    var recurrenceRaw: String
    /// Minutos de antelación del recordatorio; nil = sin aviso.
    var reminderMinutes: Int?
    var task: PlanTask?
    // 2.0: lo de un espacio «Solo en Planaby» vive aquí (solo se añaden campos).
    /// Identificador estable: lo usan editar, borrar y los bloques (`planaby:<uid>`).
    var uid: UUID? = nil
    /// El espacio donde vive. nil: el primero de su plan.
    var spaceID: UUID? = nil
    /// La repetición completa (días de la semana, cada mes…). nil: la de la 1.2.
    var ruleData: Data? = nil
    /// Días saltados de una rutina («solo este día»), al principio del día.
    var skippedDays: [Date] = []
    var updatedAt: Date? = nil

    init(
        title: String, notes: String = "", start: Date, end: Date, isAllDay: Bool = false,
        mode: PlanMode, kind: EventKind, recurrence: Recurrence = .none, reminderMinutes: Int? = nil
    ) {
        self.title = title
        self.notes = notes
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        modeRaw = mode.rawValue
        kindRaw = kind.rawValue
        recurrenceRaw = recurrence.rawValue
        self.reminderMinutes = reminderMinutes
        uid = UUID()
        updatedAt = .now
    }

    /// La repetición, la guardada en la 2.0 o la de la 1.2. Al cambiarla, la 1.2 se queda con la
    /// más parecida (o ninguna) para lo que aún va por planes.
    var rule: RoutineRule? {
        get {
            if let ruleData, let rule = try? JSONDecoder().decode(RoutineRule.self, from: ruleData) { return rule }
            return RoutineRule(recurrence, start: start)
        }
        set {
            ruleData = newValue.flatMap { try? JSONEncoder().encode($0) }
            recurrenceRaw = (newValue.map { $0.legacy ?? .none } ?? .none).rawValue
        }
    }

    var mode: PlanMode {
        get { PlanMode(rawValue: modeRaw) ?? .personal }
        set { modeRaw = newValue.rawValue }
    }

    var kind: EventKind {
        get { EventKind(rawValue: kindRaw) ?? .event }
        set { kindRaw = newValue.rawValue }
    }

    var recurrence: Recurrence {
        get { Recurrence(rawValue: recurrenceRaw) ?? .none }
        set { recurrenceRaw = newValue.rawValue }
    }

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Apariciones del evento dentro de un intervalo, teniendo en cuenta la repetición y los días saltados.
    func occurrences(in interval: DateInterval, calendar: Calendar = .current) -> [DateInterval] {
        let all = if let ruleData, let rule = try? JSONDecoder().decode(RoutineRule.self, from: ruleData) {
            rule.occurrences(start: start, duration: duration, in: interval, calendar: calendar)
        } else {
            Recurrence.occurrences(start: start, duration: duration, recurrence: recurrence, in: interval, calendar: calendar)
        }
        guard !skippedDays.isEmpty else { return all }
        let skipped = Set(skippedDays.map { calendar.startOfDay(for: $0) })
        return all.filter { !skipped.contains(calendar.startOfDay(for: $0.start)) }
    }
}

@Model
final class PlanTask {
    var title: String
    var modeRaw: String
    var deadline: Date
    var estimatedMinutes: Int
    /// 0 baja, 1 media, 2 alta.
    var priority: Int
    var isDone: Bool
    var created: Date
    /// 1 mecánica … 5 muy exigente.
    var difficulty: Int = 3
    /// Notas y pasos (los que propone la IA al estimar).
    var notes: String = ""
    var completedAt: Date?
    /// Identificador estable (las sesiones lo guardan en vez del título). Se rellena al abrir
    /// la app en las tareas antiguas.
    var uid: UUID? = nil
    /// El siguiente paso concreto, para retomar o «Empezar ahora».
    var nextStep: String = ""
    /// Atascada: qué la bloquea y desde cuándo (vacío si no lo está).
    var blockedNote: String = ""
    var blockedAt: Date? = nil
    /// 2.0: con tiempo de concentración, Planaby reparte bloques en el calendario de su espacio.
    /// Sin él, solo fecha límite.
    var schedulesBlocks: Bool = false
    /// `CalendarSpace.id`. nil: el primer espacio de su plan.
    var spaceID: UUID? = nil
    /// Para sincronizar más adelante (fase 7): último cambio y borrado suave.
    var updatedAt: Date? = nil
    var deletedAt: Date? = nil
    @Relationship(deleteRule: .cascade, inverse: \CalendarEvent.task)
    var blocks: [CalendarEvent] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskAttachment.task)
    var attachments: [TaskAttachment] = []

    init(
        title: String, mode: PlanMode, deadline: Date, estimatedMinutes: Int, priority: Int,
        difficulty: Int = 3, notes: String = ""
    ) {
        self.title = title
        modeRaw = mode.rawValue
        self.deadline = deadline
        self.estimatedMinutes = estimatedMinutes
        self.priority = priority
        self.difficulty = difficulty
        self.notes = notes
        isDone = false
        created = .now
        uid = UUID()
    }

    /// El identificador estable, creándolo si la tarea es anterior a que existiera.
    var stableID: UUID {
        if let uid { return uid }
        let new = UUID()
        uid = new
        return new
    }

    var isBlocked: Bool { blockedAt != nil }

    /// El primer paso que se puede hacer ya: el guardado o el primero de las notas.
    var firstStep: String? {
        let saved = nextStep.trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty { return saved }
        return notes.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line in String(line.drop { character in "-•*0123456789.) ".contains(character) }) }
            .first { $0.count >= 4 }
    }

    func setDone(_ done: Bool) {
        isDone = done
        completedAt = done ? .now : nil
    }

    var mode: PlanMode {
        get { PlanMode(rawValue: modeRaw) ?? .work }
        set { modeRaw = newValue.rawValue }
    }

    var scheduledMinutes: Int {
        blocks.reduce(0) { $0 + Int($1.duration / 60) }
    }

    /// Minutos de bloques que ya han terminado.
    var completedMinutes: Int {
        blocks.filter { $0.end <= .now }.reduce(0) { $0 + Int($1.duration / 60) }
    }
}

enum AttachmentKind: String, Codable, Sendable {
    case image, pdf, text, other

    var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .text: "doc.text"
        case .other: "doc"
        }
    }
}

/// Captura o archivo de una tarea. El fichero vive en la carpeta de adjuntos de la app;
/// aquí se guarda su nombre y el texto extraído (OCR o PDF) para estimar la complejidad.
@Model
final class TaskAttachment {
    var name: String
    var kindRaw: String
    var fileName: String
    var extractedText: String
    var created: Date
    var task: PlanTask?
    // Desde la 2.0: de una nota, y con identificador para sincronizar.
    var note: Note? = nil
    var uid: UUID? = nil
    var updatedAt: Date? = nil

    init(name: String, kind: AttachmentKind, fileName: String, extractedText: String) {
        self.name = name
        kindRaw = kind.rawValue
        self.fileName = fileName
        self.extractedText = extractedText
        created = .now
        uid = UUID()
        updatedAt = .now
    }

    var kind: AttachmentKind { AttachmentKind(rawValue: kindRaw) ?? .other }
}

/// Una nota: suelta, o unida a una tarea (`taskUID`) o a un evento (`eventID`: el `eventIdentifier`
/// de EventKit o «planaby:<uid>»). Con sus adjuntos (fotos con el texto leído, PDF).
@Model
final class Note {
    var uid: UUID = UUID()
    var title: String = ""
    var body: String = ""
    var isPinned: Bool = false
    var spaceID: UUID? = nil
    var taskUID: UUID? = nil
    var eventID: String? = nil
    var created: Date = Date.now
    var updatedAt: Date = Date.now
    /// Borrada: se guarda la marca para que al sincronizar no vuelva.
    var deletedAt: Date? = nil
    @Relationship(deleteRule: .cascade, inverse: \TaskAttachment.note)
    var attachments: [TaskAttachment] = []

    init(title: String = "", body: String = "", spaceID: UUID? = nil, taskUID: UUID? = nil, eventID: String? = nil) {
        self.title = title
        self.body = body
        self.spaceID = spaceID
        self.taskUID = taskUID
        self.eventID = eventID
    }

    /// El título, o la primera línea del texto si no tiene.
    var heading: String {
        let own = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        let first = body.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return first.isEmpty ? "Nota sin título" : first
    }
}

extension Recurrence {
    /// Las veces que algo que empieza en `start` y dura `duration` cae dentro de `interval`.
    static func occurrences(
        start: Date, duration: TimeInterval, recurrence: Recurrence, in interval: DateInterval, calendar: Calendar = .current
    ) -> [DateInterval] {
        let length = max(0, duration)
        guard recurrence != .none else {

            let own = DateInterval(start: start, duration: length)
            return own.intersects(interval) ? [own] : []
        }

        var result: [DateInterval] = []
        let startDay = calendar.startOfDay(for: max(start, interval.start.addingTimeInterval(-length)))
        let time = calendar.dateComponents([.hour, .minute], from: start)
        let originalWeekday = calendar.component(.weekday, from: start)
        var day = startDay
        while day <= interval.end {
            let weekday = calendar.component(.weekday, from: day)
            let matches = switch recurrence {
            case .none: false
            case .daily: true
            case .weekdays: (2...6).contains(weekday)
            case .weekly: weekday == originalWeekday
            }
            if matches,
               let occurrenceStart = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day),
               occurrenceStart >= start {
                let occurrence = DateInterval(start: occurrenceStart, duration: length)
                if occurrence.intersects(interval) { result.append(occurrence) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }
}
