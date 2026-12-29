import Foundation

/// Preguntas a la secretaria («¿qué tengo mañana?»). Se reconocen por sus palabras (lo dictado
/// llega sin «¿?») y se contestan con los datos de la app, sin IA: no se inventa nada.
enum SecretaryQuestion: Equatable {
    case agenda(DateInterval, label: String)
    /// Lo próximo. Con palabras, lo próximo que las lleve en el título.
    case next([String], eventsOnly: Bool)
    /// Con intervalo, solo lo que vence en él.
    case tasks(DateInterval?, label: String)
    case messages
    case briefing
    /// Cuánto tiempo libre queda. Lo cuenta Planaby: la IA del iPhone se equivoca al restar horas.
    case free(DateInterval, label: String)
    /// Pregunta por la agenda, pero de algo que aún no sabe contestar.
    case unsupported

    static let courtesy: Set<String> = [
        "hola", "oye", "planaby", "secretaria", "secretario", "por", "favor", "dime", "cuentame", "me", "puedes", "podrias", "decir",
        "decirme", "dices", "quiero", "saber", "sabes", "y", "gracias",
    ]
    private static let briefings: Set<String> = [
        "buenos dias", "ponme al dia", "resumeme el dia", "resume mi dia", "resumen del dia", "hazme un resumen del dia",
        "como va mi dia", "como viene el dia",
    ]
    /// Solo así empieza una pregunta. «Que sea el jueves» o «tengo que entregar…» no lo son.
    private static let starters = [
        "que tengo", "que hay", "que toca", "que me toca", "que me espera", "que me queda", "que viene", "que es lo",
        "que reunion", "que reuniones", "que cita", "que citas", "que evento", "que eventos", "que planes", "que cosas",
        "que tareas", "que mensajes", "que notificaciones", "que avisos", "que entregas",
        // El dictado se come a veces el «Qué» del principio.
        "eventos tengo", "eventos hay", "reuniones tengo", "reuniones hay", "citas tengo", "citas hay",
        "cual es mi", "cuales son mis", "cual es la proxima", "cual es el proximo", "cuando es", "cuando son", "cuando tengo",
        "a que hora es", "a que hora tengo", "a que hora empieza", "cuantas reuniones", "cuantas citas", "cuantas cosas",
        "cuantas tareas", "cuantos eventos", "cuantos mensajes", "como tengo", "como es mi", "como esta mi",
        "tengo algo", "tengo alguna", "tengo algun", "tengo mensajes", "hay algo", "hay mensajes",
        "estoy libre", "estoy ocupado", "estoy ocupada", "leeme", "mi agenda", "agenda de", "mis tareas", "mis mensajes",
        "tareas pendientes", "mensajes importantes",
    ]
    private static let eventWords: Set<String> = ["reunion", "reuniones", "cita", "citas", "evento", "eventos"]
    private static let taskWords: Set<String> = ["tarea", "tareas", "entrega", "entregas", "entregar", "vence", "vencen"]
    private static let pendingWords: Set<String> = ["pendiente", "pendientes"]
    private static let messageWords: Set<String> = [
        "mensaje", "mensajes", "notificacion", "notificaciones", "aviso", "avisos", "correo", "correos", "bandeja",
    ]
    private static let nextWords: Set<String> = ["proximo", "proxima", "siguiente", "ahora", "luego", "despues"]
    private static let unsupportedWords: Set<String> = [
        "ayer", "anteayer", "mes", "meses", "ano", "hueco", "huecos", "semanas",
    ]
    /// Palabras de la pregunta que no dicen por qué se pregunta.
    private static let filler: Set<String> = ProposalText.stopWords.union([
        "tengo", "hay", "toca", "espera", "queda", "viene", "es", "son", "esta", "cual", "cuales", "cuando", "como", "hora",
        "cuantas", "cuantos", "empieza", "algo", "alguna", "algun", "estoy", "libre", "ocupado", "ocupada", "leeme",
        "agenda", "calendario", "plan", "planes", "hacer", "cosas", "cosa", "nuevo", "nuevos", "nueva", "nuevas", "mas",
        "importante", "importantes", "urgente", "urgentes", "prioritario", "prioritarios", "prioritaria", "prioritarias",
        "hoy", "manana", "pasado", "tarde", "noche", "dia", "semana", "fin", "finde",
    ])
    private static let known = [eventWords, taskWords, pendingWords, messageWords, nextWords]
        .reduce(filler) { $0.union($1) }

    /// «¿Y mañana?», «y el viernes» justo después de una pregunta: la misma con otra fecha. Solo si
    /// empieza por «y», para que «mañana» a secas siga contestando al asistente.
    static func detect(
        _ text: String, after previous: SecretaryQuestion?, now: Date = .now, calendar: Calendar = .current
    ) -> SecretaryQuestion? {
        if let question = detect(text, now: now, calendar: calendar) { return question }
        let words = ProposalText.words(text)
        guard let previous, words.first == "y", words.count > 1 else { return nil }
        let asks = switch previous {
        case .tasks: "que tareas tengo"
        case .free: "cuanto tiempo libre tengo"
        default: "que tengo"
        }
        return detect(([asks] + words.dropFirst()).joined(separator: " "), now: now, calendar: calendar)
    }

    static func detect(_ text: String, now: Date = .now, calendar: Calendar = .current) -> SecretaryQuestion? {
        var words = ProposalText.words(text)
        if briefings.contains(words.filter { !["planaby", "secretaria", "secretario"].contains($0) }.joined(separator: " ")) { return .briefing }
        words = Array(words.drop(while: courtesy.contains))
        while let last = words.last, ["favor", "por", "gracias", "planaby", "secretaria", "secretario"].contains(last) { words.removeLast() }

        // «Esta mañana» es hoy; «la agenda de mañana», el día siguiente, y «más tarde» no es «por
        // la tarde».
        let joined = (" " + words.joined(separator: " ") + " ")
            .replacingOccurrences(of: " esta manana ", with: " hoy por la manana ")
            .replacingOccurrences(of: " de manana ", with: " manana ")
            .replacingOccurrences(of: " mas tarde ", with: " luego ")
        words = ProposalText.words(joined)
        if let free = freeTime(joined, words: words, now: now, calendar: calendar) { return free }
        // «Oye, que tengo (una) reunión mañana» cuenta algo: no pregunta.
        let tells = words.starts(with: ["que", "tengo"]) && words.count > 2 && ["un", "una", "reunion", "cita"].contains(words[2])
        guard !tells, starters.contains(where: { joined.hasPrefix(" " + $0 + " ") }) else { return nil }
        // «¿Qué tengo mañana? Muévelo al viernes» pide algo más: eso es del asistente. Estas
        // palabras, dentro de una pregunta, no piden nada.
        let asked: Set<String> = ["tengo", "agenda", "nuevo", "nuevos", "nueva", "nuevas", "libre", "cita"]
        guard RequestIntent.hints(words.filter { !asked.contains($0) }.joined(separator: " ")).isEmpty else { return nil }

        let all = Set(words)
        if !all.isDisjoint(with: unsupportedWords) { return .unsupported }

        let mentions = RequestDates.mentions(in: joined, now: now, calendar: calendar)
        let week = all.contains("semana") || all.contains("finde")
        // «El viernes de la semana que viene», «el lunes y el martes»: no se adivina cuál.
        if Set(mentions.map(\.day)).count > 1 || (week && !mentions.isEmpty) { return .unsupported }

        let dateWords: Set<String> = mentions.isEmpty ? [] : Set(RequestDates.weekdays.keys).union(RequestDates.months.keys)
        let content = words.filter { !known.contains($0) && !dateWords.contains($0) && Int($0) == nil }
        let asksWhen = words[0] == "cuando" || words[0] == "a"
        guard content.isEmpty else {
            // «¿Cuándo es la reunión con Marta?» se busca. «Tengo algo que comprar» no es una pregunta.
            guard content.count <= 4, asksWhen || words[0] == "que" || words[0] == "cual" else { return nil }
            // «¿Qué tengo mañana a primera hora?»: buscar «primera» diría que no hay nada.
            return asksWhen || (mentions.isEmpty && !week) ? .next(content, eventsOnly: false) : .unsupported
        }

        let period = week ? weekPeriod(all, now: now, calendar: calendar)
            : dayPeriod(joined, day: mentions.first?.day, now: now, calendar: calendar)
        if !all.isDisjoint(with: messageWords) { return .messages }
        if !all.isDisjoint(with: taskWords) || (period == nil && !all.isDisjoint(with: pendingWords)) {
            return .tasks(period?.interval, label: period?.label ?? "")
        }
        if let period { return .agenda(period.interval, label: period.label) }
        let eventsOnly = !all.isDisjoint(with: eventWords)
        if !all.isDisjoint(with: nextWords) || all.contains("viene") || asksWhen {
            return .next([], eventsOnly: eventsOnly)
        }
        guard let today = calendar.dateInterval(of: .day, for: now) else { return nil }
        return .agenda(today, label: "Hoy")
    }

    /// «¿Cuánto tiempo libre tengo el martes?», «¿cuándo tengo un hueco mañana?». nil si pide algo más («un hueco para
    /// el dentista») o de varios días sueltos: eso es de la IA.
    private static func freeTime(_ text: String, words: [String], now: Date, calendar: Calendar) -> SecretaryQuestion? {
        let asks = #"^ (?:cuant[oa]s? |que huecos? |cuando |a que hora |tengo (?:algun |un )?(?:hueco|tiempo libre))"#
        let free: Set<String> = ["libre", "libres", "hueco", "huecos"]
        guard text.range(of: asks, options: .regularExpression) != nil, !free.isDisjoint(with: words) else { return nil }
        let mentions = RequestDates.mentions(in: text, now: now, calendar: calendar)
        let dateWords = mentions.isEmpty ? [] : Set(RequestDates.weekdays.keys).union(RequestDates.months.keys)
        let plain = filler.union(free).union(dateWords).union(["cuanto", "tiempo", "horas"])
        let isWeek = words.contains("semana") || words.contains("finde")
        guard words.allSatisfy({ plain.contains($0) || (!mentions.isEmpty && Int($0) != nil) }),
              Set(mentions.map(\.day)).count <= 1, !isWeek || mentions.isEmpty else { return nil }
        let today = text.hasPrefix(" cuant") ? calendar.dateInterval(of: .day, for: now).map { ($0, "Hoy") } : nil
        let period = isWeek ? weekPeriod(Set(words), now: now, calendar: calendar)
            : dayPeriod(text, day: mentions.first?.day, now: now, calendar: calendar) ?? today
        return period.map { .free($0.0, label: $0.1) }
    }

    private static func weekPeriod(_ words: Set<String>, now: Date, calendar: Calendar) -> (interval: DateInterval, label: String)? {
        if words.contains("fin") || words.contains("finde") {
            return (calendar.dateIntervalOfWeekend(containing: now) ?? calendar.nextWeekend(startingAfter: now))
                .map { ($0, "El fin de semana") }
        }
        guard let current = calendar.dateInterval(of: .weekOfYear, for: now) else { return nil }
        guard !words.isDisjoint(with: ["viene", "proxima", "siguiente"]) else { return (current, "Esta semana") }
        return calendar.dateInterval(of: .weekOfYear, for: current.end).map { ($0, "La semana que viene") }
    }

    /// Un día o una parte de él. Sin día, solo si dice una parte («esta tarde»).
    private static func dayPeriod(
        _ text: String, day: Date?, now: Date, calendar: Calendar
    ) -> (interval: DateInterval, label: String)? {
        let parts: [(phrases: [String], hours: ClosedRange<Int>, label: String)] = [
            ([" por la manana ", " de la manana "], 6...14, " por la mañana"),
            ([" tarde "], 14...21, " por la tarde"),
            ([" noche "], 20...24, " por la noche"),
        ]
        let part = parts.first { $0.phrases.contains(where: text.contains) }
        guard day != nil || part != nil,
              let whole = calendar.dateInterval(of: .day, for: day ?? now) else { return nil }
        let name = SecretaryReply.day(whole.start, now: now, calendar: calendar)
        let label: String = name.prefix(1).uppercased() + name.dropFirst()
        guard let part else { return (whole, label) }
        // A medianoche se usa el fin del día: el último puede durar 23 o 25 horas.
        let end = part.hours.upperBound == 24 ? whole.end
            : calendar.date(bySettingHour: part.hours.upperBound, minute: 0, second: 0, of: whole.start) ?? whole.end
        let start = calendar.date(bySettingHour: part.hours.lowerBound, minute: 0, second: 0, of: whole.start) ?? whole.start
        return (DateInterval(start: start, end: max(start, end)), label + part.label)
    }

    /// «Gracias», «eso es todo»: se acaba la conversación hablada.
    static func isFarewell(_ text: String) -> Bool {
        let said = ProposalText.words(text).filter { !["planaby", "secretaria", "secretario"].contains($0) }.joined(separator: " ")
        return [
            "gracias", "muchas gracias", "no gracias", "nada mas", "nada mas gracias", "eso es todo", "eso es todo gracias",
            "adios", "hasta luego",
        ].contains(said)
    }

    /// Respuesta corta a «¿Trabajo o Normal?». Una petición nueva que nombre un plan no cuenta.
    static func modeAnswer(_ text: String) -> PlanMode? {
        switch ProposalText.keywords(text).filter({ $0 != "plan" }) {
        case ["trabajo"]: .work
        case ["normal"], ["personal"]: .personal
        default: nil
        }
    }
}

/// Las respuestas de la secretaria. Solo dan forma a lo que reciben.
enum SecretaryReply {
    struct Task: Equatable {
        var title: String
        var deadline: Date
    }

    static let unsupported = "Eso aún no sé contestarlo. Pregúntame por un día o una semana, por lo próximo, por tus tareas o por los mensajes importantes."

    /// Al no encontrar nada sin permiso para el Calendario del iPhone. También se lee en voz alta.
    static let onlyPlanaby = "Solo he mirado en Planaby: no tengo permiso para ver el Calendario del iPhone."

    /// «hoy», «mañana» o «el jueves 3 de diciembre». Lejos y en otro año, también el año.
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
        switch days {
        case 0: return "hoy"
        case 1: return "mañana"
        default:
            let formatter = DateFormatter()
            formatter.locale = ProposalFormat.spanish
            formatter.timeZone = calendar.timeZone
            let isFar = abs(days ?? 0) > 60 && !calendar.isDate(date, equalTo: now, toGranularity: .year)
            formatter.dateFormat = "EEEE d 'de' MMMM" + (isFar ? " 'de' yyyy" : "")
            return "el " + formatter.string(from: date)
        }
    }

    static func agenda(
        _ items: [AgendaItem], in interval: DateInterval, label: String, emptyNote: String = "", now: Date,
        calendar: Calendar = .current
    ) -> String {
        let current = interval.contains(now) && now < interval.end
        // De hoy (o de esta semana) solo interesa lo que queda.
        let from = current ? now : interval.start
        let found = items.filter { $0.end > from && $0.start < interval.end }.sorted {
            ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start)
        }
        guard !found.isEmpty else {
            return (current ? "\(label) ya no tienes nada en la agenda." : "\(label) no tienes nada en la agenda.")
                + suffix(emptyNote)
        }
        let amount = ProposalNarration.count(found.count, "cosa", "cosas", feminine: true)
        let verb = current ? (found.count == 1 ? "te queda" : "te quedan") : "tienes"
        let severalDays = interval.duration > 26 * 3600
        let lines = found.map { item in
            // Lo que empezó antes y sigue en marcha se dice con el primer día que cuenta.
            let start = max(item.start, from)
            let prefix = severalDays ? day(start, now: now, calendar: calendar) + ", " : ""
            return prefix + item.title + ", " + hours(item, now: now, calendar: calendar)
        }
        return "\(label) \(verb) \(amount):\n" + list(lines)
    }

    /// Desde qué hora se cuenta el tiempo libre de un día.
    // shortcut: la misma para todos; si alguien madruga, que se elija en Ajustes.
    private static let wakeHour = 8

    static func free(
        _ items: [AgendaItem], in interval: DateInterval, label: String, emptyNote: String = "", now: Date,
        calendar: Calendar = .current
    ) -> String {
        var days: [(day: Date, gaps: [DateInterval], isWhole: Bool)] = []
        var day = calendar.startOfDay(for: max(interval.start, now))
        while day < interval.end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            let wake = calendar.date(bySettingHour: wakeHour, minute: 0, second: 0, of: day) ?? day
            let start = max(wake, interval.start, now)
            let end = min(next, interval.end)
            func minute(_ date: Date) -> Int { Int((date.timeIntervalSince(start) / 60).rounded(.down)) }
            if start < end {
                let busy = items.filter { !$0.isAllDay && $0.end > start && $0.start < end }
                let gaps = DayLayout.free(in: 0..<minute(end), busy: busy.map { minute($0.start)..<max(minute($0.start), minute($0.end)) })
                    .map { DateInterval(start: start + Double($0.lowerBound * 60), end: start + Double($0.upperBound * 60)) }
                days.append((day, gaps, busy.isEmpty))
            }
            day = next
        }
        let allDay = items.filter { $0.isAllDay && $0.end > max(interval.start, now) && $0.start < interval.end }
        let note = (allDay.isEmpty ? "" : "\nTodo el día: " + allDay.map(\.title).joined(separator: ", ") + ".") + suffix(emptyNote)
        func total(_ gaps: [DateInterval]) -> String { ProposalFormat.minutes(Int(gaps.reduce(0) { $0 + $1.duration }) / 60) }
        if interval.duration > 26 * 3600 {
            guard !days.isEmpty else { return "\(label) ya no queda ningún día." }
            return "\(label) tienes libre, contando desde las \(ProposalFormat.clock(wakeHour * 60)):\n" + list(days.map {
                let when = Self.day($0.day, now: now, calendar: calendar)
                return "\(when), " + ($0.isWhole ? "todo el día" : $0.gaps.isEmpty ? "nada" : total($0.gaps))
            }) + note
        }
        guard let only = days.first, !only.gaps.isEmpty else { return "\(label) no tienes ningún hueco." + note }
        guard !only.isWhole else { return "\(label) lo tienes todo libre." + note }
        return "\(label) tienes \(total(only.gaps)) de tiempo libre:\n"
            + list(only.gaps.map { "de \(clock($0.start, calendar)) a \($0.end == calendar.startOfDay(for: $0.end) ? "24:00" : clock($0.end, calendar))" }) + note
    }

    static func next(
        _ words: [String], items: [AgendaItem], tasks: [Task], eventsOnly: Bool, emptyNote: String = "", now: Date,
        calendar: Calendar = .current
    ) -> String {
        let ahead = items.filter { $0.end > now }.sorted { $0.start < $1.start }
        guard words.isEmpty else {
            func matches(_ title: String) -> Bool { ProposalText.score(query: words, title: title) * 2 >= words.count }
            if let item = ahead.first(where: { matches($0.title) }) {
                return "«\(item.title)» es " + when(item, now: now, calendar: calendar) + "."
            }
            if let task = tasks.filter({ matches($0.title) }).min(by: { $0.deadline < $1.deadline }) {
                return "La tarea «\(task.title)» " + due(task, now: now, calendar: calendar) + "."
            }
            return "No encuentro «\(words.joined(separator: " "))» en tu agenda de los próximos 60 días ni en tus tareas."
                + suffix(emptyNote) + " Si es algo general, dime «busca \(words.joined(separator: " "))»."
        }
        let timed = ahead.filter { !$0.isAllDay && (!eventsOnly || $0.kind == .event) }
        var parts: [String] = []
        if let running = timed.first(where: { $0.start <= now }) {
            parts.append("Ahora tienes «\(running.title)», \(hours(running, now: now, calendar: calendar)).")
        }
        if let upcoming = timed.first(where: { $0.start > now }) {
            parts.append("\(parts.isEmpty ? "Lo próximo" : "Después") es «\(upcoming.title)», \(when(upcoming, now: now, calendar: calendar)).")
        }
        return parts.isEmpty ? "No tienes nada con hora en los próximos 60 días." + suffix(emptyNote) : parts.joined(separator: " ")
    }

    static func tasks(
        _ tasks: [Task], in interval: DateInterval?, label: String, now: Date, calendar: Calendar = .current
    ) -> String {
        let found = tasks
            .filter { task in interval.map { task.deadline >= $0.start && task.deadline < $0.end } ?? true }
            .sorted { $0.deadline < $1.deadline }
        guard !found.isEmpty else {
            return interval == nil ? "No tienes tareas pendientes." : "\(label) no vence ninguna tarea."
        }
        let amount = ProposalNarration.count(found.count, "tarea", "tareas", feminine: true)
        let head = interval == nil
            ? "Tienes \(amount) \(found.count == 1 ? "pendiente" : "pendientes"):"
            : "\(label) \(found.count == 1 ? "vence" : "vencen") \(amount):"
        return head + "\n" + list(found.map { "\($0.title), \(due($0, now: now, calendar: calendar))" })
    }

    /// Solo quién y por dónde: se puede leer en voz alta delante de otras personas.
    /// Concentrándote no se habla de lo que espera al descanso, pero se dice que puede haberlo.
    static func messages(_ senders: [String], focusing: Bool) -> String {
        let held = focusing ? " Lo que pueda esperar te lo enseño en el descanso." : ""
        guard !senders.isEmpty else {
            return (focusing ? "Ahora mismo no hay nada que deba interrumpirte." : "No tienes mensajes importantes pendientes.") + held
        }
        let amount = ProposalNarration.count(senders.count, "mensaje importante", "mensajes importantes")
        return "Tienes \(amount):\n" + list(senders) + "\nEl contenido está en la bandeja." + held
    }

    private static func suffix(_ note: String) -> String { note.isEmpty ? "" : " " + note }

    private static func list(_ lines: [String]) -> String {
        lines.map { "• " + $0 }.joined(separator: "\n")
    }

    private static func clock(_ date: Date, _ calendar: Calendar) -> String {
        ProposalFormat.clock(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }

    private static func hours(_ item: AgendaItem, now: Date, calendar: Calendar) -> String {
        if item.isAllDay { return "todo el día" }
        if item.start <= now, item.end > now { return "hasta las " + clock(item.end, calendar) }
        return "de \(clock(item.start, calendar)) a \(clock(item.end, calendar))"
    }

    private static func when(_ item: AgendaItem, now: Date, calendar: Calendar) -> String {
        if item.start <= now { return item.isAllDay ? "hoy, todo el día" : "ahora, " + hours(item, now: now, calendar: calendar) }
        return day(item.start, now: now, calendar: calendar) + ", " + hours(item, now: now, calendar: calendar)
    }

    private static func due(_ task: Task, now: Date, calendar: Calendar) -> String {
        (task.deadline < now ? "venció " : "vence ") + day(task.deadline, now: now, calendar: calendar)
    }

    // MARK: - Para leer en voz alta

    private static let months = [
        "ene": "enero", "feb": "febrero", "mar": "marzo", "abr": "abril", "may": "mayo", "jun": "junio", "jul": "julio",
        "ago": "agosto", "sept": "septiembre", "sep": "septiembre", "oct": "octubre", "nov": "noviembre", "dic": "diciembre",
    ]

    /// La respuesta tal como se dice: sin símbolos ni abreviaturas, y con las listas cortas
    /// («y dos más»). En pantalla sigue entera.
    static func spoken(_ reply: String, items limit: Int = 3) -> String {
        var sentences: [String] = []
        var count = 0
        func closeList() {
            if count > limit {
                sentences.append("Y " + ProposalNarration.count(count - limit, "más", "más", feminine: true))
            }
            count = 0
        }
        for line in reply.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix("•") {
                count += 1
                if count <= limit { sentences.append(line.dropFirst().trimmingCharacters(in: .whitespaces)) }
            } else {
                closeList()
                sentences.append(line)
            }
        }
        closeList()

        var text = sentences
            .map { sentence in ".:?!…".contains(sentence.last ?? ".") ? sentence : sentence + "." }
            .joined(separator: " ")
        for (pattern, replacement) in [
            (#"(\d{1,2}:\d{2})\s*[–-]\s*(\d{1,2}:\d{2})"#, "$1 a $2"),
            (#"\b1 h\b"#, "1 hora"), (#"(\d+) h\b"#, "$1 horas"),
            (#"\b1 min\b"#, "1 minuto"), (#"(\d+) min\b"#, "$1 minutos"),
            (#"\s+[—·]\s+"#, ", "), ("[«»]", ""),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (short, long) in months {
            text = text.replacingOccurrences(of: #"(\d{1,2}) \#(short)\b"#, with: "$1 de \(long)", options: .regularExpression)
        }
        return text
    }
}
