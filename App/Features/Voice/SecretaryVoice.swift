import SwiftUI
import UIKit

/// La conversación hablada: escucha, responde en voz alta y vuelve a escuchar. Nunca escucha
/// mientras habla (se oiría a sí misma) y, si no dices nada, deja de escuchar.
@Observable
@MainActor
final class SecretaryVoice {
    enum Phase: Equatable { case off, listening, thinking, speaking, paused }
    /// Hace algo y devuelve lo que hay que decir.
    typealias Turn = @MainActor () async -> String

    private(set) var phase = Phase.off {
        didSet {
            guard phase != oldValue else { return }
            // Hablando no se toca la pantalla: sin esto, el iPhone se bloquea a media conversación.
            UIApplication.shared.isIdleTimerDisabled = [.listening, .thinking, .speaking].contains(phase)
                || LocalModel.shared.phase == .downloading
        }
    }
    private(set) var problem: String?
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
    @ObservationIgnored private var send: (@MainActor (String) async -> String)?

    var isOn: Bool { phase != .off }

    func start(send: @escaping @MainActor (String) async -> String) {
        self.send = send
        run()
    }

    func stop() {
        silence()
        phase = .off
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
        // Lo que se está pensando no se corta, ni se escucha hasta que acabe.
        if phase == .off || phase == .thinking {
            Task { _ = await action() }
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
        guard let send else { return }
        var turn = first
        while !Task.isCancelled {
            if turn == nil {
                phase = .listening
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
            let reply = await turn?() ?? ""
            turn = nil
            guard !Task.isCancelled else { return }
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

/// Un sol que late con tu voz al escuchar y con la suya al hablar. Pensando, es el atardecer de
/// Planaby.
struct SecretaryOrb: View {
    let phase: SecretaryVoice.Phase
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = 0.0

    private static let size: CGFloat = 46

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
                SunsetLoader(size: 32)
            } else {
                Circle()
                    .fill(LinearGradient(colors: [Theme.sand, Theme.orange], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Theme.orange.opacity(0.5), radius: 10)
                Image(systemName: phase == .speaking ? "waveform" : "mic.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .frame(width: Self.size, height: Self.size)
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
