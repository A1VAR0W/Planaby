import SwiftData
import SwiftUI

/// Tu horario de un modo: la semana tipo, los días sueltos y cómo son los bloques. Solo se
/// colocan bloques de sus tareas dentro de estas horas.
struct ModeScheduleView: View {
    let mode: PlanMode
    @Environment(ModeController.self) private var modes
    @Environment(\.modelContext) private var context
    @State private var availability: Availability
    @State private var editing: DayTarget?
    @State private var pickingDate = false
    @State private var newDate = Calendar.current.startOfDay(for: .now)

    /// Abierto desde el calendario: empieza cambiando ese día.
    var startingOn: Date?
    @State private var opened = false

    init(mode: PlanMode, startingOn: Date? = nil) {
        self.mode = mode
        self.startingOn = startingOn
        _availability = State(initialValue: ModeController.shared.availability(for: mode))
    }

    var body: some View {
        Form {
            Section {
                Text(availability.summary())
                    .font(.headline)
                    .padding(.vertical, Space.xs)
                if let note = weekNote {
                    Text(note).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            }

            Section("Tu semana") {
                ForEach(Availability.weekOrder, id: \.self) { weekday in
                    Button { editing = .weekday(weekday) } label: {
                        dayRow(letter: Self.letter(weekday), hours: availability.weekdays.contains(weekday) ? availability.hours(onWeekday: weekday) : nil,
                               differs: availability.dayHours?[weekday] != nil)
                    }
                    .accessibilityLabel("\(Self.fullName(weekday)), \(availability.weekdays.contains(weekday) ? Availability.text(availability.hours(onWeekday: weekday)) : "libre")")
                }
            }

            Section {
                NavigationLink {
                    DaysOffView(mode: mode)
                } label: {
                    LabeledContent("Vacaciones y festivos") {
                        let balance = availability.vacationBalance(year: Calendar.current.component(.year, from: .now), today: .now)
                        Text(balance.left.map { "Te quedan \($0)" } ?? "\(availability.daysOff().filter { $0.end >= Availability.dayKey(.now) }.count) próximos")
                    }
                }
            } footer: {
                Text("Esos días no hay bloques ni rutinas de \(mode.title). Lo de Outlook sigue saliendo.")
            }

            Section {
                ForEach(upcomingDates) { item in
                    Button { editing = .date(item.date) } label: {
                        HStack {
                            Text(item.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            Spacer()
                            Text(item.override.hours.map(placeOrHours) ?? "Libre").foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { offsets in
                    let keys = offsets.map { upcomingDates[$0].key }
                    keys.forEach { availability.dates?[$0] = nil }
                    if availability.dates?.isEmpty == true { availability.dates = nil }
                }
                Button("Cambiar un día", systemImage: "plus") { pickingDate = true }
            } header: {
                Text("Días sueltos")
            } footer: {
                Text("Solo cambia esa fecha: un día libre, otras horas o en casa en vez de en la oficina. Los días libres no tienen bloques ni rutinas de \(mode.title); lo de Outlook sigue saliendo.")
            }

            Section {
                Stepper(value: $availability.maxBlockMinutes, in: 15...240, step: 15) {
                    LabeledContent("Bloque máximo", value: "\(FocusStats.format(TimeInterval(availability.maxBlockMinutes * 60)))")
                }
                Stepper(value: $availability.minBlockMinutes, in: 10...availability.maxBlockMinutes, step: 5) {
                    LabeledContent("Bloque mínimo", value: "\(FocusStats.format(TimeInterval(availability.minBlockMinutes * 60)))")
                }
                Stepper(value: $availability.breakMinutes, in: 0...60, step: 5) {
                    LabeledContent("Pausa entre bloques", value: "\(FocusStats.format(TimeInterval(availability.breakMinutes * 60)))")
                }
                Stepper(value: $availability.dailyCapMinutes, in: 30...720, step: 30) {
                    LabeledContent("Máximo al día", value: FocusStats.format(TimeInterval(availability.dailyCapMinutes * 60)))
                }
            } header: {
                Text("Bloques")
            } footer: {
                Text("Los bloques de tus tareas de \(mode.title) solo van en estas horas. Los días de oficina el trayecto queda ocupado y por la mañana Planaby te dice a qué hora salir.")
            }
        }
        .navigationTitle("Tu horario")
        // Al volver de «Días libres» se lee lo que allí se guardó, para no pisarlo.
        .onAppear { availability = modes.availability(for: mode) }
        .task {
            guard let startingOn, !opened else { return }
            opened = true
            // Tras abrirse esta hoja; dos a la vez, iOS no enseña la segunda.
            try? await Task.sleep(for: .milliseconds(450))
            editing = .date(Calendar.current.startOfDay(for: startingOn))
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in
            DayHoursEditor(target: target, availability: $availability, tint: mode.tint)
        }
        .sheet(isPresented: $pickingDate) {
            NavigationStack {
                DatePicker("Fecha", selection: $newDate, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Qué día")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { pickingDate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Seguir") {
                                pickingDate = false
                                editing = .date(newDate)
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: availability) {
            if availability.minBlockMinutes > availability.maxBlockMinutes {
                availability.minBlockMinutes = availability.maxBlockMinutes
                return
            }
            if availability.isValid {
                modes.setAvailability(availability, for: mode)
            }
        }
        .onDisappear {
            // Con el horario nuevo se recolocan los bloques y los avisos.
            FocusBlockScheduler.run(context: context)
            ReminderScheduler.shared.reschedule()
        }
    }

    // MARK: - Filas

    private func dayRow(letter: String, hours: Availability.DayHours?, differs: Bool) -> some View {
        HStack(spacing: Space.m) {
            Text(letter)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(differs ? Color.black : (hours?.place == .office ? mode.tint : .primary))
                .frame(width: 30, height: 30)
                .background(differs ? mode.tint : Theme.surface, in: .circle)
            Text(hours.map(Availability.text) ?? "Libre")
                .monospacedDigit()
                .foregroundStyle(hours == nil ? Theme.secondaryText : .primary)
            Spacer()
            if let hours { Text(Self.placeLabel(hours)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText) }
        }
        .contentShape(.rect)
    }

    private func placeOrHours(_ hours: Availability.DayHours) -> String {
        "\(Availability.text(hours)) · \(Self.placeLabel(hours))"
    }

    static func placeLabel(_ hours: Availability.DayHours) -> String {
        switch hours.place ?? .home {
        case .home: "Casa"
        case .office: hours.commute > 0 ? "Oficina · \(FocusStats.format(TimeInterval(hours.commute * 60)))" : "Oficina"
        case .other: "Fuera"
        }
    }

    /// Los días sueltos de hoy en adelante, por fecha.
    private var upcomingDates: [DatedOverride] {
        let today = Availability.dayKey(.now)
        return (availability.dates ?? [:])
            .filter { $0.key >= today && $0.value.kind == nil }
            .compactMap { key, override in Self.date(fromKey: key).map { DatedOverride(key: key, date: $0, override: override) } }
            .sorted { $0.key < $1.key }
    }

    private struct DatedOverride: Identifiable {
        let key: String
        let date: Date
        let override: Availability.DateOverride
        var id: String { key }
    }

    /// «Esta semana: el jueves 24 libre.»
    private var weekNote: String? {
        let calendar = Calendar.current
        guard let week = calendar.dateInterval(of: .weekOfYear, for: .now) else { return nil }
        let changed = upcomingDates.filter { week.contains($0.date) }
        guard !changed.isEmpty else { return nil }
        let parts = changed.map { item in
            "el \(item.date.formatted(.dateTime.weekday(.wide).day())) \(item.override.hours.map { placeOrHours($0).lowercased() } ?? "libre")"
        }
        return "Esta semana: " + parts.joined(separator: ", ") + "."
    }

    static func date(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func letter(_ weekday: Int) -> String {
        Calendar.current.veryShortStandaloneWeekdaySymbols[weekday - 1].uppercased()
    }

    static func fullName(_ weekday: Int) -> String {
        Calendar.current.standaloneWeekdaySymbols[weekday - 1].capitalized
    }
}

/// Lo que se edita en la hoja: un día de la semana tipo o una fecha suelta.
enum DayTarget: Identifiable, Hashable {
    case weekday(Int)
    case date(Date)

    var id: String {
        switch self {
        case .weekday(let day): "w\(day)"
        case .date(let date): Availability.dayKey(date)
        }
    }
}

/// Hoja para un día: trabajo o libre, sus tramos, dónde y el trayecto.
private struct DayHoursEditor: View {
    let target: DayTarget
    @Binding var availability: Availability
    let tint: Color
    @Environment(\.dismiss) private var dismiss
    @State private var hours: Availability.DayHours
    @State private var works: Bool
    @State private var sameDays: Set<Int> = []

    init(target: DayTarget, availability: Binding<Availability>, tint: Color) {
        self.target = target
        _availability = availability
        self.tint = tint
        let rules = availability.wrappedValue
        let base = Availability.DayHours(startMinute: rules.startMinute, endMinute: rules.endMinute)
        switch target {
        case .weekday(let day):
            _hours = State(initialValue: rules.hours(onWeekday: day))
            _works = State(initialValue: rules.weekdays.contains(day))
        case .date(let date):
            let current = rules.hours(on: date)
            let weekday = Calendar.current.component(.weekday, from: date)
            _hours = State(initialValue: current ?? rules.dayHours?[weekday] ?? base)
            _works = State(initialValue: current != nil)
        }
    }

    private var title: String {
        switch target {
        case .weekday(let day): ModeScheduleView.fullName(day)
        case .date(let date): date.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ese día") {
                    Picker("Ese día", selection: $works) {
                        Text("Trabajo").tag(true)
                        Text("Libre").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if works {
                    Section {
                        spanRow(index: 0)
                        ForEach(Array((hours.more ?? []).indices), id: \.self) { index in
                            spanRow(index: index + 1)
                        }
                        Button("Otro tramo", systemImage: "plus") {
                            let last = hours.spans.last?.endMinute ?? hours.endMinute
                            var more = hours.more ?? []
                            more.append(.init(startMinute: min(last + 60, 23 * 60), endMinute: min(last + 180, 24 * 60 - 1)))
                            withAnimation(Motion.standard) { hours.more = more }
                        }
                    } header: {
                        Text("Horas")
                    } footer: {
                        if !hours.isValid {
                            Text("La hora de fin tiene que ser posterior a la de inicio.").foregroundStyle(Theme.orange)
                        }
                    }

                    Section {
                        Picker("Dónde", selection: Binding(get: { hours.place ?? .home }, set: { hours.place = $0 })) {
                            Label("Casa", systemImage: "house").tag(Availability.Place.home)
                            Label("Oficina", systemImage: "building.2").tag(Availability.Place.office)
                            Label("Otro sitio", systemImage: "mappin").tag(Availability.Place.other)
                        }
                        .pickerStyle(.segmented)
                        if (hours.place ?? .home) != .home {
                            Stepper(value: Binding(get: { hours.commuteMinutes ?? 0 }, set: { hours.commuteMinutes = $0 }), in: 0...180, step: 5) {
                                LabeledContent("Trayecto", value: (hours.commuteMinutes ?? 0) == 0 ? "Sin trayecto" : "\(FocusStats.format(TimeInterval((hours.commuteMinutes ?? 0) * 60)))")
                            }
                        }
                    } header: {
                        Text("Dónde")
                    } footer: {
                        if hours.commute > 0, let first = hours.spans.map(\.startMinute).min(), let last = hours.spans.map(\.endMinute).max() {
                            Text("De \(Availability.clock(first - hours.commute)) a \(Availability.clock(first)) y de \(Availability.clock(last)) a \(Availability.clock(last + hours.commute)) queda ocupado: ahí no van bloques. Por la mañana Planaby te avisa de a qué hora salir.")
                        }
                    }
                }

                if case .weekday(let day) = target {
                    Section {
                        HStack(spacing: Space.xs) {
                            ForEach(Availability.weekOrder, id: \.self) { other in
                                let isOn = other == day || sameDays.contains(other)
                                Button {
                                    if sameDays.contains(other) { sameDays.remove(other) } else if other != day { sameDays.insert(other) }
                                } label: {
                                    Text(ModeScheduleView.letter(other))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(isOn ? Color.black : Color.white)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(isOn ? tint : Theme.surface, in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(ModeScheduleView.fullName(other))
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } header: {
                        Text("Lo mismo otros días")
                    } footer: {
                        Text("Toca otros días para que sean iguales que el \(ModeScheduleView.fullName(day).lowercased()).")
                    }
                }

                if case .date(let date) = target, availability.dates?[Availability.dayKey(date)] != nil {
                    Section {
                        Button("Volver a su horario de siempre", role: .destructive) {
                            availability.dates?[Availability.dayKey(date)] = nil
                            if availability.dates?.isEmpty == true { availability.dates = nil }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { apply(); dismiss() }
                        .disabled(works && !hours.isValid)
                }
            }
        }
    }

    private func spanRow(index: Int) -> some View {
        HStack {
            DatePicker("Desde", selection: minute(index, \.startMinute), displayedComponents: .hourAndMinute).labelsHidden()
            Text("a").foregroundStyle(Theme.secondaryText)
            DatePicker("Hasta", selection: minute(index, \.endMinute), displayedComponents: .hourAndMinute).labelsHidden()
            Spacer()
            if index > 0 {
                Button("Quitar tramo", systemImage: "minus.circle.fill") {
                    withAnimation(Motion.standard) {
                        hours.more?.remove(at: index - 1)
                        if hours.more?.isEmpty == true { hours.more = nil }
                    }
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 44, height: 44)
                .buttonStyle(.plain)
            }
        }
    }

    private func minute(_ index: Int, _ keyPath: WritableKeyPath<Availability.Span, Int>) -> Binding<Date> {
        Binding(
            get: {
                let value = hours.spans.indices.contains(index) ? hours.spans[index][keyPath: keyPath] : 0
                return Calendar.current.date(byAdding: .minute, value: value, to: Calendar.current.startOfDay(for: .now)) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let value = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                if index == 0 {
                    var span = Availability.Span(startMinute: hours.startMinute, endMinute: hours.endMinute)
                    span[keyPath: keyPath] = value
                    hours.startMinute = span.startMinute
                    hours.endMinute = span.endMinute
                } else if hours.more?.indices.contains(index - 1) == true {
                    hours.more?[index - 1][keyPath: keyPath] = value
                }
            }
        )
    }

    private func apply() {
        var rules = availability
        switch target {
        case .weekday(let day):
            for weekday in sameDays.union([day]) {
                if works {
                    rules.weekdays.insert(weekday)
                    let isBase = hours == Availability.DayHours(startMinute: rules.startMinute, endMinute: rules.endMinute)
                    var all = rules.dayHours ?? [:]
                    all[weekday] = isBase ? nil : hours
                    rules.dayHours = all.isEmpty ? nil : all
                } else {
                    rules.weekdays.remove(weekday)
                }
            }
        case .date(let date):
            var all = rules.dates ?? [:]
            all[Availability.dayKey(date)] = .init(hours: works ? hours : nil)
            rules.dates = all
        }
        availability = rules
    }
}
