import SwiftData
import SwiftUI

/// El espacio al que van por defecto las cosas de estudiar: uno que se llame «Estudios», si no
/// el primero de trabajo y estudios.
@MainActor
private func studySpace(_ spaces: [CalendarSpace]) -> CalendarSpace? {
    spaces.first { $0.name.localizedStandardContains("estudi") } ?? spaces.first { $0.mode == .work } ?? spaces.first
}

/// Importar un plan de estudios: se copian las instrucciones para otra IA, se pega su respuesta,
/// se revisa y se añade. Las tareas con horas se reparten solas; los exámenes son eventos.
struct StudyPlanImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var existing: [PlanTask]
    /// Los eventos de los espacios «Solo en Planaby» (y los de la 1.2), para no repetir exámenes.
    @Query private var stored: [CalendarEvent]
    @State private var text = ""
    @State private var result: StudyPlanFormat.Result?
    @State private var chosen: Set<UUID> = []
    @State private var deadlines: [UUID: Date] = [:]
    @State private var spaceID: UUID?
    @State private var copied = false
    @State private var message: String?

    private var spaces: [CalendarSpace] { CalendarSpaces.shared.spaceSet.spaces }
    private var space: CalendarSpace? { spaces.first { $0.id == spaceID } ?? studySpace(spaces) }

    var body: some View {
        Form {
            if let result {
                review(result)
            } else {
                Section {
                    Button(copied ? "Copiadas" : "Copiar instrucciones para otra IA", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = StudyPlanFormat.instructions(year: Calendar.current.component(.year, from: .now))
                        copied = true
                    }
                } footer: {
                    Text("Pégalas en la IA que uses (ChatGPT, Gemini…) junto a tu plan: foto, PDF o texto. Luego pega aquí lo que te responda.")
                }
                Section("Respuesta de la IA") {
                    TextField("Pega aquí el JSON", text: $text, axis: .vertical)
                        .font(.footnote.monospaced())
                        .lineLimit(6...14)
                    Button("Pegar", systemImage: "doc.on.clipboard") { text = UIPasteboard.general.string ?? "" }
                }
            }
        }
        .navigationTitle("Importar un plan de estudios")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if result == nil {
                    Button("Revisar plan", action: read)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("Volver") { result = nil }
                }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Vale", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func review(_ result: StudyPlanFormat.Result) -> some View {
        let subjects = Self.subjects(result.entries)
        Section {
            if result.problems.isEmpty {
                Label(summary(result.entries, subjects: subjects.count), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color(hex: "#7FD1A8"))
            }
            ForEach(result.problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.orange)
            }
            Picker("Espacio", selection: Binding(get: { space?.id }, set: { spaceID = $0 })) {
                ForEach(spaces) { Text($0.name).tag(UUID?.some($0.id)) }
            }
        }
        ForEach(subjects, id: \.self) { subject in
            Section(subject) {
                ForEach(result.entries.filter { $0.subject == subject }) { entry in row(entry) }
            }
        }
        Section {
            Button("Añadir \(chosen.count) al plan", action: add)
                .disabled(chosen.isEmpty || space == nil)
        } footer: {
            Text("Las tareas con horas de concentración se reparten solas en tus huecos libres. Importar dos veces el mismo plan no repite nada.")
        }
    }

    private func row(_ entry: StudyPlanFormat.Entry) -> some View {
        let isOn = chosen.contains(entry.id)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Button {
                if isOn { chosen.remove(entry.id) } else { chosen.insert(entry.id) }
            } label: {
                HStack(spacing: Space.m) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isOn ? Theme.orange : Theme.secondaryText)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).foregroundStyle(.white)
                        Text(detail(entry)).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .accessibilityAddTraits(isOn ? .isSelected : [])
            if isOn, entry.date == nil {
                DatePicker("Hasta el", selection: Binding(get: { deadline(entry) }, set: { deadlines[entry.id] = $0 }), displayedComponents: .date)
            }
        }
    }

    private func detail(_ entry: StudyPlanFormat.Entry) -> String {
        if entry.isExam, let date = entry.date {
            let end = date.addingTimeInterval(TimeInterval((entry.minutes ?? 0) * 60))
            return "\(date.formatted(.dateTime.day().month())), \(date.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened)) · evento"
        }
        let when = entry.date.map { "Hasta el \($0.formatted(.dateTime.day().month()))" } ?? "Sin fecha límite: elige una o déjala sin marcar"
        return entry.minutes.map { "\(when) · \(FocusStats.format(TimeInterval($0 * 60))) de concentración" } ?? when
    }

    private func summary(_ entries: [StudyPlanFormat.Entry], subjects: Int) -> String {
        let exams = entries.filter(\.isExam).count
        let tasks = entries.count - exams
        return "Se entiende bien: \(subjects) \(subjects == 1 ? "asignatura" : "asignaturas"), \(tasks) \(tasks == 1 ? "tarea" : "tareas"), \(exams) \(exams == 1 ? "examen" : "exámenes")"
    }

    private func deadline(_ entry: StudyPlanFormat.Entry) -> Date {
        deadlines[entry.id] ?? entry.date ?? Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: .now) ?? .now) ?? .now
    }

    static func subjects(_ entries: [StudyPlanFormat.Entry]) -> [String] {
        var seen: [String] = []
        for entry in entries where !seen.contains(entry.subject) { seen.append(entry.subject) }
        return seen
    }

    /// «Física: Repaso general»; sin repetir la asignatura si ya está en el título.
    static func title(_ entry: StudyPlanFormat.Entry) -> String {
        entry.title.localizedStandardContains(entry.subject) ? entry.title : "\(entry.subject): \(entry.title)"
    }

    private func read() {
        let parsed = StudyPlanFormat.parse(text)
        result = parsed
        chosen = Set(parsed.entries.filter { $0.date != nil }.map(\.id))
    }

    private func add() {
        guard let result, let space else { return }
        let picked = result.entries.filter { chosen.contains($0.id) }
        var haveTasks = Set(existing.filter { $0.deletedAt == nil }.map { ImportDedup.key($0.title, $0.deadline) })
        var drafts: [EventStoreWriter.Draft] = []
        for entry in picked {
            let title = Self.title(entry)
            if entry.isExam, let start = entry.date {
                let end = start.addingTimeInterval(TimeInterval((entry.minutes ?? 120) * 60))
                let around = CalendarSpaces.shared.items(in: DateInterval(start: start, end: end), legacy: stored, filter: .space(space.id))
                guard !around.contains(where: { ImportDedup.key($0.title, $0.start) == ImportDedup.key(title, start) }) else { continue }
                drafts.append(EventStoreWriter.Draft(title: title, start: start, end: end, calendarID: space.storeID))
            } else {
                let due = deadline(entry)
                guard haveTasks.insert(ImportDedup.key(title, due)).inserted else { continue }
                let task = PlanTask(title: title, mode: space.mode, deadline: due, estimatedMinutes: entry.minutes ?? 60, priority: 1, notes: "")
                task.schedulesBlocks = entry.minutes != nil
                task.spaceID = space.id
                task.updatedAt = .now
                context.insert(task)
            }
        }
        do {
            try EventStoreWriter.createMany(drafts)
            try context.save()
            FocusBlockScheduler.run(context: context)
            dismiss()
        } catch {
            message = "No se pudieron guardar los exámenes: \(error.localizedDescription). Las tareas sí se han añadido."
            try? context.save()
            FocusBlockScheduler.run(context: context)
        }
    }
}

/// Un archivo .ics (de clase, del trabajo, de un equipo…) a un espacio, sin repetir lo que ya está.
struct ICSImportView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @Query private var stored: [CalendarEvent]
    @State private var events: [ICSOccurrence] = []
    @State private var spaceID: UUID?
    @State private var message: String?

    private var spaces: [CalendarSpace] { CalendarSpaces.shared.spaceSet.spaces }
    private var space: CalendarSpace? { spaces.first { $0.id == spaceID } ?? studySpace(spaces) }

    /// shortcut: las repeticiones se añaden como eventos sueltos y solo del próximo año; si hace
    /// falta, leer RRULE y crear rutinas.
    private var window: DateInterval {
        let start = Calendar.current.startOfDay(for: .now)
        return DateInterval(start: start, end: Calendar.current.date(byAdding: .year, value: 1, to: start) ?? start)
    }

    var body: some View {
        Form {
            Section {
                Picker("Espacio", selection: Binding(get: { space?.id }, set: { spaceID = $0 })) {
                    ForEach(spaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            } footer: {
                Text(events.isEmpty ? "No hay eventos desde hoy hasta dentro de un año." : "\(events.count) eventos desde hoy hasta dentro de un año. Lo que ya esté en el espacio no se repite.")
            }
            Section("Primeros") {
                ForEach(Array(events.prefix(8).enumerated()), id: \.offset) { _, event in
                    LabeledContent(event.title, value: event.start.formatted(.dateTime.day().month().hour().minute()))
                }
            }
        }
        .navigationTitle("Importar un calendario")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Añadir", action: add).disabled(events.isEmpty || space == nil)
            }
        }
        .task { events = ICSCalendar.occurrences(in: text, from: window.start, to: window.end).filter { !$0.title.isEmpty } }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Vale", role: .cancel) {}
        }
    }

    private func add() {
        guard let space else { return }
        let have = Set(CalendarSpaces.shared.items(in: window, legacy: stored, filter: .space(space.id)).map { ImportDedup.key($0.title, $0.start) })
        let fresh = ImportDedup.fresh(events, existing: have, key: { ImportDedup.key($0.title, $0.start) })
        let drafts = fresh.map {
            EventStoreWriter.Draft(title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay, calendarID: space.storeID)
        }
        do {
            try EventStoreWriter.createMany(drafts)
            dismiss()
        } catch {
            message = "No se pudo añadir: \(error.localizedDescription)"
        }
    }
}
