import SwiftData
import SwiftUI

/// Ajustes › Pasar a la 2.0: enseña antes qué se va a escribir y dónde, guarda una copia fija y
/// pasa los eventos de la 1.2 a tus calendarios.
struct LegacyMigrationView: View {
    @Environment(\.modelContext) private var context
    @State private var preview: LegacyMigration.Preview?
    @State private var removesMirror = true
    @State private var confirming = false
    @State private var result: String?
    @State private var problem: String?
    private let external = ExternalCalendars.shared

    var body: some View {
        Form {
            if let result {
                Section {
                    Label(result, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.orange)
                }
            }
            if let preview {
                if preview.kept > 0 {
                    Section {
                        Label(
                            preview.kept == 1 ? "1 evento se queda en Planaby" : "\(preview.kept) eventos se quedan en Planaby",
                            systemImage: "tray.full"
                        )
                    } footer: {
                        Text("Son de espacios que guardan solo en Planaby: ya están en su sitio y se pueden editar.")
                    }
                }
                if preview.items.isEmpty {
                    Section {
                        Text("No queda nada por pasar al iPhone.")
                    }
                } else {
                    Section {
                        Text(LegacyMigrationPlan.text(preview.summary))
                            .font(.headline)
                        ForEach(PlanMode.allCases) { mode in
                            if let count = preview.summary.byMode[mode], count > 0 {
                                LabeledContent(
                                    "Plan \(mode.title): \(count)",
                                    value: preview.destinations[mode].map { "a «\($0)»" } ?? "sin calendario"
                                )
                            }
                        }
                    } header: {
                        Text("Se pasará")
                    } footer: {
                        Text("Las repeticiones pasan a rutinas y los bloques siguen con su tarea. Antes se guarda una copia «Antes de 2.0» en Archivos › Planaby › Copias de seguridad, que no se borra nunca.")
                    }
                    if !preview.missingHome.isEmpty {
                        Section {
                            NavigationLink {
                                SpacesView()
                            } label: {
                                Label("Elige dónde guarda cada espacio", systemImage: "exclamationmark.triangle.fill")
                            }
                        } footer: {
                            Text("Falta calendario para el plan \(preview.missingHome.map(\.title).joined(separator: " y ")).")
                        }
                    }
                    if CalendarMirror.shared.isEnabled {
                        Section {
                            Toggle("Quitar el calendario «Planaby»", isOn: $removesMirror)
                        } footer: {
                            Text("Era una copia de la 1.2 en el Calendario del iPhone. Si se queda, verás cada evento dos veces.")
                        }
                    }
                    Section {
                        Button("Pasar ahora") { confirming = true }
                            .font(.headline)
                            .disabled(!external.isAuthorized || !preview.missingHome.isEmpty)
                            .confirmationDialog("¿Pasar \(LegacyMigrationPlan.text(preview.summary))?", isPresented: $confirming, titleVisibility: .visible) {
                                Button("Pasar a mis calendarios", action: migrate)
                            } message: {
                                Text("Se escriben en tus calendarios y se quitan de la 1.2."
                                     + (removesMirror && CalendarMirror.shared.isEnabled ? " También se borra el calendario «Planaby» del iPhone." : "")
                                     + " Si algo falla no se cambia nada.")
                            }
                    } footer: {
                        if !external.isAuthorized { Text("Conecta tus calendarios en Calendario para poder pasarlos.") }
                    }
                }
            }
        }
        .navigationTitle("Pasar a la 2.0")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { preview = LegacyMigration.preview(context: context) }
        .alert("No se ha podido", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func migrate() {
        do {
            let count = try LegacyMigration.run(context: context, removesMirror: removesMirror)
            result = count == 1 ? "1 evento pasado a tus calendarios." : "\(count) eventos pasados a tus calendarios."
        } catch {
            problem = error.localizedDescription
        }
        preview = LegacyMigration.preview(context: context)
    }
}
