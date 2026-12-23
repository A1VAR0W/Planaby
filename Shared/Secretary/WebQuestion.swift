import Foundation

/// Un dato exacto que Wikidata tiene por separado: altura, población, capital, quién gobierna…
enum WebFact: String, CaseIterable, Sendable {
    // El orden importa: «cuánto mide de largo» antes que «cuánto mide».
    case length, height, area, population, capital, government, leader, born, died, birthplace, author, currency, language

    /// Cómo se pregunta, sin tildes. «de» vale también por «del».
    var phrases: [String] {
        switch self {
        case .length: ["cuanto mide de largo", "que longitud tiene", "longitud de", "como de largo es"]
        case .height: ["cuanto mide", "que altura tiene", "altura de", "que altitud tiene", "altitud de", "como de alto es", "como de alta es"]
        case .area: ["que superficie tiene", "superficie de", "que extension tiene", "cuantos kilometros cuadrados tiene"]
        case .population:
            ["cuantos habitantes tiene", "cuantos habitantes hay en", "cuanta gente vive en", "que poblacion tiene", "poblacion de"]
        case .capital: ["capital de"]
        case .government:
            ["presidente de gobierno de", "presidenta de gobierno de", "primer ministro de", "primera ministra de", "canciller de",
             "alcalde de", "alcaldesa de"]
        case .leader: ["presidente de", "presidenta de", "rey de", "reina de", "jefe de estado de"]
        case .born:
            ["cuando nacio", "en que ano nacio", "que dia nacio", "fecha de nacimiento de", "cuantos anos tiene", "que edad tiene"]
        case .died: ["cuando murio", "en que ano murio", "cuando fallecio"]
        case .birthplace: ["donde nacio"]
        case .author: ["quien pinto", "quien escribio", "quien compuso", "quien dirigio", "autor de", "autora de"]
        case .currency: ["que moneda tiene", "que moneda se usa en", "que moneda hay en", "moneda de"]
        case .language: ["que idioma se habla en", "que idiomas se hablan en", "que idioma hablan en", "idioma de"]
        }
    }

    /// Las propiedades de Wikidata que lo dicen, la mejor primero.
    var properties: [String] {
        switch self {
        case .length: ["P2043"]
        case .height: ["P2048", "P2044"]
        case .area: ["P2046"]
        case .population: ["P1082"]
        case .capital: ["P36"]
        case .government: ["P6"]
        case .leader: ["P35"]
        case .born: ["P569", "P570"]
        case .died: ["P570"]
        case .birthplace: ["P19"]
        case .author: ["P170", "P50", "P86", "P57"]
        case .currency: ["P38"]
        case .language: ["P37"]
        }
    }

    enum Shape { case thing, number, measure, date }
    var shape: Shape {
        switch self {
        case .length, .height, .area: .measure
        case .population: .number
        case .born, .died: .date
        case .capital, .government, .leader, .birthplace, .author, .currency, .language: .thing
        }
    }
}

/// Lo que se pregunta a internet. Lo decide Planaby con reglas fijas: la IA del iPhone preguntaba de
/// más («¿desde cuándo y hasta cuándo?») o contestaba de memoria, y mal, en vez de buscar.
enum WebQuestion: Equatable, Sendable {
    case weather(city: String?, first: Date, last: Date)
    /// Sin nombre («¿y cuándo murió?») es de lo último que se ha preguntado.
    case fact(WebFact, of: String)
    /// «Busca Torre Eiffel», «quién fue Marie Curie»: qué es, sin más.
    case topic(String)
    /// Cualquier otra pregunta general.
    case open

    /// De su vida, no de internet.
    private static let personal: Set<String> = [
        "mi", "mis", "me", "yo", "tengo", "tenemos", "agenda", "calendario", "tarea", "tareas", "evento", "eventos", "cita", "citas",
        "reunion", "reuniones", "hueco", "huecos", "libre", "planaby", "recordatorio", "recordatorios", "nota", "notas",
    ]
    /// Se habla con el secretario, no se pregunta nada de fuera.
    private static let chat: Set<String> = ["te", "tu", "eres", "estas", "llamas", "puedes", "sabes", "haces", "tal"]
    /// «Últimas noticias», pero no «recuérdame ver las noticias».
    private static let newsStarts: Set<String> = ["noticias", "ultimas", "las", "que", "hay", "dime", "dame", "cuentame"]
    private static let changing: Set<String> = [
        "precio", "precios", "horario", "horarios", "resultado", "resultados", "noticias", "entradas", "hoy", "ayer", "manana",
    ]
    /// «Precio del iPhone 18», sin preguntar. «Horario» no: «horario de mañana» es de su agenda.
    private static let lookedUp: Set<String> = ["precio", "precios", "resultado", "resultados"]
    private static let outside: Set<String> = ["abre", "abren", "cierra", "cierran", "juega", "juegan", "echan", "ponen"]
    static let asking: Set<String> = [
        "que", "quien", "quienes", "cual", "cuales", "cuando", "cuanto", "cuanta", "cuantos", "cuantas", "donde", "como", "por", "en",
    ]
    private static let topics = [
        "busca informacion sobre", "busca informacion de", "buscame informacion sobre", "informacion sobre", "informacion de",
        "busca", "buscame", "buscar", "hablame de", "que es", "que son", "que fue", "quien es", "quien fue", "quien era", "quienes son",
        "quienes fueron", "donde esta", "donde queda",
    ]
    private static let weather = [
        "tiempo hace", "tiempo hara", "tiempo va a hacer", "tiempo tendremos", "tiempo tenemos", "el tiempo en", "el tiempo para",
        "el tiempo hoy", "el tiempo de hoy", "el tiempo manana", "el tiempo esta", "el tiempo este", "llueve", "lloviendo", "llovera",
        "va a llover", "va a nevar", "nevara", "temperatura hace", "temperatura hara", "temperatura en", "hace frio", "hara frio",
        "hace calor", "hara calor",
    ]
    private static let articles: Set<String> = ["el", "la", "los", "las", "un", "una", "de", "del", "en", "al", "a", "y", "sobre"]
    private static let endings: Set<String> = ["por", "favor", "gracias", "ahora", "actualmente", "hoy", "internet", "wikipedia", "en"]

    /// «¿Y mañana?», «¿y en Sevilla?» justo después de preguntar por el tiempo.
    static func detect(
        _ text: String, after previous: WebQuestion?, now: Date = .now, calendar: Calendar = .current
    ) -> WebQuestion? {
        if case .weather = previous, plain(text).first == "y",
           let next = detect("qué tiempo hace " + text.drop { !$0.isWhitespace }, now: now, calendar: calendar) { return next }
        return detect(text, now: now, calendar: calendar)
    }

    static func detect(_ text: String, now: Date = .now, calendar: Calendar = .current) -> WebQuestion? {
        // «¿Qué hay este mes?» es de la agenda, aunque no se sepa contestar con reglas.
        guard SecretaryQuestion.detect(text, now: now, calendar: calendar) == nil else { return nil }
        // Con sus tildes y mayúsculas, para buscar, y sin ellas, para entender.
        var raw = text.split(whereSeparator: { $0.isWhitespace || "¿?¡!.,;:«»\"()".contains($0) }).map(String.init)
        // «Por favor, busca…» se quita; «por qué…» no.
        while let first = raw.first, plain(first).allSatisfy({ SecretaryQuestion.courtesy.contains($0) }),
              plain(raw.prefix(2).joined(separator: " ")) != ["por", "que"] {
            raw.removeFirst()
        }
        let words = raw.map { plain($0).joined() }
        guard !words.isEmpty else { return nil }
        let joined = " " + words.joined(separator: " ").replacingOccurrences(of: " de manana", with: " manana") + " "

        if !joined.contains(" cuanto tiempo "), weather.contains(where: { joined.contains(" " + $0 + " ") }) {
            let days = days(joined, now: now, calendar: calendar)
            return .weather(city: city(raw, words), first: days.first, last: days.last)
        }
        guard personal.isDisjoint(with: words) else { return nil }
        for fact in WebFact.allCases {
            for phrase in fact.phrases {
                guard let found = position(of: phrase.split(separator: " ").map(String.init), in: words) else { continue }
                let after = trimmed(raw[found.upperBound...])
                let name = after.isEmpty ? trimmed(raw[..<found.lowerBound].filter { !asking.contains(plain($0).joined()) && $0 != "es" }) : after
                // En España el presidente gobierna y el jefe del Estado es el rey.
                let governs = fact == .leader && phrase.hasPrefix("president") && plain(name) == ["espana"]
                return .fact(governs ? .government : fact, of: name)
            }
        }
        for start in topics where joined.hasPrefix(" " + start + " ") {
            let name = trimmed(raw.dropFirst(start.split(separator: " ").count))
            guard !name.isEmpty else { return nil }
            // Lo que cambia cada día no lo sabe una enciclopedia.
            return name.split(separator: " ").count <= 5 && changing.isDisjoint(with: words) ? .topic(name) : .open
        }
        // «¿A qué hora cierra…?», pero no «¿a qué hora quedé…?», que es de su agenda.
        if newsStarts.contains(words[0]), words.contains("noticias") { return .open }
        if words.count >= 2, let first = words.first(where: { !articles.contains($0) }), lookedUp.contains(first) { return .open }
        if joined.hasPrefix(" a que hora "), !outside.isDisjoint(with: words) { return .open }
        return words.count >= 3 && asking.contains(words[0]) && chat.isDisjoint(with: words) ? .open : nil
    }

    /// Las palabras que sirven para buscar, con sus tildes.
    static func searchTerms(_ text: String) -> String {
        let empty = ProposalText.stopWords.union(asking).union([
            "es", "son", "fue", "era", "tiene", "tienen", "hay", "ha", "han", "se", "busca", "buscame", "dime", "favor", "sabes", "cuentame",
        ])
        let kept = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"+#-".contains($0) }).map(String.init)
            .filter { word in !plain(word).allSatisfy(empty.contains) || plain(word).isEmpty }
        return kept.isEmpty ? text : kept.joined(separator: " ")
    }

    // MARK: - Piezas

    private static func plain(_ text: String) -> [String] { ProposalText.words(text) }

    /// Sin artículos delante ni «por favor» detrás. «La Rioja», con mayúscula, se queda entera.
    private static func trimmed(_ words: some Sequence<String>) -> String {
        var words = Array(words)
        while let first = words.first, first.first?.isLowercase == true, articles.contains(plain(first).joined()) { words.removeFirst() }
        while let last = words.last, endings.contains(plain(last).joined()) { words.removeLast() }
        return words.joined(separator: " ")
    }

    private static func position(of phrase: [String], in words: [String]) -> Range<Int>? {
        guard phrase.count <= words.count else { return nil }
        return (0...(words.count - phrase.count)).lazy.map { $0..<($0 + phrase.count) }.first { range in
            zip(words[range], phrase).allSatisfy { $0 == $1 || ($1 == "de" && $0 == "del") }
        }
    }

    /// Lo que va detrás de «en», hasta que se habla de cuándo. «La Coruña» conserva su artículo.
    private static func city(_ raw: [String], _ words: [String]) -> String? {
        guard let start = words.lastIndex(of: "en").map({ $0 + 1 }), start < words.count else { return nil }
        let when: Set<String> = [
            "hoy", "manana", "pasado", "este", "esta", "el", "la", "los", "las", "para", "por", "durante", "ahora", "que", "a",
        ]
        let end = words[start...].indices.first { $0 > start && when.union(RequestDates.weekdays.keys).contains(words[$0]) } ?? words.count
        let name = trimmed(raw[start..<end])
        return name.isEmpty || when.contains(plain(name).joined(separator: " ")) ? nil : name
    }

    /// Sin decir cuándo, es hoy: no se pregunta.
    private static func days(_ text: String, now: Date, calendar: Calendar) -> (first: Date, last: Date) {
        let today = calendar.startOfDay(for: now)
        if text.contains(" fin de semana ") || text.contains(" finde "),
           let weekend = calendar.dateIntervalOfWeekend(containing: now) ?? calendar.nextWeekend(startingAfter: now) {
            return (max(today, weekend.start), calendar.startOfDay(for: weekend.end.addingTimeInterval(-1)))
        }
        if text.contains(" semana ") || text.contains(" proximos dias ") {
            return (today, calendar.date(byAdding: .day, value: 6, to: today) ?? today)
        }
        let named = RequestDates.mentions(in: text, now: now, calendar: calendar).map(\.day)
        return (named.min() ?? today, named.max() ?? today)
    }
}
