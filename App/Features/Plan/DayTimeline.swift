import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Lo que se está arrastrando por el día y la hora sobre la que está. Va aparte para que, al mover
/// el dedo, solo se repinte la guía.
///
/// shortcut: si un arrastre se suelta fuera, `item` se queda hasta el siguiente. En el iPhone no
/// se puede soltar aquí nada de fuera de esta pantalla; si algún día se puede, habrá que comprobar
/// qué se suelta.
@Observable
@MainActor
final class PlanDrag {
    struct Item {
        let title: String
        let minutes: Int
        let place: (Date) -> Void
    }

    fileprivate(set) var minute: Int?
    @ObservationIgnored fileprivate var item: Item?

    func begin(_ item: Item) -> NSItemProvider {
        self.item = item
        minute = nil
        return NSItemProvider(object: "Planaby" as NSString)
    }
}

/// Lo que se puede hacer con cada cosa del día. Lo decide Plan, igual que en la lista.
struct DayActions {
    let open: (CalendarEvent) -> Void
    let start: (AgendaEntry) -> Void
    /// Nuevo inicio, con la misma duración.
    let move: (CalendarEvent, Date) -> Void
    let complete: (PlanTask) -> Void
    let delete: (CalendarEvent) -> Void
    /// Añadir algo a esa hora.
    let add: (Date) -> Void
}

/// El día por horas: cada cosa ocupa lo que dura, lo que coincide va en columnas y los huecos se
/// tocan para añadir algo. Los bloques se arrastran en pasos de 15 minutos; lo mismo se puede
/// hacer desde su menú y con VoiceOver.
struct DayTimeline: View {
    let rows: [DayRow]
    let day: Date
    /// Con qué coincide cada cosa, para decirlo también con palabras.
    let together: [String: [String]]
    let drag: PlanDrag
    let actions: DayActions
    @ScaledMetric(relativeTo: .subheadline) private var hourHeight: CGFloat = 80
    @ScaledMetric(relativeTo: .caption) private var gutter: CGFloat = 46
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Una vez por minuto: solo cambia la línea de la hora.
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let layout = DayLayout(rows.map(\.layoutEntry), day: day, now: now)
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: Space.s) {
            ForEach(layout.allDay, id: \.self) { id in
                if let row = byID[id] {
                    AllDayBlock(row: row, actions: actions)
                }
            }
            GeometryReader { proxy in
                grid(layout, rows: byID, width: max(0, proxy.size.width - gutter), now: now)
            }
            .frame(height: height(layout.range.count))
            .contentShape(.rect)
            .onDrop(of: [.text], delegate: TimelineDrop(layout: layout, hourHeight: hourHeight, drag: drag))
            // Sitio para la primera y la última hora.
            .padding(.vertical, Space.s)
        }
    }

    private func grid(_ layout: DayLayout, rows: [String: DayRow], width: CGFloat, now: Date) -> some View {
        ZStack(alignment: .topLeading) {
            HourLines(layout: layout, hourHeight: hourHeight, gutter: gutter)

            ForEach(layout.gaps) { gap in
                GapButton(start: layout.date(at: gap.start), minutes: gap.minutes, add: actions.add)
                    .frame(width: width, height: height(gap.minutes) - 4)
                    .offset(x: gutter, y: top(gap.start, in: layout) + 2)
                    .accessibilitySortPriority(-Double(gap.start))
            }

            ForEach(layout.slots) { slot in
                if let row = rows[slot.id] {
                    let column = width / CGFloat(max(1, slot.columns))
                    TimelineBlock(
                        row: row, day: day, now: now, alongside: together[row.id] ?? [],
                        size: CGSize(width: max(0, column - 3), height: max(0, height(slot.height) - 3)),
                        drag: drag, actions: actions
                    )
                    .offset(x: gutter + column * CGFloat(slot.column), y: top(slot.start, in: layout) + 1.5)
                    .transition(.pop(reduceMotion: reduceMotion))
                    .accessibilitySortPriority(-Double(slot.start))
                }
            }

            if layout.range.contains(layout.minute(of: now)) {
                NowLine(gutter: gutter)
                    .offset(y: top(layout.minute(of: now), in: layout))
            }

            DropGuide(layout: layout, drag: drag, hourHeight: hourHeight)
                .padding(.leading, gutter)
        }
        .animation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion), value: layout.slots)
        .accessibilityElement(children: .contain)
    }

    private func height(_ minutes: Int) -> CGFloat { CGFloat(minutes) / 60 * hourHeight }

    private func top(_ minute: Int, in layout: DayLayout) -> CGFloat { height(minute - layout.range.lowerBound) }
}

extension DayRow {
    var layoutEntry: DayLayout.Entry {
        switch self {
        case .local(let entry):
            DayLayout.Entry(id: id, start: entry.interval.start, end: entry.interval.end, isAllDay: entry.event.isAllDay)
        case .external(let event):
            DayLayout.Entry(id: id, start: event.start, end: event.interval.end, isAllDay: event.isAllDay)
        }
    }

    var title: String {
        switch self {
        case .local(let entry): entry.event.title
        case .external(let event): event.title
        }
    }

    var tint: Color {
        switch self {
        case .local(let entry): entry.event.mode.tint
        case .external(let event): event.color
        }
    }

    var symbol: String {
        switch self {
        case .local(let entry): entry.event.kind.symbol
        case .external: "calendar.badge.clock"
        }
    }

    var times: EventTimes {
        switch self {
        case .local(let entry): EventTimes(start: entry.interval.start, end: entry.interval.end)
        case .external(let event): EventTimes(start: event.start, end: event.interval.end)
        }
    }
}

// MARK: - Arrastrar

private struct TimelineDrop: DropDelegate {
    let layout: DayLayout
    let hourHeight: CGFloat
    let drag: PlanDrag

    func validateDrop(info: DropInfo) -> Bool { drag.item != nil }

    func dropEntered(info: DropInfo) { follow(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        follow(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { drag.minute = nil }

    func performDrop(info: DropInfo) -> Bool {
        guard let item = drag.item else { return false }
        let minute = minute(at: info)
        drag.item = nil
        drag.minute = nil
        item.place(layout.date(at: minute))
        return true
    }

    private func follow(_ info: DropInfo) {
        let minute = minute(at: info)
        if drag.minute != minute { drag.minute = minute }
    }

    private func minute(at info: DropInfo) -> Int {
        layout.snapped(Double(info.location.y / max(1, hourHeight)) * 60 + Double(layout.range.lowerBound))
    }
}

/// Dónde caería lo que se arrastra: empieza donde está el dedo.
private struct DropGuide: View {
    let layout: DayLayout
    let drag: PlanDrag
    let hourHeight: CGFloat

    var body: some View {
        if let minute = drag.minute, let item = drag.item {
            let room = layout.range.upperBound - minute
            let height = CGFloat(min(max(item.minutes, DayLayout.minHeight), room)) / 60 * hourHeight
            Text("\(ProposalFormat.time.string(from: layout.date(at: minute))) · \(item.title)")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(Space.s)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
                .background(Theme.orange.opacity(0.22), in: .rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Theme.orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
                .offset(y: CGFloat(minute - layout.range.lowerBound) / 60 * hourHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .sensoryFeedback(.selection, trigger: minute)
        }
    }
}

// MARK: - Piezas

private struct HourLines: View {
    let layout: DayLayout
    let hourHeight: CGFloat
    let gutter: CGFloat

    var body: some View {
        ForEach(layout.hours, id: \.self) { minute in
            HStack(spacing: Space.s) {
                Text(ProposalFormat.time.string(from: layout.date(at: minute)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: gutter - Space.s, alignment: .leading)
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
            }
            .frame(height: 1)
            .offset(y: CGFloat(minute - layout.range.lowerBound) / 60 * hourHeight)
        }
        .accessibilityHidden(true)
    }
}

private struct NowLine: View {
    let gutter: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Circle().frame(width: 8, height: 8)
            Rectangle().frame(height: 1.5)
        }
        .foregroundStyle(Theme.orange)
        .frame(height: 1.5)
        .padding(.leading, gutter - 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct GapButton: View {
    let start: Date
    let minutes: Int
    let add: (Date) -> Void

    var body: some View {
        Button { add(start) } label: {
            Label("Libre · \(ProposalFormat.minutes(minutes))", systemImage: "plus")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .padding(Space.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Hueco libre de \(ProposalFormat.minutes(minutes)) desde las \(ProposalFormat.time.string(from: start))")
        .accessibilityHint("Añadir algo aquí")
    }
}

/// Lo que ocupa el día entero, encima de las horas.
private struct AllDayBlock: View {
    let row: DayRow
    let actions: DayActions

    var body: some View {
        if case .local(let entry) = row {
            Button { actions.open(entry.event) } label: { label }
                .buttonStyle(.pressable)
                .contextMenu {
                    Button("Editar", systemImage: "pencil") { actions.open(entry.event) }
                    Button("Borrar", systemImage: "trash", role: .destructive) { actions.delete(entry.event) }
                }
                .accessibilityAction(named: "Borrar") { actions.delete(entry.event) }
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: Space.s) {
            Image(systemName: row.symbol)
                .foregroundStyle(row.tint)
                .accessibilityHidden(true)
            Text(row.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: Space.s)
            Text("Todo el día")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(minHeight: 44)
        .background(row.tint.opacity(0.16), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

private struct TimelineBlock: View {
    let row: DayRow
    let day: Date
    let now: Date
    let alongside: [String]
    let size: CGSize
    let drag: PlanDrag
    let actions: DayActions

    var body: some View {
        switch row {
        case .external:
            // De otro calendario: solo se mira.
            face.accessibilityElement(children: .ignore).accessibilityLabel(spoken)
        case .local(let entry):
            local(entry)
        }
    }

    private func local(_ entry: AgendaEntry) -> some View {
        let event = entry.event
        let canStart = event.kind == .workBlock && entry.interval.end > now
            && entry.interval.start.timeIntervalSince(now) < 30 * 60
        return face
            .onTapGesture { actions.open(event) }
            .modifier(Draggable(isOn: isMovable(entry)) {
                drag.begin(PlanDrag.Item(title: event.title, minutes: row.times.minutes) { actions.move(event, $0) })
            })
            .contextMenu {
                Button("Empezar a concentrarme", systemImage: "play.fill") { actions.start(entry) }
                Button("Editar", systemImage: "pencil") { actions.open(event) }
                if isMovable(entry) {
                    Button("15 min antes", systemImage: "arrow.up") { shift(event, by: -DayLayout.step) }
                    Button("15 min después", systemImage: "arrow.down") { shift(event, by: DayLayout.step) }
                }
                if let task = event.task, !task.isDone {
                    Button("Tarea hecha", systemImage: "checkmark") { actions.complete(task) }
                }
                Button("Borrar", systemImage: "trash", role: .destructive) { actions.delete(event) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Editar")
            .accessibilityAction { actions.open(event) }
            .accessibilityActions {
                Button("Empezar a concentrarme") { actions.start(entry) }
                if isMovable(entry) {
                    Button("Mover 15 minutos antes") { shift(event, by: -DayLayout.step) }
                    Button("Mover 15 minutos después") { shift(event, by: DayLayout.step) }
                }
                if let task = event.task, !task.isDone {
                    Button("Tarea hecha") { actions.complete(task) }
                }
                Button("Borrar") { actions.delete(event) }
            }
            .overlay(alignment: .trailing) {
                // Muy estrecho no cabe: queda en el menú.
                if canStart, size.width > 130 {
                    Button("Empezar", systemImage: "play.fill") { actions.start(entry) }
                        .labelStyle(.iconOnly)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(row.tint, in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .buttonStyle(.pressable)
                        .accessibilityHidden(true)
                }
            }
    }

    /// Lo que se repite no se arrastra (se movería la serie entera), ni lo que empezó otro día.
    private func isMovable(_ entry: AgendaEntry) -> Bool {
        entry.event.recurrence == .none && Calendar.current.isDate(entry.interval.start, inSameDayAs: day)
    }

    private func shift(_ event: CalendarEvent, by minutes: Int) {
        actions.move(event, event.start.addingTimeInterval(TimeInterval(minutes * 60)))
    }

    private var isFree: Bool {
        if case .external(let event) = row { return !event.isBusy }
        return false
    }

    private var face: some View {
        let hours = EventSchedule.rangeText(row.times)
        let isShort = size.height < 56
        return HStack(alignment: .top, spacing: Space.s) {
            Capsule()
                .fill(row.tint)
                .frame(width: 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Space.xs) {
                    Image(systemName: row.symbol)
                        .font(.caption2)
                        .foregroundStyle(row.tint)
                    Text(row.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isFree ? Theme.secondaryText : Color.white)
                        .lineLimit(isShort ? 1 : 2)
                }
                Text(hours)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s)
        .padding(.vertical, isShort ? 3 : Space.s)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        // Fondo opaco: las líneas de las horas no se ven por detrás del texto.
        .background(row.tint.opacity(0.2))
        .background(Color.black)
        .clipShape(.rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .contentShape(.dragPreview, .rect(cornerRadius: 12))
        // Con menos, la hora no llega a 4,5:1 de contraste.
        .opacity(row.times.end <= now ? 0.8 : 1)
    }

    private var spoken: String {
        var parts = [row.title, EventSchedule.rangeText(row.times)]
        switch row {
        case .local(let entry):
            parts.append(entry.event.mode.title)
            if entry.event.kind == .workBlock { parts.append("bloque de trabajo") }
            if entry.event.kind == .habit { parts.append("hábito") }
            if entry.event.recurrence != .none { parts.append(entry.event.recurrence.title) }
        case .external(let event):
            parts.append(event.calendarTitle)
            if !event.isBusy { parts.append("libre") }
        }
        if !alongside.isEmpty { parts.append(OverlapNotice.alongsideText(alongside)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// `onDrag` solo cuando se puede mover.
struct Draggable: ViewModifier {
    let isOn: Bool
    let provider: () -> NSItemProvider

    func body(content: Content) -> some View {
        if isOn {
            content.onDrag(provider)
        } else {
            content
        }
    }
}
