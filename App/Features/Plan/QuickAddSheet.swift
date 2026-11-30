import SwiftData
import SwiftUI

/// «Añadir»: una frase («Dentista jueves 17:00 1 h») que se entiende al escribirla, sin IA. Lo que
/// se toca debajo manda sobre lo escrito, y lo que falta se completa ahí.
struct QuickAddSheet: View {
    /// El día que se está viendo.
    let day: Date
    /// La hora del hueco que se ha tocado: vale mientras no se escriba otra.
    private let start: Int?
    /// Para pedírselo a la IA: la hoja se cierra y se abre la secretaria.
    let onAskSecretary: (String) -> Void

    private enum Next {
        case event(SimpleRequest)
        case habit(String)
        case task(String)
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ModeController.self) private var modes
    @State private var text = ""
    @State private var reading = SimpleRequest()
    @State private var choices = QuickChoices()
    /// «Más opciones», tarea o hábito: sustituyen esta pantalla sin perder lo escrito.
    @State private var next: Next?
    @State private var detent = PresentationDetent.medium
    @State private var overlapping: [OverlapNotice.Clash] = []
    @State private var saveFailed = false
    @FocusState private var isWriting: Bool

    private static let durations = [15, 30, 45, 60, 90, 120, 180]

    init(day: Date, start: Date? = nil, onAskSecretary: @escaping (String) -> Void) {
        self.day = day
        self.start = start.map { EventSchedule.minuteOfDay($0) }
        self.onAskSecretary = onAskSecretary
    }

    private var result: SimpleRequest { choices.applied(to: reading, day: day, start: start, mode: modes.mode) }

    var body: some View {
        Group {
            switch next {
            case nil: quick
            case .event(let request): EventForm(event: nil, day: request.day ?? day, kind: .event, prefill: request)
            case .habit(let title): EventForm(event: nil, day: day, kind: .habit, prefill: SimpleRequest(title: title, mode: result.mode))
            case .task(let title): TaskForm(title: title)
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    private var quick: some View {
        let result = result
        let times = result.times()
        return Form {
            Section {
                TextField("Dentista jueves 17:00 1 h", text: $text)
                    .font(.title3)
                    .focused($isWriting)
                    .submitLabel(.done)
                    .frame(minHeight: 44)
                preview(result, times: times)
            } footer: {
                if RequestCheck.saysRepeat(text) {
                    Text("Si se repite, elígelo en «Más opciones» o pídeselo a la secretaria.")
                }
            }

            Section {
                DatePicker("Día", selection: dayBinding, displayedComponents: .date)
                if result.startMinute == nil {
                    LabeledContent("Hora") {
                        Button("Elegir") { choices.startMinute = Self.nextHour() }
                            .foregroundStyle(Theme.orange)
                            .frame(minHeight: 44)
                    }
                } else {
                    DatePicker("Hora", selection: timeBinding, displayedComponents: .hourAndMinute)
                }
                Picker("Duración", selection: minutesBinding) {
                    ForEach(durationOptions, id: \.self) { minutes in
                        Text(ProposalFormat.minutes(minutes) + (result.usesUsual && minutes == result.minutes ? " (lo habitual)" : ""))
                            .tag(minutes)
                    }
                }
                ModeField(mode: modeBinding)
            }

            Section {
                Button("Más opciones", systemImage: "slider.horizontal.3") { open(.event(result)) }
                Button("Mejor una tarea", systemImage: "square.stack.3d.up") { open(.task(result.title)) }
                Button("Mejor un hábito", systemImage: "repeat") { open(.habit(result.title)) }
                if let words = FocusProfile.clean(text) {
                    Button("Pedírselo a la secretaria", systemImage: "sparkles") {
                        onAskSecretary(words)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("Añadir")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar", systemImage: "xmark") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Guardar", systemImage: "checkmark", action: attemptSave)
                    .disabled(!canSave)
            }
        }
        .overlapAlert($overlapping, cancel: "Cambiar la hora", onConfirm: save)
        .alert("No se ha podido guardar", isPresented: $saveFailed) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text("No se ha cambiado nada. Prueba otra vez.")
        }
        .onChange(of: text) {
            reading = SimpleRequest.read(text, profile: PersonalProfile.shared.profile, now: .now)
        }
        .onAppear { isWriting = true }
    }

    /// Lo que se va a guardar, tal cual.
    private func preview(_ result: SimpleRequest, times: EventTimes?) -> some View {
        HStack(spacing: Space.m) {
            Capsule()
                .fill((result.mode ?? .personal).tint)
                .frame(width: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title.isEmpty ? "¿Qué quieres añadir?" : result.title)
                    .font(.headline)
                    .foregroundStyle(result.title.isEmpty ? Theme.secondaryText : Color.white)
                if let times {
                    Text("\(times.start.formatted(.dateTime.weekday(.wide).day().month())) · \(EventSchedule.summary(times))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    Text(result.startMinute == nil ? "Falta la hora" : "El final tiene que ir después del inicio")
                        .font(.subheadline)
                        .foregroundStyle(Theme.orange)
                }
            }
            .contentTransition(.opacity)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xs)
        .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: result)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Lo que se toca

    private var dayBinding: Binding<Date> {
        Binding(get: { result.day ?? day }, set: { choices.day = Calendar.current.startOfDay(for: $0) })
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { EventSchedule.at(result.startMinute ?? 9 * 60, on: result.day ?? day) },
            set: { choices.startMinute = EventSchedule.minuteOfDay($0) }
        )
    }

    private var currentMinutes: Int { result.times()?.minutes ?? result.minutes ?? 60 }

    private var durationOptions: [Int] { Set(Self.durations + [currentMinutes]).sorted() }

    private var minutesBinding: Binding<Int> {
        Binding(get: { currentMinutes }, set: { choices.minutes = $0 })
    }

    private var modeBinding: Binding<PlanMode> {
        Binding(get: { result.mode ?? modes.mode }, set: { choices.mode = $0 })
    }

    private static func nextHour() -> Int {
        min(23, EventSchedule.minuteOfDay(.now) / 60 + 1) * 60
    }

    private func open(_ destination: Next) {
        isWriting = false
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) {
            next = destination
            detent = .large
        }
    }

    // MARK: - Guardar

    private var canSave: Bool {
        guard !result.title.isEmpty, let times = result.times() else { return false }
        return EventSchedule.issue(times) == nil
    }

    private func attemptSave() {
        guard canSave, let times = result.times() else { return }
        let found = PlanBuilder.clashes(of: result.title, at: times, context: context)
        if found.isEmpty { save() } else { overlapping = found }
    }

    private func save() {
        guard canSave, let times = result.times() else { return }
        context.insert(CalendarEvent(
            title: result.title, start: times.start, end: times.end, mode: result.mode ?? modes.mode,
            kind: .event, reminderMinutes: PersonalProfile.shared.profile.reminderMinutes ?? 15
        ))
        guard EventActions.save(context) else {
            saveFailed = true
            return
        }
        Task { await NotificationAccess.requestIfNeeded() }
        dismiss()
    }
}
