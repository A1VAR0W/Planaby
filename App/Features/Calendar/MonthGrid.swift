import SwiftUI

/// El mes con puntos de color por espacio. Tocar un día lo elige.
struct MonthGrid: View {
    @Binding var day: Date
    let items: [CalendarItem]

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
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(colors.isEmpty ? "" : "con eventos")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
