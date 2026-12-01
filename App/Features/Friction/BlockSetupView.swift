import SwiftUI

/// Cómo frenan las apps que se evitan: cuándo, cuánto y por app. La automatización de Atajos, en su guía.
struct BlockSetupView: View {
    @AppStorage(FrictionGuard.Keys.apps) private var appsRaw = ""
    @AppStorage(FrictionGuard.Keys.enabled) private var blocksApps = true
    @AppStorage(FrictionGuard.Keys.scope) private var frictionScope = FrictionScope.focus.rawValue
    @AppStorage(FrictionGuard.Keys.intensity) private var intensityRaw = FrictionIntensity.balanced.rawValue
    @State private var rules = FrictionGuard.rules

    private var intensity: FrictionIntensity { FrictionIntensity(rawValue: intensityRaw) ?? .balanced }

    private var chosen: [BlockableApp] {
        appsRaw.split(separator: ",").compactMap { BlockableApp(rawValue: String($0)) }
    }

    var body: some View {
        Form {
            Section {
                GuideLink(guide: .block)
                if !blocksApps {
                    Label("«Frenar al abrirlas» está apagado: la automatización llega, pero no te frena.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.orange)
                }
            } footer: {
                Text("Las apps se eligen en «Mis apps», con «Evitar». La guía crea la automatización que avisa a Planaby al abrirlas.")
            }

            Section {
                Toggle("Frenar al abrirlas", isOn: $blocksApps)
                Picker("Cuándo", selection: $frictionScope) {
                    ForEach(FrictionScope.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!blocksApps)
                Picker("Intensidad", selection: $intensityRaw) {
                    ForEach(FrictionIntensity.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!blocksApps)
            } header: {
                Text("Cómo frena")
            } footer: {
                Text("\(intensity.detail) Pausa de \(intensity.baseSeconds) s y pase de \(intensity.passMinutes) min. En los descansos frena con más suavidad.")
            }

            if !chosen.isEmpty {
                Section {
                    ForEach(chosen) { app in
                        ruleRow(app)
                    }
                } header: {
                    Text("Por app")
                } footer: {
                    Text("El pase solo vale para la app que abres. Las aperturas libres no frenan fuera de la concentración; concentrándote, siempre frena.")
                }
            }
        }
        .onChange(of: rules) { _, new in FrictionGuard.rules = new }
        .navigationTitle("Cómo frenan")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ruleRow(_ app: BlockableApp) -> some View {
        let key = PassBook.key(for: app.name)
        let index = rules.firstIndex { $0.app == key }
        let rule = index.map { rules[$0] } ?? FrictionRule(app: key)
        let update: (FrictionRule) -> Void = { new in
            if let index { rules[index] = new } else { rules.append(new) }
        }
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text(app.name).font(.subheadline.weight(.semibold))
            Picker("Pase", selection: Binding(get: { rule.passMinutes ?? 0 }, set: { value in
                var new = rule
                new.passMinutes = value == 0 ? nil : value
                update(new)
            })) {
                Text("Como la intensidad").tag(0)
                ForEach([1, 3, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
            }
            Stepper(value: Binding(get: { rule.freeOpensPerDay }, set: { value in
                var new = rule
                new.freeOpensPerDay = value
                update(new)
            }), in: 0...10) {
                Text(rule.freeOpensPerDay == 0 ? "Sin aperturas libres" : "\(rule.freeOpensPerDay) libres al día")
            }
        }
        .padding(.vertical, Space.xs)
    }
}
