import SwiftData
import SwiftUI

/// Crear o cambiar una tarea. Dos formas: solo fecha límite, o con tiempo de concentración que
/// Planaby reparte en bloques en el calendario de su espacio.
struct TaskEditor: View {
    enum Request: Identifiable {
        case new
        case edit(PlanTask)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let task): "\(task.persistentModelID.hashValue)"
            }
        }
    }

    let request: Request
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var deadline = TaskEditor.defaultDeadline()
    @State private var focus = false
    @State private var minutes = 60
    @State private var priority = 1
    @State private var spaceID: UUID?
    @State private var notes = ""
    @State private var confirmingDelete = false
    @State private var loaded = false
    @Query(sort: \Note.updatedAt, order: .reverse) private var allNotes: [Note]
    @State private var openNote: Note?

    private var task: PlanTask? {
        if case .edit(let task) = request { return task }
        return nil
    }

    private var spaces: [CalendarSpace] { CalendarSpaces.shared.spaceSet.spaces }

    var body: some View {
        Form {
            Section {
                TextField("Qué hay que hacer", text: $title)
                    .font(.headline)
                DatePicker("Fecha límite", selection: $deadline)
            }

            Section {
                Picker("Cómo", selection: $focus) {
                    Text("Solo fecha límite").tag(false)
                    Text("Con concentración").tag(true)
                }
                .pickerStyle(.segmented)
                if focus {
                    Stepper(value: $minutes, in: 15...6000, step: 15) {
                        LabeledContent("Tiempo total", value: FocusStats.format(TimeInterval(minutes * 60)))
                    }
                }
            } footer: {
                Text(focus
                     ? "Planaby lo reparte en bloques en tus huecos libres antes de la fecha límite, mirando todos tus calendarios. Si algo se cruza, el bloque se mueve solo."
                     : "Solo te avisa de la fecha límite. No ocupa tiempo en el calendario.")
            }

            Section {
                if !spaces.isEmpty {
                    Picker("Espacio", selection: $spaceID) {
                        ForEach(spaces) { space in
                            Text(space.name).tag(Optional(space.id))
                        }
                    }
                }
                // Su calendario del iPhone ya no se puede usar (borrado, o iOS no deja escribir).
                if focus, let space = spaces.first(where: { $0.id == spaceID }),
                   CalendarSpaces.shared.blockCalendarID(spaceID: space.id, mode: space.mode) == nil {
                    Label("El calendario de «\(space.name)» no se puede usar. Elige otro en Espacios.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.orange)
                }
                if focus, let problem = FocusBlockScheduler.status.problem {
                    Label("No se han podido guardar los bloques: \(problem)", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.orange)
                }
                Picker("Prioridad", selection: $priority) {
                    Text("Baja").tag(0)
                    Text("Media").tag(1)
                    Text("Alta").tag(2)
                }
            }

            Section {
                TextField("Pasos, enlaces, lo que necesites", text: $notes, axis: .vertical)
                    .lineLimit(3...10)
                if let task {
                    ForEach(allNotes.filter { task.uid != nil && $0.taskUID == task.uid && $0.deletedAt == nil }) { note in
                        Button { openNote = note } label: {
                            Label(note.heading, systemImage: note.attachments.isEmpty ? "note.text" : "paperclip")
                        }
                    }
                    Button("Añadir una nota", systemImage: "plus") {
                        let note = Note(spaceID: task.spaceID, taskUID: task.stableID)
                        context.insert(note)
                        openNote = note
                    }
                }
            } header: {
                Text("Notas")
            } footer: {
                if task != nil { Text("Las notas con fotos o archivos se guardan solas, aunque canceles la tarea.") }
            }

            if let task, focus {
                let blocks = FocusBlockScheduler.blocks(of: task, context: context)
                if !blocks.isEmpty {
                    Section("Bloques en el calendario") {
                        ForEach(blocks) { block in
                            LabeledContent(
                                block.start.formatted(.dateTime.weekday(.wide).day().month()).capitalized,
                                value: "\(block.start.formatted(date: .omitted, time: .shortened))–\(block.end.formatted(date: .omitted, time: .shortened))"
                            )
                            .opacity(block.end <= .now ? 0.5 : 1)
                        }
                    }
                }
            }

            if task != nil {
                Section {
                    Button("Borrar tarea", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog("¿Borrar «\(title)»?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Borrar", role: .destructive, action: delete)
                        } message: {
                            Text("También se quitan sus bloques que aún no han empezado.")
                        }
                }
            }
        }
        .navigationDestination(item: $openNote) { NoteEditor(note: $0) }
        .navigationTitle(task == nil ? "Nueva tarea" : "Tarea")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Guardar", action: save)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let task {
            title = task.title
            deadline = task.deadline
            focus = task.schedulesBlocks
            minutes = max(15, task.estimatedMinutes)
            priority = task.priority
            notes = task.notes
            spaceID = task.spaceID ?? spaces.first { $0.mode == task.mode }?.id
        } else {
            // El espacio que se está mirando en Calendario, o el primero.
            var filtered: UUID?
            if case .space(let id) = CalendarSpaces.shared.filter { filtered = id }
            spaceID = filtered ?? spaces.first?.id
        }
    }

    private func save() {
        let space = spaces.first { $0.id == spaceID }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: PlanTask
        if let task {
            target = task
            if target.title != cleanTitle { target.title = cleanTitle }
            if target.deadline != deadline { target.deadline = deadline }
            if target.estimatedMinutes != minutes { target.estimatedMinutes = minutes }
            if target.priority != priority { target.priority = priority }
            if target.notes != notes { target.notes = notes }
        } else {
            target = PlanTask(
                title: cleanTitle, mode: space?.mode ?? .personal, deadline: deadline,
                estimatedMinutes: minutes, priority: priority, notes: notes
            )
            context.insert(target)
        }
        if let space, target.mode != space.mode { target.mode = space.mode }
        target.spaceID = space?.id
        target.schedulesBlocks = focus
        target.updatedAt = .now
        try? context.save()
        FocusBlockScheduler.run(context: context)
        dismiss()
    }

    private func delete() {
        guard let task else { return }
        TaskActions.delete(task, context: context)
        dismiss()
    }

    private static func defaultDeadline(now: Date = .now) -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: 20, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
