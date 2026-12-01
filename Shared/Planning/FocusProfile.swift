import Foundation

/// Franjas del día que se usan en el test de ritmo.
enum DayPeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case earlyMorning, morning, midday, afternoon, evening

    var id: String { rawValue }

    var title: String {
        switch self {
        case .earlyMorning: "Primera hora"
        case .morning: "Mañana"
        case .midday: "Mediodía"
        case .afternoon: "Tarde"
        case .evening: "Noche"
        }
    }

    var hours: Range<Int> {
        switch self {
        case .earlyMorning: 6..<9
        case .morning: 9..<12
        case .midday: 12..<15
        case .afternoon: 15..<19
        case .evening: 19..<23
        }
    }

    var rangeText: String { "\(hours.lowerBound):00–\(hours.upperBound):00" }

    var symbol: String {
        switch self {
        case .earlyMorning: "sunrise.fill"
        case .morning: "sun.max.fill"
        case .midday: "sun.min.fill"
        case .afternoon: "sun.haze.fill"
        case .evening: "moon.stars.fill"
        }
    }
}

/// A qué se dedica la persona (puede ser más de una cosa).
enum Occupation: String, Codable, CaseIterable, Identifiable, Sendable {
    case employee, selfEmployed, student, home, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .employee: "Trabajo para una empresa"
        case .selfEmployed: "Trabajo por mi cuenta"
        case .student: "Estudio"
        case .home: "Cuido de mi casa o mi familia"
        case .other: "Otra situación"
        }
    }

    var symbol: String {
        switch self {
        case .employee: "building.2.fill"
        case .selfEmployed: "briefcase.fill"
        case .student: "graduationcap.fill"
        case .home: "house.fill"
        case .other: "person.fill"
        }
    }
}

/// Sector del trabajo. Da contexto a la IA y sugiere palabras de Trabajo.
enum JobField: String, Codable, CaseIterable, Identifiable, Sendable {
    case technology, office, sales, health, education, creative, trades, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .technology: "Tecnología"
        case .office: "Oficina o administración"
        case .sales: "Comercio o atención al público"
        case .health: "Salud"
        case .education: "Educación"
        case .creative: "Diseño, arte o comunicación"
        case .trades: "Oficio, obra o transporte"
        case .other: "Otro"
        }
    }

    var suggestedWords: [String] {
        switch self {
        case .technology: ["despliegue", "sprint", "daily", "subida"]
        case .office: ["factura", "nómina", "comité", "informe"]
        case .sales: ["cliente", "pedido", "proveedor", "turno"]
        case .health: ["guardia", "turno", "paciente", "consulta"]
        case .education: ["claustro", "tutoría", "evaluación", "corregir"]
        case .creative: ["cliente", "entrega", "sesión", "briefing"]
        case .trades: ["obra", "presupuesto", "cliente", "ruta"]
        case .other: ["cliente", "proyecto", "turno"]
        }
    }
}

/// Qué estudia la persona.
enum StudyKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case school, vocational, university, publicExam, course

    var id: String { rawValue }

    var title: String {
        switch self {
        case .school: "Instituto"
        case .vocational: "Formación profesional"
        case .university: "Universidad"
        case .publicExam: "Oposiciones"
        case .course: "Un curso o idiomas"
        }
    }

    var suggestedWords: [String] {
        switch self {
        case .school: ["examen", "deberes", "trabajo de clase"]
        case .vocational: ["examen", "prácticas", "módulo"]
        case .university: ["examen", "prácticas", "seminario", "TFG"]
        case .publicExam: ["temario", "simulacro", "academia"]
        case .course: ["examen", "academia", "ejercicios"]
        }
    }
}

/// Cuánto cabe en un día. Se aplica al planificar, sin cambiar los topes guardados de cada plan:
/// si se guardara, repetir las preguntas lo multiplicaría otra vez.
enum PlanLoad: String, Codable, CaseIterable, Identifiable, Sendable {
    case light, balanced, intense

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Días ligeros"
        case .balanced: "Días equilibrados"
        case .intense: "Días intensos"
        }
    }

    var detail: String {
        switch self {
        case .light: "Un 25 % menos de trabajo al día."
        case .balanced: "El tope diario de tu horario, tal cual."
        case .intense: "Hasta un 25 % más, si cabe en tu horario."
        }
    }

    var symbol: String {
        switch self {
        case .light: "leaf.fill"
        case .balanced: "circle.lefthalf.filled"
        case .intense: "flame.fill"
        }
    }

    var factor: Double {
        switch self {
        case .light: 0.75
        case .balanced: 1
        case .intense: 1.25
        }
    }
}

/// Una pausa que no se toca: los bloques de trabajo nunca se colocan encima. No afecta a una cita
/// con la hora que diga la persona.
struct ProtectedBreak: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var name: String
    /// Minutos desde medianoche.
    var startMinute: Int
    var endMinute: Int
    /// Días de la semana (1 = domingo, como `Calendar`).
    var weekdays: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    var isValid: Bool { endMinute > startMinute && !weekdays.isEmpty }

    static let presets = [
        ProtectedBreak(name: "Desayuno", startMinute: 8 * 60, endMinute: 8 * 60 + 30),
        ProtectedBreak(name: "Comida", startMinute: 14 * 60, endMinute: 15 * 60),
        ProtectedBreak(name: "Cena", startMinute: 21 * 60, endMinute: 22 * 60),
        ProtectedBreak(name: "Deporte", startMinute: 19 * 60, endMinute: 20 * 60, weekdays: [2, 4, 6]),
    ]

    /// La pausa de ese día, con las horas de reloj (también en los cambios de hora).
    func interval(on day: Date, calendar: Calendar) -> DateInterval? {
        guard isValid, weekdays.contains(calendar.component(.weekday, from: day)) else { return nil }
        let start = EventSchedule.at(startMinute, on: day, calendar: calendar)
        let end = EventSchedule.at(endMinute, on: day, calendar: calendar)
        return end > start ? DateInterval(start: start, end: end) : nil
    }
}

/// Lo que Planaby sabe de la persona por sus respuestas.
///
/// Los campos nuevos son siempre opcionales: si uno no lo fuera, las respuestas guardadas con una
/// versión anterior no se podrían leer y se perderían.
struct FocusProfile: Codable, Equatable, Sendable {
    var peaks: Set<DayPeriod> = [.morning]
    var lows: Set<DayPeriod> = [.midday]
    /// Cuánto aguanta concentrada la persona de un tirón.
    var blockMinutes = 50
    /// Prefiere empezar por lo difícil (o calentar con lo fácil).
    var hardFirst = true
    /// Ha contestado las preguntas de ritmo.
    var isCompleted = false
    /// Se le ofreció el test de ritmo de las versiones anteriores (se conserva por compatibilidad).
    var wasOffered = false

    // «Sobre ti» (1.2).
    /// Última versión de las preguntas terminada, y última que se ofreció al abrir la app.
    var interviewVersion: Int?
    var offeredVersion: Int?
    /// Pregunta por la que seguir si se dejó a medias.
    var resumePage: String?
    /// Preguntas de ritmo contestadas, por si se deja a medias.
    var answeredRhythm: Set<String>?
    var name: String?
    var occupations: Set<Occupation>?
    var jobField: JobField?
    var jobTitle: String?
    var studies: StudyKind?
    var studySubject: String?
    var breaks: [ProtectedBreak]?
    /// Duración habitual de cada tipo de cita (`EventCategory.rawValue`).
    var usualMinutes: [String: Int]?
    var load: PlanLoad?
    /// Terminar cuanto antes en vez de repartir hasta la entrega.
    var finishesEarly: Bool?
    var workWords: [String]?
    var personalWords: [String]?
    /// Antelación habitual de los avisos.
    var reminderMinutes: Int?
    /// «Así trabajo yo», con sus palabras.
    var note: String?
    /// Sugerencias de «¿Lo recuerdo?» rechazadas: no se repiten.
    var declined: [String]?

    static let currentInterview = 1

    /// «Sobre ti» sale una vez al abrir la app, también a quien ya hizo el test de ritmo.
    var shouldOfferInterview: Bool {
        (interviewVersion ?? 0) < Self.currentInterview && (offeredVersion ?? 0) < Self.currentInterview
    }

    var works: Bool { !(occupations ?? []).isDisjoint(with: [.employee, .selfEmployed]) }
    var isStudent: Bool { occupations?.contains(.student) ?? false }

    /// Energía por hora según las respuestas: alta en los picos, baja en los valles y de madrugada.
    var energyByHour: [Double] {
        (0..<24).map { hour in
            if peaks.contains(where: { $0.hours.contains(hour) }) { return 1.0 }
            if lows.contains(where: { $0.hours.contains(hour) }) { return 0.2 }
            return (6..<23).contains(hour) ? 0.55 : 0.1
        }
    }

    /// Palabras de Trabajo que se sugieren según el sector y los estudios.
    var suggestedWorkWords: [String] {
        let all = (works ? jobField?.suggestedWords ?? [] : []) + (isStudent ? studies?.suggestedWords ?? [] : [])
        var unique: [String] = []
        for word in all where !unique.contains(word) { unique.append(word) }
        return unique
    }

    /// Lo que ayuda a la IA a entender a la persona, en pocas palabras. Las duraciones y las
    /// pausas no van: las aplican las reglas y, si se nombran, el modelo tiende a crearlas. Quien
    /// lo usa lo envuelve con `AIProvider.wrap`: es información, no órdenes.
    func promptText(limit: Int) -> String? {
        var parts: [String] = []
        if works {
            let what = [Self.clean(jobTitle), jobField?.title].compactMap { $0 }.joined(separator: ", ")
            parts.append("Trabaja" + (what.isEmpty ? "." : ": \(what)."))
        }
        if isStudent {
            let what = [Self.clean(studySubject), studies?.title].compactMap { $0 }.joined(separator: ", ")
            parts.append("Estudia" + (what.isEmpty ? "." : ": \(what)."))
        }
        if let words = workWords, !words.isEmpty { parts.append("Es work: \(words.joined(separator: ", ")).") }
        if let words = personalWords, !words.isEmpty { parts.append("Es personal: \(words.joined(separator: ", ")).") }
        if let note = Self.clean(note) { parts.append("Dice: \(note)") }
        return parts.isEmpty ? nil : String(parts.joined(separator: " ").prefix(limit))
    }

    /// El texto sin espacios sobrantes, o nil si está vacío.
    static func clean(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
