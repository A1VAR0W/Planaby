import EventKit
import SwiftData
import SwiftUI

/// Al tocar un evento: dónde vive, cuándo, cómo se repite, el aviso y sus notas. «Editar» arriba y
/// «Borrar» abajo, con la confirmación justo ahí. Lo que no es tuyo se ve igual, con candado.
struct EventDetail: View {
    let item: CalendarItem
    var onEdit: () -> Void
    var onDelete: (EKSpan) -> Void
    var onClose: () -> Void
    @State private var draft: EventStoreWriter.Draft?
    @State private var confirmsDelete = false
    @Query(sort: \Note.updatedAt, order: .reverse) private var allNotes: [Note]
    @State private var openNote: Note?
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Circle().fill(Color(hex: item.colorHex)).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(item.spaceName.isEmpty ? item.calendarTitle : "\(item.spaceName) · \(item.calendarTitle)")
                    .font(Theme.eyebrow)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                if item.isEditable {
                    Button("Editar", action: onEdit)
                        .buttonStyle(.glassProminent)
                        .tint(Theme.orange)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 32, height: 32)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Cerrar")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(when)
                    .foregroundStyle(Theme.secondaryText)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    VStack(spacing: 0) {
                        row("Repetir", repeatText)
                        if let draft {
                            row("Aviso", draft.alarmMinutes.map(Self.alarmText) ?? "Sin aviso")
                        }
                    }
                    if !item.notes.isEmpty {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Notas").font(Theme.eyebrow).foregroundStyle(Theme.secondaryText)
                            Text(item.notes)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(Space.m)
                                .background(Theme.surface, in: .rect(cornerRadius: 16))
                        }
                    }
                    eventNotes
                    if !item.isEditable {
                        Label(lockNote, systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            if item.isEditable {
                Button(role: .destructive) { confirmsDelete = true } label: {
                    Text(item.isRoutine ? "Borrar…" : "Borrar evento")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
                .tint(.red)
                .confirmationDialog("¿Borrar «\(item.title)»?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                    if item.isRoutine {
                        Button("Borrar solo este día", role: .destructive) { onDelete(.thisEvent) }
                        Button("Borrar este y los siguientes", role: .destructive) { onDelete(.futureEvents) }
                    } else {
                        Button("Borrar", role: .destructive) { onDelete(.thisEvent) }
                    }
                } message: {
                    Text("También se quita del Calendario del iPhone.")
                }
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: item.id) {
            draft = item.isEditable ? try? EventStoreWriter.draft(for: item) : nil
        }
        .sheet(item: $openNote) { note in
            NavigationStack { NoteEditor(note: note) }
        }
    }

    /// Notas de Planaby unidas a este evento; también en los de Outlook, que no se tocan.
    private var eventNotes: some View {
        let key = Self.noteKey(item)
        let own = allNotes.filter { $0.eventID == key && $0.deletedAt == nil }
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text("Tus notas").font(Theme.eyebrow).foregroundStyle(Theme.secondaryText)
            ForEach(own) { note in
                Button { openNote = note } label: {
                    Label(note.heading, systemImage: note.attachments.isEmpty ? "note.text" : "paperclip")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            Button {
                let note = Note(title: item.title, spaceID: CalendarSpaces.shared.spaceSet.spaces.first { $0.name == item.spaceName }?.id, eventID: key)
                context.insert(note)
                openNote = note
            } label: {
                Label("Añadir una nota", systemImage: "plus").frame(minHeight: 44)
            }
            .foregroundStyle(Theme.orange)
        }
    }

    /// Lo que une una nota a un evento: el de todas sus repeticiones, si las tiene.
    static func noteKey(_ item: CalendarItem) -> String {
        switch item.source {
        case .eventKit(let eventID, _): eventID
        case .planaby(let uid, _): AppEvents.blockPrefix + uid.uuidString
        default: item.id
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
    }

    private var when: String {
        let day = item.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let text = item.isAllDay
            ? "\(day) · todo el día"
            : "\(day) · \(item.start.formatted(date: .omitted, time: .shortened))–\(item.end.formatted(date: .omitted, time: .shortened))"
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private var repeatText: String {
        if let rule = draft?.rule { return rule.summary(start: item.start) }
        return item.isRoutine ? "Se repite" : "No se repite"
    }

    static func alarmText(_ minutes: Int) -> String {
        switch minutes {
        case 0: "A la hora"
        case 1440: "1 día antes"
        default: "\(FocusStats.format(TimeInterval(minutes * 60))) antes"
        }
    }

    private var lockNote: String {
        switch item.source {
        case .legacy: "Es de Planaby 1.2. Pásalo a tu calendario desde Ajustes › Pasar a la 2.0."
        case .subscription: "Viene de un enlace de calendario: solo se lee."
        case .eventKit: "Este calendario solo se lee. Planaby nunca escribe en él."
        case .planaby: "Guardado solo en Planaby."
        }
    }
}
