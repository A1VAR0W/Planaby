import Foundation
import Observation
import SwiftData

/// Lo que Planaby sabe de la persona: el test y lo aprendido de su historial. Ajusta el
/// planificador (horas de energía) y las estimaciones (si suele tardar más de lo previsto).
@Observable
@MainActor
final class PersonalProfile {
    static let shared = PersonalProfile()

    private(set) var profile: FocusProfile
    /// Minutos concentrados por hora del día en los últimos 30 días.
    private(set) var learnedMinutesByHour = Array(repeating: 0.0, count: 24)
    private(set) var learnedSessions = 0
    /// Tiempo real / estimado en tareas terminadas (1 = acierta).
    private(set) var estimateRatio = 1.0
    private(set) var estimateSamples = 0

    private static let key = "focusProfile"

    private init() {
        profile = Self.stored()
    }

    private static func stored() -> FocusProfile {
        AppGroup.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FocusProfile.self, from: $0) } ?? FocusProfile()
    }

    /// Tras restaurar una copia: si no, el siguiente cambio guardaría el perfil anterior.
    func reload() { profile = Self.stored() }

    var shouldOfferInterview: Bool { profile.shouldOfferInterview }

    func save(_ newProfile: FocusProfile) {
        profile = newProfile
        if let data = try? JSONEncoder().encode(newProfile) {
            AppGroup.defaults.set(data, forKey: Self.key)
        }
    }

    func markOffered() {
        var copy = profile
        copy.wasOffered = true
        copy.offeredVersion = FocusProfile.currentInterview
        save(copy)
    }

    /// Mezcla las respuestas con lo aprendido: cuantas más sesiones, más pesa el historial (hasta la mitad).
    var energyByHour: [Double] {
        let base = profile.energyByHour
        let peak = learnedMinutesByHour.max() ?? 0
        guard peak > 0 else { return base }
        let weight = min(0.5, Double(learnedSessions) / 40)
        return (0..<24).map { hour in
            (1 - weight) * base[hour] + weight * learnedMinutesByHour[hour] / peak
        }
    }

    /// Las mejores horas, para explicarlas ("9–12 y 16–18").
    var bestHoursText: String {
        let energy = energyByHour
        let threshold = (energy.max() ?? 1) * 0.85
        var ranges: [Range<Int>] = []
        for hour in 0..<24 where energy[hour] >= threshold {
            if let last = ranges.last, last.upperBound == hour {
                ranges[ranges.count - 1] = last.lowerBound..<(hour + 1)
            } else {
                ranges.append(hour..<(hour + 1))
            }
        }
        return ranges.map { "\($0.lowerBound)–\($0.upperBound)" }.joined(separator: " y ")
    }

    /// Estimación corregida con lo que suele tardar de verdad, redondeada a 15 min.
    func adjustedEstimate(_ minutes: Int) -> Int {
        guard estimateSamples >= 2, abs(estimateRatio - 1) >= 0.1 else { return minutes }
        return max(15, Int((Double(minutes) * estimateRatio / 15).rounded()) * 15)
    }

    var estimateNote: String? {
        guard estimateSamples >= 2, abs(estimateRatio - 1) >= 0.1 else { return nil }
        let percent = Int((abs(estimateRatio - 1) * 100).rounded())
        return estimateRatio > 1
            ? "He sumado un \(percent) % a la estimación: sueles necesitar más tiempo del previsto."
            : "He restado un \(percent) % a la estimación: sueles terminar antes de lo previsto."
    }

    func planner() -> WorkloadPlanner {
        var planner = WorkloadPlanner()
        planner.energyByHour = energyByHour
        planner.hardFirst = profile.hardFirst
        planner.protectedBreaks = profile.breaks ?? []
        planner.loadFactor = profile.load?.factor ?? 1
        planner.finishesEarly = profile.finishesEarly ?? false
        return planner
    }

    /// Recalcula lo aprendido a partir de las sesiones y las tareas terminadas.
    func refresh(context: ModelContext, now: Date = .now) {
        let calendar = Calendar.current
        let sessions = (try? context.fetch(FetchDescriptor<FocusSessionRecord>())) ?? []

        let monthAgo = now.addingTimeInterval(-30 * 24 * 3600)
        var minutes = Array(repeating: 0.0, count: 24)
        var count = 0
        for session in sessions where session.start >= monthAgo {
            count += 1
            // Reparte el tiempo concentrado por las horas que ocupó la sesión.
            for slice in FocusDistribution.slices(
                start: session.start, end: session.end, focusedSeconds: session.focusedSeconds, calendar: calendar
            ) {
                minutes[slice.hour] += slice.minutes
            }
        }
        learnedMinutesByHour = minutes
        learnedSessions = count

        let done = ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? [])
            .filter { $0.isDone && $0.estimatedMinutes > 0 }
        let ratios: [Double] = done.compactMap { task in
            let actual = sessions
                .filter { session in
                    // Por identificador; las sesiones sin él, por el título.
                    if let id = session.taskID { return id == task.uid }
                    return session.taskTitle == task.title && session.start >= task.created
                }
                .reduce(0) { $0 + $1.focusedSeconds } / 60
            return actual >= 15 ? actual / Double(task.estimatedMinutes) : nil
        }.sorted()
        estimateSamples = ratios.count
        estimateRatio = ratios.isEmpty ? 1 : min(1.75, max(0.75, ratios[ratios.count / 2]))
    }
}
