import Foundation
import SwiftData

/// Pasa los eventos guardados en Planaby 1.2 al calendario de cada espacio. Se lanza a mano desde
/// Ajustes y se puede repetir: lo que ya pasó se borra de la 1.2, así no se escribe dos veces.
@MainActor
enum LegacyMigration {
    /// Copia fija que la limpieza de copias nunca borra (solo quita las «Planaby 2…»).
    static let backupName = "Antes de 2.0.json"

    enum Problem: LocalizedError {
        case noAccess, noHome(PlanMode), backup(Error)

        var errorDescription: String? {
            switch self {
            case .noAccess: "Conecta tus calendarios primero."
            case .noHome(let mode): "Ningún espacio del plan \(mode.title) tiene calendario donde guardar. Elígelo en Espacios."
            case .backup(let error): "No se ha podido guardar la copia «Antes de 2.0» (\(error.localizedDescription)). No se ha cambiado nada."
            }
        }
    }

    struct Preview {
        var items: [LegacyMigrationPlan.Item]
        var summary: LegacyMigrationPlan.Summary
        /// Plan → título del calendario donde irá.
        var destinations: [PlanMode: String]
        var missingHome: [PlanMode]
        /// Lo de los espacios «Solo en Planaby»: ya está en su sitio y se queda.
        var kept: Int
    }

    static func preview(context: ModelContext) -> Preview {
        let spaces = CalendarSpaces.shared
        let all = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        let items = LegacyMigrationPlan.items(legacy(context: context).map { $0.input }, keeping: keptModes)
        var destinations: [PlanMode: String] = [:]
        var missing: [PlanMode] = []
        for mode in Set(items.map(\.mode)).sorted(by: { $0.rawValue < $1.rawValue }) {
            if let id = spaces.blockCalendarID(spaceID: nil, mode: mode) {
                destinations[mode] = spaces.calendarTitle(id) ?? "tu calendario"
            } else {
                missing.append(mode)
            }
        }
        return Preview(
            items: items, summary: LegacyMigrationPlan.summary(items), destinations: destinations, missingHome: missing,
            kept: all.filter { !spaces.awaitsMigration($0) }.count
        )
    }

    /// Devuelve cuántos eventos se han escrito.
    @discardableResult
    static func run(context: ModelContext, removesMirror: Bool) throws -> Int {
        guard ExternalCalendars.shared.isAuthorized else { throw Problem.noAccess }
        let rows = legacy(context: context)
        let items = LegacyMigrationPlan.items(rows.map { $0.input }, keeping: keptModes)
        guard !items.isEmpty else { return 0 }

        let spaces = CalendarSpaces.shared
        var homes: [PlanMode: String] = [:]
        for mode in Set(items.map(\.mode)) {
            guard let id = spaces.blockCalendarID(spaceID: nil, mode: mode) else { throw Problem.noHome(mode) }
            homes[mode] = id
        }

        // Antes de tocar nada, la copia fija (la primera se conserva si se repite).
        let backupURL = BackupService.folder.appending(path: backupName)
        if !FileManager.default.fileExists(atPath: backupURL.path(percentEncoded: false)) {
            do { try BackupService.writeBackup(context: context, name: backupName) } catch { throw Problem.backup(error) }
        }

        let drafts = items.map { item in
            EventStoreWriter.Draft(
                title: item.title, notes: item.notes, start: item.start, end: item.end, isAllDay: item.isAllDay,
                calendarID: homes[item.mode], rule: item.rule, alarmMinutes: item.alarmMinutes
            )
        }
        // Todo o nada: si falla, el calendario y la 1.2 quedan como estaban.
        let ids = try EventStoreWriter.createAll(drafts)

        let tasks = Dictionary(
            ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? []).map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (item, id) in zip(items, ids) where !id.isEmpty {
            guard let taskUID = item.blockOf else { continue }
            context.insert(ScheduledBlock(taskUID: taskUID, eventID: id, start: item.start, end: item.end))
            if let task = tasks[taskUID], !task.isDone {
                task.schedulesBlocks = true
                task.updatedAt = .now
            }
        }
        for row in rows { context.delete(row.event) }
        // Ya están en el calendario: si esto falla hay que decirlo (al repetir saldrían dos veces).
        try context.save()

        // El calendario «Planaby» era una copia de la 1.2: con todo ya en tus calendarios, sobra.
        if removesMirror, CalendarMirror.shared.isEnabled { CalendarMirror.shared.disable() }
        ReminderScheduler.shared.reschedule()
        FocusBlockScheduler.run(context: context)
        return ids.count
    }

    /// Los planes cuyo espacio guarda solo en Planaby.
    private static var keptModes: Set<PlanMode> {
        let spaces = CalendarSpaces.shared
        return Set(PlanMode.allCases.filter { mode in
            spaces.blockCalendarID(spaceID: nil, mode: mode).map { SpaceSet.planabySpaceID($0) != nil } ?? false
        })
    }

    /// Lo que falta pasar: lo de la 1.2 de los espacios que guardan en el iPhone.
    private static func legacy(context: ModelContext) -> [(event: CalendarEvent, input: LegacyMigrationPlan.Legacy)] {
        let spaces = CalendarSpaces.shared
        return ((try? context.fetch(FetchDescriptor<CalendarEvent>(sortBy: [SortDescriptor(\.start)]))) ?? [])
            .filter(spaces.awaitsMigration)
            .map { event in
            (event, LegacyMigrationPlan.Legacy(
                title: event.title, notes: event.notes, start: event.start, end: event.end, isAllDay: event.isAllDay,
                mode: event.mode, kind: event.kind, recurrence: event.recurrence, reminderMinutes: event.reminderMinutes,
                taskUID: event.task?.stableID
            ))
        }
    }
}
