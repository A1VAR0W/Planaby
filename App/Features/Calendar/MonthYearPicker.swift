import SwiftUI

/// Al tocar el título del calendario: el año con flechas y sus doce meses, y «Volver a hoy».
struct MonthYearPicker: View {
    @Binding var day: Date
    var onDone: () -> Void
    @State private var year: Int

    init(day: Binding<Date>, onDone: @escaping () -> Void) {
        _day = day
        self.onDone = onDone
        _year = State(initialValue: Calendar.current.component(.year, from: day.wrappedValue))
    }

    var body: some View {
        let calendar = Calendar.current
        let shown = calendar.dateComponents([.year, .month], from: day)
        let today = calendar.dateComponents([.year, .month], from: .now)
        VStack(spacing: Space.m) {
            HStack {
                Button { year -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("Año anterior")
                Spacer()
                Text(String(year))
                    .font(.title3.bold().monospacedDigit())
                    .contentTransition(.numericText())
                Spacer()
                Button { year += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel("Año siguiente")
            }
            .buttonStyle(.glass)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s), count: 4), spacing: Space.s) {
                ForEach(1...12, id: \.self) { month in
                    let isShown = shown.year == year && shown.month == month
                    let isToday = today.year == year && today.month == month
                    Button { pick(month) } label: {
                        Text(calendar.shortStandaloneMonthSymbols[month - 1].lowercased())
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(isShown ? .black : (isToday ? Theme.orange : .white))
                            .background(isShown ? Theme.orange : Theme.surface, in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(calendar.standaloneMonthSymbols[month - 1] + " de \(year)")
                    .accessibilityAddTraits(isShown ? .isSelected : [])
                }
            }

            Button("Volver a hoy") {
                day = calendar.startOfDay(for: .now)
                onDone()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.orange)
            .frame(minHeight: 44)
        }
        .padding(Space.m)
        .frame(width: 320)
    }

    private func pick(_ month: Int) {
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.year = year
        parts.month = month
        // El 31 de un mes de 30 días pasa al último día de ese mes.
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? day
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
        parts.day = min(parts.day ?? 1, days)
        day = calendar.date(from: parts).map(calendar.startOfDay) ?? first
        onDone()
    }
}
