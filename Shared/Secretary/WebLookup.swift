import Foundation

/// Información sencilla de internet, gratis y sin clave: Wikidata para los datos exactos, Wikipedia
/// para lo demás y Open-Meteo para el tiempo. No sabe noticias, precios ni horarios de tiendas.
enum WebLookup {
    struct Article: Equatable, Sendable {
        let title: String
        let text: String
    }

    struct Place: Equatable, Sendable {
        let name: String
        let region: String
        let latitude: Double
        let longitude: Double
    }

    enum Failure: LocalizedError {
        case busy, failed

        var errorDescription: String? {
            switch self {
            case .busy: "Hay demasiadas búsquedas ahora mismo. Prueba dentro de un minuto."
            case .failed: "No se ha podido mirar en internet."
            }
        }
    }

    static func fetch(_ url: URL?, isRetry: Bool = false) async throws -> JSONValue {
        guard let url else { throw Failure.failed }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        // shortcut: Wikipedia deja 10 consultas por minuto a quien no se identifica; de sobra para una persona.
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 429 else { throw Failure.busy }
        guard status == 200 else { throw Failure.failed }
        let json = try JSONDecoder().decode(JSONValue.self, from: data)
        // El buscador de Wikipedia dice a ratos que está ocupado, con un 200: no es que no haya nada.
        if json["error"]?["code"]?.text?.contains("too-busy") == true {
            guard !isRetry else { throw Failure.busy }
            try await Task.sleep(for: .seconds(1))
            return try await fetch(url, isRetry: true)
        }
        return json
    }

    // MARK: - Wikipedia

    static func articlesURL(_ query: String) -> URL? {
        url("https://es.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "generator": "search", "gsrsearch": query, "gsrlimit": "3",
            "prop": "extracts", "exintro": "1", "explaintext": "1", "exchars": "700", "exlimit": "3",
        ])
    }

    /// El que se llama así, sin pasar por el buscador: es más rápido y nunca está ocupado.
    static func titleURL(_ name: String) -> URL? {
        url("https://es.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "titles": name, "redirects": "1",
            "prop": "extracts", "exintro": "1", "explaintext": "1", "exchars": "700",
        ])
    }

    /// El artículo entero del mejor resultado.
    static func wholeArticleURL(_ query: String) -> URL? {
        url("https://es.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "generator": "search", "gsrsearch": query, "gsrlimit": "1",
            "prop": "extracts", "explaintext": "1", "exlimit": "1",
        ])
    }

    /// El que se llama igual; si no, el primero. Las páginas de «puede referirse a» no dicen nada.
    static func best(_ articles: [Article], for name: String) -> Article? {
        let real = articles.filter { article in
            !["puede referirse a", "puede hacer referencia a"].contains { ProposalText.fold(article.text).contains($0) }
        }
        return real.first { ProposalText.words($0.title) == ProposalText.words(name) } ?? real.first
    }

    /// Las primeras frases enteras.
    static func lead(_ text: String) -> String {
        var lead = ""
        for sentence in sentences(text).prefix(3) where lead.count < 160 && (lead.isEmpty || !sentence.hasSuffix("...")) {
            lead += (lead.isEmpty ? "" : " ") + sentence
        }
        return lead
    }

    /// Las frases que más tienen que ver con la pregunta, en su orden.
    static func passages(_ text: String, about query: String, limit: Int = 1_200) -> String {
        let all = sentences(text)
        // Una palabra que sale poco dice más: en «Cuerpo humano», «huesos» y no «cuerpo».
        var scores = Array(repeating: 0.0, count: all.count)
        for word in ProposalText.keywords(query) {
            let hits = all.indices.filter { ProposalText.score(query: [word], title: all[$0]) > 0 }
            for index in hits { scores[index] += 1 / Double(hits.count * hits.count) }
        }
        let scored = all.indices.map { (index: $0, text: all[$0], score: scores[$0]) }
        var length = 0
        return scored.filter { $0.score > 0 }
            .sorted { ($1.score, $0.index) < ($0.score, $1.index) }
            .prefix { length += $0.text.count; return length <= limit }
            .sorted { $0.index < $1.index }
            .map(\.text).joined(separator: " ")
    }

    /// Sin pronunciaciones ni nombres en otros idiomas, que leídos en voz alta no se entienden.
    private static func clean(_ text: String) -> String {
        [("\u{200B}", ""), (#"\s*\(\s*\)"#, ""), (#"\s*\([^()]*(?:pronunci|/|\ben \w+:)[^()]*\)"#, "")].reduce(text) {
            $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression)
        }
    }

    private static func sentences(_ text: String) -> [String] {
        clean(text).split(separator: "\n").filter { !$0.hasPrefix("=") }.flatMap { line in
            // Tras una palabra de tres letras o más: «44 a. C. En Roma» no se parte.
            line.replacingOccurrences(of: #"(?<=[^\s.]{3}\.)\s+(?=[A-ZÁÉÍÓÚÑ«¿])"#, with: "\n", options: .regularExpression)
                .split(separator: "\n").map(String.init)
        }
    }

    // MARK: - Wikidata

    /// Una sola consulta: busca por nombre y trae el dato de los primeros que lo tengan.
    static func factURL(_ fact: WebFact, of name: String) -> URL? {
        // Va dentro de la consulta: solo letras, números y poco más.
        let name = String(name.filter { $0.isLetter || $0.isNumber || " -'".contains($0) }).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let values = fact.properties.map { property in
            let value = switch fact.shape {
            case .thing, .number: "?item wdt:\(property) ?v."
            case .measure: "?item p:\(property) ?s. ?s a wikibase:BestRank; psn:\(property)/wikibase:quantityAmount ?v."
            case .date:
                "?item p:\(property) ?s. ?s a wikibase:BestRank; psv:\(property) ?t. ?t wikibase:timeValue ?v; wikibase:timePrecision ?prec."
            }
            return "{\(value) BIND(\"\(property)\" AS ?p)}"
        }.joined(separator: " UNION ")
        return url("https://query.wikidata.org/sparql", ["format": "json", "query": """
            SELECT ?num ?itemLabel ?p ?v ?vLabel ?prec WHERE { SERVICE wikibase:mwapi { bd:serviceParam wikibase:endpoint \
            "www.wikidata.org"; wikibase:api "EntitySearch"; mwapi:search "\(name)"; mwapi:language "es". ?item wikibase:apiOutputItem \
            mwapi:item. ?num wikibase:apiOrdinal true. } \(values) SERVICE wikibase:label { bd:serviceParam wikibase:language \
            "es,mul,en". } } ORDER BY ?num LIMIT 8
            """])
    }

    /// La frase la escribe Planaby. nil si no hay dato.
    static func fact(_ json: JSONValue, _ fact: WebFact, now: Date, calendar: Calendar = .current) -> String? {
        let rows = json["results"]?["bindings"]?.list ?? []
        func field(_ row: JSONValue, _ key: String) -> String { row[key]?["value"]?.text ?? "" }
        guard let first = rows.first else { return nil }
        let name = field(first, "itemLabel")
        let title = name.prefix(1).uppercased() + name.dropFirst()
        let own = rows.filter { field($0, "num") == field(first, "num") }
        func values(_ property: String, _ key: String = "v") -> [String] {
            own.filter { field($0, "p") == property }.map { field($0, key) }
                .reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
        }
        guard !name.isEmpty, let property = fact.properties.first(where: { !values($0).isEmpty }) else { return nil }
        let amount = Double(values(property)[0])
        let things = values(property, "vLabel").formatted(.list(type: .and).locale(ProposalFormat.spanish))
        func number(_ value: Double) -> String {
            value.formatted(.number.locale(ProposalFormat.spanish).precision(.fractionLength(0...(value < 10 ? 2 : value < 1_000 ? 1 : 0))))
        }
        func date(_ property: String) -> String? {
            own.first { field($0, "p") == property }.flatMap { day(field($0, "v"), precision: Int(field($0, "prec")) ?? 9) }
        }
        switch fact {
        case .height: return amount.map { "\(title): \(number($0)) metros de \(property == "P2044" ? "altitud" : "altura")." }
        case .length: return amount.map { "\(title): \($0 >= 1_000 ? number($0 / 1_000) + " kilómetros" : number($0) + " metros") de longitud." }
        case .area: return amount.map { "\(title): \(number($0 / 1_000_000)) km² de superficie." }
        case .population: return amount.map { "\(title): \(number($0)) habitantes." }
        case .capital: return "La capital de \(name) es \(things)."
        case .government: return "Jefatura del Gobierno de \(name): \(things)."
        case .leader: return "Jefatura del Estado de \(name): \(things)."
        case .birthplace: return "\(title) nació en \(things)."
        case .author: return "\(title) es obra de \(things)."
        case .currency: return "Moneda de \(name): \(things)."
        case .language: return "Idioma oficial de \(name): \(things)."
        case .died: return date("P570").map { "\(title) murió \($0)" + ($0.hasSuffix(".") ? "" : ".") }
        case .born:
            guard let born = date("P569") else { return nil }
            if let died = date("P570") { return "\(title) nació \(born) y murió \(died)" + (died.hasSuffix(".") ? "" : ".") }
            let years = ProposalFormat.day(String(values("P569")[0].prefix(10)), calendar: calendar)
                .flatMap { calendar.dateComponents([.year], from: $0, to: now).year } ?? 0
            return "\(title) nació \(born)" + (born.hasPrefix("el") && (0...115).contains(years) ? ": tiene \(years) años." : ".")
        }
    }

    /// «1867-11-07T00:00:00Z» → «el 7 de noviembre de 1867». Si solo se sabe el año, «en 1547».
    private static func day(_ text: String, precision: Int) -> String? {
        let parts = text.drop { $0 == "-" || $0 == "+" }.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, precision >= 9 else { return nil }
        let year = "\(parts[0])" + (text.hasPrefix("-") ? " a. C." : "")
        guard let month = RequestDates.months.first(where: { $0.value == parts[1] && $0.key != "setiembre" })?.key, precision > 9 else {
            return "en \(year)"
        }
        return precision == 10 ? "en \(month) de \(year)" : "el \(parts[2]) de \(month) de \(year)"
    }

    /// Las mejores primero: Wikipedia las manda desordenadas, con su puesto en `index`.
    static func articles(_ json: JSONValue) -> [Article] {
        (json["query"]?["pages"]?.list ?? [])
            .sorted { ($0["index"]?.number ?? 99) < ($1["index"]?.number ?? 99) }
            .compactMap { page in
                guard let title = page["title"]?.text, let text = page["extract"]?.text, !text.isEmpty else { return nil }
                return Article(title: title, text: text)
            }
    }

    // MARK: - El tiempo

    static func placeURL(_ name: String, country: String?) -> URL? {
        var fields = ["name": name, "count": "1", "language": "es"]
        fields["countryCode"] = country
        return url("https://geocoding-api.open-meteo.com/v1/search", fields)
    }

    /// Primero el país del iPhone: si no, «Toledo» es el de Ohio. Salvo que allí sea un sitio
    /// diminuto: «París» no es París Park, en Madrid.
    static func place(home: JSONValue, world: JSONValue) -> Place? {
        let near = home["results"]?.list.first
        let far = world["results"]?.list.first
        let best = (near?["population"]?.number ?? 0) >= 1_000 ? near : far ?? near
        guard let best, let name = best["name"]?.text, let latitude = best["latitude"]?.number,
              let longitude = best["longitude"]?.number else { return nil }
        return Place(name: name, region: best["admin1"]?.text ?? best["country"]?.text ?? "", latitude: latitude, longitude: longitude)
    }

    static func weatherURL(_ place: Place, from first: Date, to last: Date, calendar: Calendar = .current) -> URL? {
        func text(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
        }
        return url("https://api.open-meteo.com/v1/forecast", [
            "latitude": "\(place.latitude)", "longitude": "\(place.longitude)", "timezone": "auto",
            "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
            "start_date": text(first), "end_date": text(last),
        ])
    }

    /// Lo escribe Planaby con los datos, no el modelo. nil si no hay previsión.
    static func weather(_ json: JSONValue, in place: Place, now: Date, calendar: Calendar = .current) -> String? {
        guard let daily = json["daily"] else { return nil }
        func values(_ key: String) -> [Double?] { (daily[key]?.list ?? []).map(\.number) }
        let codes = values("weather_code"), highs = values("temperature_2m_max"), lows = values("temperature_2m_min")
        let rain = values("precipitation_probability_max")
        let days = (daily["time"]?.list ?? []).enumerated().compactMap { index, day -> String? in
            guard let date = day.text.flatMap({ ProposalFormat.day($0, calendar: calendar) }),
                  codes.indices.contains(index), highs.indices.contains(index), lows.indices.contains(index),
                  let code = codes[index], let high = highs[index], let low = lows[index] else { return nil }
            var line = "\(SecretaryReply.day(date, now: now, calendar: calendar)), \(sky(Int(code))), "
                + "de \(Int(low.rounded())) a \(Int(high.rounded())) °C"
            if rain.indices.contains(index), let chance = rain[index] { line += " y \(Int(chance)) % de lluvia" }
            return line
        }
        guard !days.isEmpty else { return nil }
        let title = "El tiempo en \(place.name)" + (place.region.isEmpty || place.region == place.name ? "" : " (\(place.region))")
        return days.count == 1 ? "\(title): \(days[0])." : "\(title):\n" + days.map { "• " + $0 }.joined(separator: "\n")
    }

    /// Los códigos de la Organización Meteorológica Mundial que usa Open-Meteo.
    private static func sky(_ code: Int) -> String {
        switch code {
        case 0: "despejado"
        case 1, 2: "con algunas nubes"
        case 3: "nublado"
        case 45, 48: "con niebla"
        case 51...57: "con llovizna"
        case 61...67: "con lluvia"
        case 71...77, 85, 86: "con nieve"
        case 80...82: "con chubascos"
        case 95...99: "con tormenta"
        default: "variable"
        }
    }

    private static func url(_ base: String, _ fields: [String: String]) -> URL? {
        guard var parts = URLComponents(string: base) else { return nil }
        parts.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // `URLComponents` deja el «+», que al llegar se lee como un espacio.
        let query = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts.percentEncodedQuery = query
        return parts.url
    }
}
