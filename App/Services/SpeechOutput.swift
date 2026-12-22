@preconcurrency import AVFoundation
import Foundation

/// Lee en voz alta en el iPhone, sin conexión. Las voces de Siri no están disponibles para otras
/// apps: usa la mejor voz en español que haya descargada.
@MainActor
final class SpeechOutput {
    private let synthesizer = AVSpeechSynthesizer()
    private var bridge: SpeechBridge?
    private var current: (utterance: AVSpeechUtterance, finish: CheckedContinuation<Void, Never>)?
    /// Cómo estaba el audio antes de hablar, para dejarlo igual al terminar.
    private var previousAudio: (category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions)?

    init() {
        let bridge = SpeechBridge { [weak self] id in
            Task { @MainActor in self?.ended(id) }
        }
        self.bridge = bridge
        synthesizer.delegate = bridge
    }

    /// Habla y vuelve al terminar o al cortarla con `stop()`. Se oye también con el iPhone en
    /// silencio, porque la conversación la ha empezado la persona; la música baja mientras.
    func say(_ text: String) async {
        stop()
        guard !text.isEmpty, !Task.isCancelled else { return }
        let session = AVAudioSession.sharedInstance()
        previousAudio = (session.category, session.mode, session.categoryOptions)
        try? session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            current = (utterance, continuation)
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        guard current != nil else { return }
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    /// El aviso de una frase anterior, que puede llegar tarde, no corta la nueva.
    private func ended(_ id: ObjectIdentifier) {
        guard let current, ObjectIdentifier(current.utterance) == id else { return }
        finish()
    }

    private func finish() {
        guard let current else { return }
        self.current = nil
        let previous = previousAudio
        previousAudio = nil
        if !PhaseAlertPlayer.shared.releasesAudioLater() {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            if let previous {
                try? session.setCategory(previous.category, mode: previous.mode, options: previous.options)
            }
        }
        current.finish.resume()
    }

    /// Las que se pueden elegir en «Tu asistente».
    static var spanishVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("es-") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.name, $0.language) < ($1.name, $1.language) }
    }

    /// La elegida. Si no hay, la mejorada o prémium de tu país, si no la de otro y, si no hay, la normal del sistema
    /// (entre las normales también están las robóticas: esa la elige iOS).
    static func voice() -> AVSpeechSynthesisVoice? {
        if let chosen = AssistantSettings.shared.voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:)) { return chosen }
        let locale = Locale.current
        let language = locale.language.languageCode == .spanish ? "es-" + (locale.region?.identifier ?? "ES") : "es-ES"
        func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int) {
            (voice.language == language ? 1 : 0, voice.quality.rawValue)
        }
        return spanishVoices
            .filter { $0.quality != .default }
            .max { rank($0) < rank($1) }
            ?? AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "es-ES")
    }
}

/// AVFoundation avisa fuera del actor principal.
private final class SpeechBridge: NSObject, AVSpeechSynthesizerDelegate, Sendable {
    private let ended: @Sendable (ObjectIdentifier) -> Void

    init(ended: @escaping @Sendable (ObjectIdentifier) -> Void) {
        self.ended = ended
        super.init()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }
}
