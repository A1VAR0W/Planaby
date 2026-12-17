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
    /// El evento tocado: hoja abajo en vertical, panel a la derecha en horizontal.
    @State private var detail: CalendarItem?
    /// Lo que se hace al cerrarse la hoja del detalle (nunca dos hojas a la vez).
    @State private var afterDetail: (() -> Void)?
    @State private var showsMonthPicker = false
    @State private var newTask = false
    /// Hacia dónde se desliza al cambiar de mes, semana o día.
    @State private var forward = true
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
            if !external.isAuthorized { accessCard } else if legacy.contains(where: spaces.awaitsMigration) { migrationCard }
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
            .id(pageKey)
            .transition(pageTransition)
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                move(value.translation.width < 0 ? 1 : -1)
            })
        }
        .clipped()
        .padding(.horizontal, Space.m)
        .background(Color.black)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: scope)
        .overlay(alignment: .trailing) {
            if isLandscape, let item = detail {
                detailView(item)
                    .frame(width: 380)
                    .frame(maxHeight: .infinity)
                    .background(Color(red: 0.08, green: 0.07, blue: 0.06))
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 0.5) }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
        .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: detail?.id)
        .sheet(item: Binding(get: { isLandscape ? nil : detail }, set: { if $0 == nil { detail = nil } }), onDismiss: {
            afterDetail?()
            afterDetail = nil
        }) { item in
            detailView(item)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $newTask) {
            NavigationStack { TaskEditor(request: .new) }
        }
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
                Button { showsMonthPicker = true } label: {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.title2.bold())
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.orange)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Elegir mes y año")
                .popover(isPresented: $showsMonthPicker) {
                    MonthYearPicker(day: Binding(get: { day }, set: { go(to: $0) }), onDone: { showsMonthPicker = false })
                        .presentationCompactAdaptation(.popover)
                }
                Button { move(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Siguiente")
                Spacer(minLength: Space.xs)
                if !visibleDays.contains(where: Calendar.current.isDateInToday) || scope == .month && !Calendar.current.isDateInToday(day) {
                    Button("Hoy") { go(to: Calendar.current.startOfDay(for: .now)) }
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
                Menu {
                    Button { create(at: nil) } label: { Label("Evento", systemImage: "calendar") }
                    Button { create(at: nil, routine: true) } label: { Label("Rutina", systemImage: "repeat") }
                    Button { newTask = true } label: { Label("Tarea", systemImage: "checklist") }
                } label: {
                    Image(systemName: "plus").font(.headline)
                }
                .menuStyle(.button)
                .buttonStyle(.glassProminent)
                .tint(Theme.orange)
                .accessibilityLabel("Añadir")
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
            let otherYear = Calendar.current.component(.year, from: day) != Calendar.current.component(.year, from: .now)
            // En otro año el nombre corto del mes deja sitio al año («Jul 2027»).
            let style: Date.FormatStyle = switch (scope == .day, otherYear) {
            case (true, false): .dateTime.weekday(.wide).day().month(.wide)
            case (true, true): .dateTime.weekday(.abbreviated).day().month(.abbreviated).year()
            case (false, false): .dateTime.month(.wide)
            case (false, true): .dateTime.month(.abbreviated).year()
            }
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

    /// Quedan eventos guardados en Planaby 1.2: se ven con candado hasta pasarlos.
    private var migrationCard: some View {
        NavigationLink {
            LegacyMigrationView()
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Theme.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pasa tus eventos de la 1.2").font(.headline)
                    Text("Van a tus calendarios y se pueden cambiar. Antes se guarda una copia.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
            }
            .card()
        }
        .buttonStyle(.plain)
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
        if let next = Calendar.current.date(byAdding: component, value: step, to: day) { go(to: next) }
    }

    /// Cambia de día, semana o mes deslizando hacia el lado que toca.
    private func go(to next: Date) {
        forward = next > day
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { day = next }
    }

    /// Solo cambia al pasar a otro mes, semana o día (elegir un día del mismo mes no desliza).
    private var pageKey: String {
        let calendar = Calendar.current
        switch scope {
        case .day: return "d\(day.timeIntervalSinceReferenceDate)"
        case .week: return "w\(CalendarGrid.week(of: day).first?.timeIntervalSinceReferenceDate ?? 0)"
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: day)
            return "m\(parts.year ?? 0)-\(parts.month ?? 0)"
        }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func select(_ item: CalendarItem) {
        detail = item
    }

    private func detailView(_ item: CalendarItem) -> some View {
        EventDetail(
            item: item,
            onEdit: {
                closeDetail {
                    if item.isRoutine { routine = item } else { edit(item, span: .thisEvent) }
                }
            },
            onDelete: { span in
                closeDetail { perform { try EventStoreWriter.delete(item, span: span) } }
            },
            onClose: { closeDetail(nil) }
        )
    }

    /// En vertical espera a que se cierre la hoja para abrir otra; en horizontal, al momento.
    private func closeDetail(_ then: (() -> Void)?) {
        if isLandscape {
            detail = nil
            then?()
        } else {
            afterDetail = then
            detail = nil
        }
    }

    private func edit(_ item: CalendarItem, span: EKSpan) {
        perform {
            let draft = try EventStoreWriter.draft(for: item)
            editing = EventEditor.Request(item: item, draft: draft, span: span)
        }
    }

    private func create(at start: Date?, routine: Bool = false) {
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
        let rule = routine ? RoutineRule(frequency: .weekly, weekdays: [calendar.component(.weekday, from: begin)]) : nil
        editing = EventEditor.Request(
            item: nil,
            draft: EventStoreWriter.Draft(start: begin, end: begin.addingTimeInterval(3600), calendarID: space.storeID, rule: rule),
            span: .thisEvent
        )
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { problem = error.localizedDescription }
    }
}
