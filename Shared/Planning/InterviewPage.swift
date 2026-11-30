import Foundation

/// Las preguntas de «Sobre ti», en orden. Cada una cambia una regla o lo que se le cuenta a la IA:
/// lo que no cambia nada no se pregunta.
enum InterviewPage: String, CaseIterable, Identifiable, Sendable {
    case welcome, occupation, job, studies, words
    case peaks, lows, block, order, schedule
    case breaks, appointments, load, note, result

    var id: String { rawValue }

    /// Nombre corto, para editar cada respuesta por separado.
    var title: String {
        switch self {
        case .welcome: "Tu nombre"
        case .occupation: "A qué te dedicas"
        case .job: "Tu trabajo"
        case .studies: "Tus estudios"
        case .words: "Trabajo o Normal"
        case .peaks: "Cuándo rindes más"
        case .lows: "Cuándo te cuesta más"
        case .block: "Cuánto aguantas de un tirón"
        case .order: "Cómo empiezas"
        case .schedule: "Tu horario"
        case .breaks: "Pausas que no se tocan"
        case .appointments: "Tus citas"
        case .load: "Tus días"
        case .note: "Con tus palabras"
        case .result: "Todo listo"
        }
    }

    var symbol: String {
        switch self {
        case .welcome: "person.fill"
        case .occupation: "square.grid.2x2.fill"
        case .job: "briefcase.fill"
        case .studies: "graduationcap.fill"
        case .words: "text.bubble.fill"
        case .peaks: "bolt.fill"
        case .lows: "battery.25percent"
        case .block: "timer"
        case .order: "list.number"
        case .schedule: "clock.fill"
        case .breaks: "fork.knife"
        case .appointments: "calendar"
        case .load: "circle.lefthalf.filled"
        case .note: "quote.bubble.fill"
        case .result: "checkmark.circle.fill"
        }
    }

    var isRhythm: Bool {
        switch self {
        case .peaks, .lows, .block, .order, .schedule: true
        default: false
        }
    }

    /// Grupo que se ve sobre la pregunta.
    var group: String {
        switch self {
        case .welcome, .occupation, .job, .studies, .words: "Tú"
        case .peaks, .lows, .block, .order, .schedule: "Tu ritmo"
        case .breaks, .appointments, .load, .note, .result: "Tu día"
        }
    }

    /// Solo las que tocan: el trabajo a quien trabaja, los estudios a quien estudia y el ritmo a
    /// quien no lo haya contestado ya.
    static func pages(for profile: FocusProfile, includesRhythm: Bool) -> [InterviewPage] {
        allCases.filter { page in
            switch page {
            case .job: profile.works
            case .studies: profile.isStudent
            default: includesRhythm || !page.isRhythm
            }
        }
    }

    /// Por dónde empezar: donde se dejó, si esa pregunta sigue tocando.
    static func start(for profile: FocusProfile, includesRhythm: Bool) -> InterviewPage {
        guard let saved = profile.resumePage.flatMap({ InterviewPage(rawValue: $0) }),
              pages(for: profile, includesRhythm: includesRhythm).contains(saved) else { return .welcome }
        return saved
    }
}

extension FocusProfile {
    /// Las preguntas de ritmo traen un valor por defecto aunque no se hayan contestado.
    func hasAnswered(_ page: InterviewPage) -> Bool {
        isCompleted || (answeredRhythm ?? []).contains(page.rawValue)
    }

    mutating func markAnswered(_ page: InterviewPage) {
        let answered = (answeredRhythm ?? []).union([page.rawValue])
        answeredRhythm = answered
        let needed: [InterviewPage] = [.peaks, .block, .order]
        if needed.allSatisfy({ answered.contains($0.rawValue) }) { isCompleted = true }
    }

    /// Lo contestado, en una línea. nil: sin contestar. El horario se guarda en cada plan, no aquí.
    func answer(to page: InterviewPage) -> String? {
        var parts: [String] = []
        switch page {
        case .welcome:
            return Self.clean(name)
        case .occupation:
            parts = Occupation.allCases.filter { occupations?.contains($0) ?? false }.map(\.title)
        case .job:
            parts = [Self.clean(jobTitle), jobField?.title].compactMap { $0 }
        case .studies:
            parts = [Self.clean(studySubject), studies?.title].compactMap { $0 }
        case .words:
            if let workWords, !workWords.isEmpty { parts.append("Trabajo: " + workWords.joined(separator: ", ")) }
            if let personalWords, !personalWords.isEmpty { parts.append("Normal: " + personalWords.joined(separator: ", ")) }
            return parts.isEmpty ? nil : parts.joined(separator: ". ")
        case .peaks:
            guard hasAnswered(.peaks) else { return nil }
            parts = DayPeriod.allCases.filter { peaks.contains($0) }.map(\.title)
        case .lows:
            guard hasAnswered(.lows) else { return nil }
            parts = lows.isEmpty ? ["Ninguna franja"] : DayPeriod.allCases.filter { lows.contains($0) }.map(\.title)
        case .block:
            return hasAnswered(.block) ? "Bloques de hasta " + ProposalFormat.minutes(blockMinutes) : nil
        case .order:
            guard hasAnswered(.order) else { return nil }
            return hardFirst ? "Por lo difícil" : "Por algo fácil"
        case .breaks:
            parts = (breaks ?? []).map {
                "\($0.name) \(ProposalFormat.clock($0.startMinute))–\(ProposalFormat.clock($0.endMinute))"
            }
        case .appointments:
            for category in EventCategory.allCases {
                guard let minutes = usualMinutes?[category.rawValue] else { continue }
                parts.append("\(category.title) \(ProposalFormat.minutes(minutes))")
            }
            if let reminderMinutes { parts.append("aviso \(ProposalFormat.minutes(reminderMinutes)) antes") }
        case .load:
            if let load { parts.append(load.title) }
            if let finishesEarly { parts.append(finishesEarly ? "terminar cuanto antes" : "repartido hasta la entrega") }
        case .note:
            return Self.clean(note)
        case .schedule, .result:
            return nil
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Añade una palabra a un plan y la quita del otro: en los dos a la vez no decidiría nada.
    mutating func addWord(_ text: String, to mode: PlanMode) {
        guard let cleaned = Self.clean(text) else { return }
        let word = String(cleaned.prefix(40))
        guard !ProposalText.words(word).isEmpty else { return }
        removeWord(word)
        switch mode {
        case .work: workWords = (workWords ?? []) + [word]
        case .personal: personalWords = (personalWords ?? []) + [word]
        }
    }

    mutating func removeWord(_ word: String) {
        let key = ProposalText.words(word)
        workWords = workWords?.filter { ProposalText.words($0) != key }
        personalWords = personalWords?.filter { ProposalText.words($0) != key }
    }
}
