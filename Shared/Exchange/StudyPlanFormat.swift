import Foundation

/// Un plan de estudios hecho con otra IA: asignaturas con tareas (fecha límite y horas) y
/// exámenes (día y hora). Se pega el JSON que da la IA y Planaby lo revisa antes de añadirlo.
enum StudyPlanFormat {
    struct Entry: Identifiable, Equatable {
        var id = UUID()
        var subject: String
        var title: String
        /// Tarea: hasta cuándo. Examen: cuándo empieza.
        var date: Date?
        /// Tarea: minutos de concentración (nil: solo fecha límite). Examen: lo que dura.
        var minutes: Int?
        var isExam = false

        static func == (lhs: Entry, rhs: Entry) -> Bool {
            (lhs.subject, lhs.title, lhs.date, lhs.minutes, lhs.isExam) == (rhs.subject, rhs.title, rhs.date, rhs.minutes, rhs.isExam)
        }
    }

    struct Result {
        var entries: [Entry] = []
        var problems: [String] = []
    }

    /// Lo que se copia para la otra IA.
    static func instructions(year: Int) -> String {
        """
        Convierte mi plan de estudios (lo adjunto o lo pego debajo) en este JSON y responde solo con el JSON:

        {
          "asignaturas": [
            {
              "nombre": "Física",
              "tareas": [
                { "titulo": "Tema 3: cinemática", "hasta": "\(year)-01-12", "horas": 4 }
              ],
              "examenes": [
                { "titulo": "Examen de física", "fecha": "\(year)-01-20", "desde": "09:00", "hasta": "11:00" }
              ]
            }
          ]
        }

        Reglas:
        - Fechas «AAAA-MM-DD» y horas «HH:MM» (24 h).
        - «hasta» es el último día para terminar la tarea; si no lo sabes, quítalo.
        - «horas» es el tiempo de estudio que necesita la tarea; si no lo sabes, quítalo.
        - Un examen sin hora: quita «desde» y «hasta».
        - No inventes nada que no esté en el plan.
        """
    }

    /// Lee lo que pega la persona: se queda con lo que va del primer «{» al último «}», así da igual
    /// que la IA añada texto o ```json alrededor.
    static func parse(_ text: String, calendar: Calendar = .current) -> Result {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let object = try? JSONSerialization.jsonObject(with: Data(text[open...close].utf8)) as? [String: Any] else {
            return Result(problems: ["No es un JSON válido. Copia la respuesta de la IA entera."])
        }
        var result = Result()
        let subjects = (object["asignaturas"] as? [[String: Any]]) ?? []
        if subjects.isEmpty { result.problems.append("No hay «asignaturas».") }
        for subject in subjects {
            let name = string(subject, "nombre", "asignatura") ?? "Sin asignatura"
            for task in (subject["tareas"] as? [[String: Any]]) ?? [] {
                guard let title = string(task, "titulo", "título", "nombre") else {
                    result.problems.append("\(name): una tarea sin «titulo».")
                    continue
                }
                var date: Date?
                if let key = string(task, "hasta", "fecha") {
                    date = day(key, hour: 20, minute: 0, calendar: calendar)
                    if date == nil { result.problems.append("\(name) · \(title): la fecha «\(key)» no existe.") }
                }
                let hours = number(task, "horas")
                let minutes = number(task, "minutos").map { Int($0) } ?? hours.map { Int(($0 * 60).rounded()) }
                result.entries.append(Entry(subject: name, title: title, date: date, minutes: minutes.flatMap { $0 > 0 ? $0 : nil }))
            }
            for exam in (subject["examenes"] as? [[String: Any]] ?? subject["exámenes"] as? [[String: Any]]) ?? [] {
                guard let title = string(exam, "titulo", "título", "nombre") else {
                    result.problems.append("\(name): un examen sin «titulo».")
                    continue
                }
                guard let key = string(exam, "fecha") else {
                    result.problems.append("\(name) · \(title): falta la «fecha».")
                    continue
                }
                let from = string(exam, "desde").flatMap(clock)
                let to = string(exam, "hasta").flatMap(clock)
                guard let start = day(key, hour: from?.0 ?? 9, minute: from?.1 ?? 0, calendar: calendar) else {
                    result.problems.append("\(name) · \(title): la fecha «\(key)» no existe.")
                    continue
                }
                var minutes = 120
                if let from, let to { minutes = (to.0 * 60 + to.1) - (from.0 * 60 + from.1) }
                if minutes <= 0 {
                    result.problems.append("\(name) · \(title): termina antes de empezar.")
                    continue
                }
                result.entries.append(Entry(subject: name, title: title, date: start, minutes: minutes, isExam: true))
            }
        }
        // Lo repetido, una vez.
        var seen: [Entry] = []
        result.entries = result.entries.filter { entry in
            guard !seen.contains(entry) else { return false }
            seen.append(entry)
            return true
        }
        return result
    }

    // MARK: - Piezas

    private static func string(_ object: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            if let value = object[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    private static func number(_ object: [String: Any], _ key: String) -> Double? {
        if let value = object[key] as? NSNumber { return value.doubleValue }
        if let value = object[key] as? String { return Double(value.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    /// «09:00» → (9, 0).
    private static func clock(_ text: String) -> (Int, Int)? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    /// «2027-01-20» a esa hora, solo si la fecha existe (el 30 de febrero no).
    private static func day(_ key: String, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        let parts = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute)
        guard let date = calendar.date(from: components) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == parts[0] && back.month == parts[1] && back.day == parts[2] ? date : nil
    }
}
