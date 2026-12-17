import Foundation

/// Franja disponible de un modo para repartir trabajo.
struct Availability: Codable, Equatable, Sendable {
    /// Días de la semana permitidos (1 = domingo … 7 = sábado, como `Calendar`).
    var weekdays: Set<Int>
    /// Minutos desde medianoche.
    var startMinute: Int
    var endMinute: Int
    var minBlockMinutes: Int
    var maxBlockMinutes: Int
    var breakMinutes: Int
    var dailyCapMinutes: Int
    /// Días con otro horario (p. ej. los viernes hasta las 15:00). Clave: día de la semana.
    var dayHours: [Int: DayHours]? = nil
    /// Días sueltos, por fecha «yyyy-MM-dd»: mandan sobre el día de la semana. Sin horas: libre.
    var dates: [String: DateOverride]? = nil
    /// Días de vacaciones al año, por año («2027»). Opcional: sin él no hay saldo.
    var vacationAllowance: [String: Int]? = nil

    /// Opcionales nuevos: un horario guardado antes sigue leyéndose igual.
    struct DayHours: Codable, Equatable, Sendable {
        var startMinute: Int
        var endMinute: Int
        /// Más tramos el mismo día (p. ej. por la tarde).
        var more: [Span]? = nil
        var place: Place? = nil
        /// Ida o vuelta, en minutos. Solo cuenta en la oficina u otro sitio.
        var commuteMinutes: Int? = nil

        var spans: [Span] { [Span(startMinute: startMinute, endMinute: endMinute)] + (more ?? []) }
        var commute: Int { (place ?? .home) == .home ? 0 : max(0, commuteMinutes ?? 0) }
        var isValid: Bool { spans.allSatisfy { $0.endMinute > $0.startMinute } }
    }

    struct Span: Codable, Equatable, Hashable, Sendable {
        var startMinute: Int
        var endMinute: Int
    }

    enum Place: String, Codable, CaseIterable, Sendable { case home, office, other }

    struct DateOverride: Codable, Equatable, Sendable {
        /// nil: ese día no se trabaja.
        var hours: DayHours?
        /// Festivo, vacaciones o descanso. nil: un cambio suelto («Días sueltos»).
        var kind: DayOffKind? = nil
        var name: String? = nil
    }

    enum DayOffKind: String, Codable, CaseIterable, Sendable {
        case holiday, vacation, rest

        var title: String {
            switch self {
            case .holiday: "Festivo"
            case .vacation: "Vacaciones"
            case .rest: "Descanso"
            }
        }

        init?(spanish: String) {
            switch spanish {
            case "festivo", "festivos", "fiesta": self = .holiday
            case "vacaciones", "vacacion", "vacación": self = .vacation
            case "descanso", "libre": self = .rest
            default: return nil
            }
        }
    }

    /// El horario de siempre de una fecha, sin días sueltos ni vacaciones.
    func usualHours(on day: Date, calendar: Calendar = .current) -> DayHours? {
        let weekday = calendar.component(.weekday, from: day)
        return weekdays.contains(weekday) ? hours(onWeekday: weekday) : nil
    }

    struct VacationBalance: Equatable, Sendable {
        var allowance: Int?
        /// Ya pasados.
        var taken: Int
        /// Puestos de hoy en adelante.
        var planned: Int
        var left: Int? { allowance.map { $0 - taken - planned } }
    }

    /// Solo cuentan los días de vacaciones que caen en un día de trabajo (2–13 ago = 10 días).
    func vacationBalance(year: Int, today: Date, calendar: Calendar = .current) -> VacationBalance {
        let todayKey = Self.dayKey(today, calendar: calendar)
        var balance = VacationBalance(allowance: vacationAllowance?[String(year)], taken: 0, planned: 0)
        for (key, override) in dates ?? [:] where override.kind == .vacation && key.hasPrefix("\(year)-") {
            guard let day = DaysOffImport.date(key, calendar: calendar), usualHours(on: day, calendar: calendar) != nil else { continue }
            if key < todayKey { balance.taken += 1 } else { balance.planned += 1 }
        }
        return balance
    }

    /// Días de trabajo de una entrada (lo que gasta de vacaciones).
    func workingDays(in entry: DaysOffEntry, calendar: Calendar = .current) -> Int {
        Self.keys(from: entry.start, to: entry.end, calendar: calendar)
            .filter { DaysOffImport.date($0, calendar: calendar).flatMap { usualHours(on: $0, calendar: calendar) } != nil }.count
    }

    /// Añade días libres. Un día con otras horas puestas a mano no se pisa salvo que se pida;
    /// importar lo mismo dos veces no cambia nada. Devuelve los días que cambian.
    @discardableResult
    mutating func addDaysOff(_ entries: [DaysOffEntry], replacingHours: Bool = false, calendar: Calendar = .current) -> Int {
        var all = dates ?? [:]
        var changed = 0
        for entry in entries {
            for key in Self.keys(from: entry.start, to: entry.end, calendar: calendar) {
                if let current = all[key], current.hours != nil, !replacingHours { continue }
                let value = DateOverride(hours: nil, kind: entry.kind, name: entry.name)
                if all[key] != value { all[key] = value; changed += 1 }
            }
        }
        dates = all.isEmpty ? nil : all
        return changed
    }

    /// Quita los días libres de una entrada (los cambios sueltos de otras horas se quedan).
    mutating func removeDaysOff(_ entry: DaysOffEntry, calendar: Calendar = .current) {
        for key in Self.keys(from: entry.start, to: entry.end, calendar: calendar) where dates?[key]?.kind != nil {
            dates?[key] = nil
        }
        if dates?.isEmpty == true { dates = nil }
    }

    /// Los días libres guardados, juntando los seguidos con el mismo tipo y nombre.
    func daysOff(calendar: Calendar = .current) -> [DaysOffEntry] {
        var result: [DaysOffEntry] = []
        for (key, override) in (dates ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let kind = override.kind, override.hours == nil else { continue }
            let name = override.name ?? kind.title
            if var last = result.last, last.kind == kind, last.name == name,
               let end = DaysOffImport.date(last.end, calendar: calendar),
               let next = calendar.date(byAdding: .day, value: 1, to: end), Self.dayKey(next, calendar: calendar) == key {
                last.end = key
                result[result.count - 1] = last
            } else {
                result.append(DaysOffEntry(start: key, end: key, kind: kind, name: name))
            }
        }
        return result
    }

    static func keys(from start: String, to end: String, calendar: Calendar = .current) -> [String] {
        guard var day = DaysOffImport.date(start, calendar: calendar), let last = DaysOffImport.date(end, calendar: calendar) else { return [] }
        var keys: [String] = []
        while day <= last, keys.count <= 366 {
            keys.append(dayKey(day, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    /// Horario de un día de la semana: el suyo propio o el habitual.
    func hours(onWeekday weekday: Int) -> DayHours {
        dayHours?[weekday] ?? DayHours(startMinute: startMinute, endMinute: endMinute)
    }

    /// El horario de una fecha concreta. nil: ese día no se trabaja.
    func hours(on day: Date, calendar: Calendar = .current) -> DayHours? {
        if let override = dates?[Self.dayKey(day, calendar: calendar)] { return override.hours }
        let weekday = calendar.component(.weekday, from: day)
        return weekdays.contains(weekday) ? hours(onWeekday: weekday) : nil
    }

    /// Un día suelto marcado libre (no un día que simplemente no se trabaja).
    func isDayOff(_ day: Date, calendar: Calendar = .current) -> Bool {
        guard let override = dates?[Self.dayKey(day, calendar: calendar)] else { return false }
        return override.hours == nil
    }

    /// Los tramos de una fecha, ya como intervalos.
    func windows(on day: Date, calendar: Calendar = .current) -> [DateInterval] {
        let start = calendar.startOfDay(for: day)
        return (hours(on: day, calendar: calendar)?.spans ?? []).compactMap { span in
            guard let from = calendar.date(byAdding: .minute, value: span.startMinute, to: start),
                  let to = calendar.date(byAdding: .minute, value: span.endMinute, to: start), from < to else { return nil }
            return DateInterval(start: from, end: to)
        }
    }

    /// El trayecto de ida y vuelta de una fecha: antes del primer tramo y después del último.
    func commute(on day: Date, calendar: Calendar = .current) -> [DateInterval] {
        guard let hours = hours(on: day, calendar: calendar), hours.commute > 0 else { return [] }
        let windows = windows(on: day, calendar: calendar)
        guard let first = windows.map(\.start).min(), let last = windows.map(\.end).max() else { return [] }
        let trip = TimeInterval(hours.commute * 60)
        return [DateInterval(start: first.addingTimeInterval(-trip), end: first),
                DateInterval(start: last, end: last.addingTimeInterval(trip))]
    }

    /// Lunes primero, como se ve en la app.
    static let weekOrder = [2, 3, 4, 5, 6, 7, 1]

    static func clock(_ minute: Int) -> String { String(format: "%d:%02d", minute / 60, minute % 60) }

    static func text(_ hours: DayHours) -> String {
        hours.spans.map { "\(clock($0.startMinute))–\(clock($0.endMinute))" }.joined(separator: " y ")
    }

    /// «De lunes a jueves 9:00–17:00, el viernes 8:00–15:00. Los martes, en la oficina.»
    func summary(calendar: Calendar = .current) -> String {
        let names = calendar.standaloneWeekdaySymbols.map { $0.lowercased() }
        let working = Self.weekOrder.filter(weekdays.contains)
        guard !working.isEmpty else { return "Sin días de trabajo." }
        // Días seguidos (en orden de la semana) con las mismas horas van juntos.
        var groups: [[Int]] = []
        for day in working {
            if let last = groups.last?.last, Self.weekOrder.firstIndex(of: last)! + 1 == Self.weekOrder.firstIndex(of: day)!,
               Self.text(hours(onWeekday: last)) == Self.text(hours(onWeekday: day)) {
                groups[groups.count - 1].append(day)
            } else {
                groups.append([day])
            }
        }
        let parts = groups.map { group -> String in
            let first = names[group[0] - 1], last = names[group[group.count - 1] - 1]
            let days = switch group.count {
            case 1: "el \(first)"
            case 2: "\(first) y \(last)"
            default: "de \(first) a \(last)"
            }
            return "\(days) \(Self.text(hours(onWeekday: group[0])))"
        }
        var sentence = parts.joined(separator: ", ")
        sentence = sentence.prefix(1).uppercased() + sentence.dropFirst() + "."
        let away = working.filter { hours(onWeekday: $0).place == .office }
            .map { names[$0 - 1].hasSuffix("s") ? names[$0 - 1] : names[$0 - 1] + "s" }
        if !away.isEmpty {
            let list = away.count == 1 ? away[0] : away.dropLast().joined(separator: ", ") + " y " + away[away.count - 1]
            sentence += " Los \(list), en la oficina."
        }
        return sentence
    }

    static func dayKey(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Todos los horarios tienen el fin después del inicio.
    var isValid: Bool {
        endMinute > startMinute && (dayHours ?? [:]).values.allSatisfy(\.isValid)
            && (dates ?? [:]).values.allSatisfy { $0.hours?.isValid ?? true }
    }

    static let work = Availability(
        weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 18 * 60,
        minBlockMinutes: 30, maxBlockMinutes: 90, breakMinutes: 15, dailyCapMinutes: 6 * 60
    )

    static let personal = Availability(
        weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 18 * 60, endMinute: 22 * 60,
        minBlockMinutes: 20, maxBlockMinutes: 60, breakMinutes: 10, dailyCapMinutes: 3 * 60
    )
}

/// Trabajo con fecha límite que hay que repartir en bloques.
struct WorkItem: Sendable {
    let id: UUID
    let deadline: Date
    let minutes: Int
    /// 0 baja … 2 alta; desempata entre fechas límite iguales.
    let priority: Int
    let availability: Availability
    /// Los bloques del mismo grupo (el modo) comparten el tope diario.
    let capGroup: String
    /// 1 mecánica … 5 muy exigente. Lo exigente busca las horas de más energía.
    var difficulty = 3
    /// Orden elegido al reorganizar (0 primero). Si hay orden, manda sobre la fecha límite.
    var rank: Int?
    /// No se trabaja en ella antes de este momento («pásala al viernes»).
    var notBefore: Date?
}

struct PlannedBlock: Equatable, Sendable {
    let itemID: UUID
    let start: Date
    let end: Date

    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

struct PlanResult: Sendable {
    var blocks: [PlannedBlock] = []
    /// Minutos que no caben antes de la fecha límite, por tarea.
    var shortfalls: [UUID: Int] = [:]
}

/// Planificador determinista. Ordena por la prioridad elegida o, si no la hay, por fecha límite
/// más cercana (EDF); reparte la carga entre los días disponibles y, si no basta, rellena lo
/// que quede lo antes posible. Dentro de cada día, lo exigente va a las horas de más energía
/// de la persona y lo ligero deja esas horas libres.
struct WorkloadPlanner {
    var calendar: Calendar = .current
    /// Los bloques empiezan en múltiplos de este número de minutos.
    var granularity = 5
    /// Energía de 0 a 1 por hora del día (24 valores). Plana = sin preferencias.
    var energyByHour = Array(repeating: 0.5, count: 24)
    /// La persona prefiere empezar por lo difícil: lo ligero evita sus mejores horas.
    var hardFirst = true
    /// Pausas en las que no se coloca nada. Ya son un descanso: no llevan margen alrededor.
    var protectedBreaks: [ProtectedBreak] = []
    /// Cuánto del tope diario se usa («días ligeros», «días intensos»).
    var loadFactor = 1.0
    /// Termina cuanto antes en vez de repartir la carga hasta la entrega.
    var finishesEarly = false

    private enum Preference { case peak, valley, earliest }

    /// `used`: minutos ya ocupados por día y grupo (bloques que se quedan donde estaban), con la
    /// clave de `capKey(group:day:)`, para no pasar del tope diario al recolocar solo una parte.
    func plan(_ items: [WorkItem], busy: [DateInterval], from now: Date, used: [String: Int] = [:]) -> PlanResult {
        var result = PlanResult()
        var occupied = busy
        var usedPerDay = used
        let earliest = roundUp(now)

        let ordered = items.sorted { a, b in
            switch (a.rank, b.rank) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.deadline != b.deadline ? a.deadline < b.deadline : a.priority > b.priority
            }
        }

        for item in ordered {
            var remaining = item.minutes
            let itemEarliest = max(earliest, item.notBefore.map(roundUp) ?? earliest)
            let days = dayStarts(from: itemEarliest, to: item.deadline)
            let rules = item.availability
            let preference = preference(for: item)
            let padding = TimeInterval(rules.breakMinutes * 60)

            let dailyCap = Int((Double(rules.dailyCapMinutes) * loadFactor).rounded())

            // Primera pasada: carga repartida; segunda: lo que falte, lo antes posible.
            for spread in finishesEarly ? [false] : [true, false] where remaining > 0 {
                for (index, day) in days.enumerated() where remaining > 0 {
                    let windows = rules.windows(on: day, calendar: calendar).compactMap { window -> DateInterval? in
                        let start = max(window.start, itemEarliest)
                        let end = min(window.end, item.deadline)
                        return start < end ? DateInterval(start: start, end: end) : nil
                    }
                    guard !windows.isEmpty else { continue }
                    let capKey = Self.capKey(group: item.capGroup, day: day)
                    let capLeft = dailyCap - usedPerDay[capKey, default: 0]
                    let wanted = spread
                        ? max(Int((Double(remaining) / Double(days.count - index)).rounded(.up)), min(remaining, rules.minBlockMinutes))
                        : remaining
                    var quota = min(wanted, capLeft, remaining)
                    guard quota > 0 else { continue }
                    let breaks = protectedBreaks.compactMap { $0.interval(on: day, calendar: calendar) }

                    while quota > 0 {
                        let blocked = occupied.map {
                            DateInterval(start: $0.start.addingTimeInterval(-padding), end: $0.end.addingTimeInterval(padding))
                        }
                        let free = windows.flatMap { Self.subtract(blocked + breaks, from: $0) }
                        // Un bloque nunca es más corto que el mínimo, salvo que sea lo último que queda.
                        guard let choice = bestSlot(
                            in: free, target: min(quota, rules.maxBlockMinutes),
                            minimum: min(rules.minBlockMinutes, remaining), preference: preference
                        ) else { break }
                        let blockEnd = choice.start.addingTimeInterval(TimeInterval(choice.length * 60))
                        result.blocks.append(PlannedBlock(itemID: item.id, start: choice.start, end: blockEnd))
                        occupied.append(DateInterval(start: choice.start, end: blockEnd))
                        usedPerDay[capKey, default: 0] += choice.length
                        remaining -= choice.length
                        quota -= choice.length
                    }
                }
            }

            if remaining > 0 {
                result.shortfalls[item.id] = remaining
            }
        }

        result.blocks.sort { $0.start < $1.start }
        return result
    }

    /// Energía media de un tramo, por cuartos de hora.
    func energy(from start: Date, minutes: Int) -> Double {
        let steps = max(1, minutes / 15)
        var total = 0.0
        for step in 0..<steps {
            let moment = start.addingTimeInterval(TimeInterval(step * 15 * 60))
            let hour = calendar.component(.hour, from: moment)
            total += energyByHour.indices.contains(hour) ? energyByHour[hour] : 0.5
        }
        return total / Double(steps)
    }

    // MARK: - Ayudas

    private func preference(for item: WorkItem) -> Preference {
        if item.difficulty >= 4 || (item.priority == 2 && item.difficulty >= 3) { return .peak }
        if item.difficulty <= 2 && hardFirst { return .valley }
        return .earliest
    }

    /// Mejor inicio para un bloque: el primero posible, o el de más (o menos) energía.
    private func bestSlot(in free: [DateInterval], target: Int, minimum: Int, preference: Preference) -> (start: Date, length: Int)? {
        guard target > 0 else { return nil }
        var best: (start: Date, length: Int, score: Double)?
        for slot in free {
            var cursor = roundUp(slot.start)
            while true {
                let available = Int(slot.end.timeIntervalSince(cursor) / 60)
                let length = min(target, available)
                guard length > 0, length >= minimum else { break }
                if preference == .earliest { return (cursor, length) }

                let energy = energy(from: cursor, minutes: length)
                // Preferir también bloques completos para no trocear el trabajo.
                let completeness = 0.3 * Double(length) / Double(target)
                let score = (preference == .peak ? energy : -energy) + completeness
                if let current = best, score <= current.score + 0.0001 {
                    // Se queda el anterior (el más temprano en caso de empate).
                } else {
                    best = (cursor, length, score)
                }
                cursor = cursor.addingTimeInterval(15 * 60)
            }
        }
        return best.map { ($0.start, $0.length) }
    }

    private func dayStarts(from start: Date, to end: Date) -> [Date] {
        var days: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    private func roundUp(_ date: Date) -> Date {
        let step = TimeInterval(granularity * 60)
        let value = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (value / step).rounded(.up) * step)
    }

    /// Clave del tope diario: grupo (el modo) y comienzo del día.
    static func capKey(group: String, day: Date) -> String {
        "\(group)|\(day.timeIntervalSinceReferenceDate)"
    }

    /// Partes de `interval` que no tocan ningún intervalo de `blocked`.
    static func subtract(_ blocked: [DateInterval], from interval: DateInterval) -> [DateInterval] {
        var free = [interval]
        for block in blocked.sorted(by: { $0.start < $1.start }) {
            free = free.flatMap { slot -> [DateInterval] in
                guard block.start < slot.end, block.end > slot.start else { return [slot] }
                var pieces: [DateInterval] = []
                if block.start > slot.start { pieces.append(DateInterval(start: slot.start, end: block.start)) }
                if block.end < slot.end { pieces.append(DateInterval(start: block.end, end: slot.end)) }
                return pieces
            }
        }
        return free
    }
}
