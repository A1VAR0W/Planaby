import PDFKit
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Vacaciones, festivos y descansos de un modo, con el saldo de vacaciones. Esos días no hay
/// bloques ni rutinas del modo; lo de Outlook sigue saliendo.
struct DaysOffView: View {
    let mode: PlanMode
    @Environment(ModeController.self) private var modes
    @Environment(\.modelContext) private var context
    @State private var availability: Availability
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var editing: DaysOffEntry?
    @State private var review: [DaysOffEntry]?
    @State private var reviewSource = ""
    @State private var importingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var askingAI = false
    @State private var reading = false
    @State private var problem: String?

    /// Abierto desde el calendario: empieza añadiendo ese día.
    var startingOn: Date?
    @State private var opened = false

    init(mode: PlanMode, startingOn: Date? = nil) {
        self.mode = mode
        self.startingOn = startingOn
        _availability = State(initialValue: ModeController.shared.availability(for: mode))
    }

    private var balance: Availability.VacationBalance { availability.vacationBalance(year: year, today: .now) }
    private var all: [DaysOffEntry] { availability.daysOff() }
    private var today: String { Availability.dayKey(.now) }

    var body: some View {
        Form {
            Section { balanceCard }

            Section {
                Menu {
                    Button("Foto de tu galería", systemImage: "photo") { showsPhotos = true }
                    Button("Archivo (JPG, PDF o ICS)", systemImage: "doc") { importingFile = true }
                } label: {
                    Label(reading ? "Leyendo…" : "Importar foto o archivo", systemImage: "square.and.arrow.down")
                }
                .disabled(reading)
                Button("Con otra IA", systemImage: "doc.on.clipboard") { askingAI = true }
            } footer: {
                Text("Planaby lee el texto de la foto o del PDF en el iPhone, sin enviarlo a nadie. Si tu calendario marca los días solo con colores, usa «Con otra IA».")
            }

            let upcoming = all.filter { $0.end >= today }
            Section("Próximos") {
                if upcoming.isEmpty {
                    Text("Aún no hay días libres.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(upcoming) { row($0) }
                    .onDelete { offsets in remove(offsets.map { upcoming[$0] }) }
            }
            let past = all.filter { $0.end < today && $0.start.hasPrefix(String(year)) }
            if !past.isEmpty {
                Section("Ya pasados") {
                    ForEach(past) { row($0) }
                        .onDelete { offsets in remove(offsets.map { past[$0] }) }
                }
            }
        }
        .task {
            guard let startingOn, !opened else { return }
            opened = true
            // Tras abrirse esta hoja; dos a la vez, iOS no enseña la segunda.
            try? await Task.sleep(for: .milliseconds(450))
            let key = Availability.dayKey(startingOn)
            editing = DaysOffEntry(start: key, end: key, kind: .vacation, name: "Vacaciones")
        }
        .navigationTitle("Días libres")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Añadir", systemImage: "plus") {
                    editing = DaysOffEntry(start: today, end: today, kind: .vacation, name: "Vacaciones")
                }
            }
        }
        .sheet(item: $editing) { entry in
            DayOffEditor(entry: entry, isNew: !all.contains { $0.start == entry.start && $0.end == entry.end && $0.kind == entry.kind }) { old, new in
                if let old { availability.removeDaysOff(old) }
                if let new { availability.addDaysOff([new], replacingHours: true) }
                save()
            }
        }
        .sheet(isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } })) {
            DaysOffReview(entries: review ?? [], source: reviewSource) { chosen in
                availability.addDaysOff(chosen)
                save()
                review = nil
            }
        }
        .sheet(isPresented: $askingAI) {
            OtherAIImport(schedule: availability.summary(), year: year) { result in
                askingAI = false
                if let allowance = result.allowance { setAllowance(allowance.days, year: allowance.year) }
                show(result.entries, from: "Lo que te ha dado la IA")
            }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await read(photo: item) }
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.image, .pdf, UTType(filenameExtension: "ics") ?? .data]) { result in
            if case .success(let url) = result { Task { await read(file: url) } }
        }
        .alert("No se ha podido leer", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    @State private var showsPhotos = false

    // MARK: - Partes

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("Vacaciones \(String(year))").font(.headline)
                Spacer()
                Stepper(value: Binding(
                    get: { balance.allowance ?? 0 },
                    set: { setAllowance($0, year: year) }
                ), in: 0...60) {
                    Text(balance.allowance.map { "Tienes \($0) días" } ?? "¿Cuántos tienes?")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .fixedSize()
            }
            if let left = balance.left {
                Text(left >= 0 ? "Te quedan \(left)" : "Te pasas \(-left)")
                    .font(.largeTitle.weight(.bold)).monospacedDigit()
                    .foregroundStyle(left >= 0 ? Color.primary : Theme.orange)
                + Text(left >= 0 ? " por asignar" : " días").font(.body).foregroundStyle(Theme.secondaryText)
            } else {
                Text("\(balance.taken + balance.planned) días puestos").font(.title2.weight(.bold))
            }
            if let allowance = balance.allowance, allowance > 0 {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(hex: "#5AA9FF"))
                            .frame(width: width * min(1, Double(balance.taken) / Double(allowance)))
                        Rectangle().fill(Color(hex: "#5AA9FF").opacity(0.45))
                            .frame(width: width * min(1, Double(balance.planned) / Double(allowance)))
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 8)
                .background(Theme.surface)
                .clipShape(.capsule)
                .accessibilityHidden(true)
            }
            Text("\(balance.taken) disfrutados · \(balance.planned) puestos\(balance.left.map { " · \(max(0, $0)) libres" } ?? "") · los festivos no cuentan")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, Space.xs)
        .accessibilityElement(children: .combine)
    }

    private func row(_ entry: DaysOffEntry) -> some View {
        Button { editing = entry } label: {
            HStack(spacing: Space.m) {
                Circle().fill(Self.color(entry.kind)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                    Text("\(entry.kind.title) · \(Self.rangeText(entry))").font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                let days = entry.kind == .vacation ? availability.workingDays(in: entry) : Availability.keys(from: entry.start, to: entry.end).count
                Text(days == 1 ? "1 día" : "\(days) días").font(.footnote).foregroundStyle(Theme.secondaryText).monospacedDigit()
            }
        }
        .foregroundStyle(.primary)
    }

    static func color(_ kind: Availability.DayOffKind) -> Color {
        switch kind {
        case .holiday: Theme.orange
        case .vacation: Color(hex: "#5AA9FF")
        case .rest: Color(hex: "#B48CFF")
        }
    }

    static func rangeText(_ entry: DaysOffEntry) -> String {
        guard let start = DaysOffImport.date(entry.start), let end = DaysOffImport.date(entry.end) else { return entry.start }
        if entry.start == entry.end { return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }

    // MARK: - Acciones

    private func setAllowance(_ days: Int, year: Int) {
        var all = availability.vacationAllowance ?? [:]
        all[String(year)] = days > 0 ? days : nil
        availability.vacationAllowance = all.isEmpty ? nil : all
        save()
    }

    private func remove(_ entries: [DaysOffEntry]) {
        entries.forEach { availability.removeDaysOff($0) }
        save()
    }

    /// Guarda y recoloca: esos días se quitan los bloques y las rutinas del modo.
    private func save() {
        modes.apply(availability, for: mode, context: context)
    }

    private func show(_ entries: [DaysOffEntry], from source: String) {
        guard !entries.isEmpty else {
            problem = "No se ha encontrado ninguna fecha. Prueba con «Con otra IA»."
            return
        }
        reviewSource = source
        review = entries
    }

    private func read(photo item: PhotosPickerItem) async {
        reading = true
        defer { reading = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            problem = "No se ha podido abrir la foto."
            return
        }
        let text = await AttachmentStore.recognizeText(in: data)
        show(DaysOffImport.parseText(text, defaultYear: year), from: "Tu foto")
    }

    private func read(file url: URL) async {
        reading = true
        defer { reading = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            problem = "No se ha podido abrir el archivo."
            return
        }
        let name = url.lastPathComponent
        switch url.pathExtension.lowercased() {
        case "ics":
            show(DaysOffImport.fromICS(String(decoding: data, as: UTF8.self)), from: name)
        case "pdf":
            show(DaysOffImport.parseText(PDFDocument(data: data)?.string ?? "", defaultYear: year), from: name)
        default:
            show(DaysOffImport.parseText(await AttachmentStore.recognizeText(in: data), defaultYear: year), from: name)
        }
    }
}

/// Añadir o cambiar unos días libres.
private struct DayOffEditor: View {
    let entry: DaysOffEntry
    let isNew: Bool
    /// (lo que había, lo nuevo). nil en lo nuevo: borrar.
    let onSave: (DaysOffEntry?, DaysOffEntry?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Availability.DayOffKind
    @State private var name: String
    @State private var start: Date
    @State private var end: Date

    init(entry: DaysOffEntry, isNew: Bool, onSave: @escaping (DaysOffEntry?, DaysOffEntry?) -> Void) {
        self.entry = entry
        self.isNew = isNew
        self.onSave = onSave
        _kind = State(initialValue: entry.kind)
        _name = State(initialValue: entry.name)
        _start = State(initialValue: DaysOffImport.date(entry.start) ?? .now)
        _end = State(initialValue: DaysOffImport.date(entry.end) ?? .now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Tipo", selection: $kind) {
                    ForEach(Availability.DayOffKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("Nombre", text: $name)
                DatePicker("Desde", selection: $start, displayedComponents: .date)
                DatePicker("Hasta", selection: $end, in: start..., displayedComponents: .date)
                if !isNew {
                    Button("Borrar", role: .destructive) { onSave(entry, nil); dismiss() }
                }
            }
            .navigationTitle(isNew ? "Días libres" : name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        let title = name.trimmingCharacters(in: .whitespaces)
                        let new = DaysOffEntry(start: Availability.dayKey(start), end: Availability.dayKey(max(start, end)),
                                               kind: kind, name: title.isEmpty ? kind.title : title)
                        onSave(isNew ? nil : entry, new)
                        dismiss()
                    }
                }
            }
            .onChange(of: kind) { old, new in
                if name.isEmpty || name == old.title { name = new.title }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Lo encontrado, para revisarlo antes de añadir. Lo dudoso sale sin marcar.
private struct DaysOffReview: View {
    let source: String
    let onAdd: ([DaysOffEntry]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [DaysOffEntry]
    @State private var chosen: Set<UUID>

    init(entries: [DaysOffEntry], source: String, onAdd: @escaping ([DaysOffEntry]) -> Void) {
        self.source = source
        self.onAdd = onAdd
        _entries = State(initialValue: entries)
        _chosen = State(initialValue: Set(entries.filter { !$0.doubtful }.map(\.id)))
    }

    private var count: Int {
        entries.filter { chosen.contains($0.id) }.reduce(0) { $0 + Availability.keys(from: $1.start, to: $1.end).count }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($entries) { $entry in
                        HStack(spacing: Space.m) {
                            Button {
                                if chosen.contains(entry.id) { chosen.remove(entry.id) } else { chosen.insert(entry.id) }
                            } label: {
                                Image(systemName: chosen.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(chosen.contains(entry.id) ? Theme.orange : Theme.secondaryText)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(chosen.contains(entry.id) ? "Incluido" : "No incluido")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name + (entry.doubtful ? " · dudoso" : ""))
                                Text(DaysOffView.rangeText(entry)).font(.footnote).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Menu {
                                Picker("Tipo", selection: $entry.kind) {
                                    ForEach(Availability.DayOffKind.allCases, id: \.self) { Text($0.title).tag($0) }
                                }
                            } label: {
                                Text(entry.kind.title).font(.footnote.weight(.semibold)).foregroundStyle(DaysOffView.color(entry.kind))
                            }
                        }
                    }
                } header: {
                    Text(source)
                } footer: {
                    Text("Puede equivocarse: revisa antes de añadir. Toca el tipo para cambiarlo. Un día con otras horas puestas a mano no se pisa.")
                }
            }
            .navigationTitle("Revisa lo encontrado")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(count == 1 ? "Añadir 1 día libre" : "Añadir \(count) días libres") {
                    onAdd(entries.filter { chosen.contains($0.id) })
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.orange)
                .foregroundStyle(.black)
                .controlSize(.large)
                .disabled(count == 0)
                .padding()
            }
        }
    }
}

/// Copiar unas instrucciones para otra IA y pegar lo que devuelve.
private struct OtherAIImport: View {
    let schedule: String
    let year: Int
    let onRead: (DaysOffImport.Result) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var copied = false

    private var result: DaysOffImport.Result? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : DaysOffImport.parseJSON(text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(copied ? "Copiadas" : "Copiar instrucciones", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = DaysOffImport.instructions(schedule: schedule, year: year)
                        copied = true
                    }
                } header: {
                    Text("1. Copia las instrucciones")
                } footer: {
                    Text("Dicen a la IA qué formato quiere Planaby. Llevan tu semana de trabajo.")
                }
                Section {
                    Text("Pégalas en ChatGPT, Gemini o la que uses, junto con tu calendario laboral: la foto, el PDF o el texto.")
                } header: {
                    Text("2. Dáselas a tu IA")
                }
                Section {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 140)
                    Button("Pegar", systemImage: "doc.on.clipboard") { text = UIPasteboard.general.string ?? "" }
                } header: {
                    Text("3. Pega aquí lo que te dé")
                } footer: {
                    if let result {
                        if result.problems.isEmpty {
                            Text("Se entiende bien: \(result.entries.count) entradas.").foregroundStyle(Color(hex: "#7FD1A8"))
                        } else {
                            Text(result.problems.prefix(4).joined(separator: "\n")).foregroundStyle(Theme.orange)
                        }
                    }
                }
            }
            .navigationTitle("Con otra IA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Revisar") { if let result { onRead(result) } }
                        .disabled(result?.entries.isEmpty ?? true)
                }
            }
        }
    }
}
