import EventKit
import SwiftData
import SwiftUI

/// Los espacios: dónde guarda cada uno y qué más ve.
struct SpacesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var spaces = CalendarSpaces.shared
    private let external = ExternalCalendars.shared

    var body: some View {
        let _ = external.revision
        List {
            Section {
                ForEach(spaces.spaceSet.spaces) { space in
                    NavigationLink(value: space.id) {
                        HStack(spacing: Space.m) {
                            Circle().fill(Color(hex: space.colorHex)).frame(width: 12, height: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(space.name).font(.headline)
                                Text(space.keepsInPlanaby
                                     ? "Guarda solo en Planaby"
                                     : spaces.calendarTitle(space.homeCalendarID).map { "Guarda en «\($0)»" } ?? "Su calendario no se puede usar")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { spaces.remove(spaces.spaceSet.spaces[index].id) }
                }
                Button("Añadir espacio", systemImage: "plus") {
                    let used = Set(spaces.spaceSet.spaces.map(\.colorHex))
                    spaces.add(CalendarSpace(
                        name: "Nuevo espacio",
                        colorHex: CalendarSpace.palette.first { !used.contains($0) } ?? CalendarSpace.palette[0],
                        mode: .personal
                    ))
                }
            } footer: {
                Text("General enseña todos a la vez. Los calendarios de la empresa (Outlook, Microsoft 365) solo se leen: Planaby nunca escribe en ellos.")
            }
            if !external.isAuthorized {
                Section {
                    Button("Conectar los calendarios del iPhone") { external.requestAccess() }
                } footer: {
                    Text("Para Google, añade tu cuenta en Ajustes › Apps › Calendario › Cuentas del iPhone.")
                }
            }
        }
        .navigationTitle("Espacios")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: UUID.self) { id in SpaceEditor(id: id) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Listo") { dismiss() }
            }
        }
        .onAppear { spaces.prepare() }
    }
}

private struct SpaceEditor: View {
    let id: UUID
    @State private var spaces = CalendarSpaces.shared
    private let external = ExternalCalendars.shared

    private var space: Binding<CalendarSpace> {
        Binding(
            get: { spaces.spaceSet.spaces.first { $0.id == id } ?? CalendarSpace(id: id, name: "", colorHex: CalendarSpace.palette[0], mode: .personal) },
            set: { spaces.update($0) }
        )
    }

    var body: some View {
        Form {
            Section {
                TextField("Nombre", text: space.name)
                HStack(spacing: Space.m) {
                    ForEach(CalendarSpace.palette, id: \.self) { hex in
                        Button { space.wrappedValue.colorHex = hex } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay { if space.wrappedValue.colorHex == hex { Circle().stroke(.white, lineWidth: 2).padding(-4) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(hex)")
                        .accessibilityAddTraits(space.wrappedValue.colorHex == hex ? .isSelected : [])
                    }
                }
                .padding(.vertical, Space.xs)
                Toggle("Es de trabajo", isOn: Binding(
                    get: { space.wrappedValue.mode == .work },
                    set: { space.wrappedValue.mode = $0 ? .work : .personal }
                ))
                NavigationLink {
                    ModeScheduleView(mode: space.wrappedValue.mode)
                } label: {
                    LabeledContent("Tu horario") {
                        Text(ModeController.shared.availability(for: space.wrappedValue.mode).summary()).lineLimit(1)
                    }
                }
            } footer: {
                Text("Los espacios de trabajo siguen el modo Trabajo de Concentración y los avisos. Su horario lo comparten todos los espacios de trabajo.")
            }

            Section {
                Picker("Se guarda en", selection: space.homeCalendarID) {
                    Text("Solo en Planaby").tag(String?.none)
                    ForEach(spaces.homeChoices, id: \.calendarIdentifier) { calendar in
                        Text(label(calendar)).tag(Optional(calendar.calendarIdentifier))
                    }
                }
                if space.wrappedValue.homeCalendarID == nil, external.isAuthorized {
                    CreateSpaceCalendarButton(space: space.wrappedValue)
                }
            } footer: {
                Text(space.wrappedValue.keepsInPlanaby
                     ? "Lo que crees aquí (eventos, rutinas y bloques de tus tareas) se queda en Planaby: no sale en el Calendario del iPhone ni en Google, y sus avisos te los da Planaby. Lo de «También se ve» se sigue leyendo."
                     : "Lo que crees en este espacio va a ese calendario (iCloud o Google) y se ve también en el Calendario del iPhone.")
            }

            Section("También se ve") {
                ForEach(spaces.readChoices.filter { $0.calendarIdentifier != space.wrappedValue.homeCalendarID }, id: \.calendarIdentifier) { calendar in
                    readToggle(calendar.calendarIdentifier, title: label(calendar), color: Color(cgColor: calendar.cgColor),
                               isCompany: spaces.isCompany(calendar))
                }
                ForEach(external.subscriptions) { subscription in
                    readToggle(SpaceSet.icsID(subscription.id), title: subscription.name, color: external.color(for: subscription), isCompany: true)
                }
            }
        }
        .navigationTitle(space.wrappedValue.name.isEmpty ? "Espacio" : space.wrappedValue.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func label(_ calendar: EKCalendar) -> String {
        let source = calendar.source?.title ?? ""
        return source.isEmpty ? calendar.title : "\(calendar.title) · \(source)"
    }

    private func readToggle(_ calendarID: String, title: String, color: Color, isCompany: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { space.wrappedValue.readCalendarIDs.contains(calendarID) },
            set: { on in
                var value = space.wrappedValue
                value.readCalendarIDs.removeAll { $0 == calendarID }
                if on { value.readCalendarIDs.append(calendarID) }
                space.wrappedValue = value
            }
        )) {
            HStack(spacing: Space.s) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(title)
                if isCompany { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.secondaryText) }
            }
        }
    }
}

/// Crea en el iPhone un calendario con el nombre y el color del espacio y lo deja como su casa.
struct CreateSpaceCalendarButton: View {
    let space: CalendarSpace
    @Environment(\.modelContext) private var context
    @State private var problem: String?

    var body: some View {
        Button("Crear calendario «\(title)» en el iPhone", systemImage: "calendar.badge.plus") {
            do {
                var updated = space
                updated.homeCalendarID = try EventStoreWriter.createCalendar(title: title, colorHex: space.colorHex)
                CalendarSpaces.shared.update(updated)
                FocusBlockScheduler.run(context: context)
            } catch {
                problem = "No se ha podido crear el calendario (\(error.localizedDescription))."
            }
        }
        .foregroundStyle(Theme.orange)
        .alert("No se ha podido", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    // «Planaby» se confundiría con el calendario espejo de la 1.2, que la app no enseña.
    private var title: String {
        let name = space.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == "Planaby" ? "Planaby · espacio" : name
    }
}
