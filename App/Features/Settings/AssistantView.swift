import AVFoundation
import SwiftUI

/// Ajustes › Tu asistente: cómo se llama, con qué voz habla y quién contesta.
struct AssistantView: View {
    @State private var editing: AssistantConnection?
    @State private var isEditingSearch = false
    @State private var sample = SpeechOutput()
    @Environment(\.scenePhase) private var scenePhase
    @State private var voices = SpeechOutput.spanishVoices

    var body: some View {
        @Bindable var settings = AssistantSettings.shared
        Form {
            Section {
                LabeledContent("Nombre") {
                    TextField("Secretario", text: $settings.typedName)
                        .multilineTextAlignment(.trailing)
                        .submitLabel(.done)
                }
                Picker("Voz", selection: $settings.voiceID) {
                    Text("Automática").tag(String?.none)
                    ForEach(voices, id: \.identifier) { voice in
                        Text(Self.title(voice)).tag(Optional(voice.identifier))
                    }
                }
                .onChange(of: settings.voiceID) {
                    Task { await sample.say("Hola, soy \(settings.name).") }
                }
            } footer: {
                Text("El nombre sale en la barra, con 14 letras como mucho. Hay voces mejores en Ajustes de iOS › Accesibilidad › Contenido leído › Voces.")
            }

            Section {
                if !settings.connections.contains(where: { $0.id == AssistantConnection.geminiID }) {
                    Button { editing = AssistantConnection() } label: {
                        row("Gemini", "Con tu clave", trailing: Text("Conectar").foregroundStyle(Theme.orange))
                    }
                }
                ForEach(settings.connections) { connection in
                    HStack {
                        choice(connection.name, "\(connection.model) · con tu clave", id: connection.id)
                        Button("Editar") { editing = connection }
                            .foregroundStyle(Theme.orange)
                            .accessibilityLabel("Editar \(connection.name)")
                    }
                    .buttonStyle(.borderless)
                }
                choice("Apple", AIProvider.isAvailable ? "En el iPhone · sin internet" : "Ahora no está disponible", id: nil)
                NavigationLink {
                    LocalModelView()
                } label: {
                    row("Qwen", "En el iPhone · aún no contesta aquí", trailing: EmptyView())
                }
                Button {
                    editing = AssistantConnection(id: UUID().uuidString, name: "", base: "")
                } label: {
                    row("Añadir otro servicio", "OpenAI, OpenRouter, tu servidor…", trailing: Image(systemName: "plus").foregroundStyle(Theme.orange))
                }
            } header: {
                Text("Quién contesta")
            }

            Section {
                LabeledContent("Sin conexión contesta", value: "Apple")
            }

            Section {
                Button { isEditingSearch = true } label: {
                    row("Tavily", settings.quota.map { "\($0.used.formatted()) de \($0.limit.formatted()) búsquedas este mes" }
                        ?? "1.000 búsquedas gratis al mes, con tu clave",
                        trailing: Text(settings.quota == nil ? "Conectar" : "Editar").foregroundStyle(Theme.orange))
                }
            } header: {
                Text("Buscar en internet")
            } footer: {
                Text("Para noticias, precios, horarios y lo que no está en Wikipedia. Tu agenda, el tiempo y los datos exactos no gastan búsquedas.")
            }

            Section("Qué puede hacer") {
                row("Una cosa sencilla", "Al momento, con «Deshacer»", trailing: EmptyView())
                row("Varios cambios, borrar o algo dicho por voz", "Te lo enseña y lo confirmas con un toque", trailing: EmptyView())
                row("Outlook y otros calendarios de solo lectura", "Nunca los cambia", trailing: EmptyView())
            }
        }
        .navigationTitle("Tu asistente")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { connection in
            NavigationStack { AssistantConnectionView(connection: connection) }
        }
        .sheet(isPresented: $isEditingSearch) { NavigationStack { SearchKeyView() } }
        .task { if settings.quota != nil { try? await settings.checkSearch() } }
        .onDisappear { sample.stop() }
        // Al volver de descargar una voz en Ajustes de iOS.
        .onChange(of: scenePhase) { if scenePhase == .active { voices = SpeechOutput.spanishVoices } }
    }

    private static func title(_ voice: AVSpeechSynthesisVoice) -> String {
        let country = Locale(identifier: voice.language).region.flatMap { Locale.current.localizedString(forRegionCode: $0.identifier) }
        return [voice.name, country].compactMap(\.self).joined(separator: " · ")
    }

    private func choice(_ title: String, _ detail: String, id: String?) -> some View {
        let isChosen = AssistantSettings.shared.active?.id == id
        return Button { AssistantSettings.shared.chosenID = id } label: {
            row(title, detail, trailing: Image(systemName: "checkmark").foregroundStyle(Theme.orange).opacity(isChosen ? 1 : 0).accessibilityHidden(true))
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func row(_ title: String, _ detail: String, trailing: some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            trailing
        }
        .contentShape(.rect)
    }
}

/// La clave de Tavily, para buscar en toda la web.
struct SearchKeyView: View {
    @State private var key = ""
    @State private var problem: String?
    @State private var isChecking = false
    @Environment(\.dismiss) private var dismiss

    private var typedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let isConnected = AssistantSettings.shared.quota != nil
        Form {
            Section {
                SecureField(isConnected ? "Pega otra clave para cambiarla" : "Pega aquí tu clave", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { Task { await save() } }
                if let url = URL(string: "https://app.tavily.com") {
                    Link(destination: url) {
                        LabeledContent {
                            Image(systemName: "arrow.up.right").foregroundStyle(Theme.orange)
                        } label: {
                            Text("Conseguir una clave").foregroundStyle(Color.primary)
                            Text("Gratis y sin tarjeta, para mayores de edad")
                        }
                    }
                }
            } header: {
                Text("Tu clave")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(Theme.orange)
                } else {
                    Text(isConnected ? "Guardada en el Llavero de este iPhone." : "Se guarda en el Llavero de este iPhone.")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Qué sale del iPhone").font(.headline)
                    Text("Solo la pregunta que haces, nunca tus eventos ni tus tareas. Tavily la guarda y puede usarla para mejorar: no escribas datos personales en lo que busques.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            if isConnected {
                Button("Quitar Tavily", role: .destructive) {
                    AssistantSettings.shared.removeSearch()
                    dismiss()
                }
            }
        }
        .navigationTitle("Tavily")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if isChecking {
                    ProgressView()
                } else {
                    Button("Guardar") { Task { await save() } }.disabled(typedKey.isEmpty)
                }
            }
        }
    }

    private func save() async {
        guard !typedKey.isEmpty, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            try await AssistantSettings.shared.checkSearch(newKey: typedKey)
            dismiss()
        } catch {
            problem = AssistantClient.isOffline(error) ? "No hay conexión a internet."
                : error as? WebSearch.Failure == .badKey ? "Esa clave no vale. Cópiala otra vez entera." : error.localizedDescription
        }
    }
}

/// Conectar Gemini u otro servicio: la clave, el modelo y qué sale del iPhone.
struct AssistantConnectionView: View {
    @State var connection: AssistantConnection
    @State private var key = ""
    @State private var hasKey = false
    @State private var models: [String] = []
    @State private var filter = ""
    @State private var problem: String?
    @State private var isLoading = false
    @State private var isRemoving = false
    @Environment(\.dismiss) private var dismiss

    private var isGemini: Bool { connection.base == nil }
    private var typedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSaved: Bool { AssistantSettings.shared.connections.contains { $0.id == connection.id } }
    private var title: String { connection.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Form {
            if !isGemini {
                Section {
                    TextField("Nombre", text: $connection.name)
                    TextField("https://openrouter.ai/api/v1", text: Binding(get: { connection.base ?? "" }, set: {
                        connection.base = $0
                        // La clave es de la dirección de antes: no se manda a otra.
                        hasKey = false
                        models = []
                    }))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Dirección")
                } header: {
                    Text("Servicio")
                } footer: {
                    Text("Cualquiera que funcione como OpenAI. La dirección, con https:// y hasta /v1.")
                }
            }

            Section {
                if hasKey {
                    LabeledContent {
                        Button("Cambiar") {
                            hasKey = false
                            models = []
                        }
                        .foregroundStyle(Theme.orange)
                    } label: {
                        Text("••••••••••••")
                            .accessibilityLabel("Clave puesta")
                        Text("Guardada en el Llavero de este iPhone")
                    }
                } else {
                    SecureField("Pega aquí tu clave", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { Task { await load() } }
                    Button("Comprobar y ver los modelos") { Task { await load() } }
                        .disabled(typedKey.isEmpty || isLoading)
                }
                if isGemini, let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link(destination: url) {
                        LabeledContent {
                            Image(systemName: "arrow.up.right").foregroundStyle(Theme.orange)
                        } label: {
                            Text("Conseguir una clave").foregroundStyle(Color.primary)
                            Text("Google AI Studio, para mayores de 18 años")
                        }
                    }
                }
            } header: {
                Text("Tu clave")
            } footer: {
                if let problem { Text(problem).foregroundStyle(Theme.orange) }
            }

            if isLoading || !models.isEmpty { modelSection }

            if isGemini {
                Section {
                    Toggle(isOn: $connection.searchesWeb) {
                        Text("Buscar en Google")
                        Text("Necesita una clave de pago")
                    }
                } footer: {
                    Text("Sin esto, el tiempo, los datos y las búsquedas siguen saliendo de Open-Meteo, Wikidata, Wikipedia y Tavily.")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Qué sale del iPhone").font(.headline)
                    Text(privacy).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }

            if isSaved {
                Button("Quitar \(title)", role: .destructive) { isRemoving = true }
            }
        }
        .navigationTitle(title.isEmpty ? "Otro servicio" : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Guardar", action: save)
                    .disabled(connection.model.isEmpty || title.isEmpty || (!hasKey && typedKey.isEmpty))
            }
        }
        .confirmationDialog("¿Quitar \(title)?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Quitar", role: .destructive) {
                AssistantSettings.shared.remove(connection)
                dismiss()
            }
        } message: {
            Text("Se borra su clave de este iPhone y vuelve a contestar Apple.")
        }
        .task {
            hasKey = KeychainStore.value(for: connection.id) != nil
            if hasKey { await load() }
        }
    }

    private var modelSection: some View {
        Section("Modelo · los que permite tu clave") {
            if isLoading {
                HStack(spacing: Space.s) {
                    ProgressView()
                    Text("Preguntando a \(title.isEmpty ? "el servicio" : title)…").foregroundStyle(Theme.secondaryText)
                }
            }
            if models.count > 12 {
                TextField("Buscar un modelo", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            ForEach(models.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) || $0 == connection.model }, id: \.self) { model in
                Button { connection.model = model } label: {
                    HStack {
                        Text(model).foregroundStyle(Color.primary)
                        Spacer()
                        if model == connection.model {
                            Image(systemName: "checkmark").foregroundStyle(Theme.orange).accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(model == connection.model ? .isSelected : [])
            }
        }
    }

    private var privacy: String {
        "Lo que preguntas y los eventos o tareas que haga falta mirar, también los de solo lectura. " + (isGemini
            ? "Con una clave gratis, Google puede usarlo para mejorar sus productos. "
            : "Lo que haga con ello depende de ese servicio. ") + "Con Apple no sale nada."
    }

    private func load() async {
        guard !isLoading else { return }
        problem = nil
        if !isGemini { connection.base = AssistantConnection.tidy(connection.base ?? "") }
        guard let used = hasKey ? KeychainStore.value(for: connection.id) : typedKey, !used.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let service = connection.service
            let (data, status) = try await AssistantClient.send(service.modelsRequest(key: used))
            models = try service.models(from: data, status: status)
            if models.isEmpty { problem = "Esa clave no permite ningún modelo que sirva." }
            if !models.contains(connection.model) { connection.model = service.suggested(from: models) ?? "" }
        } catch {
            guard !Task.isCancelled else { return }
            models = []
            problem = AssistantClient.isOffline(error) ? "No hay conexión a internet." : error.localizedDescription
        }
    }

    private func save() {
        connection.name = title
        if AssistantSettings.shared.save(connection, key: hasKey ? nil : typedKey) {
            dismiss()
        } else {
            problem = "El iPhone no ha podido guardar la clave. Vuelve a intentarlo."
        }
    }
}
