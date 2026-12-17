import SwiftUI
import UIKit

/// La conversación hablada: escucha, responde en voz alta y vuelve a escuchar. Nunca escucha
/// mientras habla (se oiría a sí misma) y, si no dices nada, deja de escuchar. Usa el mismo chat
/// que se escribe, así que guardar sigue siendo pulsar «Aceptar propuesta».
@Observable
@MainActor
final class SecretaryVoice {
    enum Phase: Equatable { case off, listening, thinking, speaking, paused }
    typealias Turn = @MainActor () async -> Void

    private(set) var phase = Phase.off {
        didSet {
            guard phase != oldValue else { return }
            // Hablando no se toca la pantalla: sin esto, el iPhone se bloquea a media conversación.
            UIApplication.shared.isIdleTimerDisabled = [.listening, .thinking, .speaking].contains(phase)
                || LocalModel.shared.phase == .downloading
        }
    }
    private(set) var problem: String?
    /// Solo hay voces normales: se sugiere descargar una mejor.
    private(set) var needsBetterVoice = false
    let speech = SpeechCapture()
    /// Responde solo por escrito.
    var isMuted = UserDefaults.standard.bool(forKey: "secretary.muted") {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: "secretary.muted")
            if isMuted { output.stop() }
        }
    }

    @ObservationIgnored private let output = SpeechOutput()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var assistant: PlanningAssistant?
    @ObservationIgnored private var send: (@MainActor (String) async -> Void)?

    var isOn: Bool { phase != .off }

    func start(with assistant: PlanningAssistant, send: @escaping @MainActor (String) async -> Void) {
        self.assistant = assistant
        self.send = send
        needsBetterVoice = SpeechOutput.voice()?.quality == .default
        run()
    }

    func stop() {
        silence()
        phase = .off
        assistant = nil
        send = nil
    }

    /// El botón grande: terminar de hablar, cancelar, interrumpir o volver a hablar.
    func tap() {
        switch phase {
        case .listening where !speech.transcript.isEmpty: speech.stop()
        case .listening, .thinking: pause()
        case .speaking, .paused: run()
        case .off: break
        }
    }

    /// Un botón de la conversación: se hace, se dice la respuesta y se sigue escuchando.
    func perform(_ action: @escaping Turn) {
        // Lo que se está pensando (o aún cancelando) no se corta, ni se escucha hasta que acabe.
        if phase == .off || phase == .thinking || assistant?.isThinking == true {
            Task { await action() }
        } else {
            run(action)
        }
    }

    private func pause() {
        silence()
        phase = .paused
    }

    private func silence() {
        loop?.cancel()
        loop = nil
        speech.cancel()
        output.stop()
    }

    private func run(_ first: Turn? = nil) {
        silence()
        problem = nil
        // Ya, y no al arrancar la tarea: hasta entonces se vería la fase anterior.
        phase = first == nil ? .listening : .thinking
        loop = Task { await converse(first) }
    }

    private func converse(_ first: Turn?) async {
        guard let assistant, let send else { return }
        var turn = first
        while !Task.isCancelled {
            if turn == nil {
                phase = .listening
                // La IA local se carga mientras hablas.
                LocalModel.shared.prepare()
                let heard: String
                do {
                    heard = try await speech.listen()
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = ((error as? SpeechCapture.Failure) ?? .audio).message
                    phase = .paused
                    return
                }
                guard !Task.isCancelled else { return }
                let text = SpokenText.tidy(heard)
                guard !text.isEmpty, !SecretaryQuestion.isFarewell(text) else {
                    phase = .paused
                    return
                }
                turn = { await send(text) }
            }
            phase = .thinking
            let known = Set(assistant.messages.map(\.id))
            await turn?()
            turn = nil
            guard !Task.isCancelled else { return }
            let reply = assistant.messages
                .filter { $0.role == .assistant && !known.contains($0.id) }
                .map(\.text)
                .joined(separator: "\n")
            guard await deliver(SecretaryReply.spoken(reply)) else { return }
        }
    }

    /// false si hay que dejar de escuchar.
    private func deliver(_ reply: String) async -> Bool {
        guard !reply.isEmpty else { return true }
        if UIAccessibility.isVoiceOverRunning {
            // Lo lee VoiceOver; si se escuchara a la vez, se dictaría su voz.
            phase = .paused
            UIAccessibility.post(notification: .announcement, argument: reply)
            return false
        }
        guard !isMuted else { return true }
        phase = .speaking
        await output.say(reply)
        return !Task.isCancelled
    }
}

/// El panel de la conversación hablada: lo que se oye, el botón grande y su estado.
struct SecretaryPanel: View {
    let talk: SecretaryVoice
    /// El asistente sigue con una petición (p. ej. mientras se cancela).
    let isBusy: Bool
    let onKeyboard: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transcript: String { talk.phase == .listening ? talk.speech.transcript : "" }
    private var isWaiting: Bool { talk.phase == .paused && isBusy }

    private var title: String {
        switch talk.phase {
        case .off: ""
        case .listening:
            if !transcript.isEmpty { transcript } else { talk.speech.isListening ? "Te escucho" : "Un momento…" }
        case .thinking: LocalModel.shared.phase == .loading ? "Preparando la IA local…" : "Pensando…"
        case .speaking: "Te respondo"
        case .paused: isWaiting ? "Cancelando…" : (talk.problem ?? "¿Te ayudo con algo más?")
        }
    }

    private var hint: String {
        switch talk.phase {
        case .off: ""
        case .listening: transcript.isEmpty ? "Prueba con «¿Qué tengo mañana?»" : "Toca cuando termines"
        case .thinking: "Toca para cancelar"
        case .speaking: "Toca para interrumpir"
        case .paused:
            talk.needsBetterVoice && !talk.isMuted && talk.problem == nil
                ? "Toca para hablar. Para una voz más natural, descarga una mejorada en los ajustes de Accesibilidad de iOS."
                : "Toca para hablar"
        }
    }

    private var action: String {
        switch talk.phase {
        case .listening: transcript.isEmpty ? "Dejar de escuchar" : "Terminar de hablar"
        case .thinking: "Cancelar"
        case .speaking: "Interrumpir y hablar"
        case .off, .paused: "Hablar"
        }
    }

    var body: some View {
        VStack(spacing: Space.s) {
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                // Al dictar mucho, se ve lo último que se ha dicho.
                .truncationMode(.head)
                .frame(maxWidth: .infinity, minHeight: 32)
                .modifier(InstantText())
                .accessibilityAddTraits(.updatesFrequently)

            HStack {
                side(talk.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                     label: talk.isMuted ? "Activar la voz" : "Silenciar la voz") { talk.isMuted.toggle() }
                Spacer()
                Button { talk.tap() } label: {
                    SecretaryOrb(phase: talk.phase, level: talk.speech.level)
                }
                .buttonStyle(.pressable)
                .disabled(isWaiting)
                .accessibilityLabel(action)
                Spacer()
                side("keyboard", label: "Escribir", action: onKeyboard)
            }

            Text(hint)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(InstantText())
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .glassEffect(.regular, in: .rect(cornerRadius: 36))
        .padding(.horizontal, Space.s)
        .padding(.bottom, Space.s)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: talk.phase)
        .sensoryFeedback(.selection, trigger: talk.phase)
    }

    private func side(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .background(Theme.surface, in: .circle)
        .accessibilityLabel(label)
    }
}

/// Cambia de texto de golpe: fundidos, el anterior y el nuevo se montan y no se lee ninguno.
private struct InstantText: ViewModifier {
    func body(content: Content) -> some View {
        content
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
    }
}

/// Un sol que late con tu voz al escuchar y con la suya al hablar. Pensando, es el atardecer de
/// Planaby.
private struct SecretaryOrb: View {
    let phase: SecretaryVoice.Phase
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = 0.0

    private static let size: CGFloat = 88

    var body: some View {
        let pulses = phase == .speaking && !reduceMotion
        let energy = reduceMotion ? 0 : (phase == .listening ? level : pulse)
        ZStack {
            ForEach(1..<3) { ring in
                Circle()
                    .fill(Theme.orange.opacity(0.24 / Double(ring)))
                    .scaleEffect(1 + (0.06 + 0.22 * energy) * Double(ring))
                    .animation(.easeOut(duration: 0.14), value: level)
            }
            if phase == .thinking {
                Circle().fill(.black)
                SunsetLoader(phase: .current, size: 60)
            } else {
                Circle()
                    .fill(LinearGradient(colors: [Theme.sand, Theme.orange], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Theme.orange.opacity(0.5), radius: 18)
                Image(systemName: phase == .speaking ? "waveform" : "mic.fill")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(.black)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .frame(width: Self.size, height: Self.size)
        // Sitio para las ondas, que crecen sin empujar nada.
        .padding(Space.l)
        .opacity(phase == .paused ? 0.85 : 1)
        .task(id: pulses) {
            while pulses, !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.6)) { pulse = pulse == 0 ? 0.8 : 0 }
                try? await Task.sleep(for: .milliseconds(600))
            }
            if !pulses { pulse = 0 }
        }
    }
}
