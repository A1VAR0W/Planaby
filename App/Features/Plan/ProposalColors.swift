import SwiftUI

/// Colores de los cambios. Nunca van solos: cada fila lleva también icono y texto.
enum ProposalColors {
    static let added = Color(red: 0.40, green: 0.85, blue: 0.55)
    static let modified = Theme.orange
    static let removed = Color.white.opacity(0.45)
    /// Lo guardado que se borrará: rojo apagado, para que no pase desapercibido.
    static let deleted = Color(red: 1.0, green: 0.42, blue: 0.38)
    /// Datos provisionales que faltan por confirmar.
    static let pending = Color(red: 1.0, green: 0.80, blue: 0.35)
}
