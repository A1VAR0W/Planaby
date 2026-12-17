import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes › Copias, importar y exportar: el resumen y el JSON para otra IA, la copia diaria en una
/// carpeta de iCloud Drive, importar (plan de estudios, .ics, copia de la 1.2) y las copias de
/// seguridad.
struct BackupsView: View {
    /// Lo que pide el selector de Archivos (uno solo para toda la pantalla).
    private enum Pick {
        case restore, merge, ics, folder

        var types: [UTType] {
            switch self {
            case .restore, .merge: [.json]
            case .ics: [.calendarEvent, .plainText]
            case .folder: [.folder]
            }
        }
    }

    private struct ICSText: Identifiable {
        let id = UUID()
        let text: String
    }

    @Environment(\.modelContext) private var context
    @State private var backups: [URL] = []
    @State private var exporting: BackupDocument?
    @State private var exportType: UTType = .json
    @State private var exportName = ""
    @State private var picking = false
    @State private var pick = Pick.restore
    @State private var restoring: URL?
    @State private var merging: URL?
    @State private var ics: ICSText?
    @State private var message: String?
    @State private var folderName = ExportFolder.name

    var body: some View {
        Form {
            if let note = PlanabyStore.recoveryNote {
                Section {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.orange)
                }
            }

            Section {
                Button { export(markdown: true) } label: {
                    row("Resumen en Markdown", "Para leerlo o pasárselo a otra IA", symbol: "text.document")
                }
                Button { export(markdown: false) } label: {
                    row("Todo en JSON", "Tareas, notas, espacios y horario · fechas ISO", symbol: "curlybraces")
                }
                if let folderName {
                    LabeledContent {
                        Menu("Cambiar") {
                            Button("Elegir otra carpeta", systemImage: "folder") { choose(.folder) }
                            Button("Dejar de copiar", systemImage: "xmark", role: .destructive) {
                                ExportFolder.turnOff()
                                self.folderName = nil
                            }
                        }
                    } label: {
                        row("Copia en iCloud Drive", "Carpeta «\(folderName)»" + (ExportFolder.lastWrite.map { " · \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""), symbol: "icloud")
                    }
                } else {
                    Button { choose(.folder) } label: {
                        row("Copia en iCloud Drive", "Elige una carpeta y se actualiza cada día", symbol: "icloud")
                    }
                }
            } header: {
                Text("Exportar")
            } footer: {
                Text("La copia en iCloud Drive son dos archivos legibles (Planaby.md y Planaby.json) que se actualizan cada día que abres Planaby; sirven para verlos en otro dispositivo.")
            }

            Section("Importar") {
                NavigationLink {
                    StudyPlanImportView()
                } label: {
                    row("Plan de estudios", "Con otra IA: copia las instrucciones y pega lo que te dé", symbol: "graduationcap")
                }
                Button { choose(.ics) } label: {
                    row("Calendario (.ics)", "Eventos a un espacio que elijas", symbol: "calendar.badge.plus")
                }
                Button { choose(.merge) } label: {
                    row("Copia de Planaby 1.2", "Tareas, notas y eventos antiguos, sin repetir", symbol: "square.and.arrow.down.on.square")
                }
            }

            Section {
                Button("Hacer una copia ahora", systemImage: "externaldrive.badge.plus") {
                    do {
                        try BackupService.writeBackup(context: context)
                        message = "Copia guardada."
                    } catch {
                        message = "No se pudo guardar la copia: \(error.localizedDescription)"
                    }
                    reload()
                }
                Button("Exportar la copia a Archivos", systemImage: "square.and.arrow.up") {
                    if let data = try? JSONEncoder().encode(BackupService.makeBackup(context: context)) {
                        exportType = .json
                        exportName = "Planaby \(Date.now.formatted(.iso8601.year().month().day()))"
                        exporting = BackupDocument(data: data)
                    }
                }
                Button("Restaurar desde un archivo", systemImage: "arrow.counterclockwise") { choose(.restore) }
            } header: {
                Text("Copias de seguridad")
            } footer: {
                Text("Planaby guarda cada día que la usas una copia completa (tareas, notas, calendario, adjuntos, sesiones y ajustes) en Archivos › En mi iPhone › Planaby. Antes de importar o restaurar se guarda una copia de cómo estaba todo.")
            }

            Section("En este iPhone") {
                if backups.isEmpty {
                    Text("Todavía no hay copias.")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(backups, id: \.self) { url in
                    Button {
                        restoring = url
                    } label: {
                        LabeledContent {
                            Text(size(of: url))
                                .monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.deletingPathExtension().lastPathComponent)
                                Text(BackupService.modified(url).formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityHint("Restaurar esta copia")
                }
            }
        }
        .navigationTitle("Copias, importar y exportar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Vale", role: .cancel) {}
        }
        .confirmationDialog(
            "¿Restaurar esta copia?",
            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
            titleVisibility: .visible,
            presenting: restoring
        ) { url in
            Button("Restaurar y sustituir lo actual", role: .destructive) { restore(url) }
        } message: { _ in
            Text("Se sustituyen tus tareas, notas, calendario, sesiones y ajustes por los de la copia. Antes se guarda una copia de lo que tienes ahora.")
        }
        .confirmationDialog(
            "¿Añadir lo de esta copia?",
            isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } }),
            titleVisibility: .visible,
            presenting: merging
        ) { url in
            Button("Añadir lo que falta") { merge(url) }
        } message: { _ in
            Text("Se añaden las tareas, notas y eventos que no tengas ya. No se borra ni se cambia nada.")
        }
        .fileExporter(
            isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
            document: exporting,
            contentType: exportType,
            defaultFilename: exportName
        ) { result in
            if case .failure(let error) = result { message = "No se pudo exportar: \(error.localizedDescription)" }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: pick.types) { result in
            if case .success(let url) = result { picked(url, for: pick) }
        }
        .sheet(item: $ics) { file in
            NavigationStack { ICSImportView(text: file.text) }
        }
    }

    private func row(_ title: String, _ detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.white)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.orange)
        }
    }

    private func choose(_ kind: Pick) {
        pick = kind
        picking = true
    }

    private func export(markdown: Bool) {
        let export = ExportFolder.make(context: context)
        let data: Data
        if markdown {
            data = Data(export.markdown().utf8)
        } else {
            guard let json = try? export.json() else { return }
            data = json
        }
        exportType = markdown ? BackupDocument.markdown : .json
        exportName = "Planaby \(Date.now.formatted(.iso8601.year().month().day()))"
        exporting = BackupDocument(data: data)
    }

    private func picked(_ url: URL, for pick: Pick) {
        switch pick {
        case .restore: restoring = url
        case .merge: merging = url
        case .folder:
            do {
                try ExportFolder.choose(url, context: context)
                folderName = ExportFolder.name
                message = "Listo: Planaby.md y Planaby.json están en «\(folderName ?? url.lastPathComponent)» y se actualizan cada día."
            } catch {
                message = "No se pudo usar esa carpeta: \(error.localizedDescription)"
            }
        case .ics:
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                ics = ICSText(text: text)
            } else {
                message = "No se pudo leer el archivo."
            }
        }
    }

    private func reload() {
        backups = BackupService.savedBackups()
    }

    private func restore(_ url: URL) {
        do {
            try BackupService.restore(from: url, context: context)
            message = "Copia restaurada. Cierra Planaby del todo y vuelve a abrirla para aplicar también los ajustes."
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    private func merge(_ url: URL) {
        do {
            let added = try BackupService.merge(from: url, context: context)
            if added.tasks + added.notes + added.events == 0 {
                message = "No había nada nuevo: ya tenías todo lo de esa copia."
            } else {
                message = "Añadido: \(added.tasks) tareas, \(added.notes) notas y \(added.events) eventos antiguos."
                    + (added.events > 0 ? " Pásalos a tu calendario desde Ajustes › Pasar a la 2.0." : "")
            }
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    private func size(of url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
