import PhotosUI
import QuickLook
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Una nota: título, texto, su espacio, la tarea a la que va unida y sus adjuntos. Se guarda sola
/// al escribir; si se cierra vacía, desaparece.
struct NoteEditor: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Query(sort: \PlanTask.deadline) private var tasks: [PlanTask]
    @State private var photo: PhotosPickerItem?
    @State private var choosingPhoto = false
    @State private var importing = false
    @State private var linking = false
    @State private var preview: URL?
    @State private var reading = false

    private var spaces: [CalendarSpace] { CalendarSpaces.shared.spaceSet.spaces }
    private var task: PlanTask? { note.taskUID.flatMap { uid in tasks.first { $0.uid == uid } } }
    private var files: [TaskAttachment] { note.attachments.sorted { $0.created < $1.created } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                TextField("Título", text: $note.title, axis: .vertical)
                    .font(.title.bold())
                chips
                TextField("Escribe aquí", text: $note.body, axis: .vertical)
                    .lineSpacing(4)
                if !files.isEmpty || reading { attachments }
                Text("Se guarda sola al escribir. «Vincular» la une a una tarea; desde ella se abre con un toque.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(Space.m)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.black)
        .safeAreaInset(edge: .bottom) { actions }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(note.isPinned ? "Quitar de arriba" : "Fijar arriba", systemImage: note.isPinned ? "pin.fill" : "pin") {
                    note.isPinned.toggle()
                    note.updatedAt = .now
                }
                ShareLink(item: NoteExport.markdown(note, taskTitle: task?.title)) {
                    Label("Compartir", systemImage: "square.and.arrow.up")
                }
            }
        }
        .onChange(of: note.title) { note.updatedAt = .now }
        .onChange(of: note.body) { note.updatedAt = .now }
        .onDisappear {
            // Una nota que se abrió y no se escribió nada no se queda vacía en la lista.
            if note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, note.attachments.isEmpty {
                context.delete(note)
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await add(photo: item) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { Task { await add(file: url) } }
        }
        .sheet(isPresented: $linking) {
            NavigationStack { TaskLinkPicker(note: note, tasks: tasks.filter { !$0.isDone && $0.deletedAt == nil }) }
        }
        .quickLookPreview($preview)
    }

    private var chips: some View {
        HStack(spacing: Space.s) {
            Menu {
                Picker("Espacio", selection: $note.spaceID) {
                    Text("Sin espacio").tag(UUID?.none)
                    ForEach(spaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            } label: {
                let space = spaces.first { $0.id == note.spaceID }
                chip(space?.name ?? "Sin espacio", color: space.map { Color(hex: $0.colorHex) })
            }
            if let task {
                Button { linking = true } label: { chip("✓ \(task.title)", color: nil, tint: Theme.orange) }
                    .accessibilityLabel("Unida a la tarea \(task.title). Cambiar")
            } else if note.eventID != nil {
                chip("De un evento", color: nil)
            }
        }
        .buttonStyle(.plain)
    }

    private func chip(_ text: String, color: Color?, tint: Color = .white) -> some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .frame(minHeight: 32)
        .background(Theme.surface, in: .capsule)
    }

    private var attachments: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Adjuntos").font(Theme.eyebrow).foregroundStyle(Theme.secondaryText)
            ForEach(files) { file in
                Button { preview = AttachmentStore.url(for: file.fileName) } label: { row(file) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Quitar", systemImage: "trash", role: .destructive) {
                            AttachmentStore.delete(file.fileName)
                            context.delete(file)
                            note.updatedAt = .now
                        }
                    }
            }
            if reading {
                Label("Leyendo el texto…", systemImage: "text.viewfinder").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func row(_ file: TaskAttachment) -> some View {
        HStack(spacing: Space.m) {
            Group {
                if file.kind == .image, let image = UIImage(contentsOfFile: AttachmentStore.url(for: file.fileName).path)?.preparingThumbnail(of: CGSize(width: 104, height: 104)) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: file.kind.symbol).font(.title3).foregroundStyle(Theme.orange)
                }
            }
            .frame(width: 52, height: 52)
            .background(Color(red: 0.16, green: 0.14, blue: 0.12))
            .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(file.extractedText.isEmpty ? "Sin texto" : "Texto leído: «\(file.extractedText.prefix(80))»")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.s)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Abrir")
    }

    private var actions: some View {
        HStack(spacing: Space.s) {
            Button { choosingPhoto = true } label: { action("Foto", "photo") }
            Button { importing = true } label: { action("Archivo", "doc") }
            Button { linking = true } label: { action("Vincular", "link") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.xs)
        .disabled(reading)
    }

    private func action(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.ultraThinMaterial, in: .capsule)
    }

    private func add(photo item: PhotosPickerItem) async {
        reading = true
        defer { reading = false }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let imported = await AttachmentStore.importImage(data) else { return }
        attach(imported, name: "Foto del \(Date.now.formatted(date: .abbreviated, time: .shortened))")
    }

    private func add(file url: URL) async {
        reading = true
        defer { reading = false }
        guard let imported = await AttachmentStore.importFile(at: url) else { return }
        attach(imported, name: imported.name)
    }

    private func attach(_ imported: ImportedAttachment, name: String) {
        let file = TaskAttachment(name: name, kind: imported.kind, fileName: imported.fileName, extractedText: imported.text)
        context.insert(file)
        file.note = note
        note.updatedAt = .now
    }
}

/// Unir una nota a una tarea (o soltarla).
private struct TaskLinkPicker: View {
    @Bindable var note: Note
    let tasks: [PlanTask]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Button("Sin tarea") { choose(nil) }
            ForEach(tasks) { task in
                Button { choose(task) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title).foregroundStyle(.white)
                            Text("Hasta el \(task.deadline.formatted(.dateTime.day().month()))").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        if note.taskUID != nil, task.uid == note.taskUID { Image(systemName: "checkmark").foregroundStyle(Theme.orange) }
                    }
                }
            }
        }
        .navigationTitle("Vincular a una tarea")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        }
    }

    private func choose(_ task: PlanTask?) {
        note.taskUID = task?.stableID
        if let task, note.spaceID == nil { note.spaceID = task.spaceID }
        note.updatedAt = .now
        dismiss()
    }
}
