import Foundation

/// Dónde va cada cosa en el día por horas: columnas para lo que coincide, huecos libres y qué
/// horas se enseñan.
///
/// Todo son minutos transcurridos desde que empieza el día, no horas de reloj: así los días de 23
/// y de 25 horas tienen su largo de verdad y nada se pisa. Las etiquetas salen de `date(at:)`.
struct DayLayout: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var id: String
        var start: Date
        var end: Date
        var isAllDay = false
    }

    /// Un bloque ya colocado. `height` es lo que ocupa en pantalla: lo muy corto se agranda para
    /// poder leerlo y tocarlo, y las columnas lo tienen en cuenta.
    struct Slot: Equatable, Sendable, Identifiable {
        var id: String
        var start: Int
        var height: Int
        var column: Int
        var columns: Int
    }

    struct Gap: Equatable, Sendable, Identifiable {
        var start: Int
        var minutes: Int
        var id: Int { start }
    }

    static let step = 15
    /// Lo mínimo que ocupa un bloque en pantalla.
    static let minHeight = 33
    /// Un hueco más corto no se enseña.
    static let minGap = 60

    let day: Date
    /// Minutos del día: 1440, o 1380 y 1500 en los cambios de hora.
    let length: Int
    private(set) var allDay: [String] = []
    private(set) var slots: [Slot] = []
    private(set) var gaps: [Gap] = []
    /// Lo que se enseña, en horas enteras.
    private(set) var range = 0..<60

    init(_ entries: [Entry], day anyTime: Date, now: Date, calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: anyTime)
        let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(24 * 3600)
        self.day = day
        length = Int(end.timeIntervalSince(day) / 60)

        // Lo que ocupa de verdad cada cosa, y lo que ocupa en pantalla.
        var busy: [Range<Int>] = []
        var visible: [(id: String, range: Range<Int>)] = []
        for entry in entries {
            // Tocar la medianoche no es entrar en el día (salvo algo sin duración, justo al empezar).
            let isInside = entry.start < end && (entry.end > day || entry.start == day)
            guard isInside, entry.end >= entry.start else { continue }
            if entry.isAllDay || (entry.start <= day && entry.end >= end.addingTimeInterval(-60)) {
                allDay.append(entry.id)
                continue
            }
            let from = max(0, minute(of: entry.start))
            let to = min(length, minute(of: entry.end))
            if to > from { busy.append(from..<to) }
            let top = min(from, length - Self.minHeight)
            visible.append((entry.id, top..<min(length, max(to, top + Self.minHeight))))
        }
        visible.sort { ($0.range.lowerBound, -$0.range.count, $0.id) < ($1.range.lowerBound, -$1.range.count, $1.id) }
        slots = Self.columns(visible)

        // De 8:00 a 21:00 y lo que haga falta. Hoy, lo que ya pasó y está vacío no ocupa sitio.
        var first = minute(of: EventSchedule.at(8 * 60, on: day, calendar: calendar))
        var last = minute(of: EventSchedule.at(21 * 60, on: day, calendar: calendar))
        let current = (day..<end).contains(now) ? minute(of: now) : nil
        if let current {
            first = max(0, current - 60)
            last = max(last, current + 60)
        }
        first = min(first, visible.map { $0.range.lowerBound }.min() ?? first)
        last = max(last, visible.map { $0.range.upperBound }.max() ?? last)
        range = (first / 60 * 60)..<min(length, (last + 59) / 60 * 60)

        // Los huecos que aún se pueden usar.
        let open = now >= end ? range.upperBound : max(range.lowerBound, Self.roundUp(current ?? 0))
        gaps = Self.free(in: open..<max(open, range.upperBound), busy: busy)
            .filter { $0.count >= Self.minGap }
            .map { Gap(start: $0.lowerBound, minutes: $0.count) }
    }

    func minute(of date: Date) -> Int { Int((date.timeIntervalSince(day) / 60).rounded(.down)) }

    func date(at minute: Int) -> Date { day.addingTimeInterval(TimeInterval(minute * 60)) }

    /// Las horas enteras que se enseñan.
    var hours: [Int] { Array(stride(from: range.lowerBound, through: range.upperBound, by: 60)) }

    /// La posición de un dedo, en pasos de 15 minutos y sin salirse de lo que se ve.
    func snapped(_ minute: Double) -> Int {
        guard minute.isFinite else { return range.lowerBound }
        let bounded = min(max(minute, Double(range.lowerBound)), Double(range.upperBound - Self.step))
        return Int((bounded / Double(Self.step)).rounded()) * Self.step
    }

    /// Cuánto dura el bloque que se da a una tarea: lo que falte por colocar sin pasar del bloque
    /// habitual. Si ya está todo colocado, el bloque habitual.
    static func blockMinutes(usual: Int, estimated: Int, placed: Int) -> Int {
        let missing = estimated - placed
        return max(step, missing > 0 ? min(usual, missing) : usual)
    }

    /// El primer hueco de esa duración dentro de una franja, en pasos de 15 minutos de reloj.
    static func firstGap(of minutes: Int, in window: DateInterval, busy: [DateInterval], calendar: Calendar = .current) -> Date? {
        let quarter = calendar.component(.minute, from: window.start) % step
        let second = calendar.component(.second, from: window.start)
        let isExact = quarter == 0 && second == 0
        let origin = window.start.addingTimeInterval(isExact ? 0 : TimeInterval((step - quarter) * 60 - second))
        let length = Int((window.end.timeIntervalSince(origin) / 60).rounded(.down))
        guard minutes > 0, length >= minutes else { return nil }
        let taken = busy.compactMap { interval -> Range<Int>? in
            let from = Int((interval.start.timeIntervalSince(origin) / 60).rounded(.down))
            let to = Int((interval.end.timeIntervalSince(origin) / 60).rounded(.up))
            return to > from ? from..<to : nil
        }
        for gap in free(in: 0..<length, busy: taken) {
            let start = roundUp(gap.lowerBound)
            if start + minutes <= gap.upperBound { return origin.addingTimeInterval(TimeInterval(start * 60)) }
        }
        return nil
    }

    // MARK: - Piezas

    private static func roundUp(_ minute: Int) -> Int { (minute + step - 1) / step * step }

    /// Lo que queda libre de `window` al quitar `busy`.
    private static func free(in window: Range<Int>, busy: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var cursor = window.lowerBound
        for item in busy.sorted(by: { $0.lowerBound < $1.lowerBound }) where item.upperBound > cursor {
            if item.lowerBound >= window.upperBound { break }
            if item.lowerBound > cursor { result.append(cursor..<item.lowerBound) }
            cursor = item.upperBound
        }
        if cursor < window.upperBound { result.append(cursor..<window.upperBound) }
        return result
    }

    /// Reparte en columnas lo que se pisa. Cada grupo que se toca comparte el mismo número de
    /// columnas; lo que no se pisa con nada ocupa todo el ancho.
    private static func columns(_ items: [(id: String, range: Range<Int>)]) -> [Slot] {
        var result: [Slot] = []
        var ends: [Int] = []
        var groupStart = 0
        for item in items {
            // Nada del grupo sigue abierto: se cierra y empieza otro.
            if let latest = ends.max(), latest <= item.range.lowerBound {
                for index in groupStart..<result.count { result[index].columns = ends.count }
                groupStart = result.count
                ends = []
            }
            let column = ends.firstIndex { $0 <= item.range.lowerBound } ?? ends.count
            if column == ends.count { ends.append(item.range.upperBound) } else { ends[column] = item.range.upperBound }
            result.append(Slot(id: item.id, start: item.range.lowerBound, height: item.range.count, column: column, columns: 1))
        }
        for index in groupStart..<result.count { result[index].columns = ends.count }
        return result
    }
}
