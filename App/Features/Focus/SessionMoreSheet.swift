import SwiftUI

/// «Más»: lo que no hace falta ver mientras te concentras, en un solo sitio. Lo que se elige
/// sustituye al panel (nunca hay dos hojas a la vez) y al cerrarlo se vuelve al reloj.
struct SessionMoreSheet: View {
    private enum Destination {
        case context, stuck, allowed, player, methods
    }

    @Environment(FocusTimer.self) private var timer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openTab) private var openTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// La música de la fase puede cambiar en Ajustes.
    @AppStorage(MusicLinks.Keys.focus) private var focusMusic = ""
    @AppStorage(MusicLinks.Keys.rest) private var restMusic = ""
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth: CGFloat = 148
    @State private var destination: Destination?
    @State private var detent = PresentationDetent.medium

    var body: some View {
        Group {
            switch destination {
            case nil: menu
            case .context: SessionContextSheet()
            case .stuck: StuckSheet()
            case .allowed: AllowedAppsSheet()
            case .player: NowPlayingView()
            case .methods: MethodPickerView()
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Al cambiar de fase o acabar la sesión, se deja ver la tarjeta de la fase. Si ya se
        // estaba escribiendo algo, no se cierra.
        .onChange(of: timer.state?.phase) {
            if destination == nil { dismiss() }
        }
    }

    private var menu: some View {
        let isBreak = timer.state?.phase.isBreak ?? false
        let isDeep = IsolationController.shared.isDeep
        let step = nextStep
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: min(tileWidth, 280)), spacing: Space.s)], spacing: Space.s) {
                    MoreTile(
                        title: step == nil ? "Siguiente paso" : "Contexto",
                        detail: step ?? "Apúntalo y lo verás bajo la tarea",
                        systemImage: "text.alignleft"
                    ) { open(.context) }
                    .staggeredAppear(0)

                    MoreTile(title: "Me he atascado", detail: "Un paso más pequeño u otra tarea", systemImage: "lifepreserver") {
                        open(.stuck)
                    }
                    .staggeredAppear(1)

                    // En el descanso salir no cuenta: no hace falta pase.
                    if !isBreak {
                        MoreTile(
                            title: "Apps permitidas",
                            detail: isDeep ? "Primero sal del Acceso Guiado" : "Ir a una sin que cuente",
                            systemImage: "checkmark.shield"
                        ) { open(.allowed) }
                        .disabled(isDeep)
                        .staggeredAppear(2)
                    }

                    music(isBreak: isBreak, isDeep: isDeep)
                        .staggeredAppear(3)

                    if let method = timer.state?.method {
                        MoreTile(title: "Método", detail: method.name, systemImage: "timer") { open(.methods) }
                            .staggeredAppear(4)
                    }
                }

                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Ir a otra sección sin parar la sesión")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.s) { sections }
                        VStack(spacing: Space.s) { sections }
                    }
                }
                .staggeredAppear(5)
            }
            .padding(Space.m)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Más")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar", systemImage: "xmark") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func music(isBreak: Bool, isDeep: Bool) -> some View {
        let spotify = SpotifyController.shared
        if spotify.isConnected {
            MoreTile(title: "Música", detail: spotify.track?.title ?? "Spotify", systemImage: "music.note") { open(.player) }
        } else if MusicLinks.url(from: isBreak ? restMusic : focusMusic) != nil {
            MoreTile(
                title: isBreak ? "Música de descanso" : "Música",
                detail: isDeep ? "Primero sal del Acceso Guiado" : "Abre tu lista",
                systemImage: "music.note"
            ) {
                MusicLinks.open(for: isBreak ? .shortBreak : .focus)
                dismiss()
            }
            .disabled(isDeep)
        }
    }

    @ViewBuilder
    private var sections: some View {
        section("Calendario", systemImage: "calendar", tab: .calendar)
        section("Tareas", systemImage: "checklist", tab: .plan)
        section("Tu semana", systemImage: "chart.bar.fill", tab: .stats)
        section("Ajustes", systemImage: "gearshape.fill", tab: .settings)
    }

    private func section(_ title: String, systemImage: String, tab: AppTab) -> some View {
        Button {
            dismiss()
            openTab(tab)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.glass)
    }

    private var nextStep: String? {
        guard let start = timer.state?.sessionStart,
              let step = SessionContext.load(for: start)?.nextStep, !step.isEmpty else { return nil }
        return step
    }

    private func open(_ new: Destination) {
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) {
            destination = new
            detent = .large
        }
    }
}

private struct MoreTile: View {
    let title: String
    let detail: String
    let systemImage: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(Theme.orange)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .padding(Space.m)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
            .contentShape(.rect(cornerRadius: Theme.cardRadius))
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
    }
}
