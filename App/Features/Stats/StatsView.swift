import Charts
import SwiftData
import SwiftUI

/// Tu semana en Enfoque: lo concentrado frente a la semana anterior, cada día, sesiones, racha y
/// en qué. El análisis (cuándo rindes, plan cumplido, distracciones…) queda un paso más allá.
struct StatsView: View {
    let onStartFocus: () -> Void
    @Query(sort: \FocusSessionRecord.start, order: .reverse) private var sessions: [FocusSessionRecord]
    @AppStorage(Preferences.dailyGoalMinutes, store: AppGroup.defaults) private var goalMinutes = Preferences.defaultDailyGoal

    private enum Route: Hashable { case history, analysis }

    var body: some View {
        let stats = FocusStats(sessions: sessions)

        ScrollView {
            if sessions.isEmpty {
                ContentUnavailableView {
                    Label("Aún no hay sesiones", systemImage: "chart.bar")
                } description: {
                    Text("Cada sesión de más de un minuto suma a tu progreso, tu racha y tu objetivo diario.")
                } actions: {
                    Button(action: onStartFocus) {
                        Text("Empezar a concentrarme")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .padding(.horizontal, Space.s)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.orange)
                }
                .padding(.top, Space.xxl)
            } else {
                VStack(spacing: Space.m) {
                    WeekHeader(total: stats.weekTotal, previous: stats.previousWeekTotal)

                    WeekCard(days: stats.lastSevenDays, total: stats.weekTotal, goalMinutes: goalMinutes)

                    HStack(spacing: Space.s) {
                        StatTile(title: "sesiones", value: "\(stats.weekSessions)", systemImage: "number")
                        StatTile(
                            title: "de racha", value: stats.streak == 1 ? "1 día" : "\(stats.streak) días",
                            systemImage: "flame.fill"
                        )
                        StatTile(title: "por sesión", value: FocusStats.format(stats.averageSession), systemImage: "timer")
                    }

                    if !stats.topTasks.isEmpty {
                        TasksCard(tasks: stats.topTasks)
                    }

                    VStack(spacing: 0) {
                        LinkRow(title: "Ver todas las sesiones", route: .history)
                        Divider().overlay(Theme.hairline)
                        LinkRow(title: "Cuándo rindes, plan cumplido y más", route: .analysis)
                    }
                    .card()
                }
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.l)
            }
        }
        .background(Color.black)
        .navigationTitle("Tu semana")
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .history:
                SessionHistoryView()
            case .analysis:
                ScrollView {
                    VStack(spacing: Space.m) {
                        DaySummaryCard()
                        InsightsSection()
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.bottom, Space.l)
                }
                .background(Color.black)
                .navigationTitle("Análisis")
            }
        }
    }

    // MARK: - Tarjetas

    private struct WeekHeader: View {
        let total: TimeInterval
        let previous: TimeInterval

        var body: some View {
            let difference = total - previous
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(FocusStats.format(total))
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(previous < 60 ? "en los últimos 7 días"
                     : difference >= 60 ? "\(FocusStats.format(difference)) más que los 7 días anteriores"
                     : difference <= -60 ? "\(FocusStats.format(-difference)) menos que los 7 días anteriores"
                     : "lo mismo que los 7 días anteriores")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.s)
            .accessibilityElement(children: .combine)
        }
    }

    private struct StatTile: View {
        let title: String
        let value: String
        let systemImage: String

        var body: some View {
            VStack(alignment: .leading, spacing: Space.s) {
                Image(systemName: systemImage)
                    .font(.headline)
                    .foregroundStyle(Theme.orange)
                    .accessibilityHidden(true)
                Text(value)
                    .font(.system(.title2, design: .rounded).weight(.medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .card()
            .accessibilityElement(children: .combine)
        }
    }

    private struct WeekCard: View {
        let days: [FocusStats.Day]
        let total: TimeInterval
        let goalMinutes: Int

        var body: some View {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Últimos 7 días").font(.headline)
                    Spacer()
                    Text(FocusStats.format(total))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }

                Chart {
                    ForEach(days) { day in
                        BarMark(
                            x: .value("Día", day.date, unit: .day),
                            y: .value("Minutos", day.minutes),
                            width: .ratio(0.55)
                        )
                        .cornerRadius(6)
                        .foregroundStyle(Calendar.current.isDateInToday(day.date) ? Theme.orange : Theme.orange.opacity(0.45))
                        .accessibilityLabel(Text(day.date.formatted(.dateTime.weekday(.wide))))
                        .accessibilityValue(Text(FocusStats.format(day.seconds)))
                    }
                    RuleMark(y: .value("Objetivo", Double(goalMinutes)))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text("Objetivo")
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .accessibilityLabel(Text("Objetivo diario"))
                        .accessibilityValue(Text("\(goalMinutes) min"))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel()
                    }
                }
                .chartYAxisLabel("min")
                .frame(height: 180)
            }
            .card()
        }
    }

    private struct TasksCard: View {
        let tasks: [FocusStats.Share]

        var body: some View {
            let maximum = tasks.first?.seconds ?? 1
            VStack(alignment: .leading, spacing: Space.m) {
                Text("En qué").font(.headline)
                ForEach(tasks) { method in
                    VStack(alignment: .leading, spacing: Space.xs + 2) {
                        HStack {
                            Text(method.name).font(.subheadline)
                            Spacer()
                            Text(FocusStats.format(method.seconds))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                        }
                        ProgressView(value: method.seconds, total: maximum)
                            .tint(Theme.orange)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }

    private struct LinkRow: View {
        let title: String
        let route: Route

        var body: some View {
            NavigationLink(value: route) {
                HStack {
                    Text(title)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.orange)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Fila de una sesión: método, hora y tiempo concentrado.
struct SessionRow: View {
    let session: FocusSessionRecord
    var showsDay = false

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.methodName).font(.body.weight(.medium))
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Text(FocusStats.format(session.focusedSeconds))
                .font(.body.monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.vertical, Space.xs)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let time = "\(session.start.formatted(date: .omitted, time: .shortened))–\(session.end.formatted(date: .omitted, time: .shortened))"
        let cycles = session.completedCycles == 1 ? "1 ciclo" : "\(session.completedCycles) ciclos"
        guard showsDay else { return "\(time) · \(cycles)" }
        let day = Calendar.current.isDateInToday(session.start)
            ? "Hoy"
            : session.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(day), \(time)"
    }
}

/// Historial completo agrupado por días, con borrado confirmado.
struct SessionHistoryView: View {
    @Query(sort: \FocusSessionRecord.start, order: .reverse) private var sessions: [FocusSessionRecord]
    @Environment(\.modelContext) private var context
    @State private var deleting: FocusSessionRecord?

    var body: some View {
        let days = Dictionary(grouping: sessions) { Calendar.current.startOfDay(for: $0.start) }
            .sorted { $0.key > $1.key }

        List {
            ForEach(days, id: \.key) { entry in
                Section {
                    ForEach(entry.value) { session in
                        SessionRow(session: session)
                            .swipeActions {
                                Button("Borrar", systemImage: "trash", role: .destructive) { deleting = session }
                            }
                    }
                } header: {
                    HStack {
                        Text(entry.key.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        Spacer()
                        Text(FocusStats.format(entry.value.reduce(0) { $0 + $1.focusedSeconds }))
                            .monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("Historial")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if sessions.isEmpty {
                ContentUnavailableView("Sin sesiones", systemImage: "clock", description: Text("Tu historial está vacío."))
            }
        }
        .confirmationDialog(
            "¿Borrar esta sesión?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { session in
            Button("Borrar sesión", role: .destructive) {
                context.delete(session)
                try? context.save()
            }
        } message: { session in
            Text("Se restarán \(FocusStats.format(session.focusedSeconds)) de tu progreso.")
        }
    }
}
