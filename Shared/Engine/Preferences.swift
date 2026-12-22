import Foundation

/// Claves de los ajustes del usuario. Las del App Group también las leen los widgets y los intents.
enum Preferences {
    // App Group
    static let dailyGoalMinutes = "dailyGoalMinutes"
    static let phaseAlerts = "phaseAlerts"
    /// Al terminar la concentración: preguntar qué hacer en vez de empezar el descanso solo.
    static let askAfterFocus = "askAfterFocus"

    // Solo la app: Enfoque
    /// Al empezar, encender la Concentración del iPhone con el atajo (lo que antes era «Aislarme»).
    static let focusIsolates = "focusIsolates"

    // Solo la app: modo escritorio
    static let deskDimmed = "deskDimmed"
    static let deskNightMode = "deskNightMode"
    static let deskNightStart = "deskNightStart"
    static let deskNightEnd = "deskNightEnd"
    static let deskKeepAwake = "deskKeepAwake"
    static let deskShowsTasks = "deskShowsTasks"
    static let deskShowsMusic = "deskShowsMusic"
    /// La carátula aparece sola cuando empieza a sonar Spotify, como en StandBy.
    static let deskAutoMusic = "deskAutoMusic"

    // Solo la app: pestaña Plan
    static let planShowsMonth = "planShowsMonth"
    /// La agenda del día como lista en vez de por horas.
    static let planShowsList = "planShowsList"

    static let defaultDailyGoal = 120

    static var asksAfterFocus: Bool { AppGroup.defaults.bool(forKey: askAfterFocus) }

    static var phaseAlertsEnabled: Bool {
        AppGroup.defaults.object(forKey: phaseAlerts) as? Bool ?? true
    }
}
