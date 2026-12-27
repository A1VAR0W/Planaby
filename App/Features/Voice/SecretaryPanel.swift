import SwiftUI

/// El panel flotante del secretario: se abre con el botón del centro de la barra, encima de la
/// pantalla en la que estés, y se cierra con el mismo botón o tocando fuera.
struct SecretaryPanel: View {
    @State private var chat = SecretaryChat.shared
    @State private var input = ""
    @State private var contentHeight: CGFloat = 0
    @FocusState private var isTyping: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var talk: SecretaryVoice { chat.talk }

    var body: some View {
        VStack(spacing: Space.s) {
            if let notice = chat.notice {
                toast(notice).transition(.rise(reduceMotion: reduceMotion))
            }
            panel
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: chat.notice)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: chat.lines.count)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: talk.phase)
        .sensoryFeedback(.selection, trigger: talk.phase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SecretaryChat.name)
        .accessibilityAction(.escape) { chat.isOpen = false }
    }

    /// Informa sin meterse en la conversación.
    private func toast(_ text: String) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: "info.circle").foregroundStyle(Theme.orange).accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            side("xmark", label: "Cerrar el aviso") { chat.closeNotice() }
        }
        .padding(.leading, Space.m)
        .padding(.vertical, 2)
        .background(Theme.surface, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.hairline) }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            conversation
            if !chat.waiting.isEmpty { confirmation }
            if talk.isOn { voiceRow } else { textRow }
        }
        .padding(Space.m)
        .background(Color(red: 0.10, green: 0.09, blue: 0.08), in: .rect(cornerRadius: 30))
        .overlay { RoundedRectangle(cornerRadius: 30).strokeBorder(Theme.orange.opacity(0.28)) }
        .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
    }

    // MARK: - Conversación

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if chat.lines.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("¿En qué te ayudo?").font(.title3.weight(.semibold))
                        Text("Pregunta por tu agenda, el tiempo o algo que quieras saber, o pide que añada, mueva o borre algo.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                ForEach(chat.lines) { line in
                    if line.isUser { question(line.text) } else { answer(line) }
                }
                if chat.isThinking {
                    HStack(spacing: Space.s) {
                        SunsetLoader(size: 28)
                        Text("Pensando…").foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        // Tan alto como lo que se ha dicho, hasta un tope; con el teclado, lo que quede.
        .frame(minHeight: 0, maxHeight: min(contentHeight, verticalSizeClass == .compact ? 130 : 340))
    }

    private func question(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.10), in: .rect(cornerRadius: 18))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Tú: \(text)")
    }

    private func answer(_ line: SecretaryChat.Line) -> some View {
        let parts = line.text.split(separator: "\n", maxSplits: 1).map(String.init)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text(parts.first ?? "").font(.headline)
            if parts.count > 1 {
                Text(parts[1]).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            if line.undo != nil {
                Button("Deshacer", systemImage: "arrow.uturn.backward") { chat.undo(line) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.orange)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var confirmation: some View {
        HStack(spacing: Space.s) {
            Button("Hacerlo") { talk.perform { chat.confirm() } }
                .buttonStyle(.glassProminent)
                .tint(Theme.orange)
                .foregroundStyle(.black)
            Button("No") { talk.perform { chat.dismiss() } }
                .buttonStyle(.glass)
        }
        .controlSize(.large)
        .font(.headline)
    }

    // MARK: - Escribir y hablar

    private func ask(_ text: String) {
        if talk.isOn {
            talk.perform { await chat.send(text) }
        } else {
            Task { await chat.send(text) }
        }
    }

    private func submit() {
        let text = input
        input = ""
        ask(text)
    }

    private var hasText: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var textRow: some View {
        HStack(spacing: Space.s) {
            TextField("Escribe o toca para hablar", text: $input)
                .focused($isTyping)
                .submitLabel(.send)
                .onSubmit { if hasText { submit() } }
            if hasText {
                Button("Enviar", systemImage: "arrow.up", action: submit)
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(Theme.orange, in: .circle)
                    .buttonStyle(.pressable)
                    .disabled(chat.isThinking)
            } else {
                Button {
                    isTyping = false
                    talk.start { await chat.send($0, isSpoken: true) }
                } label: {
                    SecretaryOrb(phase: .paused, level: 0)
                }
                .buttonStyle(.pressable)
                .disabled(chat.isThinking)
                .accessibilityLabel("Hablar")
            }
        }
        .padding(.leading, Space.m)
        .padding(4)
        .background(.black.opacity(0.5), in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.hairline) }
    }

    private var voiceRow: some View {
        HStack(spacing: Space.s) {
            side("keyboard", label: "Escribir") { talk.stop() }
            Text(voiceStatus)
                .font(.subheadline)
                .lineLimit(2)
                // Al dictar mucho, se ve lo último que se ha dicho.
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.identity)
                .accessibilityAddTraits(.updatesFrequently)
            side(talk.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                 label: talk.isMuted ? "Activar la voz" : "Silenciar la voz") { talk.isMuted.toggle() }
            Button { talk.tap() } label: { SecretaryOrb(phase: talk.phase, level: talk.speech.level) }
                .buttonStyle(.pressable)
                .accessibilityLabel(voiceAction)
        }
        .padding(4)
        .background(.black.opacity(0.5), in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.orange.opacity(0.4)) }
    }

    private var voiceStatus: String {
        switch talk.phase {
        case .off: ""
        case .listening:
            !talk.speech.transcript.isEmpty ? talk.speech.transcript : (talk.speech.isListening ? "Te escucho" : "Un momento…")
        case .thinking: "Pensando…"
        case .speaking: "Te respondo"
        case .paused: talk.problem ?? "Toca para hablar"
        }
    }

    private var voiceAction: String {
        switch talk.phase {
        case .listening: talk.speech.transcript.isEmpty ? "Dejar de escuchar" : "Terminar de hablar"
        case .thinking: "Cancelar"
        case .speaking: "Interrumpir y hablar"
        case .off, .paused: "Hablar"
        }
    }

    private func side(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .buttonStyle(.pressable)
    }
}

/// El sol del secretario para la barra, que solo admite imágenes.
enum SecretaryIcon {
    @MainActor static let orb: UIImage = {
        let size = CGSize(width: 30, height: 30)
        let colors = [UIColor(Theme.sand).cgColor, UIColor(Theme.orange).cgColor] as CFArray
        return UIGraphicsImageRenderer(size: size).image { renderer in
            let area = renderer.cgContext
            area.addEllipse(in: CGRect(origin: .zero, size: size))
            area.clip()
            if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) {
                area.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }.withRenderingMode(.alwaysOriginal)
    }()
}
