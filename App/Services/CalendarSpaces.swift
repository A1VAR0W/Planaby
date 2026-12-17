import EventKit
import Foundation
import Observation
import SwiftData

/// Los espacios (Personal, Trabajo, Estudios…) con sus calendarios de iOS y los enlaces ICS.
/// Lee todo lo que se ve en el calendario; para escribir está `EventStoreWriter`.
@Observable
@MainActor
final class CalendarSpaces {
    static let shared = CalendarSpaces()

    private(set) var spaceSet: SpaceSet
    /// Lo que se ve en Calendario: General o un espacio.
    var filter: SpaceFilter {
        didSet {
            if case .space(let id) = filter {
                UserDefaults.standard.set(id.uuidString, forKey: Self.filterKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.filterKey)
            }
        }
    }

    @ObservationIgnored private let external = ExternalCalendars.shared
    private static let key = "calendarSpaces"
    private static let filterKey = "calendarSpaceFilter"
    /// Ya se dio casa al primer espacio con el calendario por defecto del iPhone.
    private static let homeKey = "calendarSpacesAdoptedHome"
    /// Suscripciones ICS que ya pasaron a un espacio: si luego se quitan de él, no vuelven solas.
    private static let adoptedSubscriptionsKey = "calendarSpacesAdoptedSubscriptions"

    private init() {
        spaceSet = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(SpaceSet.self, from: $0) } ?? SpaceSet(spaces: [])
        filter = UserDefaults.standard.string(forKey: Self.filterKey)
            .flatMap(UUID.init(uuidString:)).map(SpaceFilter.space) ?? .general
        if case .space(let id) = filter, !spaceSet.spaces.contains(where: { $0.id == id }) { filter = .general }
    }

    var store: EKEventStore { external.store }

    /// La primera vez, los planes de la 1.2 pasan a ser espacios con los mismos calendarios. Con
    /// permiso, el primer espacio sin casa guarda en el calendario por defecto del iPhone.
    func prepare() {
        if spaceSet.spaces.isEmpty {
            spaceSet = SpaceSet.legacy(
                // Lo elegido en la 1.2 aunque aún no haya permiso para ver esos calendarios.
                selection: external.selection,
                subscriptions: external.subscriptions.map { (id: $0.id, mode: $0.mode) },
                defaultCalendarID: external.isAuthorized ? store.defaultCalendarForNewEvents?.calendarIdentifier : nil,
                companyCalendarIDs: companyCalendarIDs
            )
            save()
        }
        // Los del iPhone siempre: `commit()` mantiene la selección igual que los espacios.
        var chosen = external.selection
        var adopted = Set(UserDefaults.standard.stringArray(forKey: Self.adoptedSubscriptionsKey) ?? [])
        for subscription in external.subscriptions where adopted.insert(SpaceSet.icsID(subscription.id)).inserted {
            chosen[SpaceSet.icsID(subscription.id)] = subscription.mode
        }
        UserDefaults.standard.set(adopted.sorted(), forKey: Self.adoptedSubscriptionsKey)
        if spaceSet.adopt(chosen) { save() }
        guard external.isAuthorized, !UserDefaults.standard.bool(forKey: Self.homeKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.homeKey)
        spaceSet.readOnlyCalendarIDs.formUnion(companyCalendarIDs)
        if let index = spaceSet.spaces.firstIndex(where: { $0.homeCalendarID == nil }),
           let calendar = store.defaultCalendarForNewEvents,
           homeChoices.contains(where: { $0.calendarIdentifier == calendar.calendarIdentifier }),
           !spaceSet.spaces.contains(where: { $0.homeCalendarID == calendar.calendarIdentifier }) {
            spaceSet.spaces[index].homeCalendarID = calendar.calendarIdentifier
            spaceSet.spaces[index].readCalendarIDs.removeAll { $0 == calendar.calendarIdentifier }
        }
        save()
    }

    // MARK: - Calendarios

    /// shortcut: todo lo que llega por Exchange (Outlook, Microsoft 365) se trata como de la empresa;
    /// si alguien usa Exchange para lo personal, hará falta poder desmarcarlo en Espacios.
    func isCompany(_ calendar: EKCalendar) -> Bool { calendar.source?.sourceType == .exchange }

    private var companyCalendarIDs: Set<String> {
        guard external.isAuthorized else { return [] }
        return Set(store.calendars(for: .event).filter(isCompany).map(\.calendarIdentifier))
    }

    /// Calendarios del iPhone que se pueden leer, sin la copia «Planaby» de la 1.2. Los cumpleaños
    /// se pueden ver; nunca son casa porque iOS no deja escribir en ellos.
    var readChoices: [EKCalendar] {
        guard external.isAuthorized else { return [] }
        return store.calendars(for: .event)
            .filter { $0.title != "Planaby" && $0.calendarIdentifier != CalendarMirror.shared.calendarID }
            .sorted { ($0.source?.title ?? "", $0.title) < ($1.source?.title ?? "", $1.title) }
    }

    /// Donde puede vivir un espacio: lo que iOS deja cambiar y no es de la empresa.
    var homeChoices: [EKCalendar] {
        readChoices.filter {
            $0.allowsContentModifications && !isCompany($0) && !spaceSet.readOnlyCalendarIDs.contains($0.calendarIdentifier)
        }
    }

    /// Lo que se puede cambiar ahora mismo, mirado en el momento (no lo guardado).
    private var modifiable: Set<String> { Set(homeChoices.map(\.calendarIdentifier)) }

    /// La puerta de escritura, con el calendario tal y como está ahora.
    func canWrite(_ calendar: EKCalendar?) -> Bool {
        guard let calendar, calendar.allowsContentModifications, !isCompany(calendar) else { return false }
        return spaceSet.canWrite(to: calendar.calendarIdentifier, modifiable: [calendar.calendarIdentifier])
    }

    var writableSpaces: [CalendarSpace] { spaceSet.writableSpaces(modifiable: modifiable) }

    func calendarTitle(_ id: String?) -> String? {
        guard let id else { return nil }
        if SpaceSet.planabySpaceID(id) != nil { return "Planaby" }
        if id.hasPrefix("ics:") {
            return external.subscriptions.first { SpaceSet.icsID($0.id) == id }?.name
        }
        return external.isAuthorized ? store.calendar(withIdentifier: id)?.title : nil
    }

    // MARK: - Editar espacios

    func add(_ space: CalendarSpace) {
        spaceSet.spaces.append(space)
        commit()
    }

    func update(_ space: CalendarSpace) {
        guard let index = spaceSet.spaces.firstIndex(where: { $0.id == space.id }) else { return }
        var space = space
        if let home = space.homeCalendarID {
            space.readCalendarIDs.removeAll { $0 == home }
            // Un calendario es la casa de un solo espacio: así nada se guarda en dos sitios.
            for other in spaceSet.spaces.indices where other != index && spaceSet.spaces[other].homeCalendarID == home {
                spaceSet.spaces[other].homeCalendarID = nil
            }
        }
        spaceSet.spaces[index] = space
        commit()
    }

    func remove(_ id: UUID) {
        spaceSet.spaces.removeAll { $0.id == id }
        if filter == .space(id) { filter = .general }
        commit()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(spaceSet) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Guarda y deja al planificador y a la secretaria de la 1.2 leyendo los mismos calendarios.
    private func commit() {
        save()
        var selection: [String: PlanMode] = [:]
        for space in spaceSet.spaces {
            for id in space.calendarIDs where !id.hasPrefix("ics:") && selection[id] == nil { selection[id] = space.mode }
        }
        external.replaceSelection(selection)
    }

    // MARK: - Leer

    /// Dónde va lo de un espacio (o del primero de su plan): su calendario del iPhone si se puede
    /// escribir en él, o Planaby (`planaby-space:<id>`). nil: su calendario ya no se puede usar.
    func blockCalendarID(spaceID: UUID?, mode: PlanMode) -> String? {
        guard let space = spaceSet.spaces.first(where: { $0.id == spaceID })
            ?? spaceSet.spaces.first(where: { $0.mode == mode }) ?? spaceSet.spaces.first else { return nil }
        guard let id = space.homeCalendarID else { return space.storeID }
        return spaceSet.canWrite(to: id, modifiable: modifiable) ? id : nil
    }

    /// El espacio de algo guardado en Planaby: el suyo o, si no tiene, el primero de su plan.
    func space(of event: CalendarEvent) -> CalendarSpace? {
        spaceSet.spaces.first { $0.id == event.spaceID }
            ?? spaceSet.spaces.first { $0.mode == event.mode } ?? spaceSet.spaces.first
    }

    /// Es de la 1.2 y su espacio guarda en el iPhone: falta pasarlo (los de Planaby ya están en su sitio).
    func awaitsMigration(_ event: CalendarEvent) -> Bool {
        space(of: event).map { !$0.keepsInPlanaby } ?? false
    }

    /// Lo ocupado de verdad en todos los espacios. No cuentan los eventos de todo el día ni los
    /// marcados como libres (un cumpleaños no ocupa el día), ni `excluding` (los bloques propios).
    func busyIntervals(in interval: DateInterval, excluding ids: Set<String>, legacy: [CalendarEvent]) -> [DateInterval] {
        let wanted = spaceSet.calendarIDs(for: .general)
        var result: [DateInterval] = []
        let calendars = readChoices.filter { wanted.contains($0.calendarIdentifier) }
        if !calendars.isEmpty {
            let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: calendars)
            for event in store.events(matching: predicate)
            where !event.isAllDay && event.availability != .free && !ids.contains(event.eventIdentifier ?? "") {
                result.append(DateInterval(start: event.startDate, end: max(event.startDate, event.endDate)))
            }
        }
        for subscription in external.subscriptions where wanted.contains(SpaceSet.icsID(subscription.id)) {
            for occurrence in external.occurrences(of: subscription.id, in: interval) where !occurrence.isAllDay && occurrence.isBusy {
                result.append(DateInterval(start: occurrence.start, end: max(occurrence.start, occurrence.end)))
            }
        }
        for event in legacy where !event.isAllDay && !ids.contains(AppEvents.blockID(event)) {
            result += AppEvents.occurrences(of: event, in: interval)
        }
        return result
    }

    func items(in interval: DateInterval, legacy: [CalendarEvent], filter: SpaceFilter? = nil) -> [CalendarItem] {
        let filter = filter ?? self.filter
        let wanted = spaceSet.calendarIDs(for: filter)
        var result: [CalendarItem] = []

        let calendars = readChoices.filter { wanted.contains($0.calendarIdentifier) }
        if !calendars.isEmpty {
            let writable = modifiable
            let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: calendars)
            for event in store.events(matching: predicate) {
                guard let calendar = event.calendar else { continue }
                let id = calendar.calendarIdentifier
                let space = spaceSet.space(showing: id)
                result.append(CalendarItem(
                    id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSinceReferenceDate)",
                    title: event.title ?? "Sin título", start: event.startDate, end: event.endDate,
                    isAllDay: event.isAllDay, colorHex: space?.colorHex ?? "#A39C94", spaceName: space?.name ?? "",
                    calendarTitle: calendar.title, isRoutine: event.hasRecurrenceRules,
                    isEditable: spaceSet.canWrite(to: id, modifiable: writable),
                    source: .eventKit(eventID: event.eventIdentifier ?? event.calendarItemIdentifier, occurrence: event.startDate),
                    notes: event.notes ?? ""
                ))
            }
        }

        for subscription in external.subscriptions where wanted.contains(SpaceSet.icsID(subscription.id)) {
            let space = spaceSet.space(showing: SpaceSet.icsID(subscription.id))
            for occurrence in external.occurrences(of: subscription.id, in: interval) {
                result.append(CalendarItem(
                    id: "\(subscription.id)-\(occurrence.uid)-\(occurrence.start.timeIntervalSinceReferenceDate)",
                    title: occurrence.title, start: occurrence.start, end: occurrence.end, isAllDay: occurrence.isAllDay,
                    colorHex: space?.colorHex ?? "#5AA9FF", spaceName: space?.name ?? "", calendarTitle: subscription.name,
                    isRoutine: false, isEditable: false, source: .subscription(subscription.id)
                ))
            }
        }

        for event in legacy {
            // Lo de un espacio de Planaby se edita aquí; lo de la 1.2 de un espacio del iPhone, solo
            // se lee hasta pasarlo.
            guard let space = self.space(of: event) else { continue }
            if case .space(let id) = filter, id != space.id { continue }
            let inPlanaby = space.keepsInPlanaby && event.uid != nil
            for occurrence in AppEvents.occurrences(of: event, in: interval) {
                result.append(CalendarItem(
                    id: "legacy-\(event.persistentModelID.hashValue)-\(occurrence.start.timeIntervalSinceReferenceDate)",
                    title: event.title, start: occurrence.start, end: occurrence.end, isAllDay: event.isAllDay,
                    colorHex: space.colorHex, spaceName: space.name,
                    calendarTitle: inPlanaby ? "Planaby" : "Planaby 1.2 · sin migrar",
                    isRoutine: event.rule != nil, isEditable: inPlanaby,
                    source: inPlanaby ? .planaby(uid: event.uid ?? UUID(), occurrence: occurrence.start) : .legacy,
                    notes: event.notes
                ))
            }
        }
        return CalendarMerge.unique(result)
    }
}
