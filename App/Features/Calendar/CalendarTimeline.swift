import SwiftUI

/// Uno o varios días por horas (Día y Semana). Tocar un hueco crea algo a esa hora; mantener
/// pulsado un evento y arrastrarlo lo cambia de hora o de día.
struct CalendarTimeline: View {
    let days: [Date]
    let items: [CalendarItem]
    var onTap: (CalendarItem) -> Void
    var onCreate: (Date) -> Void
    /// Soltado en otro sitio: el evento y su nuevo inicio.
    var onMove: (CalendarItem, Date) -> Void = { _, _ in }
    /// Avisa al empezar y al acabar de arrastrar (para no pasar de página a la vez).
    var onDragging: (Bool) -> Void = { _ in }
    /// Dónde va el dedo, en `Self.space` (nil al soltar): para soltarlo sobre un día del mes.
    var onDragLocation: (CalendarItem, CGPoint?) -> Void = { _, _ in }
    /// El día del mes bajo el dedo: al soltar, el evento va a ese día a la misma hora.
    var dropDay: Date?
    /// Lo recién guardado: las horas bajan hasta ahí.
    var saved: Date?

    /// El espacio de coordenadas que comparten el calendario y el mes.
    static let space = "calendar"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// El evento levantado: en qué columna estaba y cuánto se ha movido el dedo.
    @State private var drag: Drag?
    /// Apretado, aún sin levantar: se encoge un poco.
    @GestureState private var pressed: String?
    @State private var position = ScrollPosition(idType: Never.self)
    /// Lo que ocupan las horas, en `Self.space`: soltar fuera (y no en un día del mes) no mueve nada.
    @State private var hoursFrame = CGRect.zero

    private struct Drag: Equatable {
        let id: String
        let day: Int
        var translation: CGSize
        let width: CGFloat
        /// El dedo, en `CalendarTimeline.space`.
        var location: CGPoint
    }

    private struct Opening: Equatable {
        let days: [Date]
        let saved: Date?
    }

    private let hourHeight: CGFloat = 56
    /// En la semana las horas ocupan menos para dejar sitio a los siete días.
    private var labelWidth: CGFloat { days.count > 1 ? 30 : 44 }
    private var perMinute: CGFloat { hourHeight / 60 }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let layouts = days.map { day in
                DayLayout(
                    CalendarMerge.items(items, on: day).map { DayLayout.Entry(id: $0.id, start: $0.start, end: $0.end, isAllDay: $0.isAllDay) },
                    day: day, now: .distantPast
                )
            }
            // El día entero, como el Calendario del iPhone; al abrir se baja hasta la hora actual.
            // shortcut: en la semana del cambio de hora ese día se ve con una hora de más o de menos al final.
            let lower = 0
            let upper = layouts.map(\.length).max() ?? 24 * 60

            VStack(spacing: 0) {
                if days.count > 1 { header }
                allDay(layouts, byID)
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        hourLabels(lower, upper)
                        ForEach(days.indices, id: \.self) { index in
                            column(layouts[index], index: index, lower: lower, upper: upper, byID: byID, now: now)
                                // Lo levantado pasa por encima de los otros días.
                                .zIndex(drag?.day == index ? 1 : 0)
                        }
                    }
                    .padding(.vertical, Space.s)
                }
                .scrollPosition($position)
                .scrollDisabled(drag != nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { hoursFrame = $0 }
                // Al abrir, al elegir otro día y al guardar. En una tarea y no en `onAppear`: antes de
                // colocarse las horas, el iPhone no hacía caso y abría a las 00:00.
                .task(id: Opening(days: days, saved: saved)) {
                    let starts = items.filter { !$0.isAllDay }.map(\.start)
                    position.scrollTo(y: CGFloat(CalendarGrid.openingMinute(days: days, starts: starts, saved: saved, now: .now)) * perMinute)
                }
            }
        }
        .sensoryFeedback(trigger: drag?.id) { old, new in
            if new != nil { return .impact(weight: .medium) }
            return old != nil ? .impact(flexibility: .soft, intensity: 0.8) : nil
        }
        .sensoryFeedback(.selection, trigger: drag.map { "\(dayShift($0)) \(Int(($0.translation.height / perMinute / 15).rounded()))" })
    }

    private var header: some View {
        HStack(spacing: 0) {
            // Con alto fijo: un Color sin él se estira y dejaba un hueco enorme sobre la semana.
            Color.clear.frame(width: labelWidth, height: 1)
            ForEach(days, id: \.self) { day in
                let isToday = Calendar.current.isDateInToday(day)
                VStack(spacing: 2) {
                    Text(CalendarGrid.initial(of: day))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                    Text(day, format: .dateTime.day())
                        .font(.subheadline.weight(isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? .black : .white)
                        .frame(width: 28, height: 28)
                        .background(isToday ? Theme.orange : .clear, in: .circle)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.bottom, Space.xs)
    }

    @ViewBuilder
    private func allDay(_ layouts: [DayLayout], _ byID: [String: CalendarItem]) -> some View {
        if layouts.contains(where: { !$0.allDay.isEmpty }) {
            HStack(alignment: .top, spacing: 0) {
                Text("Todo el día")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: labelWidth, alignment: .leading)
                ForEach(Array(layouts.enumerated()), id: \.offset) { _, layout in
                    VStack(spacing: 2) {
                        ForEach(layout.allDay, id: \.self) { id in
                            if let item = byID[id] {
                                CalendarBlock(item: item, compact: true).frame(height: 22).onTapGesture { onTap(item) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 1)
                }
            }
            .padding(.bottom, Space.xs)
        }
    }

    private func hourLabels(_ lower: Int, _ upper: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stride(from: lower, to: upper, by: 60)), id: \.self) { minute in
                Text(String(format: "%02d", (minute / 60) % 24))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .offset(y: -6)
                    .frame(width: labelWidth, height: hourHeight, alignment: .topLeading)
            }
        }
        .frame(width: labelWidth, height: CGFloat(upper - lower) * perMinute, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func column(_ layout: DayLayout, index: Int, lower: Int, upper: Int, byID: [String: CalendarItem], now: Date) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                // En la semana, el día donde caerá se ilumina.
                if days.count > 1, let drag, drag.day + dayShift(drag) == index {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Theme.orange.opacity(0.10))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.orange.opacity(0.5), lineWidth: 1) }
                }
                ForEach(Array(stride(from: lower, through: upper, by: 60)), id: \.self) { minute in
                    Rectangle().fill(Theme.hairline).frame(height: 0.5).offset(y: CGFloat(minute - lower) * perMinute)
                }
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(coordinateSpace: .local) { location in
                        let minute = Int(location.y / perMinute) + lower
                        onCreate(layout.date(at: min(max(0, minute / 15 * 15), layout.length - 15)))
                    }
                    .accessibilityHidden(true)
                ForEach(layout.slots) { slot in
                    if let item = byID[slot.id] {
                        let slotWidth = width / CGFloat(slot.columns)
                        let size = CGSize(width: max(0, slotWidth - 2), height: max(0, CGFloat(slot.height) * perMinute - 2))
                        let origin = CGPoint(x: slotWidth * CGFloat(slot.column), y: CGFloat(slot.start - lower) * perMinute)
                        let lifted = drag.flatMap { $0.id == item.id && $0.day == index ? $0 : nil }
                        let overMonth = lifted.map { isAway($0) } ?? false
                        if lifted != nil {
                            // El hueco de donde sale.
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Theme.orange.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: size.width, height: size.height)
                                .offset(x: origin.x, y: origin.y)
                        }
                        let offset = lifted.map { shift(of: $0, slot: slot) } ?? .zero
                        CalendarBlock(item: item, compact: days.count > 1)
                            .frame(width: size.width, height: size.height)
                            .overlay(alignment: .topLeading) {
                                if let lifted, !overMonth { timeTag(for: item, drag: lifted) }
                            }
                            // Apretado se encoge; levantado crece, se inclina y hace sombra.
                            .scaleEffect(reduceMotion ? 1 : (pressed == item.id ? 0.95 : (lifted != nil ? 1.05 : 1)))
                            .rotationEffect(.degrees(lifted != nil && !reduceMotion ? -1.5 : 0))
                            .shadow(color: .black.opacity(lifted != nil ? 0.7 : 0), radius: lifted != nil ? 14 : 0, y: lifted != nil ? 8 : 0)
                            .opacity(overMonth ? 0.35 : 1)
                            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.6), value: pressed == item.id)
                            .offset(x: origin.x + offset.width, y: origin.y + offset.height)
                            .zIndex(lifted != nil ? 1 : 0)
                            // Al soltar, el evento aparece en su sitio nuevo con un pequeño rebote.
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .identity))
                            .onTapGesture { onTap(item) }
                            .gesture(moveGesture(item, day: index, width: width), including: canMove(item) ? .all : .subviews)
                            .accessibilityActions {
                                if canMove(item) {
                                    Button("15 minutos más tarde") { nudge(item, minutes: 15, days: 0) }
                                    Button("15 minutos antes") { nudge(item, minutes: -15, days: 0) }
                                    Button("Al día siguiente") { nudge(item, minutes: 0, days: 1) }
                                    Button("Al día anterior") { nudge(item, minutes: 0, days: -1) }
                                }
                            }
                    }
                }
                let minute = layout.minute(of: now)
                if (0..<layout.length).contains(minute), minute >= lower, minute <= upper {
                    Rectangle()
                        .fill(Theme.orange)
                        .frame(height: 2)
                        .overlay(alignment: .leading) { Circle().fill(Theme.orange).frame(width: 8, height: 8).offset(x: -4) }
                        .offset(y: CGFloat(minute - lower) * perMinute - 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: CGFloat(upper - lower) * perMinute)
        .padding(.horizontal, 1)
    }

    // MARK: - Arrastrar

    /// Lo tuyo y con hora; lo de Outlook o de todo el día no se mueve.
    private func canMove(_ item: CalendarItem) -> Bool { item.isEditable && !item.isAllDay }

    /// Cuántos días se mueve: en la semana, las columnas que ha cruzado el dedo; en un solo día,
    /// soltarlo cerca del borde lo pasa al de al lado.
    private func dayShift(_ drag: Drag) -> Int {
        guard drag.width > 0 else { return 0 }
        if days.count > 1 {
            let columns = Int((drag.translation.width / drag.width).rounded())
            return min(max(columns, -drag.day), days.count - 1 - drag.day)
        }
        if drag.translation.width > drag.width * 0.35 { return 1 }
        if drag.translation.width < -drag.width * 0.35 { return -1 }
        return 0
    }

    /// Dónde se dibuja mientras se arrastra: encajado cada 15 min.
    private func shift(of drag: Drag, slot: DayLayout.Slot) -> CGSize {
        let delta = drag.translation.height / perMinute
        // Igual que al soltar: un roce de menos de medio paso no lo mueve.
        let minute = abs(delta) < Double(CalendarDrag.step) / 2 ? slot.start : CalendarDrag.snap(minute: slot.start, by: delta, length: slot.height)
        let x = days.count > 1 ? CGFloat(dayShift(drag)) * drag.width : drag.translation.width * 0.5
        return CGSize(width: x, height: CGFloat(minute - slot.start) * perMinute)
    }

    private func timeTag(for item: CalendarItem, drag: Drag) -> some View {
        let shiftDays = dayShift(drag)
        let start = CalendarDrag.moved(start: item.start, end: item.end, minutes: drag.translation.height / perMinute, days: shiftDays) ?? item.start
        let time = start.formatted(date: .omitted, time: .shortened)
        let text = shiftDays == 0 ? time : "\(start.formatted(.dateTime.weekday(.abbreviated).day())) · \(time)"
        return Text(text)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.orange, in: .capsule)
            .fixedSize()
            .offset(y: -22)
            .accessibilityHidden(true)
    }

    /// Mantener pulsado lo levanta (vibra) y luego sigue al dedo.
    private func moveGesture(_ item: CalendarItem, day: Int, width: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .updating($pressed) { value, state, _ in
                if case .first(true) = value { state = item.id }
            }
            .onChanged { value in
                guard case .second(true, let change) = value else { return }
                let lifting = drag == nil
                if lifting { onDragging(true) }
                // Al levantarse da un saltito; luego sigue al dedo encajando cada 15 min.
                withAnimation(reduceMotion ? nil : (lifting ? .bouncy(duration: 0.3, extraBounce: 0.2) : .snappy(duration: 0.18))) {
                    drag = Drag(id: item.id, day: day, translation: change?.translation ?? .zero, width: width, location: change?.location ?? .zero)
                }
                if let change { onDragLocation(item, change.location) }
            }
            .onEnded { value in
                let current = drag
                let target = dropDay
                onDragLocation(item, nil)
                onDragging(false)
                var start: Date?
                if case .second(true, let change?) = value, let current, target != nil || !isAway(current) {
                    start = target.map { Self.sameTime(as: item.start, on: $0) }
                        ?? CalendarDrag.moved(start: item.start, end: item.end, minutes: change.translation.height / perMinute, days: dayShift(current))
                }
                // Todo en un solo gesto animado: se suelta y aparece en su sitio con rebote.
                withAnimation(reduceMotion ? nil : .bouncy(duration: 0.4, extraBounce: 0.25)) {
                    drag = nil
                    if let start, start != item.start { onMove(item, start) }
                }
            }
    }

    /// Fuera de las horas: sobre un día del mes, o en ningún sitio (al soltar vuelve a su hora).
    private func isAway(_ drag: Drag) -> Bool {
        dropDay != nil || (hoursFrame != .zero && drag.location != .zero && !hoursFrame.contains(drag.location))
    }

    /// La misma hora del reloj en otro día.
    static func sameTime(as start: Date, on day: Date, calendar: Calendar = .current) -> Date {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: day)).day ?? 0
        return calendar.date(byAdding: .day, value: days, to: start) ?? start
    }

    /// Lo mismo sin arrastrar, para VoiceOver.
    private func nudge(_ item: CalendarItem, minutes: Double, days: Int) {
        if let start = CalendarDrag.moved(start: item.start, end: item.end, minutes: minutes, days: days) { onMove(item, start) }
    }
}

/// Un evento en el calendario. Lo que no se puede cambiar lleva candado; lo de la empresa, rayado.
struct CalendarBlock: View {
    let item: CalendarItem
    var compact = false

    var body: some View {
        let color = Color(hex: item.colorHex)
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            // Un bloque corto no cabe en dos líneas: título y hora en una. Si creciera, se centraría y
            // dejaría de empezar a su hora.
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 1) {
                    title
                    time
                }
                HStack(spacing: 4) {
                    title
                    time
                }
                title
            }
            .padding(.horizontal, compact ? 3 : 5)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                color.opacity(item.isEditable ? 0.24 : 0.14)
                if !item.isEditable, case .eventKit = item.source { Hatch().stroke(color.opacity(0.18), lineWidth: 1) }
                if case .subscription = item.source { Hatch().stroke(color.opacity(0.18), lineWidth: 1) }
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var title: some View {
        HStack(spacing: 3) {
            // En la semana cada día es estrecho: solo el título (el rayado ya dice que no es tuyo).
            if !compact, !item.isEditable { Image(systemName: "lock.fill").font(.system(size: 8)) }
            if !compact, item.isRoutine { Image(systemName: "repeat").font(.system(size: 8)) }
            Text(item.title).font(.system(size: compact ? 11 : 13, weight: .semibold)).lineLimit(compact ? 3 : 1)
        }
    }

    @ViewBuilder
    private var time: some View {
        if !compact, !item.isAllDay {
            Text("\(item.start.formatted(date: .omitted, time: .shortened))–\(item.end.formatted(date: .omitted, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
    }

    private var accessibilityText: String {
        var parts = [item.title]
        parts.append(item.isAllDay ? "todo el día" : "de \(item.start.formatted(date: .omitted, time: .shortened)) a \(item.end.formatted(date: .omitted, time: .shortened))")
        if !item.spaceName.isEmpty { parts.append(item.spaceName) }
        if item.isRoutine { parts.append("rutina") }
        if !item.isEditable { parts.append("solo lectura") }
        return parts.joined(separator: ", ")
    }
}

/// Rayas en diagonal para lo que no es tuyo.
private struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.height))
            path.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += 8
        }
        return path
    }
}
