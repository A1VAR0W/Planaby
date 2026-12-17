import SwiftUI

/// El mes con puntos de color por espacio y los días libres sombreados. Tocar un día lo elige;
/// mantenerlo pulsado lo marca como vacaciones, festivo u otro horario.
struct MonthGrid: View {
    enum DayAction { case vacation, holiday, hours, clear }

    @Binding var day: Date
    let items: [CalendarItem]
    /// «yyyy-MM-dd» → tipo de día libre.
    var daysOff: [String: Availability.DayOffKind] = [:]
    var onAction: (Date, DayAction) -> Void = { _, _ in }
    /// El día sobre el que se va a soltar un evento.
    var highlighted: Date?
    /// Dónde queda cada día, para soltar encima un evento arrastrado.
    var onFrame: (Date, CGRect) -> Void = { _, _ in }

    var body: some View {
        let weeks = CalendarGrid.month(of: day)
        VStack(spacing: Space.xs) {
            HStack(spacing: 0) {
                ForEach(CalendarGrid.initials(), id: \.self) { letter in
                    Text(letter)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(weeks.indices, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { index in
                        if let date = weeks[week][index] {
                            cell(date)
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 44)
                        }
                    }
                }
            }
        }
    }

    private func cell(_ date: Date) -> some View {
        let calendar = Calendar.current
        let isSelected = calendar.isDate(date, inSameDayAs: day)
        let isToday = calendar.isDateInToday(date)
        let colors = Array(NSOrderedSet(array: CalendarMerge.items(items, on: date).map(\.colorHex))).compactMap { $0 as? String }
        let off = daysOff[Availability.dayKey(date)]
        let isTarget = highlighted.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        return Button {
            day = date
        } label: {
            VStack(spacing: 3) {
                Text(date, format: .dateTime.day())
                    .font(.subheadline.weight(isToday || isSelected ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(isSelected ? .black : (isToday ? Theme.orange : .white))
                    .frame(width: 32, height: 32)
                    .background(isSelected ? Theme.orange : .clear, in: .circle)
                    .overlay { if isToday, !isSelected { Circle().stroke(Theme.orange, lineWidth: 1.5) } }
                HStack(spacing: 3) {
                    ForEach(colors.prefix(3), id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 4, height: 4) }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(off.map { DaysOffView.color($0).opacity(0.18) } ?? .clear, in: .rect(cornerRadius: 10))
            .overlay {
                if isTarget { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.orange, lineWidth: 2) }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CalendarTimeline.space)) } action: { onFrame(date, $0) }
            .scaleEffect(isTarget ? 1.12 : 1)
            .padding(.horizontal, 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Vacaciones", systemImage: "sun.max") { onAction(date, .vacation) }
            Button("Festivo", systemImage: "flag") { onAction(date, .holiday) }
            Button("Otro horario", systemImage: "clock") { onAction(date, .hours) }
            if off != nil {
                Button("Quitar día libre", systemImage: "xmark", role: .destructive) { onAction(date, .clear) }
            }
        }
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue([off?.title, colors.isEmpty ? nil : "con eventos"].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
