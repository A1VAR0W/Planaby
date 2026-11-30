import SwiftUI

/// «Mis apps»: una fila por app con lo que se hace con sus mensajes y con abrirla. Lee y escribe en
/// los mismos sitios que antes (`AppChoices`); solo cambia la app que se toca.
struct MyAppsView: View {
    @Environment(ModeController.self) private var modes
    @AppStorage(FrictionGuard.Keys.apps) private var avoided = ""
    @State private var comms = CommsCenter.shared
    @State private var mode: PlanMode = .work
    @State private var allowed: Set<String> = []
    @State private var rows: [AppChoices.Row] = []
    /// Las que ya tenían algo elegido al entrar: van primero y no saltan de sitio al cambiarlas.
    @State private var first: Set<String> = []
    @State private var search = ""

    var body: some View {
        let found = search.isEmpty ? rows : rows.filter { $0.name.localizedStandardContains(search) }
        Form {
            Section {
                Picker("Plan", selection: $mode) {
                    ForEach(PlanMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("«Permitida» vale para el plan que elijas aquí; «Evitar» y Mensajes, para los dos. Esto configura Planaby: qué apps pueden sonar se elige aparte, en la Concentración de iOS.")
            }

            section("Con algo elegido", found.filter { first.contains($0.id) })
            section("Las demás", found.filter { !first.contains($0.id) })

            Section {
                NavigationLink {
                    AllowedAppsSettingsView()
                } label: {
                    Label("Añadir otra app y tiempo permitido", systemImage: "plus.app")
                }
                NavigationLink {
                    BlockSetupView()
                } label: {
                    Label("Cómo frenan las que evito", systemImage: "wand.and.stars")
                }
                NavigationLink {
                    MessageSettingsView()
                } label: {
                    Label("Filtro de mensajes", systemImage: "tray.full")
                }
            } footer: {
                Text("«Evitar» y el filtro de mensajes necesitan su automatización en Atajos. Si la automatización usa «la app que se abre», la señal llega sin nombre y no aparece en ninguna app.")
            }
        }
        .searchable(text: $search, prompt: "Buscar app")
        .navigationTitle("Mis apps")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Al volver de añadir una app se conserva el plan que se estaba viendo.
            if rows.isEmpty { mode = modes.mode }
            load()
        }
        .onChange(of: mode) { load() }
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [AppChoices.Row]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row($0) }
            }
        }
    }

    private func row(_ row: AppChoices.Row) -> some View {
        let opening = AppChoices.opening(row.id, allowed: allowed, avoided: avoided)
        return VStack(alignment: .leading, spacing: Space.s) {
            Label(row.name, systemImage: row.symbol)
                .font(.subheadline.weight(.semibold))
            if let app = row.message {
                Picker("Mensajes", selection: Binding(
                    get: { AppChoices.message(app, in: comms.settings) },
                    set: { comms.settings = AppChoices.set($0, for: app, in: comms.settings) }
                )) {
                    ForEach(AppChoices.Message.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityLabel("Mensajes de \(row.name)")
                signal("Mensajes", AppSignals.last(.message, app: row.id))
            }
            if row.canAllow || row.canAvoid {
                Picker("Al abrirla", selection: Binding(get: { opening }, set: { choose($0, row.id) })) {
                    ForEach(options(row, current: opening)) { Text($0.title).tag($0) }
                }
                .accessibilityLabel("Al abrir \(row.name)")
                if opening == .avoid || opening == .both {
                    signal("Al abrirla", AppSignals.last(.open, app: row.id))
                }
            }
        }
        .padding(.vertical, Space.xs)
    }

    private func signal(_ title: String, _ date: Date?) -> some View {
        Text(date.map { "\(title): última señal \($0.formatted(.relative(presentation: .named)))" } ?? "\(title): sin señal propia de Atajos")
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
    }

    private func options(_ row: AppChoices.Row, current: AppChoices.Opening) -> [AppChoices.Opening] {
        var options: [AppChoices.Opening] = row.canAllow ? [.allowed, .normal] : [.normal]
        if row.canAvoid { options.append(.avoid) }
        if current == .both { options.append(.both) }
        return options
    }

    private func choose(_ choice: AppChoices.Opening, _ id: String) {
        let result = AppChoices.set(choice, for: id, allowed: allowed, avoided: avoided)
        // Solo se guarda lo que cambia.
        if result.allowed != allowed {
            allowed = result.allowed
            AllowedApps.setChosen(allowed, for: mode)
        }
        if result.avoided != avoided { avoided = result.avoided }
    }

    private func load() {
        allowed = AllowedApps.chosenIDs(mode)
        rows = AppChoices.rows(
            allowed: AllowedApps.catalog + AllowedApps.custom(),
            avoidable: BlockableApp.choosable.map { (id: $0.id, name: $0.name) }
        )
        first = Set(rows.filter { row in
            AppChoices.opening(row.id, allowed: allowed, avoided: avoided) != .normal
                || row.message.map { AppChoices.message($0, in: comms.settings) != .wait } == true
        }.map(\.id))
    }
}
