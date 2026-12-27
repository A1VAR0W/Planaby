import Foundation

/// «Crea…», «mueve…», «borra…», leído con reglas fijas. La IA del iPhone decía que lo había hecho sin
/// hacerlo o preguntaba lo que ya se le había dicho. Lo que falta se queda en nil, para preguntarlo.
// shortcut: un cambio por mensaje; con varios a la vez, cuando esté conectado un modelo más capaz.
struct ChangeRequest: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case createEvent, createTask, move, delete, complete }

    var kind: Kind
    /// Vacío si no se dice («muévelo»).
    var title = ""
    var space: String?
    /// Al mover o borrar, el día en el que está ahora.
    var currentDay: Date?
    var day: Date?
    /// Minutos desde medianoche.
    var start: Int?
    var minutes: Int?
    /// «Retrásalo una hora»: minutos, negativos si se adelanta.
    var shift: Int?
    /// «Todos los lunes»: eso es una rutina, no un evento.
    var repeats = false
    /// Varios días sueltos, o «apúntalo» sin decir cuándo: no se adivina, lo mira la IA, que sabe de qué se hablaba.
    var isUnclear = false

    private static let creates = "anad(?:e|ir)|agrega|crea|pon|poner|apunta|agenda|programa|reserva|recuerda|recorda"
    private static let moves = "mueve|move|cambia|pasa|retrasa|atrasa|adelanta|aplaza"
    private static let deletes = "borra|elimina|quita|cancela|anula"
    private static let completes = "completa|marca|termina|acaba"

    private static let plans: Set<String> = ["reunion", "cita", "evento", "comida", "cena", "clase", "examen", "medico", "dentista"]

    /// Solo órdenes («mueve», «moverlo»): «pasado mañana» o «Marcos» no piden nada.
    private static func isVerb(_ word: String, _ verbs: String) -> Bool {
        word.range(of: "^(?:\(verbs))r?(?:me)?(?:l[oa]s?|le)?$", options: .regularExpression) != nil
    }

    /// «Crea X y borra Y», «busca cuándo juega el Madrid y apúntalo».
    static func asksTwoThings(_ text: String) -> Bool {
        let words = ProposalText.words(text)
        let all = [creates, moves, deletes, completes].joined(separator: "|")
        return zip(words, words.dropFirst()).contains { ["y", "e", "luego"].contains($0) && isVerb($1, all) }
    }

    static func parse(_ text: String, spaces: [String] = [], now: Date = .now, calendar: Calendar = .current) -> ChangeRequest? {
        let words = Array(ProposalText.words(text).drop { SecretaryQuestion.courtesy.contains($0) })
        guard let verb = words.first else { return nil }
        func starts(_ verbs: String) -> Bool { isVerb(verb, verbs) }
        guard !asksTwoThings(text) else { return nil }

        let days = days(in: text, now: now, calendar: calendar)
        let range = AnswerParsing.range(text)
        let time = AnswerParsing.startTime(text)
        // «Mañana tengo dentista a las 10» y «reunión con Ana mañana a las 9» también son eventos nuevos.
        let isStatement = !WebQuestion.asking.contains(verb) && !text.contains("?") && !days.isEmpty
        let tells = isStatement && (time != nil || range != nil) && (words.contains("tengo") || plans.contains(verb))
        // «Tengo que entregar el trabajo el viernes».
        let owes = isStatement && !tells && zip(words, words.dropFirst()).contains { $0 == "tengo" && $1 == "que" }
        // Planaby no pone alarmas, y «borra todo» son varias cosas.
        guard Set(words).isDisjoint(with: ["alarma", "temporizador"]),
              !starts(deletes) || Set(words).isDisjoint(with: ["todo", "todos", "toda", "todas"]) else { return nil }

        var request: ChangeRequest
        if starts(moves) {
            request = ChangeRequest(kind: .move)
        } else if starts(deletes) {
            request = ChangeRequest(kind: .delete)
        } else if starts(completes) || words.starts(with: ["he", "terminado"]) || words.starts(with: ["he", "hecho"]) {
            request = ChangeRequest(kind: .complete)
        } else if starts(creates) || tells || owes {
            let saysEvent = !Set(words).isDisjoint(with: ["evento", "cita", "reunion"])
            let saysTask = !Set(words).isDisjoint(with: ["tarea", "recordatorio"])
            let notes = verb.hasPrefix("apunt") || verb.hasPrefix("recuerd")
            request = ChangeRequest(kind: saysTask || owes || (notes && !saysEvent && time == nil && range == nil) ? .createTask : .createEvent)
        } else {
            return nil
        }

        let clean = AnswerParsing.normalize(text)
        request.repeats = [" todos los ", " todas las ", " cada "].contains(where: clean.contains)
        request.space = spaces.first { clean.contains(" en " + ProposalText.words($0).joined(separator: " ") + " ") }
        request.title = title(of: text, kind: request.kind, space: request.space)
        switch request.kind {
        case .move:
            // «El del jueves al viernes»: el primero es donde está.
            request.currentDay = days.first { $0.isCurrent }?.day ?? (days.count > 1 ? days[0].day : nil)
            request.day = days.last { !$0.isCurrent }?.day
            // «De las 21 a las 20»: la nueva es la segunda. «Al jueves de 10 a 12»: empieza a las 10.
            request.start = (request.day == nil ? range?.end : range?.start) ?? time
            if request.start == nil, let length = AnswerParsing.duration(text) {
                request.shift = verb.hasPrefix("adelant") ? -length : length
            }
        case .delete, .complete:
            request.currentDay = days.first?.day
        case .createEvent, .createTask:
            let refersBack = verb.range(of: "l[oa]s?$", options: .regularExpression) != nil
            request.isUnclear = Set(days.map(\.day)).count > 1 || (refersBack && days.isEmpty)
            request.day = days.first?.day
            request.start = range?.start ?? time
            if let range {
                let length = range.end - range.start
                request.minutes = length > 0 ? length : length + 24 * 60
            } else if let start = request.start, let end = AnswerParsing.endTime(text), end > start {
                request.minutes = end - start
            } else {
                request.minutes = AnswerParsing.duration(strip(text, [hour]))
            }
        }
        return request
    }

    /// La respuesta a «¿A qué hora?» o «¿Qué día?». nil si no contesta a eso.
    func answered(with text: String, now: Date = .now, calendar: Calendar = .current) -> ChangeRequest? {
        var next = self
        if day == nil { next.day = Self.days(in: text, now: now, calendar: calendar).first?.day }
        if start == nil {
            let range = AnswerParsing.range(text)
            next.start = range?.start ?? AnswerParsing.startTime(text)
            if let range, range.end > range.start { next.minutes = range.end - range.start }
        }
        return next == self ? nil : next
    }

    // MARK: - Los días

    /// Los días que se nombran y si son «el de…» (donde está ahora) o «al…» (adonde va).
    private static func days(in text: String, now: Date, calendar: Calendar) -> [(day: Date, isCurrent: Bool)] {
        let names = RequestDates.weekdays.keys.sorted().joined(separator: "|")
        // «El lunes 4 de enero» es un día y no dos; «el viernes 18:00» no es el día 18.
        let plain = ProposalText.fold(text).replacingOccurrences(
            of: #"\b(?:\#(names))\s+(?:dia\s+)?(\d{1,2})\b(?!\s*(?:[:.]\d|h\b|horas))"#, with: "el $1", options: .regularExpression
        )
        // «El de mañana»: `RequestDates` lo deja pasar por si es «las 9 de mañana».
        let tomorrow = plain.replacingOccurrences(of: #"\bde manana\b"#, with: "del manana", options: .regularExpression)
        let words = ProposalText.words(tomorrow)
        return RequestDates.mentions(in: tomorrow, now: now, calendar: calendar).map { mention in
            var before = mention.offset - 1
            if before >= 0, ["el", "dia"].contains(words[before]) { before -= 1 }
            return (mention.day, before >= 0 && ["de", "del"].contains(words[before]))
        }
    }

    // MARK: - El título

    private static let number = #"(?:\d{1,2}|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)"#
    private static let hour = #"\b(?:a|hasta|sobre|desde|de)\s+las?\s+\#(number)(?:[:.h]\d{2})?(?:\s+(?:y|menos)\s+(?:media|cuarto))?(?:\s*(?:h|horas))?\b"#
    private static let month = "(?:" + RequestDates.months.keys.sorted().joined(separator: "|") + ")"
    private static let before = #"(?:\b(?:para|desde)\s+)?(?:\b(?:el|al|del|este|para)\s+)?(?:pr[oó]ximo\s+)?"#
    /// Lo que dice cuándo y no qué.
    private static let times = [
        #"\b(?:de|desde|entre)\s+(?:las?\s+)?\d{1,2}(?:[:.h]\d{2})?\s+(?:a|y|hasta)\s+(?:las?\s+)?\d{1,2}(?:[:.h]\d{2})?(?:\s*(?:h|horas))?\b"#,
        hour,
        #"\b\d{1,2}[:.]\d{2}\b"#,
        #"\b(?:por|de)\s+la\s+(?:ma[ñn]ana|tarde|noche|madrugada)\b"#,
        #"\besta\s+(?:ma[ñn]ana|tarde|noche)\b"#,
        #"\b(?:durante\s+)?(?:\#(number)|\d+|media)\s+(?:horas?|minutos?)(?:\s+y\s+media)?\b"#,
        before + #"\b(?:lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo)(?:\s+que\s+viene)?(?:\s+(?:d[ií]a\s+)?\d{1,2})?(?:\s+de\s+\#(month))?(?:\s+de\s+\d{4})?\b"#,
        before + #"(?:\bd[ií]a\s+)?\b\d{1,2}\s+de\s+\#(month)(?:\s+de\s+\d{4})?\b"#,
        #"\b(?:para\s+)?(?:el|al|del)\s+(?:d[ií]a\s+)?\d{1,2}\b"#,
        #"\b(?:(?:para|de|a)\s+)?(?:hoy|pasado\s+ma[ñn]ana|ma[ñn]ana)\b"#,
        #"\bpor\s+favor\b"#, #"\bgracias\b"#,
    ]

    private static func strip(_ text: String, _ patterns: [String]) -> String {
        patterns.reduce(text) { $0.replacingOccurrences(of: $1, with: " ", options: [.regularExpression, .caseInsensitive]) }
    }

    private static func title(of text: String, kind: Kind, space: String?) -> String {
        var text = text
        if let space {
            let name = NSRegularExpression.escapedPattern(for: space)
            text = strip(text, [#"\ben\s+(?:el\s+espacio\s+(?:de\s+)?)?\#(name)\b"#])
        }
        text = strip(text, times + [#"\ben\s+(?:el|mi)\s+calendario\b"#, #"\btengo\s+(?:que\s+)?"#, #"\bcomo\s+(?:hecha|hecho|completada)\b"#])
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        func drop(_ these: Set<String>) {
            while let first = words.first, ProposalText.words(first).allSatisfy({ these.contains($0) }) { words.removeFirst() }
        }
        drop(SecretaryQuestion.courtesy)
        // El verbo. En «mañana tengo dentista» ya no queda.
        if let first = words.first.flatMap({ ProposalText.words($0).first }),
           first == "he" || isVerb(first, [creates, moves, deletes, completes].joined(separator: "|")) {
            words.removeFirst()
            if first == "he" { words = Array(words.dropFirst()) }
        }
        drop(["el", "la", "los", "las", "un", "una", "mi", "nuevo", "nueva", "evento", "tarea", "recordatorio", "de", "que", "para", "llamado",
              "llamada", "me", "como"])
        let trimmed = words.joined(separator: " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".,;:¿?¡!«»\"")))
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }
}
