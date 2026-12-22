import EventKit
import SwiftData
import SwiftUI

/// Crear o cambiar un evento o una rutina en la casa de un espacio.
struct EventEditor: View {
    struct Request: Identifiable {
        let id = UUID()
        /// nil: algo nuevo.
        var item: CalendarItem?
        var draft: EventStoreWriter.Draft
        /// En una rutina: solo ese día o también los siguientes.
        var span: EKSpan
    }

    let request: Request
    /// Guardado: su inicio y el espacio donde vive, para enseñarlo en el calendario.
    var onSaved: (Date, CalendarSpace?) -> Void = { _, _ in }
    @Environment(\.dismiss) private var dismiss
    @Query private var stored: [CalendarEvent]
    /// Algo nuevo que ya existe igual: se pregunta antes de crearlo otra vez.
    @State private var twin: EventStoreWriter.Draft?
    @State private var draft: EventStoreWriter.Draft
    @State private var choice: RoutineRule.Choice
    /// Los días de una rutina semanal (1 domingo … 7 sábado).
    @State private var weekdays: Set<Int>
    /// Hora propia de cada día de la semana; vacío: la misma todos.
    @State private var dayTimes: [Int: RoutineRule.DayTime]
    @State private var problem: String?
    @State private var confirmsDelete = false
    private let spaces = CalendarSpaces.shared

    init(request: Request, onSaved: @escaping (Date, CalendarSpace?) -> Void = { _, _ in }) {
        self.request = request
        self.onSaved = onSaved
        _draft = State(initialValue: request.draft)
        _choice = State(initialValue: request.draft.rule?.choice ?? .never)
        _weekdays = State(initialValue: Self.initialWeekdays(request.draft))
        _dayTimes = State(initialValue: request.draft.rule?.times ?? [:])
    }

    private static func initialWeekdays(_ draft: EventStoreWriter.Draft) -> Set<Int> {
        if let rule = draft.rule, rule.frequency == .weekly, !rule.weekdays.isEmpty { return rule.weekdays }
        return [Calendar.current.component(.weekday, from: draft.start)]
    }

    /// De lunes a domingo, como se lee una semana en España.
    private static let week: [(day: Int, letter: String, name: String)] = [
        (2, "L", "Lunes"), (3, "M", "Martes"), (4, "X", "Miércoles"), (5, "J", "Jueves"),
        (6, "V", "Viernes"), (7, "S", "Sábado"), (1, "D", "Domingo"),
    ]

    private var isNew: Bool { request.item == nil }
    private var isRoutine: Bool { request.draft.rule != nil }
    /// Cambiar solo un día de una rutina no cambia cómo se repite ni dónde vive.
    private var isSingleDay: Bool { !isNew && isRoutine && request.span == .thisEvent }
    private var isWeekly: Bool { choice == .weekly || choice == .workdays }
    /// Rutina nueva de cada día o de cada semana: no se pide fecha, empieza el primer día que toca.
    /// (Mensual y anual sí la piden: dicen qué día del mes o del año.)
    private var startsByItself: Bool { isNew && !draft.isAllDay && (choice == .daily || isWeekly) }

    /// Hoy o el primer día de la semana que le toca a la rutina, con las horas elegidas.
    private func firstDay(_ draft: EventStoreWriter.Draft) -> EventStoreWriter.Draft {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days: Set<Int> = choice == .daily ? Set(1...7) : weekdays
        guard let first = (0..<7).lazy.compactMap({ calendar.date(byAdding: .day, value: $0, to: today) })
            .first(where: { days.contains(calendar.component(.weekday, from: $0)) }),
            let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: draft.start), to: first).day
        else { return draft }
        var moved = draft
        moved.start = calendar.date(byAdding: .day, value: shift, to: draft.start) ?? draft.start
        moved.end = calendar.date(byAdding: .day, value: shift, to: draft.end) ?? draft.end
        return moved
    }

    private var firstDayText: String {
        let start = firstDay(draft).start
        if Calendar.current.isDateInToday(start) { return "Hoy" }
        if Calendar.current.isDateInTomorrow(start) { return "Mañana" }
        let text = start.formatted(.dateTime.weekday(.wide).day())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var body: some View {
        Form {
            if isNew {
                Section {
                    Picker("Qué creas", selection: Binding(
                        get: { choice != .never },
                        set: { choice = $0 ? .weekly : .never }
                    )) {
                        Text("Evento").tag(false)
                        Text("Rutina").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                TextField("Título", text: $draft.title)
                    .font(.headline)
                    .submitLabel(.done)
            }
            Section {
                Toggle("Todo el día", isOn: $draft.isAllDay)
                if draft.isAllDay {
                    DatePicker("Día", selection: $draft.start, displayedComponents: .date)
                } else {
                    EventTimeFields(start: $draft.start, end: $draft.end, showsDate: !startsByItself)
                }
                if startsByItself {
                    LabeledContent("Empieza", value: firstDayText)
                }
            }
            Section {
                if isSingleDay {
                    LabeledContent("Repetir", value: "Solo cambia este día")
                } else if draft.ruleIsSimple {
                    Picker("Repetir", selection: $choice) {
                        ForEach(RoutineRule.Choice.allCases) { Text($0.title).tag($0) }
                    }
                    if isWeekly { dayChips }
                    // Una rutina del iPhone ya guardada no puede tener horas distintas: iOS repite a la misma hora.
                    if isWeekly, weekdays.count > 1, !draft.isAllDay, isNew || SpaceSet.planabySpaceID(draft.calendarID) != nil {
                        Toggle("Misma hora todos los días", isOn: Binding(
                            get: { dayTimes.isEmpty },
                            set: { same in dayTimes = same ? [:] : Dictionary(uniqueKeysWithValues: weekdays.map { ($0, baseTime) }) }
                        ))
                        if !dayTimes.isEmpty {
                            ForEach(Self.week.indices.filter { weekdays.contains(Self.week[$0].day) }, id: \.self) { index in
                                let entry = Self.week[index]
                                HStack {
                                    Text(entry.name)
                                    Spacer()
                                    DatePicker(entry.name, selection: timeBinding(entry.day, end: false), displayedComponents: .hourAndMinute).labelsHidden()
                                    Text("a").foregroundStyle(Theme.secondaryText)
                                    DatePicker("Fin del \(entry.name)", selection: timeBinding(entry.day, end: true), displayedComponents: .hourAndMinute).labelsHidden()
                                }
                            }
                        }
                    }
                    if let rule = rule {
                        Text(rule.summary(start: draft.start)).font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                } else if let rule = request.draft.rule {
                    LabeledContent("Repetir", value: rule.summary(start: draft.start))
                    Text("Se hizo en otra app y se mantiene tal cual.").font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                if !isSingleDay {
                    Picker("Espacio", selection: $draft.calendarID) {
                        ForEach(spaces.writableSpaces) { space in
                            Text(space.name).tag(Optional(space.storeID))
                        }
                    }
                }
            } footer: {
                if !isSingleDay, SpaceSet.planabySpaceID(draft.calendarID) != nil {
                    Text("Se guarda solo en Planaby.")
                } else if !isSingleDay, let title = spaces.calendarTitle(draft.calendarID) {
                    Text(dayTimes.isEmpty ? "Se guarda en «\(title)»." : "Se guarda en «\(title)». Allí sale como una rutina por cada hora.")
                }
            }
            Section {
                Picker("Aviso", selection: $draft.alarmMinutes) {
                    Text("Sin aviso").tag(Int?.none)
                    Text("A la hora").tag(Int?.some(0))
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\(FocusStats.format(TimeInterval($0 * 60))) antes").tag(Int?.some($0)) }
                    Text("1 día antes").tag(Int?.some(1440))
                    if let other = draft.alarmMinutes, ![0, 5, 10, 15, 30, 60, 1440].contains(other) {
                        Text("\(FocusStats.format(TimeInterval(other * 60))) antes").tag(Int?.some(other))
                    }
                }
            }
            Section("Notas") {
                TextField("Notas", text: $draft.notes, axis: .vertical)
                    .lineLimit(3...8)
            }
            if !isNew {
                Section {
                    Button(deleteTitle, role: .destructive) { confirmsDelete = true }
                        .confirmationDialog(deleteTitle, isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(deleteTitle, role: .destructive) { remove() }
                        }
                }
            }
        }
        .onChange(of: choice) { _, new in
            if new == .workdays { weekdays = RoutineRule.workdays }
            if new == .weekly, weekdays == RoutineRule.workdays {
                weekdays = [Calendar.current.component(.weekday, from: draft.start)]
            }
        }
        .navigationTitle(isNew ? "Nuevo" : (isSingleDay ? "Solo este día" : "Editar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Guardar") { save() }
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || draft.calendarID == nil)
            }
        }
        .alert("No se ha podido guardar", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .alert("Ya tienes «\(twin?.title ?? "")» a esa hora", isPresented: Binding(get: { twin != nil }, set: { if !$0 { twin = nil } }), presenting: twin) { draft in
            Button("Crear otro igual") { store(draft) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Si lo creas otra vez, saldrá dos veces.")
        }
    }

    /// La repetición elegida. Si no se toca nada, la de antes tal cual.
    private var rule: RoutineRule? {
        let untouched = choice == (request.draft.rule?.choice ?? .never) && weekdays == Self.initialWeekdays(request.draft)
            && dayTimes == (request.draft.rule?.times ?? [:])
        if untouched, !isNew { return request.draft.rule }
        guard isWeekly else { return RoutineRule.make(choice, start: draft.start) }
        var rule = request.draft.rule.flatMap { $0.frequency == .weekly ? $0 : nil } ?? RoutineRule(frequency: .weekly)
        rule.weekdays = weekdays
        let own = dayTimes.filter { weekdays.contains($0.key) }
        rule.times = own.isEmpty || draft.isAllDay ? nil : own
        return rule
    }

    /// La hora del evento, para los días que aún no tienen la suya.
    private var baseTime: RoutineRule.DayTime {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: draft.start)
        return .init(startMinute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), minutes: max(5, Int(draft.end.timeIntervalSince(draft.start) / 60)))
    }

    private func timeBinding(_ weekday: Int, end: Bool) -> Binding<Date> {
        Binding(
            get: {
                let time = dayTimes[weekday] ?? baseTime
                let minute = end ? time.startMinute + time.minutes : time.startMinute
                return Calendar.current.date(byAdding: .minute, value: minute, to: Calendar.current.startOfDay(for: .now)) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                var time = dayTimes[weekday] ?? baseTime
                if end {
                    time.minutes = max(5, minute - time.startMinute)
                } else {
                    time.startMinute = minute
                }
                dayTimes[weekday] = time
            }
        )
    }

    /// L M X J V S D: los días en que se repite. Siempre queda al menos uno.
    private var dayChips: some View {
        HStack(spacing: 6) {
            ForEach(Self.week.indices, id: \.self) { index in
                let entry = Self.week[index]
                let isOn = weekdays.contains(entry.day)
                Button {
                    if isOn, weekdays.count > 1 { weekdays.remove(entry.day) } else { weekdays.insert(entry.day) }
                    choice = weekdays == RoutineRule.workdays ? .workdays : .weekly
                } label: {
                    Text(entry.letter)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .foregroundStyle(isOn ? .black : Theme.secondaryText)
                        .background(isOn ? Theme.orange : Theme.surface, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private var deleteTitle: String {
        if isSingleDay { return "Saltar solo este día" }
        return isRoutine && request.span == .futureEvents ? "Borrar este y los siguientes" : "Borrar"
    }

    private func save() {
        var saved = startsByItself ? firstDay(draft) : draft
        if draft.isAllDay {
            let calendar = Calendar.current
            saved.start = calendar.startOfDay(for: draft.start)
            saved.end = calendar.date(byAdding: .day, value: 1, to: saved.start).map { $0.addingTimeInterval(-1) } ?? saved.start
        }
        if !isSingleDay, saved.ruleIsSimple {
            saved.rule = rule
            // «Cada semana» con el día del nuevo inicio si no se eligieron días.
            if startsByItself, saved.rule?.frequency == .weekly, saved.rule?.weekdays.isEmpty == true {
                saved.rule?.weekdays = [Calendar.current.component(.weekday, from: saved.start)]
            }
        }
        if isNew, existsAlready(saved) {
            twin = saved
        } else {
            store(saved)
        }
    }

    /// Con el mismo título y las mismas horas el día en que empieza, en cualquier espacio.
    private func existsAlready(_ draft: EventStoreWriter.Draft) -> Bool {
        guard let day = CalendarGrid.span(of: [draft.start]) else { return false }
        let around = spaces.items(in: day, legacy: stored, filter: .general)
        return CalendarMerge.twin(title: draft.title, start: draft.start, end: draft.end, isAllDay: draft.isAllDay, in: around) != nil
    }

    private func store(_ saved: EventStoreWriter.Draft) {
        do {
            if let item = request.item {
                try EventStoreWriter.update(item, to: saved, from: request.draft, span: request.span)
            } else {
                try EventStoreWriter.create(saved)
            }
            onSaved(saved.start, spaces.writableSpaces.first { $0.storeID == saved.calendarID })
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func remove() {
        guard let item = request.item else { return }
        do {
            try EventStoreWriter.delete(item, span: request.span)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
