import AVFoundation
import SwiftUI

/// Ajustes › Tu asistente: cómo se llama, con qué voz habla y quién contesta.
struct AssistantView: View {
    @State private var editing: AssistantConnection?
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
                choice("Apple", AIProvider.isAvailable ? "En el iPhone · sin clave" : "Ahora no está disponible", id: nil)
                if LocalModel.shared.installed.contains(LocalModel.shared.choice) {
                    choice("Qwen", "\(LocalModel.shared.choice.title) · en el iPhone, más lento", id: AssistantConnection.qwen.id)
                }
                NavigationLink {
                    LocalModelView()
                } label: {
                    row("Modelo de Qwen", "Descargarlo, cambiarlo o borrarlo", trailing: EmptyView())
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
                Toggle("Buscar en toda la web", isOn: $settings.canSearch)
            } header: {
                Text("Buscar en internet")
            } footer: {
                Text("Noticias, precios, horarios y lo que no está en Wikipedia. Gratis y sin cuenta. Lo busca Parallel, que solo recibe tu pregunta y tu país, nunca tu agenda. Puede guardarla: no escribas datos personales en lo que busques.")
            }

            Section("Qué puede hacer") {
                row("Una cosa sencilla", "Al momento, con «Deshacer»", trailing: EmptyView())
                row("Varios cambios, borrar, algo de internet o dicho por voz", "Te lo enseña y lo confirmas con un toque", trailing: EmptyView())
                row("Outlook y otros calendarios de solo lectura", "Nunca los cambia", trailing: EmptyView())
            }
        }
        .navigationTitle("Tu asistente")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { connection in
            NavigationStack { AssistantConnectionView(connection: connection) }
        }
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
                    Text("Sin esto, el tiempo, los datos y las búsquedas siguen saliendo de Open-Meteo, Wikidata, Wikipedia y Parallel.")
                }
            }

            if !isGemini {
                Section {
                    Toggle("Busca él mismo en internet", isOn: $connection.searchesWeb)
                    Toggle("Darle mi agenda de entrada", isOn: Binding(
                        get: { connection.sharesContext ?? false }, set: { connection.sharesContext = $0 }
                    ))
                } footer: {
                    Text("Lo primero, solo si tu servicio sabe buscar, como el puente con Codex; si no, busca Parallel. Con lo segundo contesta antes: recibe siempre tus próximas dos semanas, tus tareas, tu horario, tus mejores horas y tu método.")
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
        "Lo que preguntas y \(connection.sharesContext == true ? "tu agenda de dos semanas, tus tareas y tu horario" : "los eventos o tareas que haga falta mirar"), también los de solo lectura. " + (isGemini
            ? "Con una clave gratis, Google puede usarlo para mejorar sus productos. "
            : "Lo que haga con ello depende de ese servicio. ") + "Con Apple, tu agenda no sale."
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
