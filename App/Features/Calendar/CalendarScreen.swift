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
    @Environment(\.modelContext) private var context
    @Environment(ModeController.self) private var modes
    @State private var spaces = CalendarSpaces.shared
    private let external = ExternalCalendars.shared
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var chosenScope = ScreenshotMode.scope.flatMap(Scope.init(rawValue:))
    @State private var editing: EventEditor.Request?
    /// Lo último guardado: el calendario va a ese día y baja a esa hora.
    @State private var savedStart: Date?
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
    /// Una rutina soltada en otra hora: ¿solo ese día o también los siguientes?
    @State private var pendingMove: PendingMove?
    /// Lo último movido, para «Deshacer».
    @State private var undo: UndoMove?
    /// Mientras se arrastra un evento no se pasa de página.
    @State private var lastDrag = Date.distantPast
    @State private var movingEvent = false
    /// El dedo que arrastra un evento y dónde está cada día del mes, para soltarlo encima.
    /// El dedo va aparte: así moverlo solo redibuja la etiqueta, no todo el calendario.
    @State private var tracker = DragTracker()
    @State private var hoveredDay: Date?
    @State private var cellFrames: [String: CGRect] = [:]

    @Observable
    final class DragTracker {
        var point: CGPoint?
        var title = ""
    }
    @State private var dayOff: DayOffTarget?

    struct PendingMove: Identifiable {
        let item: CalendarItem
        let start: Date
        /// Otro día u horas distintas por día: solo se puede mover ese día.
        let onlyThisDay: Bool
        var id: String { item.id }
    }

    struct UndoMove: Identifiable, Equatable {
        let id = UUID()
        let item: CalendarItem
        let moved: EventStoreWriter.Draft
        let original: EventStoreWriter.Draft
    }

    enum DayOffTarget: Identifiable {
        case add(Date), hours(Date)
        var id: String {
            switch self {
            case .add(let date): "add-\(date.timeIntervalSinceReferenceDate)"
            case .hours(let date): "hours-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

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
                            monthGrid(items).frame(maxWidth: 340)
                            timeline([day], items)
                        }
                    } else {
                        monthGrid(items)
                        timeline([day], items)
                    }
                }
            }
            .id(pageKey)
            .transition(pageTransition)
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
                // Soltar un evento arrastrado no cambia de semana.
                guard !movingEvent, Date.now.timeIntervalSince(lastDrag) > 0.5 else { return }
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                move(value.translation.width < 0 ? 1 : -1)
            })
        }
        .coordinateSpace(.named(CalendarTimeline.space))
        .overlay(alignment: .topLeading) {
            if let target = hoveredDay { DropChip(tracker: tracker, target: target) }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: hoveredDay)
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
            NavigationStack { EventEditor(request: request, onSaved: showSaved) }
        }
        .sheet(isPresented: $showsSpaces) {
            NavigationStack { SpacesView() }
        }
        .confirmationDialog(pendingMove.map { "Mover «\($0.item.title)»" } ?? "", isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }), titleVisibility: .visible, presenting: pendingMove) { move in
            Button("Solo este día") { commitMove(move.item, to: move.start, span: .thisEvent) }
            if !move.onlyThisDay {
                Button("Este y los siguientes") { commitMove(move.item, to: move.start, span: .futureEvents) }
            }
        } message: { move in
            Text(move.onlyThisDay
                 ? "Es una rutina. A otro día o con horas distintas por día, se mueve solo este."
                 : "Es una rutina. Lo que cambies solo hoy no toca los demás días.")
        }
        .overlay(alignment: .bottom) {
            if let undo { undoToast(undo) }
        }
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: undo)
        .task(id: undo?.id) {
            guard undo != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            undo = nil
        }
        .sheet(item: $dayOff) { target in
            NavigationStack {
                Group {
                    switch target {
                    case .add(let date): DaysOffView(mode: .work, startingOn: date)
                    case .hours(let date): ModeScheduleView(mode: .work, startingOn: date)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dayOff = nil } }
                }
            }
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
                    Divider()
                    Button { dayOff = .add(day) } label: { Label("Vacaciones o festivo", systemImage: "sun.max") }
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
            case (true, false): .dateTime.weekday(.wide).day().month(.abbreviated)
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
        CalendarTimeline(days: days, items: items, onTap: select, onCreate: { create(at: $0) }, onMove: moveEvent, onDragging: { dragging in
            movingEvent = dragging
            lastDrag = .now
        }, onDragLocation: { item, point in
            tracker.title = item.title
            tracker.point = point
            // El día del mes bajo el dedo; solo cambia al pasar de un día a otro.
            let over = point.flatMap { point in
                scope == .month ? visibleDays.first { cellFrames[Availability.dayKey($0)]?.contains(point) == true } : nil
            }
            if over != hoveredDay { hoveredDay = over }
        }, dropDay: hoveredDay, saved: savedStart)
    }

    /// El mes, con los días libres del horario de Trabajo en General y en los espacios de trabajo.
    private func monthGrid(_ items: [CalendarItem]) -> some View {
        var showsDaysOff = true
        if case .space(let id) = spaces.filter { showsDaysOff = spaces.spaceSet.spaces.first { $0.id == id }?.mode == .work }
        let daysOff = showsDaysOff ? (modes.availability(for: .work).dates ?? [:]).compactMapValues { $0.hours == nil ? $0.kind : nil } : [:]
        return MonthGrid(day: $day, items: items, daysOff: daysOff, onAction: mark, highlighted: hoveredDay) { date, frame in
            cellFrames[Availability.dayKey(date)] = frame
        }
    }

    private func undoToast(_ undo: UndoMove) -> some View {
        HStack(spacing: Space.m) {
            Text("Movido a \(undo.moved.start.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()))")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button("Deshacer") {
                perform { try EventStoreWriter.update(undo.item, to: undo.original, from: undo.moved, span: .thisEvent) }
                self.undo = nil
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.orange)
        }
        .padding(.horizontal, Space.m)
        .frame(height: 48)
        .background(Theme.surface, in: .capsule)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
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

    /// Lo guardado se ve: su día, su hora y, si el filtro lo escondía, General.
    private func showSaved(_ start: Date, in space: CalendarSpace?) {
        if case .space(let id) = spaces.filter, let space, space.id != id { spaces.filter = .general }
        savedStart = start
        let target = Calendar.current.startOfDay(for: start)
        if target != day { go(to: target) }
    }

    // MARK: - Mover y días libres

    /// Soltado en otra hora u otro día. Una rutina pregunta; lo demás se guarda al momento.
    private func moveEvent(_ item: CalendarItem, to start: Date) {
        if item.isRoutine {
            let calendar = Calendar.current
            let otherDay = !calendar.isDate(start, inSameDayAs: item.start)
            let perDayTimes = (try? EventStoreWriter.draft(for: item))?.rule?.times != nil
            pendingMove = PendingMove(item: item, start: start, onlyThisDay: otherDay || perDayTimes)
        } else {
            commitMove(item, to: start, span: .thisEvent)
        }
    }

    private func commitMove(_ item: CalendarItem, to start: Date, span: EKSpan) {
        perform {
            let original = try EventStoreWriter.draft(for: item)
            var moved = original
            moved.start = start
            moved.end = start.addingTimeInterval(original.end.timeIntervalSince(original.start))
            try EventStoreWriter.update(item, to: moved, from: original, span: span)
            // En el día y en el mes, el evento pasado a otro día se sigue.
            if scope != .week, !Calendar.current.isDate(start, inSameDayAs: day) { go(to: Calendar.current.startOfDay(for: start)) }
            // Deshacer solo lo suelto: en una rutina, el día movido ya es otro evento.
            guard !item.isRoutine else { return }
            var after = item
            after.start = moved.start
            after.end = moved.end
            switch item.source {
            case .eventKit(let id, _): after.source = .eventKit(eventID: id, occurrence: moved.start)
            case .planaby(let uid, _): after.source = .planaby(uid: uid, occurrence: moved.start)
            default: return
            }
            undo = UndoMove(item: after, moved: moved, original: original)
        }
    }

    /// Mantener pulsado un día del mes.
    private func mark(_ date: Date, _ action: MonthGrid.DayAction) {
        let key = Availability.dayKey(date)
        var rules = modes.availability(for: .work)
        switch action {
        case .hours:
            dayOff = .hours(date)
            return
        case .vacation, .holiday:
            let kind: Availability.DayOffKind = action == .vacation ? .vacation : .holiday
            rules.removeDaysOff(DaysOffEntry(start: key, end: key, kind: kind, name: ""))
            rules.addDaysOff([DaysOffEntry(start: key, end: key, kind: kind, name: kind.title)], replacingHours: true)
        case .clear:
            rules.removeDaysOff(DaysOffEntry(start: key, end: key, kind: .vacation, name: ""))
        }
        modes.apply(rules, for: .work, context: context)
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

/// La etiqueta que sigue al dedo al arrastrar un evento sobre un día del mes.
private struct DropChip: View {
    let tracker: CalendarScreen.DragTracker
    let target: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let point = tracker.point {
            VStack(alignment: .leading, spacing: 1) {
                Text(tracker.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Al \(target.formatted(.dateTime.weekday(.wide).day()))").font(.caption.weight(.bold)).opacity(0.7)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.orange, in: .rect(cornerRadius: 12))
            .shadow(color: .black.opacity(0.6), radius: 12, y: 6)
            .fixedSize()
            .position(x: point.x, y: point.y - 44)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
