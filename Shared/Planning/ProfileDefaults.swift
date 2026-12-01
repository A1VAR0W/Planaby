import Foundation

// Cómo se adapta Planaby a la persona con reglas, no solo con la IA. El orden es siempre el
// mismo: lo que dice ahora → su perfil → lo que deduce la IA → preguntar. El día y la hora de
// inicio nunca salen del perfil.

/// Tipo de cita, para su duración habitual. Lo decide la primera palabra del título que lo diga.
enum EventCategory: String, CaseIterable, Identifiable, Sendable {
    case meeting, call, appointment, lesson

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meeting: "Reuniones"
        case .call: "Llamadas"
        case .appointment: "Citas personales"
        case .lesson: "Clases"
        }
    }

    var symbol: String {
        switch self {
        case .meeting: "person.2.fill"
        case .call: "phone.fill"
        case .appointment: "cross.case.fill"
        case .lesson: "book.fill"
        }
    }

    private var words: Set<String> {
        switch self {
        case .meeting: ["reunion", "meeting", "comite", "daily", "standup", "retro"]
        case .call: ["llamada", "videollamada", "llamar"]
        case .appointment: [
            "cita", "dentista", "medico", "medica", "doctor", "doctora", "fisio", "fisioterapeuta", "peluqueria",
            "veterinario", "oculista", "dermatologo", "psicologo", "psicologa", "analitica",
        ]
        case .lesson: ["clase", "seminario", "tutoria"]
        }
    }

    static func detect(_ title: String) -> EventCategory? {
        for word in ProposalText.words(title) {
            if let match = allCases.first(where: { $0.words.contains(word) }) { return match }
        }
        return nil
    }
}

extension FocusProfile {
    /// El plan según las palabras de la persona. Gana la expresión más larga; si empatan Trabajo y
    /// Normal, no se decide.
    func mode(for title: String) -> PlanMode? {
        let text = " " + ProposalText.words(title).joined(separator: " ") + " "
        func longest(_ phrases: [String]?) -> Int {
            (phrases ?? [])
                .map { ProposalText.words($0).joined(separator: " ") }
                .filter { !$0.isEmpty && text.contains(" \($0) ") }
                .map(\.count).max() ?? 0
        }
        let work = longest(workWords)
        let personal = longest(personalWords)
        guard work != personal else { return nil }
        return work > personal ? .work : .personal
    }

    /// La duración habitual de una cita con ese título.
    func minutes(for title: String) -> Int? {
        EventCategory.detect(title).flatMap { usualMinutes?[$0.rawValue] }
    }
}

enum ProfileDefaults {
    /// Lo dicho ahora → el perfil → la IA. nil: hay que preguntarlo.
    static func mode(title: String, stated: PlanMode?, inferred: PlanMode?, profile: FocusProfile) -> PlanMode? {
        stated ?? profile.mode(for: title) ?? inferred
    }

    /// Cuándo avisar. El modelo pone 15 si no se dice nada: entonces manda el perfil.
    static func reminder(request: String, inferred: Int?, profile: FocusProfile) -> Int? {
        let says = ProposalText.words(request).contains {
            $0.hasPrefix("avis") || $0.hasPrefix("recuerd") || $0.hasPrefix("recordat")
        }
        return says ? inferred : (profile.reminderMinutes ?? inferred)
    }

    /// Sin IA, lo que casi siempre es de un plan o del otro. nil: se pregunta.
    static func obviousMode(_ title: String) -> PlanMode? {
        let words = Set(ProposalText.words(title))
        // «Reunión de vecinos» es personal aunque diga reunión.
        if !words.isDisjoint(with: ["vecinos", "padres", "colegio", "cole", "comunidad", "familia", "familiar"]) { return .personal }
        let personal = !words.isDisjoint(with: [
            "dentista", "medico", "medica", "doctor", "doctora", "fisio", "peluqueria", "veterinario", "oculista",
            "psicologo", "psicologa", "cena", "cumpleanos", "cine", "concierto", "gimnasio", "boda", "fiesta", "yoga",
            "pilates", "padel", "futbol", "amigos", "amigas",
        ])
        let work = !words.isDisjoint(with: [
            "reunion", "comite", "daily", "standup", "retro", "cliente", "clientes", "examen", "sprint",
        ])
        // «Cena con clientes» no está claro.
        guard personal != work else { return nil }
        return personal ? .personal : .work
    }
}

/// Algo que la persona acaba de contestar y que Planaby puede recordar, si ella quiere.
enum ProfileSuggestion: Equatable, Sendable {
    case word(String, PlanMode)
    case duration(EventCategory, Int)

    /// Solo si es nuevo y no se ha rechazado antes.
    static func learnWord(_ title: String, mode: PlanMode, profile: FocusProfile) -> ProfileSuggestion? {
        guard !ProposalText.words(title).isEmpty, profile.mode(for: title) == nil else { return nil }
        return ProfileSuggestion.word(title, mode).unlessDeclined(in: profile)
    }

    static func learnDuration(title: String, minutes: Int, profile: FocusProfile) -> ProfileSuggestion? {
        guard let category = EventCategory.detect(title), profile.usualMinutes?[category.rawValue] == nil,
              (5...240).contains(minutes) else { return nil }
        return ProfileSuggestion.duration(category, minutes).unlessDeclined(in: profile)
    }

    /// Para no volver a ofrecer lo que ya se rechazó.
    var key: String {
        switch self {
        case .word(let word, _): "word." + ProposalText.words(word).joined(separator: " ")
        case .duration(let category, _): "duration." + category.rawValue
        }
    }

    var question: String {
        switch self {
        case .word(let word, let mode): "¿Recuerdo que «\(word)» va en \(mode.title)?"
        case .duration(let category, let minutes): "¿Recuerdo que tus \(category.title.lowercased()) suelen durar \(ProposalFormat.minutes(minutes))?"
        }
    }

    func accepted(in profile: FocusProfile) -> FocusProfile {
        var copy = profile
        switch self {
        case .word(let word, .work): copy.workWords = (copy.workWords ?? []) + [word]
        case .word(let word, .personal): copy.personalWords = (copy.personalWords ?? []) + [word]
        case .duration(let category, let minutes): copy.usualMinutes = (copy.usualMinutes ?? [:]).merging([category.rawValue: minutes]) { $1 }
        }
        return copy
    }

    func declined(in profile: FocusProfile) -> FocusProfile {
        var copy = profile
        copy.declined = (copy.declined ?? []) + [key]
        return copy
    }

    private func unlessDeclined(in profile: FocusProfile) -> ProfileSuggestion? {
        (profile.declined ?? []).contains(key) ? nil : self
    }
}
