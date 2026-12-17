import Foundation

/// Dónde cae un evento arrastrado: encaja cada 15 min, no se sale de su día y dura lo mismo.
enum CalendarDrag {
    static let step = 15

    /// El minuto del día en que empieza tras bajar (o subir) el dedo `delta` minutos.
    static func snap(minute: Int, by delta: Double, length: Int) -> Int {
        let snapped = Int(((Double(minute) + delta) / Double(step)).rounded()) * step
        return min(max(0, snapped), max(0, 24 * 60 - length))
    }

    /// El nuevo inicio, o nil si al soltar queda donde estaba. `days`: cuántos días a la derecha.
    static func moved(start: Date, end: Date, minutes delta: Double, days: Int, calendar: Calendar = .current) -> Date? {
        let dayStart = calendar.startOfDay(for: start)
        let minute = calendar.dateComponents([.minute], from: dayStart, to: start).minute ?? 0
        let length = Int(max(0, end.timeIntervalSince(start)) / 60)
        let target = snap(minute: minute, by: delta, length: length)
        // Un toque sin mover nada no redondea 9:05 a 9:00.
        guard days != 0 || abs(delta) >= Double(step) / 2, target != minute || days != 0 else { return nil }
        // Primero la hora en su día y luego el salto de días: así sigue a la misma hora del reloj
        // aunque entre medias cambie la hora.
        guard let moved = calendar.date(byAdding: .minute, value: target, to: dayStart) else { return nil }
        return days == 0 ? moved : calendar.date(byAdding: .day, value: days, to: moved)
    }
}
