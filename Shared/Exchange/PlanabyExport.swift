import Foundation

/// Lo que Planaby exporta para leerlo, guardarlo o pasárselo a otra IA: JSON con fechas ISO y un
/// resumen en Markdown. El formato está en docs/FORMATO.md.
struct PlanabyExport: Codable, Equatable {
    var format = "planaby.export/1"
    var exported: Date
    var spaces: [Space]
    var tasks: [TaskItem]
    var notes: [NoteItem]
    /// El horario de cada modo («work», «personal»).
    var schedules: [String: Availability]

    struct Space: Codable, Equatable {
        var id: UUID
        var name: String
        var mode: String
    }

    struct TaskItem: Codable, Equatable {
        var id: UUID
        var title: String
        var space: String?
        var deadline: Date
        /// Con concentración: los minutos que Planaby reparte en bloques. nil: solo fecha límite.
        var focusMinutes: Int?
        /// «baja», «media» o «alta».
        var priority: String
        var done: Bool
        var notes: String
    }

    struct NoteItem: Codable, Equatable {
        var id: UUID
        var title: String
        var body: String
        var space: String?
        var task: UUID?
        var pinned: Bool
        var updated: Date
        var attachments: [Attachment]
    }

    struct Attachment: Codable, Equatable {
        var name: String
        /// «image», «pdf», «text» u «other».
        var kind: String
        /// El texto leído en el iPhone (OCR o PDF).
        var text: String
    }

    init(tasks: [PlanTask], notes: [Note], spaces: [Space], schedules: [String: Availability], now: Date = .now) {
        let names = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        exported = now
        self.spaces = spaces
        self.schedules = schedules
        self.tasks = tasks.filter { $0.deletedAt == nil }.sorted { ($0.isDone ? 1 : 0, $0.deadline) < ($1.isDone ? 1 : 0, $1.deadline) }.map { task in
            TaskItem(
                id: task.stableID, title: task.title, space: task.spaceID.flatMap { names[$0] }, deadline: task.deadline,
                focusMinutes: task.schedulesBlocks ? task.estimatedMinutes : nil,
                priority: ["baja", "media", "alta"][min(max(task.priority, 0), 2)], done: task.isDone, notes: task.notes
            )
        }
        let live = notes.filter { $0.deletedAt == nil }
        self.notes = (live.filter(\.isPinned) + live.filter { !$0.isPinned }).map { note in
            NoteItem(
                id: note.uid, title: note.heading, body: note.body, space: note.spaceID.flatMap { names[$0] }, task: note.taskUID,
                pinned: note.isPinned, updated: note.updatedAt,
                attachments: note.attachments.sorted { $0.created < $1.created }.map { Attachment(name: $0.name, kind: $0.kindRaw, text: $0.extractedText) }
            )
        }
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> PlanabyExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PlanabyExport.self, from: data)
    }

    // MARK: - Markdown

    func markdown(calendar: Calendar = .current) -> String {
        var lines = ["# Planaby · \(Self.day(exported, calendar: calendar))", ""]
        let open = tasks.filter { !$0.done }
        lines.append("## Tareas pendientes")
        if open.isEmpty { lines.append("", "Ninguna.") }
        for group in Self.grouped(open.map { ($0.space, $0) }) {
            lines.append("", "### \(group.name)")
            for task in group.items {
                var parts = ["hasta el \(Self.day(task.deadline, calendar: calendar)) a las \(Self.time(task.deadline, calendar: calendar))"]
                if let minutes = task.focusMinutes { parts.append("\(Self.duration(minutes)) de concentración") }
                parts.append("prioridad \(task.priority)")
                lines.append("- [ ] \(task.title) · \(parts.joined(separator: " · "))")
                if !task.notes.isEmpty { lines.append(contentsOf: task.notes.split(separator: "\n", omittingEmptySubsequences: false).map { "  \($0)" }) }
            }
        }
        let done = tasks.filter(\.done)
        if !done.isEmpty {
            lines.append("", "## Hechas")
            lines.append(contentsOf: done.map { "- [x] \($0.title)" })
        }
        lines.append("", "## Notas")
        if notes.isEmpty { lines.append("", "Ninguna.") }
        let titles = Dictionary(tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for note in notes {
            lines.append("", Self.markdown(of: note, taskTitle: note.task.flatMap { titles[$0] }, level: 3))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Una nota sola, para compartirla.
    static func markdown(of note: NoteItem, taskTitle: String?, level: Int = 1) -> String {
        var lines = [String(repeating: "#", count: level) + " " + note.title]
        var about: [String] = []
        if let space = note.space { about.append(space) }
        if let taskTitle { about.append("tarea «\(taskTitle)»") }
        if note.pinned { about.append("fijada") }
        if !about.isEmpty { lines.append("", "_\(about.joined(separator: " · "))_") }
        let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty, body != note.title { lines.append("", body) }
        for file in note.attachments {
            let text = file.text.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("", "> Adjunto: \(file.name)" + (text.isEmpty ? "" : " — texto leído:"))
            lines.append(contentsOf: text.split(separator: "\n").map { "> \($0)" })
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Piezas

    private static func grouped<T>(_ items: [(String?, T)]) -> [(name: String, items: [T])] {
        var order: [String] = []
        var groups: [String: [T]] = [:]
        for (space, item) in items {
            let name = space ?? "Sin espacio"
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(item)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// «1 h 30 min», como en el resto de Planaby; nunca pasa a días.
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) h"
        default: return "\(hours) h \(rest) min"
        }
    }

    private static func day(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "es_ES"), calendar: calendar, timeZone: calendar.timeZone))
    }

    private static func time(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: "es_ES"), calendar: calendar, timeZone: calendar.timeZone))
    }
}

/// Compartir una nota desde su pantalla.
enum NoteExport {
    static func markdown(_ note: Note, taskTitle: String?) -> String {
        let item = PlanabyExport.NoteItem(
            id: note.uid, title: note.heading, body: note.body, space: nil, task: note.taskUID, pinned: note.isPinned,
            updated: note.updatedAt,
            attachments: note.attachments.sorted { $0.created < $1.created }.map { .init(name: $0.name, kind: $0.kindRaw, text: $0.extractedText) }
        )
        return PlanabyExport.markdown(of: item, taskTitle: taskTitle)
    }
}
