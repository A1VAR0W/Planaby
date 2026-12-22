import SwiftData
import SwiftUI

/// Pestaña Hoy: lo que pasa ahora, el resto del día y las tareas que vencen. En horizontal, el día
/// a la izquierda y las tareas a la derecha.
struct TodayView: View {
    @Query(sort: \CalendarEvent.start) private var legacy: [CalendarEvent]
    @Query(filter: #Predicate<PlanTask> { !$0.isDone }, sort: \PlanTask.deadline) private var tasks: [PlanTask]
    @Environment(\.openTab) private var openTab
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spaces = CalendarSpaces.shared
    @State private var chat: Bool?
    @Environment(PlanInbox.self) private var inbox
    private let external = ExternalCalendars.shared

    var body: some View {
        let _ = external.revision
        TimelineView(.everyMinute) { context in
            let now = context.date
            let calendar = Calendar.current
            let today = calendar.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 86_400)
            let items = spaces.items(in: today, legacy: legacy, filter: .general)
            let current = items.first { !$0.isAllDay && $0.start <= now && $0.end > now }
            let rest = items.filter { $0.id != current?.id && ($0.isAllDay || $0.end > now) }
            let tomorrow = today.end
            let due = tasks.filter { $0.deadline < tomorrow.addingTimeInterval(86_400) }.prefix(6)

            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    greeting(now)
                    if verticalSizeClass == .compact {
                        HStack(alignment: .top, spacing: Space.l) {
                            agenda(current, rest, now: now).frame(maxWidth: .infinity)
                            taskList(Array(due), tomorrow: tomorrow).frame(maxWidth: .infinity)
                        }
                    } else {
                        agenda(current, rest, now: now)
                        taskList(Array(due), tomorrow: tomorrow)
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.xxl)
            }
        }
        .background(Color.black)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { askBar }
        .sheet(item: Binding(get: { chat.map(ChatOpening.init) }, set: { chat = $0?.talking })) { opening in
            NavigationStack { PlanChatView(startsTalking: opening.talking) }
        }
        // Lo dictado a Siri («Planifica con Planaby»): el chat lo recoge al abrirse.
        .onChange(of: inbox.pending != nil, initial: true) { _, waiting in
            if waiting, chat == nil { chat = false }
        }
        .onChange(of: external.isAuthorized) { spaces.prepare() }
        .onAppear {
            spaces.prepare()
            external.refreshStatus()
        }
    }

    private struct ChatOpening: Identifiable {
        let talking: Bool
        var id: Bool { talking }
    }

    private func greeting(_ now: Date) -> some View {
        let hour = Calendar.current.component(.hour, from: now)
        let text = switch hour {
        case 6..<14: "Buenos días"
        case 14..<21: "Buenas tardes"
        default: "Buenas noches"
        }
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(Theme.eyebrow)
                    .foregroundStyle(Theme.secondaryText)
                Text(text).font(.largeTitle.bold())
            }
            Spacer()
            Menu {
                Button("Tu semana", systemImage: "chart.bar.fill") { openTab(.stats) }
                Button("Ajustes", systemImage: "gearshape.fill") { openTab(.settings) }
            } label: {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Tu semana y ajustes")
        }
        .padding(.top, Space.m)
    }

    @ViewBuilder
    private func agenda(_ current: CalendarItem?, _ rest: [CalendarItem], now: Date) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let current {
                NowCard(item: current, now: now, reduceMotion: reduceMotion)
                    .onTapGesture { openTab(.calendar) }
            }
            Text("Resto del día").font(.headline)
            if rest.isEmpty {
                Text(current == nil ? "Nada más hoy. Día libre para lo tuyo." : "Después de esto, nada más.")
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(rest) { item in
                Button { openTab(.calendar) } label: { TodayRow(item: item) }
                    .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func taskList(_ due: [PlanTask], tomorrow: Date) -> some View {
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Para hoy").font(.headline)
                ForEach(due) { task in
                    HStack(spacing: Space.m) {
                        Button {
                            withAnimation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion)) { task.setDone(true) }
                        } label: {
                            Image(systemName: "circle").font(.title3).foregroundStyle(Theme.orange)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Hecha: \(task.title)")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title).lineLimit(2)
                            Text(task.deadline < .now ? "Vencida" : (task.deadline < tomorrow ? "Vence hoy" : "Vence mañana"))
                                .font(.caption)
                                .foregroundStyle(task.deadline < .now ? Theme.orange : Theme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Space.xs)
                    .contentShape(.rect)
                    .onTapGesture { openTab(.plan) }
                }
            }
            .sensoryFeedback(.success, trigger: due.count)
        }
    }

    private var askBar: some View {
        HStack(spacing: Space.s) {
            Button { chat = false } label: {
                Text("Escribe o habla")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.leading, Space.m)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button { chat = true } label: {
                Image(systemName: "mic.fill")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Theme.orange, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hablar con la secretaria")
        }
        .padding(Space.xs)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
    }
}

/// Lo que está pasando ahora, con el brillo que respira.
private struct NowCard: View {
    let item: CalendarItem
    let now: Date
    let reduceMotion: Bool
    @State private var breathing = false

    var body: some View {
        let minutes = max(0, Int(item.end.timeIntervalSince(now) / 60))
        VStack(alignment: .leading, spacing: Space.s) {
            Text("AHORA").font(Theme.eyebrow).foregroundStyle(Theme.orange)
            Text(item.title).font(.title2.bold()).lineLimit(2)
            Text("\(item.start.formatted(date: .omitted, time: .shortened))–\(item.end.formatted(date: .omitted, time: .shortened)) · quedan \(FocusStats.format(TimeInterval(minutes * 60)))")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            ProgressView(value: min(1, max(0, now.timeIntervalSince(item.start) / max(60, item.end.timeIntervalSince(item.start)))))
                .tint(Theme.orange)
        }
        .card(padding: Space.l)
        .background {
            RadialGradient(colors: [Theme.orange.opacity(breathing ? 0.34 : 0.2), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
                .clipShape(.rect(cornerRadius: Theme.cardRadius))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) { breathing = true }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TodayRow: View {
    let item: CalendarItem

    var body: some View {
        HStack(spacing: Space.m) {
            Text(item.isAllDay ? "Todo el día" : item.start.formatted(date: .omitted, time: .shortened))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 64, alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: item.colorHex)).frame(width: 4, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.title).lineLimit(1)
                    if !item.isEditable { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Theme.secondaryText) }
                }
                Text([item.spaceName, item.isRoutine ? "Rutina" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
