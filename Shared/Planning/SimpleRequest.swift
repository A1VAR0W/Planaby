import Foundation

/// Un evento nuevo dicho en una frase («Dentista el jueves a las 17:00, 45 min»), sin modelo.
///
/// Se van quitando de la frase las horas, el día, la duración y el plan; lo que queda es el
/// título. `isCertain` solo si se ha entendido todo: entonces el chat lo propone sin la IA. Ante
/// cualquier duda es false y la petición sigue el camino de siempre: mejor no actuar que crear
/// algo mal. «Añadir» enseña también lo entendido a medias, para completarlo con los botones.
struct SimpleRequest: Equatable, Sendable {
    var title = ""
    /// Comienzo del día.
    var day: Date?
    /// Minutos desde medianoche.
    var startMinute: Int?
    var endMinute: Int?
    var endsNextDay = false
    /// Cuánto dura, si se dice (o su duración habitual si `usesUsual`).
    var minutes: Int?
    var usesUsual = false
    /// El plan dicho, el de su perfil o uno evidente; nil si hay que preguntarlo.
    var mode: PlanMode?
    var isCertain = false

    /// Inicio y fin. nil si falta el día o la hora de inicio, o si el fin no queda después.
    /// Sin fin ni duración dura una hora (provisional: quien lo usa lo pregunta o lo enseña).
    func times(calendar: Calendar = .current) -> EventTimes? {
        guard let day, let startMinute else { return nil }
        let start = EventSchedule.at(startMinute, on: day, calendar: calendar)
        let times = EventTimes(start: start, end: start.addingTimeInterval(TimeInterval((minutes ?? 60) * 60)))
        guard let endMinute else { return times }
        return EventSchedule.settingEnd(endMinute, of: times, nextDay: endsNextDay, calendar: calendar)
    }

    var knowsLength: Bool { minutes != nil || endMinute != nil }

    // MARK: - Lectura

    static func read(_ text: String, profile: FocusProfile, now: Date, calendar: Calendar = .current) -> SimpleRequest {
        let original = SpokenText.tidy(text.trimmingCharacters(in: .whitespacesAndNewlines))
            .precomposedStringWithCanonicalMapping
        var rest = normalize(original)
        var result = SimpleRequest()
        var doubts = !isPlain(original)

        // 1. Las horas, antes que nada: así «17:00» o «de 10 a 12» no parecen un día ni una duración.
        let ranges = take(rangePatterns, from: &rest)
        let ends = take([#"\b(?:hasta|termina|acaba)\s+(?:a\s+)?las?\s+\#(hour)\b"#], from: &rest)
        let starts = take([
            #"\ba\s+las?\s+\#(hour)(?:\s+y\s+(?:media|cuarto)|\s+menos\s+cuarto)?(?:\s+en\s+punto|\s*(?:h|horas)\b)?\#(wordEnd)"#,
            #"\b\d{1,2}:\d{2}\b(?:\s*h\b)?"#,
        ], from: &rest)
        let parts = take([#"\b(?:de|por|en)\s+la\s+(?:mañana|tarde|noche|madrugada)\b"#], from: &rest)
        let part = parts.first?.split(separator: " ").last.map { " de la \($0)" } ?? ""
        if ranges.count + starts.count > 1 || ends.count > 1 || parts.count > 1 || (!ranges.isEmpty && !ends.isEmpty) { doubts = true }
        if let said = ranges.first {
            if let range = AnswerParsing.range(said + part) {
                result.startMinute = range.start
                result.endMinute = range.end
                result.endsNextDay = range.nextDay
            } else {
                doubts = true
            }
        } else if let said = starts.first {
            result.startMinute = AnswerParsing.time(said + part)
        }
        if let said = ends.first {
            result.endMinute = AnswerParsing.endTime(said + part)
            if result.endMinute == nil || result.startMinute == nil { doubts = true }
        }

        // 2. El día.
        let days = take(dayPatterns, from: &rest)
        if days.count == 1 {
            result.day = day(days[0], now: now, calendar: calendar)
            if result.day == nil { doubts = true }
            // «Presentación para el viernes» puede ser una entrega.
            if days[0].lowercased().hasPrefix("para") { doubts = true }
        } else {
            doubts = true
        }

        // 3. Cuánto dura.
        let lengths = take([lengthPattern], from: &rest)
        if let said = lengths.first, let minutes = AnswerParsing.duration(said), (5...720).contains(minutes) {
            result.minutes = minutes
        } else if !lengths.isEmpty {
            doubts = true
        }
        if lengths.count > 1 || (!lengths.isEmpty && result.endMinute != nil) { doubts = true }

        // 4. El plan y las palabras de pedirlo. Lo que queda es el título.
        let stated = RequestCheck.statedMode(in: original)
        if stated != nil { _ = take([modePattern], from: &rest) }
        result.title = title(from: rest)
        if !isTitle(result.title) || ambiguousHour(result.startMinute, said: (ranges + starts).first, part: part, title: result.title) {
            doubts = true
        }

        // 5. Lo que no se ha dicho, del perfil (nunca el día ni el inicio).
        if !result.knowsLength, let usual = profile.minutes(for: result.title) {
            result.minutes = usual
            result.usesUsual = true
        }
        result.mode = ProfileDefaults.mode(
            title: result.title, stated: stated, inferred: ProfileDefaults.obviousMode(result.title), profile: profile
        )
        if let times = result.times(calendar: calendar), times.start > now, EventSchedule.issue(times) == nil {
            // «De 17:00 a 7» acaba a las 19:00; «de 12:00 a 10:00», mejor se pregunta.
            let movedEnd = result.endMinute.map { min($0, 24 * 60 - 1) != EventSchedule.minuteOfDay(times.end, calendar: calendar) } ?? false
            result.isCertain = !doubts && !(movedEnd && times.minutes > 6 * 60)
        }
        return result
    }

    // MARK: - Patrones

    private static let hour = #"\d{1,2}(?:[:.]\d{2})?(?!\d)"#
    /// Fin de palabra que también vale tras una cifra.
    private static let wordEnd = #"(?![\p{L}\d])"#
    private static let monthNames = "enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre"
    private static let weekdayNames = "lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo"
    private static let unit = #"(?:horas?|hrs?|h|minutos?|mins?|m)"#

    private static let rangePatterns: [String] = [
        #"\b(?:de|desde)\s+(?:las?\s+)?\#(hour)\s+(?:a|hasta)\s+(?:las?\s+)?\#(hour)(?!\s*\#(unit)\b)(?:\s+del\s+d[ií]a\s+siguiente)?"#,
        #"\bentre\s+(?:las?\s+)?\#(hour)\s+y\s+(?:las?\s+)?\#(hour)(?!\s*\#(unit)\b)"#,
        #"\b\d{1,2}:\d{2}\s*[-–—]\s*\d{1,2}:\d{2}\b"#,
    ]

    private static let dayPatterns: [String] = [
        // «el jueves 25 de diciembre», «25 de diciembre de 2027».
        #"\b(?:para\s+)?(?:el\s+)?(?:(?:\#(weekdayNames)),?\s+)?(?:el\s+)?(?:d[ií]a\s+)?\d{1,2}\s+de\s+(?:\#(monthNames))(?:\s+(?:de|del)\s+\d{4})?\b"#,
        // «el jueves», «este viernes», «jueves 10» (pero no «jueves 1 h» ni «jueves 17:00»).
        #"\b(?:para\s+)?(?:(?:el|este)\s+)?(?:\#(weekdayNames))(?:\s+(?:d[ií]a\s+)?\d{1,2}(?![\d:.])(?!\s*\#(unit)\b))?\#(wordEnd)"#,
        // «el día 24», «el 24».
        #"\b(?:para\s+)?(?:el|al)\s+(?:d[ií]a\s+)?\d{1,2}(?![\d:.])(?!\s*\#(unit)\b)"#,
        // «Toda la mañana» no es mañana.
        #"(?<!\bla )\b(?:para\s+)?(?:pasado\s+mañana|mañana|hoy)\b"#,
    ]

    private static let lengthPattern: String = {
        let options = [
            #"\d+(?:[.,]\d)?\s*(?:horas?|hrs?|h)(?:\s*(?:y\s+)?(?:media|\d{1,2}\s*(?:minutos?|mins?|m)?))?"#,
            #"\d+\s*(?:minutos?|mins?|m)"#,
            #"(?:una\s+)?hora\s+y\s+media|media\s+hora|tres\s+cuartos\s+de\s+hora|(?:un\s+)?cuarto\s+de\s+hora"#,
            #"(?:una|dos|tres|cuatro)\s+horas?(?:\s+y\s+media)?"#,
        ]
        return #"\b(?:(?:durante|dura|durar[aá]|de|unos|unas)\s+)*(?:\#(options.joined(separator: "|")))\#(wordEnd)"#
    }()

    private static let modePattern = #"\b(?:en|al|del)\s+(?:(?:el|mi)\s+)?(?:(?:plan|modo)\s+)?(?:de\s+)?(?:normal|trabajo|personal)\b"#

    /// «Añade un evento…», «Apúntame una…», «Tengo…».
    private static let leadPattern: String = #"^(?:(?:oye|hola|vale|planaby|por\s+favor)\s+)*"#
        + #"(?:(?:a[nñ]ade|a[nñ][aá]deme|crea|cr[eé]ame|apunta|ap[uú]ntame|agenda|ag[eé]ndame|programa|pon|ponme|planifica|tengo)\s+)?"#
        + #"(?:(?:un|una)\s+)?(?:evento\s+(?:(?:de|llamado)\s+)?)?"#

    // MARK: - Piezas

    /// Quita todo lo que encaje y lo devuelve, en el orden de la frase.
    private static func take(_ patterns: [String], from text: inout String) -> [String] {
        var taken: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let found = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
            taken += found.map { String(text[$0]).trimmingCharacters(in: .whitespaces) }
            for range in found.reversed() { text.replaceSubrange(range, with: " ") }
        }
        return taken
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
    }

    /// Formas equivalentes: «esta tarde» es hoy por la tarde, «25/12» es 25 de diciembre.
    private static func normalize(_ text: String) -> String {
        var value = replace(#"\besta\s+(mañana|tarde|noche)\b"#, in: text, with: "hoy por la $1")
        value = replace(#"\b(?:a|al)\s+mediod[ií]a\b"#, in: value, with: "a las 12:00")
        let months = monthNames.split(separator: "|").filter { $0 != "setiembre" }
        for (index, month) in months.enumerated() {
            value = replace(#"\b(\d{1,2})/0?\#(index + 1)/(20\d{2})(?![\d/])"#, in: value, with: "$1 de \(month) de $2")
            value = replace(#"\b(\d{1,2})/0?\#(index + 1)(?![\d/])"#, in: value, with: "$1 de \(month)")
        }
        return value
    }

    /// El día de una sola expresión. Si nombra el día de la semana y el número, tienen que cuadrar.
    private static func day(_ said: String, now: Date, calendar: Calendar) -> Date? {
        let words = ProposalText.words(said)
        let weekday = words.compactMap { RequestDates.weekdays[$0] }.first
        guard words.contains(where: { Int($0) != nil }) else {
            return RequestDates.mentions(in: said, now: now, calendar: calendar).first?.day
        }
        let date = words.filter { RequestDates.weekdays[$0] == nil && !["para", "el", "al", "dia"].contains($0) }
        let mentions = RequestDates.mentions(in: "el dia " + date.joined(separator: " "), now: now, calendar: calendar)
        guard let found = mentions.first?.day else { return nil }
        if let weekday, calendar.component(.weekday, from: found) != weekday { return nil }
        return found
    }

    private static func title(from rest: String) -> String {
        let spaces = replace(#"\s+"#, in: rest, with: " ").trimmingCharacters(in: edges)
        var title = replace(leadPattern, in: spaces, with: "").trimmingCharacters(in: edges)
        guard let first = title.first else { return "" }
        title = first.uppercased() + title.dropFirst()
        return title
    }

    private static let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:-–—«»\"'()"))

    // MARK: - Dudas

    /// Una sola cosa nueva, sin cambios, condiciones, repeticiones, avisos ni entregas.
    private static func isPlain(_ text: String) -> Bool {
        guard text.count <= 140, !text.contains(where: { "?¿\n;".contains($0) }) else { return false }
        let hints = RequestIntent.hints(text)
        guard !hints.changes, !hints.conditions, !hints.reorganize, RequestCheck.expectedNewItems(in: text) == nil,
              !RequestCheck.saysRepeat(text), !RequestCheck.saysAllDay(text) else { return false }
        // «Hasta las 2 del día siguiente» ya se entiende como hora de fin.
        let words = ProposalText.words(replace(#"\bdel\s+d[ií]a\s+siguiente\b"#, in: text, with: " "))
        return Set(words).isDisjoint(with: doubtWords)
    }

    private static let doubtWords: Set<String> = [
        "si", "cuando", "mientras", "excepto", "salvo", "pero", "luego", "despues", "antes", "tambien", "ademas", "entonces",
        "o", "u", "ni", "no", "que", "hay", "avisa", "avisame", "aviso", "recuerda", "recuerdame", "recordatorio", "alarma",
        "tarea", "tareas", "entrega", "entregar", "estudiar", "preparar", "acabar", "limite", "vence", "semana", "semanas",
        "mes", "meses", "finde", "proximo", "proxima", "siguiente", "viene", "dentro", "ayer", "quiza", "quizas", "sobre",
        "hacia", "aproximadamente", "alrededor", "quiero", "necesito", "puedes", "podrias", "varios", "varias", "ambos",
        "otro", "otra", "solo", "busca", "encuentra", "hueco",
    ]

    /// Parece un título entero: empieza y acaba bien y no le quedan horas, días ni cantidades.
    private static func isTitle(_ title: String) -> Bool {
        let words = ProposalText.words(title)
        guard let first = words.first, let last = words.last, words.count <= 10, title.count >= 2,
              !title.contains(where: { ",.:/".contains($0) }) else { return false }
        let joints: Set<String> = [
            "a", "al", "con", "de", "del", "desde", "e", "en", "entre", "hasta", "para", "por", "y", "un", "una", "mi",
        ]
        // «La reunión» suele ser una que ya existe.
        guard !joints.contains(first), !["el", "la", "los", "las", "lo"].contains(first),
              !joints.contains(last), !["el", "la", "los", "las"].contains(last) else { return false }
        let leftovers: Set<String> = [
            "hoy", "manana", "tarde", "noche", "madrugada", "mediodia", "hora", "horas", "minuto", "minutos", "min", "h", "dia",
            "pasado", "hasta", "desde", "durante", "termina", "acaba", "empieza",
        ]
        guard !words.contains(where: { word in
            leftovers.contains(word) || Int(word) != nil || RequestDates.weekdays[word] != nil || RequestDates.months[word] != nil
        }) else { return false }
        // «Cena con Ana y Luis» es una cosa; «dentista y gimnasio», quizá dos.
        if let and = words.firstIndex(where: { $0 == "y" || $0 == "e" }) {
            guard let with = words.firstIndex(of: "con"), with < and else { return false }
            let after = words[(and + 1)...].joined(separator: " ")
            guard EventCategory.detect(after) == nil, ProfileDefaults.obviousMode(after) == nil else { return false }
        }
        // «A la una»: una hora que no se ha entendido.
        let joined = " " + words.joined(separator: " ") + " "
        return ![" a las ", " a la una "].contains(where: joined.contains)
    }

    /// Una hora de 1 a 11 sin decir si es de la mañana o de la tarde se lee como siempre (de 1 a 7,
    /// tarde). Si lo que se hace apunta a lo contrario («cena a las 9», «vuelo a las 6»), no se decide.
    private static func ambiguousHour(_ minute: Int?, said: String?, part: String, title: String) -> Bool {
        // «09:00» o «06:30», con el cero delante, es la hora de la mañana.
        guard let minute, part.isEmpty, let digits = said?.split(whereSeparator: { !$0.isNumber }).first,
              !digits.hasPrefix("0"), let spoken = Int(digits), spoken < 12 else { return false }
        let words = Set(ProposalText.words(title))
        let evening: Set<String> = ["cena", "cenar", "cine", "concierto", "copas", "fiesta", "teatro", "partido"]
        let early: Set<String> = [
            "vuelo", "avion", "tren", "autobus", "bus", "aeropuerto", "desayuno", "desayunar", "correr", "gimnasio", "despertar",
        ]
        return !words.isDisjoint(with: minute < 12 * 60 ? evening : early)
    }
}

/// Lo que se elige tocando en «Añadir». Manda sobre lo escrito.
struct QuickChoices: Equatable, Sendable {
    var day: Date?
    var startMinute: Int?
    var minutes: Int?
    var mode: PlanMode?

    /// `day`, `start` (la del hueco que se ha tocado) y `mode` son los que se están viendo, por si
    /// no se dice otra cosa. La hora no se inventa.
    func applied(
        to reading: SimpleRequest, day screenDay: Date, start screenStart: Int? = nil, mode screenMode: PlanMode,
        calendar: Calendar = .current
    ) -> SimpleRequest {
        var result = reading
        result.day = day ?? reading.day ?? screenDay
        result.mode = mode ?? reading.mode ?? screenMode
        if reading.startMinute == nil {
            // «Hasta las 18:00» sigue siendo el final.
            result.startMinute = startMinute ?? screenStart
        } else if let startMinute, startMinute != reading.startMinute {
            // Al mover el inicio se conserva lo que dura.
            if result.endMinute != nil {
                result.minutes = result.times(calendar: calendar)?.minutes
                result.endMinute = nil
                result.endsNextDay = false
            }
            result.startMinute = startMinute
        }
        if let minutes {
            result.minutes = minutes
            result.endMinute = nil
            result.endsNextDay = false
            result.usesUsual = false
        }
        return result
    }
}
