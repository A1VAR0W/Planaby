import SwiftData
import SwiftUI

/// Notas sueltas, en la pestaña Tareas: una nota rápida arriba y las notas en tarjetas, las
/// fijadas primero.
struct NotesList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var all: [Note]
    /// La nota que se abre (la hoja la pone la pantalla de Tareas).
    @Binding var open: Note?
    @State private var quick = ""

    private var notes: [Note] {
        let live = all.filter { $0.deletedAt == nil }
        return live.filter(\.isPinned) + live.filter { !$0.isPinned }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 6) {
                Text("NOTA RÁPIDA").font(Theme.eyebrow).tracking(1).foregroundStyle(Theme.orange)
                TextField("Apunta algo antes de que se te olvide", text: $quick, axis: .vertical)
                    .lineLimit(1...4)
                    .submitLabel(.done)
                    .onSubmit(saveQuick)
                    .onChange(of: quick) { _, text in
                        // Con «Intro» en un campo de varias líneas llega un salto: se guarda ahí.
                        if text.hasSuffix("\n") { saveQuick() }
                    }
            }
            .padding(Space.m)
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.orange.opacity(0.35)) }

            if notes.isEmpty {
                Text("Aún no hay notas. Escribe arriba o toca «+». También se crean desde una tarea o un evento.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, Space.s)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: Space.s)], spacing: Space.s) {
                    ForEach(notes) { card($0) }
                }
            }
        }
        .padding(.top, Space.s)
    }

    private func card(_ note: Note) -> some View {
        let preview = note.body.isEmpty ? (note.attachments.first?.extractedText ?? "") : note.body
        return Button { open = note } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.heading).font(.headline).lineLimit(2)
                if !preview.isEmpty, preview != note.heading {
                    Text(preview).font(.subheadline).foregroundStyle(Color(hex: "#C9C2BA")).lineLimit(4)
                }
                Spacer(minLength: 0)
                Text(Self.footer(note)).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .padding(Space.m)
            .background(Theme.surface, in: .rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(note.isPinned ? "Quitar de arriba" : "Fijar arriba", systemImage: note.isPinned ? "pin.slash" : "pin") {
                note.isPinned.toggle()
                note.updatedAt = .now
            }
            Button("Borrar", systemImage: "trash", role: .destructive) { Self.delete(note, context: context) }
        }
    }

    static func footer(_ note: Note) -> String {
        var parts: [String] = []
        if note.isPinned { parts.append("Fijada") }
        if note.taskUID != nil { parts.append("De una tarea") } else if note.eventID != nil { parts.append("De un evento") }
        let files = note.attachments.count
        if files > 0 { parts.append(files == 1 ? "1 adjunto" : "\(files) adjuntos") }
        parts.append(note.updatedAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    private func saveQuick() {
        let text = quick.trimmingCharacters(in: .whitespacesAndNewlines)
        quick = ""
        guard !text.isEmpty else { return }
        context.insert(Note(body: text))
    }

    /// Se marca como borrada (para que al sincronizar no vuelva) y se quitan sus archivos.
    static func delete(_ note: Note, context: ModelContext) {
        for file in note.attachments {
            AttachmentStore.delete(file.fileName)
            context.delete(file)
        }
        note.deletedAt = .now
        note.updatedAt = .now
    }
}
