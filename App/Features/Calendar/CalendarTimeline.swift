import SwiftUI

/// Uno o varios días por horas (Día y Semana). Tocar un hueco crea algo a esa hora.
struct CalendarTimeline: View {
    let days: [Date]
    let items: [CalendarItem]
    var onTap: (CalendarItem) -> Void
    var onCreate: (Date) -> Void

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
                ScrollViewReader { proxy in
                    ScrollView {
                        HStack(alignment: .top, spacing: 0) {
                            hourLabels(lower, upper)
                            ForEach(days.indices, id: \.self) { index in
                                column(layouts[index], lower: lower, upper: upper, byID: byID, now: now)
                            }
                        }
                        .padding(.vertical, Space.s)
                    }
                    .onAppear {
                        let hour = Calendar.current.component(.hour, from: now)
                        proxy.scrollTo(max(lower / 60, hour - 1), anchor: .top)
                    }
                }
            }
        }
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
        // Filas de verdad (no `.offset`): así `scrollTo` encuentra cada hora.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stride(from: lower, to: upper, by: 60)), id: \.self) { minute in
                Text(String(format: "%02d", (minute / 60) % 24))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .offset(y: -6)
                    .frame(width: labelWidth, height: hourHeight, alignment: .topLeading)
                    .id(minute / 60)
            }
        }
        .frame(width: labelWidth, height: CGFloat(upper - lower) * perMinute, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func column(_ layout: DayLayout, lower: Int, upper: Int, byID: [String: CalendarItem], now: Date) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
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
                        CalendarBlock(item: item, compact: days.count > 1)
                            .frame(width: max(0, slotWidth - 2), height: max(0, CGFloat(slot.height) * perMinute - 2))
                            .offset(x: slotWidth * CGFloat(slot.column), y: CGFloat(slot.start - lower) * perMinute)
                            .onTapGesture { onTap(item) }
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
}

/// Un evento en el calendario. Lo que no se puede cambiar lleva candado; lo de la empresa, rayado.
struct CalendarBlock: View {
    let item: CalendarItem
    var compact = false

    var body: some View {
        let color = Color(hex: item.colorHex)
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    // En la semana cada día es estrecho: solo el título (el rayado ya dice que no es tuyo).
                    if !compact, !item.isEditable { Image(systemName: "lock.fill").font(.system(size: 8)) }
                    if !compact, item.isRoutine { Image(systemName: "repeat").font(.system(size: 8)) }
                    Text(item.title).font(.system(size: compact ? 11 : 13, weight: .semibold)).lineLimit(compact ? 3 : 1)
                }
                if !compact, !item.isAllDay {
                    Text("\(item.start.formatted(date: .omitted, time: .shortened))–\(item.end.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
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
