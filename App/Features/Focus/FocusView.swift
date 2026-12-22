import SwiftData
import SwiftUI

/// Pestaña Enfoque. Una sola acción principal por pantalla: la cifra manda y todo lo demás calla.
/// Mientras la sesión corre se oculta la barra de pestañas (al pausar vuelve); lo que no hace falta
/// mirar está en «Más», que también lleva a Plan, Progreso o Ajustes sin parar el temporizador.
struct FocusView: View {
    private enum FocusSheet: String, Identifiable {
        case methods, startNow, more, music, distractions
        var id: String { rawValue }
    }

    @Environment(FocusTimer.self) private var timer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: FocusSheet?
    @State private var ratingStart: Date?
    @Namespace private var clock
    @AppStorage("askFocusRating") private var asksRating = true
    @Environment(\.openTab) private var openTab
    @Query(sort: \FocusSessionRecord.start, order: .reverse) private var sessions: [FocusSessionRecord]

    var body: some View {
        let isRunning = timer.state.map { !$0.isPaused } ?? false

        ZStack {
            PhaseBackground(
                tint: timer.state?.phase.tint ?? Theme.focus,
                isBreak: timer.state?.phase.isBreak ?? false
            )
            if let state = timer.state {
                ActiveSessionView(
                    state: state, clock: clock, onMore: { sheet = .more }, onMusic: { sheet = .music },
                    onStopped: { summary in
                        // Valoración opcional, solo en sesiones de al menos 10 minutos.
                        if asksRating, let summary, summary.focusedSeconds >= 600 { ratingStart = summary.start }
                    }
                )
                .transition(.opacity)
            } else {
                IdleFocusView(
                    clock: clock, onChangeMethod: { sheet = .methods }, onStartNow: { sheet = .startNow },
                    onMusic: { sheet = .music }, onDistractions: { sheet = .distractions }
                )
                .transition(.opacity)
            }
        }
        .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: timer.state == nil)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: timer.state?.sessionStart) { old, new in
            old == nil && new != nil
        }
        // Captura rápida siempre a mano (también concentrándose, con la barra de pestañas oculta):
        // apuntar algo no pausa ni cambia la sesión.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Space.s) {
                QuickCaptureButton()
            }
            .padding(Space.m)
        }
        // Lo concentrado esta semana; abre el resumen. Solo sin sesión.
        .overlay(alignment: .topLeading) {
            if timer.state == nil {
                Button { openTab(.stats) } label: {
                    Text("\(FocusStats.format(FocusStats(sessions: sessions).weekTotal)) esta semana ›")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(minHeight: 44)
                        .padding(.horizontal, Space.s)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre el resumen de tu semana")
                .padding(Space.m)
                .transition(.opacity)
            }
        }
        // Spotify se sigue aquí (y no en su botón): la música de cada fase y la pausa al terminar
        // necesitan la conexión también cuando el botón está en «Más».
        .task(id: SpotifyController.shared.isConnected) {
            guard SpotifyController.shared.isConnected else { return }
            await SpotifyController.shared.connectRemote()
            await SpotifyController.shared.watch()
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: isRunning)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .sheet(item: $sheet) { sheet in
            NavigationStack { content(of: sheet) }
        }
        .sheet(item: Binding(get: { ratingStart.map(RatingTarget.init) }, set: { ratingStart = $0?.start })) { target in
            SessionRatingSheet(sessionStart: target.start)
        }
    }

    @ViewBuilder
    private func content(of sheet: FocusSheet) -> some View {
        switch sheet {
        case .methods:
            MethodPickerView()
                .presentationDetents([.medium, .large])
        case .startNow:
            StartNowView()
        case .more:
            SessionMoreSheet()
        case .music:
            MusicSheet().toolbar { done }
        case .distractions:
            DistractionSheet().toolbar { done }
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Listo") { sheet = nil }
        }
    }
}

private struct RatingTarget: Identifiable {
    let start: Date
    var id: Date { start }
}

// MARK: - Composición

/// El contenido centrado y los controles siempre abajo, al alcance del pulgar. Si no cabe, primero
/// se encoge el anillo (`content` recibe su lado); si aun así no cabe (texto grande, un resumen
/// largo), lo de arriba se desplaza y los controles no se mueven.
private struct FocusLayout<Content: View, Controls: View>: View {
    @ViewBuilder let content: (CGFloat) -> Content
    @ViewBuilder let controls: Controls

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(290).frame(maxWidth: .infinity, maxHeight: .infinity)
            content(250).frame(maxWidth: .infinity, maxHeight: .infinity)
            content(210).frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView {
                content(210).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            controls
                .frame(maxWidth: 480)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
        }
    }
}

/// El anillo con la cifra: el mismo antes y durante la sesión. Al empezar no se cambia de
/// pantalla: el anillo se queda y se enciende.
private struct ClockFace: View {
    let text: String
    var progress: Double = 0
    var tint: Color = Theme.focus
    var isDimmed = false
    var label: String?
    /// La tarea, dentro del anillo y debajo de la cifra.
    var subtitle: String?
    var breathes = false

    var body: some View {
        ZStack {
            ProgressRing(progress: progress, tint: tint, lineWidth: 4)
            VStack(spacing: Space.s) {
                if let label { Eyebrow(text: label, color: tint) }
                Text(text)
                    .font(Theme.clock(76))
                    .foregroundStyle(.white.opacity(isDimmed ? 0.6 : 1))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(countsDown: true))
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                if breathes { BreathingHint(tint: tint) }
            }
            .padding(Space.xl)
        }
    }
}

extension View {
    /// Mueve el reloj de su sitio en reposo al de la sesión. Con «Reducir movimiento», solo se funde.
    fileprivate func sharedClock(_ place: String, side: CGFloat, in namespace: Namespace.ID, reduceMotion: Bool) -> some View {
        frame(width: side, height: side)
            .matchedGeometryEffect(id: reduceMotion ? place : "clock", in: namespace, properties: .position)
    }
}

// MARK: - Sin sesión

private struct IdleFocusView: View {
    let clock: Namespace.ID
    let onChangeMethod: () -> Void
    let onStartNow: () -> Void
    let onMusic: () -> Void
    let onDistractions: () -> Void
    @AppStorage(Preferences.focusIsolates) private var isolates = false
    @AppStorage(LeaveGuard.Keys.enabled) private var warnsOnLeave = true
    @AppStorage(AudioHub.key) private var providerRaw = ""
    @Environment(FocusTimer.self) private var timer
    @Environment(MethodLibrary.self) private var library
    @Environment(ModeController.self) private var modes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<PlanTask> { !$0.isDone }, sort: \PlanTask.deadline) private var tasks: [PlanTask]
    @Query private var events: [CalendarEvent]

    var body: some View {
        let method = library.selected
        let main = MainTask.pick(from: tasks, events: events, mode: modes.mode)
        FocusLayout { side in
            VStack(spacing: 0) {
                Spacer(minLength: 68)

                VStack(spacing: Space.s) {
                    if let main { NextTaskLabel(task: main) }
                    NextEventLine(events: events)
                }
                .padding(.bottom, Space.l)

                ClockFace(text: Self.preview(of: method))
                    .sharedClock("reposo", side: side, in: clock, reduceMotion: reduceMotion)
                    .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: method.id)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Duración \(Self.preview(of: method))")

                MethodButton(name: method.name, detail: method.detail, action: onChangeMethod)
                    .padding(.top, Space.m)

                VStack(spacing: Space.s) {
                    OptionRow(
                        title: "Silenciar y avisar si salgo", value: isolates || warnsOnLeave ? "Sí" : "No",
                        systemImage: "moon.fill", tint: Theme.orange, action: onDistractions
                    )
                    let provider = AudioHub.provider(providerRaw)
                    OptionRow(
                        title: provider == .off ? "Sin música" : provider.title, value: "Cambiar",
                        systemImage: "music.note", tint: Color(red: 0.50, green: 0.82, blue: 0.66), action: onMusic
                    )
                }
                .frame(maxWidth: 480)
                .padding(.top, Space.l)

                Spacer(minLength: Space.m)

                IsolationLeftoverCard()
                    .padding(.bottom, Space.s)
                IdleCard()
            }
            .padding(.horizontal, Space.l)
        } controls: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) { starts(method, task: main) }
                VStack(spacing: Space.s) { starts(method, task: main) }
            }
        }
        .sensoryFeedback(.selection, trigger: library.selectedID)
    }

    @ViewBuilder
    private func starts(_ method: FocusMethod, task: PlanTask?) -> some View {
        Button {
            start(method, task: task, isolated: isolates)
        } label: {
            Text("Empezar")
                .font(.headline)
                .foregroundStyle(.black)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.orange)
        .controlSize(.large)

        // Para cuando no apetece: cinco minutos y un primer paso.
        Button(action: onStartNow) {
            Label("5 minutos", systemImage: "figure.walk")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .accessibilityLabel("Sin ganas: empezar 5 minutos")
    }

    private func start(_ method: FocusMethod, task: PlanTask?, isolated: Bool = false) {
        Task {
            await NotificationAccess.requestIfNeeded()
            timer.start(method, task: task?.title, taskID: task?.stableID)
            if isolated { IsolationController.shared.begin() }
        }
    }

    private static func preview(of method: FocusMethod) -> String {
        guard let minutes = method.focusMinutes else { return "0:00" }
        return TimerState.format(TimeInterval(minutes * 60))
    }
}

/// La tarea con la que empezará la sesión.
private struct NextTaskLabel: View {
    let task: PlanTask

    var body: some View {
        VStack(spacing: Space.xs) {
            Eyebrow(text: "Lo siguiente", color: Theme.secondaryText)
            Text(task.title)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
            if let step = task.firstStep {
                Text(step)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Lo siguiente: \(task.title)")
    }
}

/// Si hay una cita en las próximas dos horas, se ve antes de empezar un bloque.
private struct NextEventLine: View {
    let events: [CalendarEvent]

    var body: some View {
        TimelineView(.everyMinute) { context in
            let soon = DateInterval(start: context.date, duration: 2 * 3600)
            let next = SecretaryService.agenda(of: events, in: soon)
                .filter { !$0.isAllDay && $0.kind != .workBlock && $0.start > context.date }
                .min { $0.start < $1.start }
            if let next {
                Label {
                    Text("\(next.title) a las \(next.start.formatted(date: .omitted, time: .shortened))")
                        .lineLimit(2)
                } icon: {
                    Image(systemName: "calendar")
                        .foregroundStyle(next.mode.tint)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            }
        }
    }
}

/// Una sola tarjeta: «Mientras estabas fuera» > lo apuntado en la sesión > lo prioritario > una
/// sugerencia.
private struct IdleCard: View {
    @State private var capture = CaptureCenter.shared

    var body: some View {
        if let summary = capture.sessionSummary {
            CaptureSummaryCard(
                title: summary.title,
                primary: "Organizar ahora",
                onPrimary: {
                    capture.dismissSessionSummary()
                    capture.inboxRequested = true
                },
                onLater: { capture.dismissSessionSummary() }
            )
        } else {
            AdaptiveSuggestionCard()
        }
    }
}

// MARK: - Sesión en marcha

private struct ActiveSessionView: View {
    let state: TimerState
    let clock: Namespace.ID
    let onMore: () -> Void
    let onMusic: () -> Void
    let onStopped: (CompletedSession?) -> Void
    @Environment(FocusTimer.self) private var timer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmingStop = false

    private var nextStep: String? {
        let step = SessionContext.load(for: state.sessionStart)?.nextStep ?? ""
        return step.isEmpty ? nil : step
    }

    var body: some View {
        FocusLayout { side in
            VStack(spacing: 0) {
                VStack(spacing: Space.s) {
                    if let end = state.phaseEnd, !state.isPaused {
                        Text("Termina a las \(end.formatted(date: .omitted, time: .shortened))")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    status
                }
                .padding(.top, 68)

                Spacer(minLength: Space.m)

                clockFace
                    .sharedClock("sesión", side: side, in: clock, reduceMotion: reduceMotion)

                CycleDots(state: state)
                    .padding(.top, Space.m)

                VStack(spacing: Space.s) {
                    NowPlayingCard(phase: state.phase, compact: true, onChoose: onMusic)
                    if let step = nextStep {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Eyebrow(text: "Siguiente paso", color: Theme.secondaryText)
                            Text(step)
                                .font(.body)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.m)
                        .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: 480)
                .padding(.top, Space.l)

                Spacer(minLength: Space.m)
            }
            .padding(.horizontal, Space.m)
            .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: state.phase)
            .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: state.isPaused)
        } controls: {
            VStack(spacing: Space.s) {
                controls
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Text("Gira el iPhone para ver tus tareas y el volumen")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: state.isPaused)
        .confirmationDialog("¿Terminar la sesión?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Terminar", role: .destructive) {
                onStopped(timer.stop())
                IsolationController.shared.sessionStopped()
            }
        } message: {
            Text("Se guardará en tu progreso si llevas más de un minuto concentrado.")
        }
    }

    /// Lo que hay que ver sin buscarlo: los mensajes que pueden interrumpir, el aislamiento real
    /// y el pase en vigor.
    private var status: some View {
        VStack(spacing: Space.s) {
            if state.phase.isBreak {
                CaptureBreakStrip(sessionStart: state.sessionStart)
            }
            IsolationChip()
            if !state.phase.isBreak {
                AllowedPassChip()
            }
        }
    }

    private var clockFace: some View {
        // En pausa la cifra no cambia: basta con mirar cada minuto.
        let tick = RefreshPolicy.tickInterval(sessionRunning: !state.isPaused)
        return TimelineView(.periodic(from: RefreshPolicy.tickStart(interval: tick), by: tick)) { context in
            ClockFace(
                text: state.clockText(at: context.date), progress: state.progress(at: context.date),
                tint: state.phase.tint, isDimmed: state.isPaused,
                label: state.isAwaitingChoice ? "Descanso listo" : state.isPaused ? "En pausa" : state.phase.title,
                subtitle: state.taskTitle,
                breathes: state.phase.isBreak && !state.isPaused
            )
            .accessibilityElement(children: .combine)
        }
    }

    private var controls: some View {
        HStack(spacing: Space.s) {
            SessionPill(title: state.isPaused ? "Reanudar" : "Pausa", prominent: true, tint: state.phase.tint) { timer.togglePause() }
            SessionPill(title: "Terminar") { confirmingStop = true }
            SessionCircle(systemImage: state.skipSymbol, label: state.skipLabel) { timer.skip() }
            SessionCircle(systemImage: "ellipsis", label: "Más", action: onMore)
                .accessibilityHint("Siguiente paso, atascos, apps permitidas, música, método y otras secciones")
        }
    }
}

// MARK: - Piezas

/// Nombre del método como texto tocable; abre la lista de métodos.
private struct MethodButton: View {
    let name: String
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(name)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.orange)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Método: \(name)")
        .accessibilityHint("Cambia de método")
    }
}

/// Puntos hacia el descanso largo; si el método no tiene, el número de ciclos.
private struct CycleDots: View {
    let state: TimerState

    var body: some View {
        let total = state.method.cyclesBeforeLongBreak
        if total > 0 {
            let filled = state.phase == .longBreak ? total : state.completedCycles % total
            HStack(spacing: Space.s) {
                ForEach(0..<total, id: \.self) { index in
                    Circle()
                        .fill(index < filled ? state.phase.tint : Color.white.opacity(0.16))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(filled) de \(total) ciclos hasta el descanso largo")
        } else if state.completedCycles > 0 {
            Text(state.completedCycles == 1 ? "1 ciclo" : "\(state.completedCycles) ciclos")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Una opción de la sesión, tocable entera: icono, qué es y su valor.
private struct OptionRow: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                Text(value)
                    .foregroundStyle(Theme.secondaryText)
            }
            .font(.body)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 52)
            .background(Theme.surface, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
    }
}
