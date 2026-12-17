import Foundation

/// Un espacio de Planaby: Personal, Trabajo, Estudios… Cada uno guarda lo que se crea en él en un
/// calendario del iPhone (su casa, en iCloud o Google) o solo en Planaby, y puede ver otros sin
/// tocarlos (Outlook de la empresa, un enlace ICS). «General» no es un espacio: es todo junto.
struct CalendarSpace: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id = UUID()
    var name: String
    /// «#FF7A1A».
    var colorHex: String
    /// El calendario del iPhone donde se guardan sus eventos. nil: solo en Planaby.
    var homeCalendarID: String?
    /// Lo que se ve además, sin escribir nunca: el calendario de la empresa, un enlace ICS…
    var readCalendarIDs: [String] = []
    /// El plan de la 1.2 al que equivale, para lo que aún va por planes (Concentración, apps permitidas).
    var mode: PlanMode

    /// Dónde se crea algo de este espacio: su calendario del iPhone o `planaby-space:<id>`.
    var storeID: String { homeCalendarID ?? Self.planabyPrefix + id.uuidString }
    var keepsInPlanaby: Bool { homeCalendarID == nil }

    static let planabyPrefix = "planaby-space:"


    var calendarIDs: [String] {
        var ids = homeCalendarID.map { [$0] } ?? []
        for id in readCalendarIDs where !ids.contains(id) { ids.append(id) }
        return ids
    }

    static let palette = ["#FF7A1A", "#5AA9FF", "#B48CFF", "#7FD1A8", "#FF6B8B", "#F2C14E"]
}

/// Lo que se enseña: todo (General) o un espacio.
enum SpaceFilter: Hashable, Sendable {
    case general
    case space(UUID)
}

/// Cómo se reparte la vida en espacios al empezar. Luego se cambia como se quiera.
enum SpacePreset: String, CaseIterable, Identifiable, Sendable {
    case personal, workAndPersonal, workStudiesPersonal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .personal: "Solo personal"
        case .workAndPersonal: "Trabajo y personal"
        case .workStudiesPersonal: "Trabajo, estudios y personal"
        }
    }

    func spaces() -> [CalendarSpace] {
        let personal = CalendarSpace(name: "Personal", colorHex: CalendarSpace.palette[0], mode: .personal)
        let work = CalendarSpace(name: "Trabajo", colorHex: CalendarSpace.palette[1], mode: .work)
        let studies = CalendarSpace(name: "Estudios", colorHex: CalendarSpace.palette[2], mode: .work)
        switch self {
        case .personal: return [personal]
        case .workAndPersonal: return [personal, work]
        case .workStudiesPersonal: return [personal, work, studies]
        }
    }
}

/// Los espacios y los calendarios que Planaby no toca nunca.
struct SpaceSet: Codable, Equatable, Sendable {
    var spaces: [CalendarSpace]
    /// Calendarios de solo lectura aunque iOS diga que se pueden cambiar (Exchange lo dice a menudo).
    var readOnlyCalendarIDs: Set<String> = []

    static func icsID(_ subscription: UUID) -> String { "ics:" + subscription.uuidString }

    /// El espacio de un `storeID` de Planaby; nil si es un calendario del iPhone.
    static func planabySpaceID(_ storeID: String?) -> UUID? {
        guard let storeID, storeID.hasPrefix(CalendarSpace.planabyPrefix) else { return nil }
        return UUID(uuidString: String(storeID.dropFirst(CalendarSpace.planabyPrefix.count)))
    }

    func calendarIDs(for filter: SpaceFilter) -> Set<String> {
        switch filter {
        case .general: Set(spaces.flatMap(\.calendarIDs))
        case .space(let id): Set(spaces.first { $0.id == id }?.calendarIDs ?? [])
        }
    }

    /// El espacio con el que se pinta un calendario: el que vive en él y, si no, el primero que lo lee.
    func space(showing calendarID: String) -> CalendarSpace? {
        spaces.first { $0.homeCalendarID == calendarID } ?? spaces.first { $0.readCalendarIDs.contains(calendarID) }
    }

    /// La puerta de escritura: solo la casa de un espacio que iOS deja cambiar y que no está marcada
    /// como de solo lectura. Todo lo que guarda o borra en el calendario pasa por aquí.
    func canWrite(to calendarID: String, modifiable: Set<String>) -> Bool {
        !readOnlyCalendarIDs.contains(calendarID)
            && modifiable.contains(calendarID)
            && spaces.contains { $0.homeCalendarID == calendarID }
    }

    /// Los calendarios elegidos para leer que aún no están en ningún espacio pasan al primero de su
    /// plan. Así llegan los que se eligen tras crear los espacios (al dar permiso, en Ajustes) y se
    /// arregla la 2.0.87, que creaba los espacios antes de que el permiso los eligiera. true si cambia.
    mutating func adopt(_ selection: [String: PlanMode]) -> Bool {
        let used = Set(spaces.flatMap(\.calendarIDs))
        var changed = false
        for (id, mode) in selection.sorted(by: { $0.key < $1.key }) where !used.contains(id) {
            guard let index = spaces.firstIndex(where: { $0.mode == mode }) ?? spaces.indices.first else { break }
            spaces[index].readCalendarIDs.append(id)
            changed = true
        }
        return changed
    }

    /// Los espacios donde se puede crear algo ahora mismo: los de Planaby siempre; los del iPhone si
    /// su calendario pasa la puerta de escritura.
    func writableSpaces(modifiable: Set<String>) -> [CalendarSpace] {
        spaces.filter { space in space.homeCalendarID.map { canWrite(to: $0, modifiable: modifiable) } ?? true }
    }

    /// Lo que había en la 1.2: el plan Normal pasa a Personal y Trabajo a Trabajo, con los mismos
    /// calendarios. Personal guarda en el calendario por defecto del iPhone si no es de la empresa.
    static func legacy(
        selection: [String: PlanMode], subscriptions: [(id: UUID, mode: PlanMode)],
        defaultCalendarID: String?, companyCalendarIDs: Set<String>
    ) -> SpaceSet {
        func reads(_ mode: PlanMode, except home: String?) -> [String] {
            selection.filter { $0.value == mode && $0.key != home }.map(\.key).sorted()
                + subscriptions.filter { $0.mode == mode }.map { icsID($0.id) }
        }
        let home = defaultCalendarID.flatMap { companyCalendarIDs.contains($0) ? nil : $0 }
        var personal = CalendarSpace(name: "Personal", colorHex: CalendarSpace.palette[0], homeCalendarID: home, mode: .personal)
        personal.readCalendarIDs = reads(.personal, except: home)
        var work = CalendarSpace(name: "Trabajo", colorHex: CalendarSpace.palette[1], mode: .work)
        work.readCalendarIDs = reads(.work, except: nil)
        return SpaceSet(spaces: [personal, work], readOnlyCalendarIDs: companyCalendarIDs)
    }
}
