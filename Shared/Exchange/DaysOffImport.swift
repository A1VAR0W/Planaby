import Foundation

/// Un día libre o varios seguidos: lo que se lee de un calendario laboral o escolar.
struct DaysOffEntry: Equatable, Identifiable, Sendable {
    var id = UUID()
    /// «yyyy-MM-dd», los dos incluidos.
    var start: String
    var end: String
    var kind: Availability.DayOffKind
    var name: String
    /// No se leía bien: sale sin marcar en la revisión.
    var doubtful = false

    static func == (a: Self, b: Self) -> Bool {
        a.start == b.start && a.end == b.end && a.kind == b.kind && a.name == b.name && a.doubtful == b.doubtful
    }
}

/// Leer días libres: del JSON que devuelve otra IA, del texto de una foto o un PDF, o de un ICS.
enum DaysOffImport {
    struct Result: Equatable, Sendable {
        var entries: [DaysOffEntry] = []
        /// Días de vacaciones al año, si el calendario lo dice.
        var allowance: (year: Int, days: Int)?
        var problems: [String] = []

        static func == (a: Self, b: Self) -> Bool {
            a.entries == b.entries && a.allowance?.year == b.allowance?.year && a.allowance?.days == b.allowance?.days && a.problems == b.problems
        }
    }

    // MARK: - JSON de otra IA

    /// Acepta la respuesta tal cual la pega la persona: con ```json, con texto alrededor…
    static func parseJSON(_ text: String, calendar: Calendar = .current) -> Result {
        var result = Result()
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let object = try? JSONSerialization.jsonObject(with: Data(text[open...close].utf8)) as? [String: Any] else {
            result.problems.append("No se encuentra el JSON. Copia la respuesta entera de la IA.")
            return result
        }
        let list = (object["dias"] ?? object["días"]) as? [[String: Any]] ?? []
        if list.isEmpty { result.problems.append("No hay ningún día en «dias».") }
        for (index, item) in list.enumerated() {
            let line = "Día \(index + 1)"
            let single = item["fecha"] as? String
            guard let start = single ?? item["desde"] as? String, let end = single ?? item["hasta"] as? String else {
                result.problems.append("\(line): falta «fecha» o «desde» y «hasta».")
                continue
            }
            guard let from = date(start, calendar: calendar), let to = date(end, calendar: calendar) else {
                result.problems.append("\(line): la fecha «\(single ?? start)» no existe.")
                continue
            }
            guard from <= to else {
                result.problems.append("\(line): «desde» va después de «hasta».")
                continue
            }
            guard (calendar.dateComponents([.day], from: from, to: to).day ?? 0) <= 366 else {
                result.problems.append("\(line): más de un año seguido.")
                continue
            }
            let tipo = (item["tipo"] as? String ?? "").lowercased().trimmingCharacters(in: .whitespaces)
            guard let kind = Availability.DayOffKind(spanish: tipo) else {
                result.problems.append("\(line): el tipo «\(tipo)» no vale (festivo, vacaciones o descanso).")
                continue
            }
            let name = (item["nombre"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            result.entries.append(DaysOffEntry(
                start: start, end: end, kind: kind, name: name.isEmpty ? kind.title : name, doubtful: item["dudoso"] as? Bool ?? false
            ))
        }
        if let days = object["vacaciones_al_año"] as? Int ?? object["vacaciones_al_ano"] as? Int, (1...366).contains(days) {
            let year = object["año"] as? Int ?? object["ano"] as? Int
                ?? result.entries.first.flatMap { Int($0.start.prefix(4)) }
            if let year { result.allowance = (year, days) }
        }
        result.entries = unique(result.entries)
        return result
    }

    /// Lo que se copia para pegarlo en ChatGPT, Gemini o la IA que se use.
    static func instructions(schedule: String, year: Int) -> String {
        """
        Te paso mi calendario laboral o escolar (imagen, PDF o texto). Devuélveme SOLO un JSON con este formato, sin nada antes ni después:

        {"planaby": "dias-libres", "version": 1, "año": \(year), "vacaciones_al_año": 22,
         "dias": [
          {"fecha": "\(year)-01-01", "tipo": "festivo", "nombre": "Año Nuevo"},
          {"desde": "\(year)-08-02", "hasta": "\(year)-08-13", "tipo": "vacaciones", "nombre": "Vacaciones de verano"}
         ]}

        Reglas:
        - "tipo" es "festivo", "vacaciones" o "descanso".
        - Fechas como AAAA-MM-DD.
        - Un día suelto lleva "fecha"; varios seguidos, "desde" y "hasta" (los dos incluidos).
        - "vacaciones_al_año" solo si sale en el calendario; si no, quítalo.
        - Si un día no se lee claro, añade "dudoso": true.
        - Si un día está marcado solo con un color, mira la leyenda para saber qué es.

        Mi semana de trabajo: \(schedule)
        """
    }

    // MARK: - Texto de una foto o un PDF

    private static let months: [(prefix: String, month: Int)] = [
        ("ene", 1), ("feb", 2), ("mar", 3), ("abr", 4), ("may", 5), ("jun", 6),
        ("jul", 7), ("ago", 8), ("sep", 9), ("set", 9), ("oct", 10), ("nov", 11), ("dic", 12),
    ]

    private static let monthPattern = "(ene(?:ro)?|feb(?:rero)?|mar(?:zo)?|abr(?:il)?|may(?:o)?|jun(?:io)?|jul(?:io)?|ago(?:sto)?|sep(?:tiembre)?|set(?:iembre)?|oct(?:ubre)?|nov(?:iembre)?|dic(?:iembre)?)\\.?"

    /// Busca fechas línea a línea: «1 de enero Año Nuevo», «Del 2 al 13 de agosto: vacaciones»,
    /// «06/01 Reyes». El año: el de la línea, el primero que salga en el texto o `defaultYear`.
    /// Una línea sin nombre sale como dudosa.
    static func parseText(_ text: String, defaultYear: Int, calendar: Calendar = .current) -> [DaysOffEntry] {
        let documentYear = firstMatch("\\b(20\\d{2})\\b", in: text).flatMap { Int($0[1]) } ?? defaultYear
        let range = "(?:del?\\s+)?(\\d{1,2})\\s*(?:al?|-|–)\\s*(\\d{1,2})\\s*(?:de\\s+)?" + monthPattern + "(?:\\s+(?:de\\s+)?(20\\d{2}))?"
        let named = "(\\d{1,2})\\s*(?:de\\s+)?" + monthPattern + "(?:\\s+(?:de\\s+)?(20\\d{2}))?"
        let numeric = "\\b(\\d{1,2})[/.](\\d{1,2})(?:[/.](20\\d{2}|\\d{2}))?\\b"
        var entries: [DaysOffEntry] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let lower = line.lowercased()
            var found: (from: (day: Int, month: Int, year: Int), to: (day: Int, month: Int, year: Int), match: String)?
            if let m = firstMatch(range, in: lower), let a = Int(m[1]), let b = Int(m[2]), let month = month(m[3]) {
                let year = m[4].isEmpty ? documentYear : Int(m[4]) ?? documentYear
                found = ((a, month, year), (b, month, year), m[0])
            } else if let m = firstMatch(named, in: lower), let day = Int(m[1]), let month = month(m[2]) {
                let year = m[3].isEmpty ? documentYear : Int(m[3]) ?? documentYear
                found = ((day, month, year), (day, month, year), m[0])
            } else if let m = firstMatch(numeric, in: lower), let day = Int(m[1]), let month = Int(m[2]) {
                var year = m[3].isEmpty ? documentYear : Int(m[3]) ?? documentYear
                if year < 100 { year += 2000 }
                found = ((day, month, year), (day, month, year), m[0])
            }
            guard let found,
                  let start = key(found.from, calendar: calendar), let end = key(found.to, calendar: calendar), start <= end else { continue }
            let name = cleanName(original: line, match: found.match)
            let kind: Availability.DayOffKind = lower.contains("vacac") ? .vacation : (lower.contains("descanso") || lower.contains("libre") ? .rest : .holiday)
            entries.append(DaysOffEntry(start: start, end: end, kind: kind, name: name.isEmpty ? kind.title : name, doubtful: name.isEmpty))
        }
        return unique(entries)
    }

    /// Los días de todo el día de un `.ics` (festivos de la empresa o del cole).
    static func fromICS(_ text: String, calendar: Calendar = .current) -> [DaysOffEntry] {
        let events = ICSCalendar.parseEvents(text).filter(\.isAllDay)
        return unique(events.compactMap { event in
            guard let first = event.start, !event.isCancelled else { return nil }
            let start = Availability.dayKey(first, calendar: calendar)
            // DTEND de un día entero es el día siguiente, sin incluir.
            let last = event.end.map { calendar.date(byAdding: .day, value: -1, to: $0) ?? $0 } ?? first
            let end = max(start, Availability.dayKey(last, calendar: calendar))
            let lower = event.title.lowercased()
            let kind: Availability.DayOffKind = lower.contains("vacac") ? .vacation : (lower.contains("descanso") ? .rest : .holiday)
            return DaysOffEntry(start: start, end: end, kind: kind, name: event.title.isEmpty ? kind.title : event.title)
        })
    }

    // MARK: - Ayudas

    /// Una fecha «yyyy-MM-dd» que existe de verdad (no el 30 de febrero).
    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, key.count == 10,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Availability.dayKey(date, calendar: calendar) == key else { return nil }
        return date
    }

    private static func key(_ day: (day: Int, month: Int, year: Int), calendar: Calendar) -> String? {
        let key = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        return date(key, calendar: calendar) == nil ? nil : key
    }

    private static func month(_ text: String) -> Int? {
        months.first { text.hasPrefix($0.prefix) }?.month
    }

    /// El nombre es lo que queda de la línea sin la fecha ni signos sueltos.
    private static func cleanName(original: String, match: String) -> String {
        var name = original
        if let range = original.range(of: match, options: [.caseInsensitive]) {
            name.replaceSubrange(range, with: " ")
        }
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: " \t:·-–—,.;()[]"))
        return trimmed.count >= 3 ? trimmed : ""
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    /// Sin repetidos: el mismo día y el mismo tipo salen una vez.
    private static func unique(_ entries: [DaysOffEntry]) -> [DaysOffEntry] {
        var seen: Set<String> = []
        return entries.filter { seen.insert("\($0.start)|\($0.end)|\($0.kind.rawValue)").inserted }
    }
}
