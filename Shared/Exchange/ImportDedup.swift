import Foundation

/// Importar sin repetir: lo que ya está (mismo identificador, o mismo título a la misma hora) no
/// se añade otra vez, ni lo repetido dentro de lo que se importa.
enum ImportDedup {
    struct Key: Hashable {
        let title: String
        let minute: Int
    }

    /// Sin mayúsculas, tildes ni espacios de más; la fecha al minuto.
    static func key(_ title: String, _ date: Date) -> Key {
        Key(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil),
            minute: Int((date.timeIntervalSinceReferenceDate / 60).rounded())
        )
    }

    static func fresh<T>(
        _ items: [T], existing: Set<Key>, existingUIDs: Set<UUID> = [], uid: (T) -> UUID? = { _ in nil }, key: (T) -> Key
    ) -> [T] {
        var keys = existing, uids = existingUIDs
        return items.filter { item in
            if let id = uid(item), !uids.insert(id).inserted { return false }
            return keys.insert(key(item)).inserted
        }
    }
}
