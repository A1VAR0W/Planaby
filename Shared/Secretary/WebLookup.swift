import Foundation

/// Información sencilla de internet, gratis y sin clave: Wikipedia para lo general y Open-Meteo para
/// el tiempo. No sabe noticias, precios ni horarios de tiendas.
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
            case .busy: "Demasiadas búsquedas seguidas. Hay que esperar un minuto."
            case .failed: "No se ha podido mirar en internet."
            }
        }
    }

    static func fetch(_ url: URL?) async throws -> JSONValue {
        guard let url else { throw Failure.failed }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        // shortcut: Wikipedia deja 10 consultas por minuto a quien no se identifica; de sobra para una persona.
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 429 else { throw Failure.busy }
        guard status == 200 else { throw Failure.failed }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    // MARK: - Wikipedia

    static func articlesURL(_ query: String) -> URL? {
        url("https://es.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "generator": "search", "gsrsearch": query, "gsrlimit": "3",
            "prop": "extracts", "exintro": "1", "explaintext": "1", "exchars": "700", "exlimit": "3",
        ])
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
