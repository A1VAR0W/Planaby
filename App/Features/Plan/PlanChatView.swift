import SwiftData
import SwiftUI

/// La secretaria, escrita o hablada: contesta sobre tu agenda y planifica. Hay una sola propuesta
/// activa: cada mensaje la modifica (sin duplicar ni empezar de cero) y nada se guarda hasta
/// «Aceptar propuesta».
struct PlanChatView: View {
    /// Se abre ya escuchando.
    var startsTalking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Environment(PlanInbox.self) private var inbox
    @State private var assistant = PlanningAssistant()
    @State private var talk = SecretaryVoice()
    @State private var hasStarted = false
    @State private var input = ""
    @State private var reviewing = false
    @State private var modifying = false
    @State private var confirmingClear = false
    @State private var attachments: [ImportedAttachment] = []
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var importing = 0
    @State private var confirmingDiscard = false
    /// Lo que la propuesta pone a la vez que otra cosa, para la alerta de «Aceptar».
    @State private var overlapping: [OverlapNotice.Clash] = []
    /// La petición en curso, para poder cancelarla.
    @State private var sending: Task<Void, Never>?
    @FocusState private var inputFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let suggestions = [
        "¿Qué tengo hoy?",
        "¿Cuál es mi próxima reunión?",
        "Entregar el informe el viernes, unas 6 horas",
        "Reunión con el equipo mañana a las 10",
    ]

    var body: some View {
        conversation
        .background {
            ZStack {
                Color.black
                if talk.isOn {
                    BreathingGlow(tint: Theme.orange, strength: 0.26)
                        .transition(.opacity)
                }
            }
            .ignoresSafeArea()
            .animation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion), value: talk.isOn)
        }
        .navigationTitle("Secretaria")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar", systemImage: "xmark") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Borrar conversación", systemImage: "trash") { confirmingClear = true }
                    .disabled(assistant.messages.isEmpty || assistant.isThinking)
            }
        }
        .overlapAlert($overlapping, confirm: "Aceptar igualmente", cancel: "Cancelar") {
            talk.perform { assistant.acceptActive(context: context) }
        }
        .confirmationDialog("¿Borrar la conversación?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) { assistant.clearHistory() }
        } message: {
            Text("Lo que ya está en tu plan no cambia.")
        }
        .confirmationDialog("¿Descartar la propuesta?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { talk.perform { assistant.discardActive() } }
        } message: {
            Text("No se guardará nada en tu calendario.")
        }
        .navigationDestination(isPresented: $reviewing) {
            ProposalReviewView(draft: draftBinding, onAccepted: {
                assistant.markAccepted()
                reviewing = false
            }, onAskAI: {
                reviewing = false
                startModifying()
            })
            .onAppear { assistant.beginManualEdits() }
            .onDisappear { assistant.endManualEdits() }
        }
        .task {
            assistant.restore(context: context)
            if let pending = inbox.pending {
                inbox.pending = nil
                await assistant.send(pending, context: context)
            } else if startsTalking, !hasStarted {
                startTalking()
            }
            // Al volver de la revisión, el micrófono no se enciende solo.
            hasStarted = true
        }
        // Ni el micrófono ni la voz siguen al cerrar, al revisar o al salir de Planaby.
        .onDisappear { talk.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { talk.stop() }
        }
    }

    private func startTalking() {
        inputFocused = false
        talk.start(with: assistant) { text in
            let files = attachments
            attachments = []
            let handled = await assistant.send(text, attachments: files, context: context)
            if !handled, attachments.isEmpty { attachments = files }
        }
    }

    /// «Aceptar propuesta» desde la tarjeta: si algo coincide con lo que ya hay, primero la alerta.
    private func requestAccept() {
        guard let draft = assistant.draft else { return }
        let found = PlanBuilder.clashes(in: draft, context: context)
        if found.isEmpty { talk.perform { assistant.acceptActive(context: context) } } else { overlapping = found }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.m) {
                    if assistant.messages.isEmpty {
                        intro
                    }
                    ForEach(assistant.messages) { message in
                        MessageBubble(
                            message: message, assistant: assistant,
                            onReview: {
                                talk.stop()
                                reviewing = true
                            },
                            onModify: startModifying,
                            onAccept: requestAccept,
                            onUndo: { talk.perform { assistant.undo(context: context) } },
                            onRedo: { talk.perform { assistant.redo(context: context) } },
                            onChooseMode: { mode in talk.perform { assistant.chooseMode(mode, for: message.id, context: context) } },
                            onChoose: { option in talk.perform { assistant.choose(option, context: context) } },
                            onAnswer: { choice in sendQuick(choice) },
                            onRetry: { begin { await assistant.retry(context: context) } },
                            onDiscard: { confirmingDiscard = true }
                        )
                        .id(message.id)
                        .transition(.rise(reduceMotion: reduceMotion))
                    }
                    if assistant.isThinking, !talk.isOn {
                        HStack(spacing: Space.s) {
                            SunsetLoader(phase: .current, size: 44)
                            Text(LocalModel.shared.phase == .loading ? "Preparando la IA local…" : "Organizando…")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer(minLength: Space.s)
                            Button("Cancelar") { sending?.cancel() }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.orange)
                                .frame(minHeight: 44)
                                .buttonStyle(.pressable)
                        }
                        .padding(.vertical, Space.s)
                        .id("thinking")
                        .transition(.opacity)
                    }
                }
                .padding(Space.m)
                .animation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion), value: assistant.messages.count)
                .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: assistant.isThinking)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: assistant.messages.count) {
                if let last = assistant.messages.last?.id {
                    withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let suggestion = assistant.suggestion {
                    RememberCard(question: suggestion.question) { assistant.answerSuggestion($0) }
                        .id(suggestion.key)
                        .transition(.rise(reduceMotion: reduceMotion))
                }
                if talk.isOn {
                    SecretaryPanel(talk: talk, isBusy: assistant.isThinking) { talk.stop() }
                        .transition(.rise(reduceMotion: reduceMotion))
                } else {
                    composer
                }
            }
        }
        .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: talk.isOn)
        .animation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion), value: assistant.suggestion)
        // La IA local se carga al empezar a escribir (no al abrir el chat): cuando envías, ya
        // está lista.
        .onChange(of: input.isEmpty) { _, empty in
            if !empty { LocalModel.shared.prepare() }
        }
        .onChange(of: attachments.count) { _, count in
            if count > 0 { LocalModel.shared.prepare() }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Image(systemName: "sparkles")
                .font(.title)
                .foregroundStyle(Theme.orange)
                .accessibilityHidden(true)
            Text(FocusProfile.clean(PersonalProfile.shared.profile.name).map { "Hola, \($0). ¿En qué te ayudo?" } ?? "¿En qué te ayudo?")
                .font(.title2.weight(.semibold))
            Text("Pregúntame por tu agenda, tus tareas o tus mensajes, o cuéntame qué tienes que hacer y lo organizo. No guardo nada sin que lo confirmes.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            // Sin IA también contesta y añade eventos sencillos.
            if let reason = assistant.unavailableReason {
                Label(reason, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.amber)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Self.suggestions, id: \.self) { suggestion in
                    Button {
                        sendQuick(suggestion)
                    } label: {
                        Text(suggestion)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, Space.m)
                            .frame(minHeight: 44)
                            .background(Theme.surface, in: .capsule)
                    }
                    .buttonStyle(.pressable)
                    .staggeredAppear(Self.suggestions.firstIndex(of: suggestion) ?? 0)
                }
            }
        }
        .padding(.top, Space.l)
    }

    private var composer: some View {
        let hasContent = !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
        let canSend = hasContent && !assistant.isThinking && importing == 0
        return VStack(alignment: .leading, spacing: Space.s) {
            // Mientras escribes, la IA local se va cargando.
            if LocalModel.shared.phase == .loading, !assistant.isThinking {
                HStack(spacing: Space.s) {
                    SunsetLoader(phase: .preparing, size: 30)
                    Text("Preparando la IA local mientras escribes…")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .transition(.opacity)
            }
            if let draft = assistant.draft, modifying || inputFocused, !assistant.isThinking {
                ProposalChips(draft: draft, canUndo: assistant.canUndo) { starter in
                    input = starter
                    inputFocused = true
                } onUndo: {
                    assistant.undo(context: context)
                }
                .padding(.horizontal, -Space.m)
            }
            if !attachments.isEmpty || importing > 0 {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(attachments) { file in
                            AttachmentChip(name: file.name, kind: file.kind) {
                                AttachmentStore.delete(file.fileName)
                                attachments.removeAll { $0.id == file.id }
                            }
                        }
                        if importing > 0 {
                            ProgressView().padding(.horizontal, Space.s)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                Menu {
                    Button("Capturas o fotos", systemImage: "photo.on.rectangle") { showsPhotos = true }
                    Button("Archivo", systemImage: "doc.badge.plus") { showsFiles = true }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Adjuntar")
                .attachmentImporters(photos: $showsPhotos, files: $showsFiles, importing: $importing) { attachments.append($0) }
                TextField(assistant.draft == nil ? "Escribe qué quieres planificar" : "¿Qué quieres cambiar?", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s + 2)
                    .frame(minHeight: 44)
                    .background(Theme.surface, in: .rect(cornerRadius: 22))
                sendButton(hasContent: hasContent, isEnabled: hasContent ? canSend : !assistant.isThinking && importing == 0)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(.black)
        .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: LocalModel.shared.phase)
    }

    /// Sin nada que enviar, el mismo botón sirve para hablar.
    private func sendButton(hasContent: Bool, isEnabled: Bool) -> some View {
        Button {
            if hasContent { send() } else { startTalking() }
        } label: {
            Image(systemName: hasContent ? "arrow.up" : "mic.fill")
                .font(.body.weight(.bold))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .tint(Theme.orange)
        .foregroundStyle(.black)
        .disabled(!isEnabled)
        .accessibilityLabel(hasContent ? "Enviar" : "Hablar con la secretaria")
    }

    /// Envía lo escrito. Si falla (sin IA, error o cancelación), el texto y los adjuntos vuelven
    /// al campo para no tener que escribirlo otra vez.
    private func send() {
        let text = input
        let files = attachments
        input = ""
        attachments = []
        modifying = false
        sending = Task {
            let handled = await assistant.send(text, attachments: files, context: context)
            if !handled, input.isEmpty, attachments.isEmpty {
                input = text
                attachments = files
            }
            sending = nil
        }
    }

    /// Una respuesta rápida o una sugerencia: se envía tal cual.
    private func sendQuick(_ text: String) {
        guard !assistant.isThinking else { return }
        begin { await assistant.send(text, context: context) }
    }

    /// Hablando, la respuesta también se dice; si no, se puede cancelar desde el chat.
    private func begin(_ turn: @escaping @MainActor () async -> Void) {
        if talk.isOn {
            talk.perform(turn)
        } else {
            sending = Task {
                await turn()
                sending = nil
            }
        }
    }

    /// «Modificar con IA»: la propuesta se queda y el cursor va al campo.
    private func startModifying() {
        talk.stop()
        modifying = true
        inputFocused = true
    }

    /// La revisión edita siempre la última versión de la propuesta activa.
    private var draftBinding: Binding<PlanDraft> {
        Binding(
            get: { assistant.draft ?? PlanDraft(items: [], tasks: [], summary: "", warnings: []) },
            set: { assistant.updateManually($0) }
        )
    }
}

private struct MessageBubble: View {
    let message: PlanningAssistant.Message
    let assistant: PlanningAssistant
    let onReview: () -> Void
    let onModify: () -> Void
    let onAccept: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onChooseMode: (PlanMode) -> Void
    let onChoose: (ProposalOption) -> Void
    let onAnswer: (String) -> Void
    let onRetry: () -> Void
    let onDiscard: () -> Void
    @State private var showsReport = false

    var body: some View {
        let isUser = message.role == .user
        let isActive = assistant.isActive(message)
        VStack(alignment: isUser ? .trailing : .leading, spacing: Space.s) {
            if !message.attachmentNames.isEmpty {
                Label(message.attachmentNames.joined(separator: ", "), systemImage: "paperclip")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            Text(message.text)
                .font(.body)
                .foregroundStyle(isUser ? Color.black : Color.white)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s + 2)
                .background(isUser ? Theme.orange : Theme.surface, in: .rect(cornerRadius: 20))
                .textSelection(.enabled)

            if !message.changes.isEmpty {
                ProposalChangeList(changes: message.changes, dimmed: !isActive)
                    .padding(.horizontal, Space.s)
            }

            if message.pending != nil {
                ModeChoice(onChoose: onChooseMode)
            }

            if !message.options.isEmpty {
                ProposalOptionsView(options: message.options, onChoose: onChoose)
            }

            if !message.choices.isEmpty {
                DetailChoicesView(choices: message.choices, onChoose: onAnswer)
            }

            if message.canRetry, assistant.canRetry {
                Button(action: onRetry) {
                    Label("Reintentar", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: 40)
                        .background(Theme.surface, in: .capsule)
                }
                .buttonStyle(.pressable)
                .foregroundStyle(Theme.orange)
            }

            if let state = message.proposal {
                ProposalCard(
                    draft: isActive ? assistant.draft : nil, state: isActive ? .active : (state == .active ? .replaced : state),
                    isFirst: message.changes.isEmpty && !message.asksToAccept,
                    asksToAccept: message.asksToAccept, canUndo: assistant.canUndo, canRedo: assistant.canRedo,
                    onReview: onReview, onModify: onModify, onAccept: onAccept, onUndo: onUndo, onRedo: onRedo,
                    onDiscard: onDiscard
                )
            }

            if message.report != nil {
                Button("Esto está mal") { showsReport = true }
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, Space.s)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(.pressable)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(isUser ? .leading : .trailing, message.proposal == nil ? Space.xxl : Space.s)
        .sheet(isPresented: $showsReport) {
            MistakeReportView(report: message.report ?? "")
        }
    }
}

/// «¿Recuerdo que…?»: lo que acabas de contestar, para la próxima vez. No interrumpe la conversación.
private struct RememberCard: View {
    let question: String
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label(question, systemImage: "lightbulb.fill")
                .font(.subheadline)
                .labelStyle(.titleAndIcon)
            HStack(spacing: Space.l) {
                Button("Recordar") { onAnswer(true) }
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.orange)
                Button("Ahora no") { onAnswer(false) }
                    .foregroundStyle(Theme.secondaryText)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
        }
        .padding(.top, Space.s)
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 20))
        // Opaco: el chat pasa por debajo.
        .background(.black, in: .rect(cornerRadius: 20))
        .padding(.horizontal, Space.m)
        .sensoryFeedback(.impact(weight: .light), trigger: question)
    }
}

/// «Esto está mal»: todo lo que se compartiría, a la vista. No se envía nada si no lo compartes.
private struct MistakeReportView: View {
    let report: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("Esto es todo lo que se comparte. No se envía nada si no pulsas «Compartir».")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                    Text(report)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .card()
                }
                .padding(Space.m)
            }
            .background(Color.black)
            .navigationTitle("Esto está mal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: report)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Adjunto pendiente de enviar, con botón para quitarlo.
private struct AttachmentChip: View {
    let name: String
    let kind: AttachmentKind
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: kind.symbol)
                .foregroundStyle(Theme.orange)
                .accessibilityHidden(true)
            Text(name)
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: 140)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Quitar \(name)")
        }
        .padding(.leading, Space.s + 2)
        .background(Theme.surface, in: .capsule)
    }
}
