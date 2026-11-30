import Foundation

/// «Mis apps»: las dos decisiones de cada app sobre lo que ya se guardaba por separado
/// (comunicaciones, apps permitidas de cada plan y apps que se evitan). No guarda nada nuevo.
enum AppChoices {
    enum Message: String, CaseIterable, Identifiable, Sendable {
        case work, exception, wait

        var id: String { rawValue }

        var title: String {
            switch self {
            case .work: "Trabajo"
            case .exception: "Excepción"
            case .wait: "Al descanso"
            }
        }
    }

    enum Opening: String, Identifiable, Sendable {
        /// `both`: permitida en este plan y, a la vez, en la lista de evitar. Solo se enseña si ya estaba así.
        case allowed, normal, avoid, both

        var id: String { rawValue }

        var title: String {
            switch self {
            case .allowed: "Permitida"
            case .normal: "Normal"
            case .avoid: "Evitar"
            case .both: "Permitida y evitada"
            }
        }
    }

    /// Una app y en qué catálogos está. Los tres usan el mismo identificador («whatsapp»).
    struct Row: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        var symbol: String
        var message: CommApp?
        var canAllow = false
        var canAvoid = false
    }

    /// - `avoidable`: identificador y nombre de las apps que Atajos sabe frenar.
    static func rows(allowed: [AllowedApp], avoidable: [(id: String, name: String)]) -> [Row] {
        var rows = CommApp.allCases.filter { $0 != .other }.map {
            Row(id: $0.rawValue, name: $0.title, symbol: $0.symbol, message: $0)
        }
        for app in allowed {
            if let index = rows.firstIndex(where: { $0.id == app.id }) {
                rows[index].canAllow = true
            } else {
                rows.append(Row(id: app.id, name: app.name, symbol: app.symbol, canAllow: true))
            }
        }
        for app in avoidable {
            if let index = rows.firstIndex(where: { $0.id == app.id }) {
                rows[index].canAvoid = true
            } else {
                rows.append(Row(id: app.id, name: app.name, symbol: "app.fill", canAvoid: true))
            }
        }
        return rows
    }

    static func message(_ app: CommApp, in settings: CommSettings) -> Message {
        if settings.workApps.contains(app) { return .work }
        return settings.focusExceptions.contains(app) ? .exception : .wait
    }

    static func set(_ choice: Message, for app: CommApp, in settings: CommSettings) -> CommSettings {
        guard choice != message(app, in: settings) else { return settings }
        var new = settings
        new.workApps.remove(app)
        new.focusExceptions.remove(app)
        switch choice {
        case .work: new.workApps.insert(app)
        case .exception: new.focusExceptions.insert(app)
        case .wait: break
        }
        return new
    }

    /// `avoided`: la lista guardada, separada por comas.
    static func opening(_ id: String, allowed: Set<String>, avoided: String) -> Opening {
        let isAvoided = list(avoided).contains(id)
        if allowed.contains(id) { return isAvoided ? .both : .allowed }
        return isAvoided ? .avoid : .normal
    }

    /// Cambia solo esa app: conserva las demás, las añadidas a mano y el orden. `allowed` es el plan
    /// que se está viendo (el otro no se toca); «evitar» vale para los dos.
    static func set(
        _ choice: Opening, for id: String, allowed: Set<String>, avoided: String
    ) -> (allowed: Set<String>, avoided: String) {
        guard choice != .both, choice != opening(id, allowed: allowed, avoided: avoided) else { return (allowed, avoided) }
        var newAllowed = allowed
        if choice == .allowed { newAllowed.insert(id) } else { newAllowed.remove(id) }
        var newAvoided = list(avoided)
        if choice != .avoid {
            newAvoided.removeAll { $0 == id }
        } else if !newAvoided.contains(id) {
            newAvoided.append(id)
        }
        return (newAllowed, newAvoided.joined(separator: ","))
    }

    /// Como mucho, cuántas automatizaciones de Atajos faltan: una por app de mensajes de trabajo o
    /// excepción sin señal, y una sola para todas las que se evitan.
    static func missingAutomations(
        settings: CommSettings, avoided: String, hasMessageSignal: (CommApp) -> Bool, hasOpenSignal: Bool
    ) -> Int {
        let apps = settings.workApps.union(settings.focusExceptions)
        return apps.filter { $0 != .other && !hasMessageSignal($0) }.count
            + (list(avoided).isEmpty || hasOpenSignal ? 0 : 1)
    }

    private static func list(_ raw: String) -> [String] {
        raw.split(separator: ",").map(String.init)
    }
}

/// Última señal que Atajos ha mandado con el nombre de cada app. Una señal sin nombre no vale para
/// ninguna en concreto.
enum AppSignals {
    enum Kind: String, Sendable { case message, open }

    static func record(_ kind: Kind, app: String, now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(now, forKey: key(kind, app))
    }

    static func last(_ kind: Kind, app: String, defaults: UserDefaults = AppGroup.defaults) -> Date? {
        defaults.object(forKey: key(kind, app)) as? Date
    }

    private static func key(_ kind: Kind, _ app: String) -> String { "appSignal.\(kind.rawValue).\(app)" }
}
