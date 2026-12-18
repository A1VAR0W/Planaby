import SwiftData
import SwiftUI

/// Pestaña Tareas: tareas o notas, con un selector arriba (los eventos están en Calendario).
/// Tareas: «Esta semana», «Más adelante» y las hechas, plegadas.
struct TasksScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \PlanTask.deadline) private var tasks: [PlanTask]
    @Query(sort: \ScheduledBlock.start) private var blocks: [ScheduledBlock]
    @State private var capture = CaptureCenter.shared
    @State private var editing: TaskEditor.Request?
    @State private var showsDone = false
    @State private var showsNotes = false
    @State private var openNote: Note?

    private var open: [PlanTask] { tasks.filter { !$0.isDone && $0.deletedAt == nil } }
    private var doneThisWeek: [PlanTask] {
        let week = Calendar.current.date(byAdding: .day, value: -7, to: .now) ?? .now
        return tasks.filter { $0.isDone && $0.deletedAt == nil && ($0.completedAt ?? .distantPast) >= week }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    var body: some View {
        let soon = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let _ = capture.revision
        let toOrganize = capture.pending().count

        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s) {
                header
                Picker("Ver", selection: $showsNotes.animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion))) {
                    Text("Tareas").tag(false)
                    Text("Notas").tag(true)
                }
                .pickerStyle(.segmented)
                if showsNotes {
                    NotesList(open: $openNote)
                } else {
                tasksList(toOrganize: toOrganize, soon: soon)
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.black)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .sheet(item: $editing) { request in
            NavigationStack { TaskEditor(request: request) }
        }
        .sheet(item: $openNote) { note in
            NavigationStack { NoteEditor(note: note) }
        }
    }

    @ViewBuilder
    private func tasksList(toOrganize: Int, soon: Date) -> some View {
                if toOrganize > 0 {
                    Button { capture.inboxRequested = true } label: {
                        Label(toOrganize == 1 ? "1 cosa apuntada por organizar" : "\(toOrganize) cosas apuntadas por organizar", systemImage: "tray.and.arrow.down.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, Space.m)
                            .background(Theme.surface, in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
                if open.isEmpty {
                    empty
                } else {
                    section("Esta semana", open.filter { $0.deadline < soon })
                    section("Más adelante", open.filter { $0.deadline >= soon })
                }
                if !doneThisWeek.isEmpty {
                    Button {
                        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { showsDone.toggle() }
                    } label: {
                        Label(doneThisWeek.count == 1 ? "1 hecha esta semana" : "\(doneThisWeek.count) hechas esta semana",
                              systemImage: showsDone ? "chevron.down" : "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, Space.s)
                    if showsDone {
                        ForEach(doneThisWeek) { card($0) }
                    }
                }
    }

    private var header: some View {
        HStack {
            Text(showsNotes ? "Notas" : "Tareas")
                .font(.largeTitle.bold())
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                if showsNotes {
                    let note = Note()
                    context.insert(note)
                    openNote = note
                } else {
                    editing = .new
                }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Theme.orange, in: .circle)
            }
            .accessibilityLabel(showsNotes ? "Nueva nota" : "Nueva tarea")
        }
        .padding(.top, Space.m)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Nada pendiente")
                .font(.headline)
            Text("Con «+» apuntas una tarea. Si le das tiempo de concentración, Planaby lo reparte en tus huecos libres del calendario.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.m)
        .background(Theme.surface, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [PlanTask]) -> some View {
        if !items.isEmpty {
            Text(title.uppercased())
                .font(Theme.eyebrow)
                .tracking(1)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, Space.m)
                .padding(.horizontal, Space.xs)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { card($0) }
        }
    }

    private func card(_ task: PlanTask) -> some View {
        let own = blocks.filter { $0.taskUID == task.uid }
        let progress = TaskLine.progress(task, blocks: own)
        return HStack(alignment: .top, spacing: Space.m) {
            Button {
                withAnimation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion)) {
                    if task.isDone { TaskActions.reopen(task, context: context) } else { TaskActions.complete(task, context: context) }
                }
            } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(task.isDone ? Theme.orange : Theme.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? "Volver a abrir \(task.title)" : "Completar \(task.title)")

            Button { editing = .edit(task) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.headline)
                        .strikethrough(task.isDone)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                    Text(TaskLine.subtitle(task, blocks: own, spaceName: spaceName(task)))
                        .font(.footnote)
                        .foregroundStyle(TaskLine.isLate(task) ? Theme.orange : Theme.secondaryText)
                        .multilineTextAlignment(.leading)
                    if let progress {
                        ProgressView(value: progress)
                            .tint(Theme.orange)
                            .padding(.top, 6)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Space.s)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.s)
        .background(Color(red: 0.08, green: 0.07, blue: 0.06), in: .rect(cornerRadius: 20))
        .opacity(task.isDone ? 0.6 : 1)
    }

    private func spaceName(_ task: PlanTask) -> String {
        let spaces = CalendarSpaces.shared.spaceSet.spaces
        return (spaces.first { $0.id == task.spaceID } ?? spaces.first { $0.mode == task.mode })?.name ?? ""
    }
}

/// Textos de cada tarea en la lista.
@MainActor
enum TaskLine {
    static func isLate(_ task: PlanTask, now: Date = .now) -> Bool { !task.isDone && task.deadline < now }

    /// «Viernes 18 · 1 h 50 de 4 h · sigue hoy a las 19:30», «Hoy a las 23:59 · solo fecha límite».
    static func subtitle(_ task: PlanTask, blocks: [ScheduledBlock], spaceName: String, now: Date = .now) -> String {
        var parts = [deadline(task.deadline, now: now)]
        if task.schedulesBlocks {
            let done = blocks.filter { $0.end <= now }.reduce(0) { $0 + Int($1.interval.duration / 60) }
            parts.append("\(FocusStats.format(TimeInterval(done * 60))) de \(FocusStats.format(TimeInterval(task.estimatedMinutes * 60)))")
            if task.isDone {
                // Nada más que decir.
            } else if let uid = task.uid, FocusBlockScheduler.homeless.contains(uid) {
                parts.append("su calendario no se puede usar")
            } else if let next = blocks.first(where: { $0.end > now }) {
                parts.append("sigue " + next.start.formatted(.relative(presentation: .named, unitsStyle: .wide)))
            } else if FocusBlockScheduler.status.problem != nil {
                parts.append("no se han podido guardar sus bloques")
            } else if let missing = task.uid.flatMap({ FocusBlockScheduler.shortfalls[$0] }) {
                parts.append("faltan \(FocusStats.format(TimeInterval(missing * 60))) sin hueco")
            }
        } else {
            parts.append("solo fecha límite")
        }
        if !spaceName.isEmpty { parts.append(spaceName) }
        return parts.joined(separator: " · ")
    }

    static func progress(_ task: PlanTask, blocks: [ScheduledBlock], now: Date = .now) -> Double? {
        guard task.schedulesBlocks, task.estimatedMinutes > 0 else { return nil }
        let done = blocks.filter { $0.end <= now }.reduce(0.0) { $0 + $1.interval.duration / 60 }
        return min(1, done / Double(task.estimatedMinutes))
    }

    static func deadline(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Hoy a las \(time)" }
        if calendar.isDateInTomorrow(date) { return "Mañana a las \(time)" }
        if date < now { return "Venció el " + date.formatted(.dateTime.day().month(.wide)) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days < 7 { return date.formatted(.dateTime.weekday(.wide).day()).capitalized }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
