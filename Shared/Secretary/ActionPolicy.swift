import Foundation

/// Qué hace el secretario sin preguntar. Lo sencillo, al momento y con «Deshacer»; lo que cuesta
/// arreglar, viene de fuera o se ha dictado, con un toque; lo que no es suyo, nunca. Lo decide Planaby, no el modelo.
enum ActionPolicy {
    enum Decision: Equatable, Sendable {
        case doIt
        /// Se enseña lo que va a hacer y se espera el toque.
        case ask(String)
        case refuse(String)
    }

    struct Request: Equatable, Sendable {
        /// Cuántas cosas cambia a la vez, contando todo el turno.
        var changes = 1
        /// Todo pasa la puerta de escritura (nada de Outlook ni de enlaces ICS).
        var isEditable = true
        /// El modelo ha leído páginas en esta conversación: podrían llevar órdenes escondidas.
        var usedWeb = false
        /// Borra, o toca más de un día de una rutina.
        var isHardToUndo = false
        /// Se ha dictado: se entiende mal con facilidad.
        var isSpoken = false
    }

    static func decide(_ request: Request) -> Decision {
        if !request.isEditable { return .refuse("Ese calendario solo se lee: no puedo cambiarlo.") }
        if request.usedWeb { return .ask("He mirado páginas de internet: compruébalo antes. ¿Lo hago?") }
        if request.isHardToUndo { return .ask("Compruébalo antes. ¿Lo hago?") }
        if request.changes > 1 { return .ask("Son \(request.changes) cambios. ¿Los hago?") }
        if request.isSpoken { return .ask("Te he entendido esto. ¿Lo hago?") }
        return .doIt
    }
}
