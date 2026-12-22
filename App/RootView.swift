import SwiftUI

/// Pestañas: Hoy, Calendario, Tareas (`plan`) y Enfoque. Progreso y Ajustes se abren encima,
/// desde el avatar de Hoy o desde Enfoque. `secretary` es el botón del centro: no es una pantalla,
/// abre el panel flotante sobre la que haya.
enum AppTab: String, Hashable, Identifiable {
    case today, calendar, secretary, plan, focus, stats, settings

    var id: Self { self }
    var isSheet: Bool { self == .stats || self == .settings }

    static let tabs: [(tab: AppTab, title: String, symbol: String)] = [
        (.today, "Hoy", "sun.max.fill"), (.calendar, "Calendario", "calendar"),
        (.plan, "Tareas", "checklist"), (.focus, "Enfoque", "timer"),
    ]
}

/// Capturas de CI: `-screenshot <pestaña> landscape|portrait` abre esa pestaña, sin «Sobre ti»,
/// en esa orientación (simctl no sabe girar el simulador).
enum ScreenshotMode {
    private static let arguments = ProcessInfo.processInfo.arguments

    static let tab: AppTab? = arguments.firstIndex(of: "-screenshot")
        .flatMap { arguments.indices.contains($0 + 1) ? AppTab(rawValue: arguments[$0 + 1]) : nil }

    /// `-scope day|week|month`: la vista del Calendario, para capturar también día y semana.
    /// En Ajustes, `assistant|key|search`: «Tu asistente» y las pantallas de las claves.
    static let scope: String? = arguments.firstIndex(of: "-scope")
        .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }

    @MainActor static func applyOrientation() {
        guard tab != nil, arguments.contains("landscape"),
              let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
    }
}

private struct OpenTabKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (AppTab) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Cambia de pestaña sin tocar la sesión («Más» en Enfoque y el menú del escritorio).
    var openTab: @MainActor @Sendable (AppTab) -> Void {
        get { self[OpenTabKey.self] }
        set { self[OpenTabKey.self] = newValue }
    }
}

/// Plan, Progreso y Ajustes desde el modo escritorio, sin pausar la sesión. Para volver, la
/// pestaña Enfoque.
struct SectionsMenu: View {
    var tint: Color = .white
    @Environment(\.openTab) private var openTab

    var body: some View {
        Menu {
            Button("Hoy", systemImage: "sun.max.fill") { openTab(.today) }
            Button("Calendario", systemImage: "calendar") { openTab(.calendar) }
            Button("Tareas", systemImage: "checklist") { openTab(.plan) }
            Button("Tu semana", systemImage: "chart.bar.fill") { openTab(.stats) }
            Button("Ajustes", systemImage: "gearshape.fill") { openTab(.settings) }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Ir a otra sección")
        .accessibilityHint("Hoy, Calendario, Tareas, tu semana o Ajustes. La sesión sigue en marcha.")
    }
}

struct RootView: View {
    @Environment(FocusTimer.self) private var timer
    @Environment(PlanInbox.self) private var inbox
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = ScreenshotMode.tab.flatMap { $0.isSheet || $0 == .secretary ? nil : $0 } ?? .today
    @State private var secretary = SecretaryChat.shared
    /// Progreso o Ajustes, abiertos encima de la pestaña.
    @State private var section: AppTab?
    @State private var showsInterview = ScreenshotMode.tab == nil && PersonalProfile.shared.shouldOfferInterview
    @State private var friction = FrictionGuard.shared
    @State private var leaveGuard = LeaveGuard.shared
    @State private var transition: FocusTimer.AutomaticTransition?
    @State private var showsStuck = false
    @State private var pendingStuck = false
    @State private var desk = DeskLauncher.shared
    @State private var capture = CaptureCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// En horizontal, desde Enfoque, el iPhone pasa a modo escritorio a pantalla completa.
    private var isDesk: Bool { verticalSizeClass == .compact && tab == .focus }

    var body: some View {
        Group {
            if isDesk {
                DeskView()
                    .statusBarHidden()
                    .persistentSystemOverlays(.hidden)
                    .environment(\.openTab) { show($0) }
            } else {
                // La barra lateral va al lado de las pestañas, no encima: así nada queda tapado.
                HStack(spacing: 0) {
                    if verticalSizeClass == .compact { ShellRail(tab: $tab) }
                    TabView(selection: $tab) {
                        Tab("Hoy", systemImage: "sun.max.fill", value: AppTab.today) {
                            NavigationStack { TodayView() }.modifier(ShellChrome(isCurrent: tab == .today))
                        }
                        Tab("Calendario", systemImage: "calendar", value: AppTab.calendar) {
                            NavigationStack { CalendarScreen() }.modifier(ShellChrome(isCurrent: tab == .calendar))
                        }
                        Tab(value: AppTab.secretary) {
                            Color.black.ignoresSafeArea()
                        } label: {
                            if secretary.isOpen {
                                Label("Cerrar", systemImage: "xmark.circle.fill")
                            } else {
                                Label { Text(SecretaryChat.name) } icon: { Image(uiImage: SecretaryIcon.orb) }
                            }
                        }
                        Tab("Tareas", systemImage: "checklist", value: AppTab.plan) {
                            NavigationStack { TasksScreen() }.modifier(ShellChrome(isCurrent: tab == .plan))
                        }
                        Tab("Enfoque", systemImage: "timer", value: AppTab.focus) {
                            // Concentrándose, sin pestañas (en pausa vuelven).
                            NavigationStack { FocusView() }
                                .modifier(ShellChrome(isCurrent: tab == .focus, hidesTabBar: timer.state.map { !$0.isPaused } ?? false))
                        }
                    }
                    .tabBarMinimizeBehavior(.onScrollDown)
                }
                .environment(\.openTab) { show($0) }
            }
        }
        .sheet(item: $section) { section in
            NavigationStack {
                Group {
                    if section == .stats {
                        StatsView(onStartFocus: { self.section = nil; tab = .focus })
                    } else if ScreenshotMode.scope == "assistant" {
                        AssistantView()
                    } else if ScreenshotMode.scope == "key" {
                        AssistantConnectionView(connection: AssistantConnection())
                    } else if ScreenshotMode.scope == "search" {
                        SearchKeyView()
                    } else {
                        SettingsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Listo") { self.section = nil }
                    }
                }
            }
        }
        // «Sobre ti» se ofrece una vez, también a quien ya hizo el test de ritmo.
        .fullScreenCover(isPresented: $showsInterview) {
            AboutYouView(isFirstRun: true)
        }
        // Pausa consciente que llega desde una automatización de Atajos.
        .fullScreenCover(item: $friction.request) { request in
            FrictionView(request: request) { resisted in
                if resisted { tab = .focus }
            }
        }
        // Vuelta tras salir de Planaby en mitad de un bloque: «Bienvenido de nuevo».
        .sheet(item: $leaveGuard.returned, onDismiss: {
            tab = .focus
            // «Me he atascado» se abre cuando ya se ha cerrado esta hoja (nunca dos a la vez).
            if pendingStuck {
                pendingStuck = false
                showsStuck = true
            }
        }) { info in
            RecoveryView(info: info, onStuck: { pendingStuck = true })
        }
        .sheet(isPresented: $showsStuck) {
            NavigationStack { StuckSheet() }
        }
        // «Por organizar»: desde el descanso, el fin de sesión, el escritorio o un atajo.
        .sheet(isPresented: Binding(
            get: { capture.inboxRequested && !otherSheet(except: .captures) },
            set: { capture.inboxRequested = $0 }
        )) {
            NavigationStack {
                CaptureInboxView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { capture.inboxRequested = false }
                        }
                    }
            }
        }
        // Captura rápida: hoja baja en vertical; en el modo escritorio va flotando dentro de él.
        .quickCaptureSheet(isEnabled: !isDesk && !otherSheet(except: .composer))
        // «✓ Apuntado …» abajo, sin tapar el temporizador ni la tarjeta de fase (que va arriba).
        .modifier(CaptureToastOverlay(bottomPadding: isDesk ? 84 : 150))
        .sensoryFeedback(.warning, trigger: leaveGuard.returned?.id)
        // Cambio de fase con la app delante: tarjeta, sonido y vibración según «Avisos de concentración».
        // Va centrada en la pantalla (también en el modo escritorio), sobre un velo que apaga lo de
        // detrás: es lo único que hay que mirar en ese momento. Con la captura rápida abierta
        // espera a que se cierre (el sonido ya ha sonado): nunca dos tarjetas a la vez.
        .overlay {
            if let transition, !(isDesk && capture.composer != nil) {
                ZStack {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(.easeIn(duration: 0.18)) { self.transition = nil } }
                        .accessibilityHidden(true)
                    PhaseTransitionCard(transition: transition) {
                        withAnimation(.easeIn(duration: 0.18)) { self.transition = nil }
                    }
                    .frame(maxWidth: 460)
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                .zIndex(1)
            }
        }
        // Los resúmenes de lo apuntado esperan mientras se ve la tarjeta de cambio de fase.
        .onChange(of: transition == nil) { _, hidden in capture.phaseCardVisible = !hidden }
        // «Abrir escritorio si toca», el widget o la Live Activity: a Enfoque (en horizontal, el escritorio).
        .onChange(of: desk.deskRequested) { tab = .focus }
        .onChange(of: timer.lastTransition) { _, new in
            guard let new, scenePhase == .active else { return }
            let intoBreak = new.next.isBreak
            // Un descanso que espera a que se elija se enseña siempre: si no, la sesión se quedaría
            // parada sin que se vea por qué.
            let mustChoose = intoBreak && timer.state?.isAwaitingChoice == true
            guard new.endedStarter || mustChoose || AlertPreferences.alerts(intoBreak: intoBreak) else { return }
            // Si ocurrió estando fuera ya sonó la notificación: ahora solo se enseña.
            if Preferences.phaseAlertsEnabled, !new.late { PhaseAlertPlayer.shared.play(intoBreak: intoBreak) }
            if AlertPreferences.showsOverlay || new.endedStarter || mustChoose {
                withAnimation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion)) {
                    transition = new
                }
            }
        }
        // Música de concentración o de descanso, si está configurada (solo con la app delante).
        .onChange(of: timer.state?.phase) { old, new in
            if scenePhase == .active { MusicLinks.phaseChanged(to: new, from: old) }
        }
        // Una sesión que empieza desde un bloque, un aviso o Siri se sigue en Enfoque.
        .onChange(of: timer.state?.sessionStart) { old, new in
            if new != nil, new != old { tab = .focus }
            // Enfoque empieza en horizontal; después se puede girar como siempre.
            if new != nil, old == nil, scenePhase == .active,
               FocusOrientation.requestsLandscape(isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                                                  isLandscape: verticalSizeClass == .compact),
               let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            // Al terminar: «Has apuntado 4 tareas durante tu sesión».
            if let old, new == nil {
                capture.sessionEnded(start: old)
            }
        }
        // El botón del centro no es una pantalla: se vuelve a la que había y se abre o cierra el panel.
        // Ir a otra pestaña lo cierra.
        .onChange(of: tab) { old, new in
            if new == .secretary {
                tab = old
                toggleSecretary()
            } else if old != .secretary {
                secretary.isOpen = false
            }
        }
        // Lo dictado a Siri («Planifica con Planaby») se lo pide al secretario.
        .onChange(of: inbox.pending, initial: true) { _, pending in
            guard let pending else { return }
            inbox.pending = nil
            Task {
                // El modo escritorio no enseña el panel. Al cambiar de pestaña se cierra: se abre después.
                if isDesk {
                    tab = .today
                    try? await Task.sleep(for: .milliseconds(400))
                }
                secretary.isOpen = true
                await secretary.send(pending, isSpoken: true)
            }
        }
        // En el modo escritorio no hay panel: tampoco se queda escuchando.
        .onChange(of: isDesk) { _, desk in
            if desk { secretary.isOpen = false }
        }
        // El control del Centro de Control deja la petición en el App Group si no estaba la app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { capture.consumePendingRequest() }
            // Ni el micrófono ni la voz siguen al salir de Planaby.
            if phase == .background { secretary.talk.stop() }
        }
        .task {
            ScreenshotMode.applyOrientation()
            // Una hoja pedida antes de que haya ventana no se abre: va con la misma espera que el menú.
            if let screen = ScreenshotMode.tab, screen.isSheet { show(screen) }
            if ScreenshotMode.tab == .secretary { secretary.isOpen = true }
            PlanabyStore.backfillIdentifiers()
            capture.consumePendingRequest()
        }
        // Las fases avanzan solas aunque no se toque nada. Se despierta justo cuando acaba la
        // fase (no cada segundo): sin sesión o en pausa no hay nada que esperar. Cualquier cambio
        // de la sesión vuelve a empezar la espera.
        .task(id: [timer.state?.phaseEnd?.timeIntervalSinceReferenceDate ?? -1, timer.state?.isPaused == true ? 1 : 0]) {
            while !Task.isCancelled,
                  let delay = RefreshPolicy.reconcileDelay(phaseEnd: timer.state?.phaseEnd, isPaused: timer.state?.isPaused ?? false) {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                timer.reconcile()
            }
        }
    }

    private func toggleSecretary() {
        withAnimation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion)) { secretary.isOpen.toggle() }
    }

    private enum SheetKind { case captures, composer }

    /// Hay otra hoja a la vista o esperando: nunca se abren dos a la vez.
    /// Progreso y Ajustes van encima; si se piden desde otra hoja, se espera a que se cierre.
    private func show(_ destination: AppTab) {
        guard destination.isSheet else {
            tab = destination
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            section = destination
        }
    }

    private func otherSheet(except kind: SheetKind) -> Bool {
        if leaveGuard.returned != nil || showsStuck || friction.request != nil { return true }
        if kind != .captures, capture.inboxRequested { return true }
        if kind != .composer, capture.composer != nil, !isDesk { return true }
        return false
    }
}

/// En horizontal, la barra de pestañas se esconde: manda `ShellRail`. El secretario flota dentro de
/// cada pestaña, y no por encima de todas: así la barra queda a la vista para cerrarlo.
private struct ShellChrome: ViewModifier {
    let isCurrent: Bool
    var hidesTabBar = false
    @State private var secretary = SecretaryChat.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Al volver de la sesión en horizontal las pestañas son nuevas y no hacen caso de esconderse
    /// hasta que acaba el giro: entonces se esconden.
    @State private var isPlaced = false

    func body(content: Content) -> some View {
        // Esta es la que manda: un `.toolbarVisibility` de la tabBar dentro de la pestaña no la oculta.
        content
            .toolbarVisibility(verticalSizeClass == .compact || (hidesTabBar && isPlaced) ? .hidden : .automatic, for: .tabBar)
            .overlay(alignment: verticalSizeClass == .compact ? .bottomLeading : .bottom) {
                // Cada uno con su condición: dentro de un `if` común, el panel no crecería desde el botón.
                ZStack(alignment: verticalSizeClass == .compact ? .bottomLeading : .bottom) {
                    if isCurrent, secretary.isOpen {
                        Color.black.opacity(0.55)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(Motion.adaptive(Motion.exit, reduceMotion: reduceMotion)) { secretary.isOpen = false }
                            }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    if isCurrent, secretary.isOpen {
                        SecretaryPanel()
                            .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.2, anchor: verticalSizeClass == .compact ? .leading : .bottom).combined(with: .opacity))
                    }
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                isPlaced = true
            }
    }
}

/// Las pestañas en una barra lateral, más cómoda con el iPhone tumbado.
private struct ShellRail: View {
    @Binding var tab: AppTab
    @State private var secretary = SecretaryChat.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Space.s) {
            ForEach(AppTab.tabs.indices, id: \.self) { index in
                if index == AppTab.tabs.count / 2 { secretaryButton }
                let entry = AppTab.tabs[index]
                let isOn = tab == entry.tab
                Button {
                    withAnimation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion)) { tab = entry.tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: entry.symbol).font(.system(size: 18, weight: .semibold))
                        Text(entry.title).font(.system(size: 10, weight: .medium))
                    }
                    .frame(width: 64, height: 52)
                    .foregroundStyle(isOn ? Theme.orange : Theme.secondaryText)
                    .background(isOn ? Theme.orange.opacity(0.14) : .clear, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, Space.xs)
        .background(Color.black)
    }

    private var secretaryButton: some View {
        Button {
            withAnimation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion)) { secretary.isOpen.toggle() }
        } label: {
            VStack(spacing: 3) {
                if secretary.isOpen {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 24, weight: .semibold))
                } else {
                    Image(uiImage: SecretaryIcon.orb)
                }
                Text(secretary.isOpen ? "Cerrar" : SecretaryChat.name).font(.system(size: 10, weight: .medium))
            }
            .frame(width: 64, height: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
