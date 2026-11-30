import Foundation

/// «Aislarme» con la Concentración apagada: se espera a que el filtro de Planaby avise de que se ha
/// encendido. Se guarda en el App Group porque el filtro puede ejecutarse con la app cerrada.
struct Isolation: Codable, Equatable, Sendable {
    /// Comienzo de la sesión para la que se pidió.
    var session: Date
    var askedAt: Date
    /// La Concentración se encendió a tiempo: cuenta como encendida para este aislamiento.
    var confirmed = false

    /// Pasado este rato, una Concentración que se encienda (p. ej. por horario) ya no es de «Aislarme».
    static let window: TimeInterval = 120

    /// Con la Concentración ya encendida por otro motivo no hay nada que apuntar (ni que apagar al
    /// acabar). Si la encendió un aislamiento anterior, pasa a la sesión nueva.
    static func begin(session: Date, focusOn: Bool, previous: Isolation?, now: Date) -> Isolation? {
        if focusOn, previous?.confirmed != true { return nil }
        return Isolation(session: session, askedAt: now, confirmed: focusOn)
    }

    /// Lo que cambia con un aviso del filtro. `keepsPlan`: el filtro no toca el plan Trabajo/Normal.
    /// Sin un aislamiento vigente es `false` y el filtro funciona como siempre.
    static func signal(
        active: Bool, isolation: Isolation?, session: Date?, now: Date
    ) -> (isolation: Isolation?, keepsPlan: Bool) {
        guard var current = isolation else { return (nil, false) }
        let sameSession = session == current.session
        if current.confirmed {
            guard active else { return (nil, true) }
            // Otra activación después de la sesión: si se perdió el aviso de apagado, no se arrastra.
            return sameSession ? (current, true) : (nil, false)
        }
        guard active else { return (sameSession ? current : nil, false) }
        guard sameSession, current.isWaiting(at: now) else { return (nil, false) }
        current.confirmed = true
        return (current, true)
    }

    func isWaiting(at now: Date) -> Bool {
        !confirmed && now >= askedAt && now < askedAt.addingTimeInterval(Self.window)
    }

    /// Lo que queda al acabar la sesión: sigue encendida, o no se sabe porque nunca se confirmó (el
    /// atajo pudo encenderla sin el filtro de Planaby).
    enum Leftover: Equatable, Sendable { case on, unknown }

    func leftover(session current: Date?, focusOn: Bool) -> Leftover? {
        guard current != session else { return nil }
        if confirmed { return focusOn ? .on : nil }
        return .unknown
    }

    private static let key = "isolation"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> Isolation? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Isolation.self, from: $0) }
    }

    static func save(_ isolation: Isolation?, defaults: UserDefaults = AppGroup.defaults) {
        if let isolation, let data = try? JSONEncoder().encode(isolation) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Los dos atajos que crea la persona. Atajos vuelve siempre a `planaby://isolation`, que solo
/// actualiza el estado: que el atajo termine no confirma nada.
enum IsolationShortcut: String, Sendable {
    case enter = "Planaby Aislar"
    case exit = "Planaby Salir"

    var url: URL? {
        var parts = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")
        let back = ["x-success", "x-cancel", "x-error"].map { URLQueryItem(name: $0, value: "planaby://isolation") }
        parts?.queryItems = [URLQueryItem(name: "name", value: rawValue)] + back
        return parts?.url
    }
}

/// Lo que se puede decir sin prometer de más. «Activo» es lo último que contó iOS con el filtro de
/// Planaby (puede quedar anticuado si se quita el filtro); «profundo» es Acceso Guiado.
enum IsolationStatus: Equatable, Sendable {
    case inactive, waiting, active, unconfirmed, deep

    static func current(
        isolation: Isolation?, session: Date?, focusOn: Bool, guidedAccess: Bool, now: Date
    ) -> IsolationStatus {
        if guidedAccess { return .deep }
        if focusOn { return .active }
        guard let isolation, isolation.session == session else { return .inactive }
        return isolation.isWaiting(at: now) ? .waiting : .unconfirmed
    }
}
