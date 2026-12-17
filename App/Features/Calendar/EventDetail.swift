import EventKit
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
        default: "\(minutes) min antes"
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
