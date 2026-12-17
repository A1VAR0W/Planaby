import Foundation
import SwiftData

/// La carpeta que se elige una vez (en iCloud Drive o donde se quiera) y donde Planaby deja cada
/// día «Planaby.md» y «Planaby.json» para leerlos desde otro dispositivo.
@MainActor
enum ExportFolder {
    private static let bookmarkKey = "exportFolderBookmark"
    private static let lastKey = "exportFolderLastWrite"

    static var isOn: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }
    static var lastWrite: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    /// El nombre de la carpeta elegida.
    static var name: String? { resolve().map { $0.lastPathComponent } }

    /// Guarda el acceso a la carpeta (elegida con el selector de Archivos) y escribe ya.
    static func choose(_ folder: URL, context: ModelContext) throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let bookmark = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        try write(context: context)
    }

    static func turnOff() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: lastKey)
    }

    /// Escribe los dos archivos si hay carpeta elegida.
    static func write(context: ModelContext) throws {
        guard let folder = resolve() else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let export = make(context: context)
        try export.json().write(to: folder.appending(path: "Planaby.json"), options: .atomic)
        try Data(export.markdown().utf8).write(to: folder.appending(path: "Planaby.md"), options: .atomic)
        UserDefaults.standard.set(Date.now, forKey: lastKey)
    }

    static func make(context: ModelContext) -> PlanabyExport {
        let tasks = (try? context.fetch(FetchDescriptor<PlanTask>())) ?? []
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let spaces = CalendarSpaces.shared.spaceSet.spaces.map { PlanabyExport.Space(id: $0.id, name: $0.name, mode: $0.mode.rawValue) }
        let schedules = Dictionary(uniqueKeysWithValues: PlanMode.allCases.map { ($0.rawValue, ModeController.shared.availability(for: $0)) })
        return PlanabyExport(tasks: tasks, notes: notes, spaces: spaces, schedules: schedules)
    }

    private static func resolve() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        // Si iOS la movió, se renueva el acceso para la próxima vez.
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
        }
        return url
    }
}
