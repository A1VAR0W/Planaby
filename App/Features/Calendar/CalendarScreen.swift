import EventKit
import SwiftData
import SwiftUI

/// Pestaña Calendario: día, semana o mes de General o de un espacio. En vertical empieza en el mes
/// y en horizontal en la semana.
struct CalendarScreen: View {
    enum Scope: String, CaseIterable, Identifiable {
        case day, week, month

        var id: Self { self }

        var title: String {
            switch self {
            case .day: "Día"
            case .week: "Semana"
            case .month: "Mes"
            }
        }
    }

    @Query(sort: \CalendarEvent.start) private var legacy: [CalendarEvent]
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spaces = CalendarSpaces.shared
    private let external = ExternalCalendars.shared
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var chosenScope = ScreenshotMode.scope.flatMap(Scope.init(rawValue:))
    @State private var editing: EventEditor.Request?
    /// Una rutina tocada: ¿solo este día o también los siguientes?
    @State private var routine: CalendarItem?
    @State private var reading: CalendarItem?
    @State private var showsSpaces = false
    @State private var problem: String?

    private var isLandscape: Bool { verticalSizeClass == .compact }
    private var scope: Scope { chosenScope ?? (isLandscape ? .week : .month) }

    private var visibleDays: [Date] {
        switch scope {
        case .day: [day]
        case .week: CalendarGrid.week(of: day)
        case .month: CalendarGrid.month(of: day).joined().compactMap { $0 }
        }
    }

    var body: some View {
        let _ = external.revision
        let interval = CalendarGrid.span(of: visibleDays) ?? DateInterval(start: day, duration: 86_400)
        let items = spaces.items(in: interval, legacy: legacy)

        VStack(spacing: Space.s) {
            header
            if !external.isAuthorized { accessCard }
            Group {
                switch scope {
                case .day:
                    timeline([day], items)
                case .week:
                    timeline(CalendarGrid.week(of: day), items)
                case .month:
                    if isLandscape {
                        HStack(alignment: .top, spacing: Space.m) {
                            MonthGrid(day: $day, items: items).frame(maxWidth: 340)
                            timeline([day], items)
                        }
                    } else {
                        MonthGrid(day: $day, items: items)
                        timeline([day], items)
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                move(value.translation.width < 0 ? 1 : -1)
            })
        }
        .padding(.horizontal, Space.m)
        .background(Color.black)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: scope)
        .onAppear {
            spaces.prepare()
            external.refreshStatus()
            external.syncIfNeeded()
        }
        .onChange(of: external.isAuthorized) { spaces.prepare() }
        .confirmationDialog(routine?.title ?? "", isPresented: Binding(get: { routine != nil }, set: { if !$0 { routine = nil } }), titleVisibility: .visible, presenting: routine) { item in
            Button("Cambiar solo este día") { edit(item, span: .thisEvent) }
            Button("Cambiar este y los siguientes") { edit(item, span: .futureEvents) }
            Button("Saltar solo este día", role: .destructive) { perform { try EventStoreWriter.delete(item, span: .thisEvent) } }
        } message: { _ in
            Text("Es una rutina. Lo que cambies solo hoy no toca los demás días.")
        }
        .sheet(item: $editing) { request in
            NavigationStack { EventEditor(request: request) }
        }
        .sheet(item: $reading) { item in
            EventReadOnlySheet(item: item).presentationDetents([.medium])
        }
        .sheet(isPresented: $showsSpaces) {
            NavigationStack { SpacesView() }
        }
        .alert("No se ha podido", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Espacios") { showsSpaces = true }
            Button("Vale", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button { move(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Anterior")
                Text(title)
                    .font(.title2.bold())
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Button { move(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Siguiente")
                Spacer(minLength: Space.xs)
                if !visibleDays.contains(where: Calendar.current.isDateInToday) || scope == .month && !Calendar.current.isDateInToday(day) {
                    Button("Hoy") { day = Calendar.current.startOfDay(for: .now) }
                        .buttonStyle(.glass)
                }
                Menu {
                    Picker("Vista", selection: Binding(get: { scope }, set: { chosenScope = $0 })) {
                        ForEach(Scope.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label(scope.title, systemImage: "chevron.down")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Vista: \(scope.title)")
                Button { create(at: nil) } label: { Image(systemName: "plus").font(.headline) }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.orange)
                    .accessibilityLabel("Añadir evento")
            }
            .buttonStyle(.plain)
            .padding(.top, Space.s)

            ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        chip("General", color: nil, filter: .general)
                        ForEach(spaces.spaceSet.spaces) { space in
                            chip(space.name, color: Color(hex: space.colorHex), filter: .space(space.id))
                        }
                        Button { showsSpaces = true } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 36, height: 32)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityLabel("Editar espacios")
                    }
                }
                .scrollIndicators(.hidden)
        }
    }

    private var title: String {
        switch scope {
        case .month, .day:
            let style: Date.FormatStyle = scope == .day ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.month(.wide)
            let text = day.formatted(style)
            return text.prefix(1).uppercased() + text.dropFirst()
        case .week:
            let week = CalendarGrid.week(of: day)
            guard let first = week.first, let last = week.last else { return "" }
            // Día y mes por separado: con el iPhone en inglés, `.day().month()` daría «dic 20».
            return "\(first.formatted(.dateTime.day()))–\(last.formatted(.dateTime.day())) \(last.formatted(.dateTime.month(.abbreviated)))"
        }
    }

    private func chip(_ name: String, color: Color?, filter: SpaceFilter) -> some View {
        let isOn = spaces.filter == filter
        return Button { spaces.filter = filter } label: {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(name).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .foregroundStyle(isOn ? .black : .white)
            .background(isOn ? Color.white : Theme.surface, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var accessCard: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "calendar.badge.plus").font(.title2).foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Conecta tus calendarios").font(.headline)
                Text("iCloud, Google y el de tu empresa (este solo se lee).")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
            Button("Conectar") { external.requestAccess() }
                .buttonStyle(.glassProminent)
                .tint(Theme.orange)
        }
        .card()
    }

    private func timeline(_ days: [Date], _ items: [CalendarItem]) -> some View {
        CalendarTimeline(days: days, items: items, onTap: select, onCreate: { create(at: $0) })
    }

    // MARK: - Acciones

    private func move(_ step: Int) {
        let component: Calendar.Component = switch scope {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        if let next = Calendar.current.date(byAdding: component, value: step, to: day) { day = next }
    }

    private func select(_ item: CalendarItem) {
        if !item.isEditable {
            reading = item
        } else if item.isRoutine {
            routine = item
        } else {
            edit(item, span: .thisEvent)
        }
    }

    private func edit(_ item: CalendarItem, span: EKSpan) {
        perform {
            let draft = try EventStoreWriter.draft(for: item)
            editing = EventEditor.Request(item: item, draft: draft, span: span)
        }
    }

    private func create(at start: Date?) {
        let writable = spaces.writableSpaces
        var current: CalendarSpace?
        if case .space(let id) = spaces.filter { current = writable.first(where: { $0.id == id }) }
        guard let space = current ?? writable.first else {
            problem = external.isAuthorized
                ? "Aún no hay dónde guardar. Elige en Espacios el calendario de cada espacio."
                : "Conecta tus calendarios para poder guardar eventos."
            return
        }
        let calendar = Calendar.current
        let begin = start ?? {
            let hour = calendar.component(.hour, from: .now) + 1
            return calendar.date(bySettingHour: min(hour, 23), minute: 0, second: 0, of: day) ?? day
        }()
        editing = EventEditor.Request(
            item: nil, draft: EventStoreWriter.Draft(start: begin, end: begin.addingTimeInterval(3600), calendarID: space.homeCalendarID),
            span: .thisEvent
        )
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { problem = error.localizedDescription }
    }
}

/// Lo que no se puede cambiar desde Planaby: la empresa, un enlace ICS o un evento de la 1.2.
struct EventReadOnlySheet: View {
    let item: CalendarItem

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Circle().fill(Color(hex: item.colorHex)).frame(width: 10, height: 10)
                Text(item.spaceName.isEmpty ? item.calendarTitle : "\(item.spaceName) · \(item.calendarTitle)")
                    .font(Theme.eyebrow)
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(item.title).font(.title2.bold())
            Text(item.isAllDay
                 ? item.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
                 : "\(item.start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))–\(item.end.formatted(date: .omitted, time: .shortened))")
                .foregroundStyle(Theme.secondaryText)
            Label(note, systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var note: String {
        switch item.source {
        case .legacy: "Es de Planaby 1.2. Se podrá pasar a un calendario en la próxima versión."
        case .subscription: "Viene de un enlace de calendario: solo se lee."
        case .eventKit: "Este calendario solo se lee. Planaby nunca escribe en él."
        }
    }
}
