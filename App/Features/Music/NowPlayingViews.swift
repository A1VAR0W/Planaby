import SwiftUI

/// Carátula de lo que suena en Spotify. De noche se tiñe de rojo tenue, como StandBy.
struct ArtworkView: View {
    let url: URL?
    var image: UIImage?
    var night = false
    var cornerRadius: CGFloat = 20

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Theme.surface
                            Image(systemName: "music.note")
                                .font(.system(size: 40, weight: .light))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .saturation(night ? 0 : 1)
        .colorMultiply(night ? Theme.night : .white)
        .opacity(night ? 0.7 : 1)
        .accessibilityHidden(true)
    }
}

/// Barra de progreso de la canción con los tiempos.
struct TrackProgress: View {
    let position: TimeInterval
    let duration: TimeInterval
    let tint: Color
    let ink: Color

    var body: some View {
        VStack(spacing: Space.xs) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.15))
                    Capsule()
                        .fill(tint)
                        .frame(width: duration > 0 ? proxy.size.width * min(1, position / duration) : 0)
                }
            }
            .frame(height: 4)
            HStack {
                Text(Self.time(position))
                Spacer()
                Text("-" + Self.time(max(0, duration - position)))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(ink.opacity(0.6))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progreso de la canción")
        .accessibilityValue("\(Self.time(position)) de \(Self.time(duration))")
    }

    static func time(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Anterior · reproducir/pausar · siguiente.
struct PlaybackControls: View {
    let tint: Color
    let ink: Color
    var large = false
    private let spotify = SpotifyController.shared

    var body: some View {
        HStack(spacing: large ? Space.xl : Space.l) {
            Button { Task { await spotify.previous() } } label: {
                Image(systemName: "backward.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Canción anterior")
            Button { Task { await spotify.togglePlay() } } label: {
                Image(systemName: spotify.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: large ? 34 : 26, weight: .semibold))
                    .frame(width: large ? 64 : 52, height: large ? 64 : 52)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(spotify.isPlaying ? "Pausar música" : "Reproducir música")
            Button { Task { await spotify.next() } } label: {
                Image(systemName: "forward.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Canción siguiente")
        }
        .font(.system(size: large ? 24 : 20, weight: .semibold))
        .foregroundStyle(ink)
        .buttonStyle(.plain)
        .tint(tint)
        .sensoryFeedback(.selection, trigger: spotify.isPlaying)
    }
}

/// Modo escritorio con música: carátula grande a la izquierda y, a la derecha, la canción,
/// sus controles y el temporizador en pequeño (el volumen, vertical, sale de la barra a la derecha). `compact` es la mitad de la pantalla
/// (música y tareas a la vez): todo en una columna.
struct DeskNowPlaying: View {
    let state: TimerState?
    let date: Date
    let tint: Color
    let ink: Color
    let night: Bool
    var compact = false
    private let spotify = SpotifyController.shared
    /// La carátula, la canción y los controles son los mismos en las dos disposiciones: al
    /// cambiar, se mueven y cambian de tamaño en vez de aparecer de nuevo.
    @Namespace private var layout

    var body: some View {
        Group {
            if compact { column } else { wide }
        }
        .task {
            await spotify.connectRemote()
            await spotify.watch()
        }
    }

    /// Media pantalla: carátula pequeña con la canción al lado; debajo progreso, controles y volumen.
    private var column: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // El temporizador sigue mandando: fase y cifra grandes arriba, la música debajo.
            stackedClock
            HStack(spacing: Space.m) {
                ArtworkView(url: spotify.track?.artworkURL, image: spotify.artwork, night: night, cornerRadius: 14)
                    .matchedGeometryEffect(id: "artwork", in: layout)
                    .frame(width: 68, height: 68)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spotify.track?.title ?? (spotify.isConnected ? "Nada sonando" : "Spotify sin conectar"))
                        .font(.headline)
                        .foregroundStyle(ink)
                        .lineLimit(2)
                    Text(spotify.track?.artists ?? (spotify.isConnected ? "Pon algo en Spotify" : "Ajustes › Música"))
                        .font(.subheadline)
                        .foregroundStyle(ink.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if let track = spotify.track {
                TrackProgress(position: spotify.position(at: date), duration: track.duration, tint: tint, ink: ink)
                PlaybackControls(tint: tint, ink: ink)
                    .matchedGeometryEffect(id: "controls", in: layout)
                    .frame(maxWidth: .infinity)
            } else if spotify.isConnected {
                Button("Poner música", systemImage: "play.fill") { spotify.wakeSpotify() }
                    .buttonStyle(.glass)
                    .tint(tint)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.05), in: .rect(cornerRadius: Theme.cardRadius))
    }

    /// Media pantalla: la fase encima de una cifra fina y grande, como la esfera del escritorio.
    private var stackedClock: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let state {
                Eyebrow(text: state.isPaused ? "En pausa" : state.phase.title, color: tint)
                Text(state.clockText(at: date))
                    .font(Theme.clock(52))
                    .foregroundStyle(ink.opacity(state.isPaused ? 0.55 : 1))
                    .contentTransition(.numericText(countsDown: true))
            } else {
                Text(date, format: .dateTime.hour().minute())
                    .font(Theme.clock(52))
                    .foregroundStyle(ink)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder
    private func clock(font: Font) -> some View {
        if let state {
            HStack(spacing: Space.s) {
                Eyebrow(text: state.isPaused ? "En pausa" : state.phase.title, color: tint)
                Text(state.clockText(at: date))
                    .font(font)
                    .foregroundStyle(ink.opacity(0.85))
                    .contentTransition(.numericText(countsDown: true))
            }
        } else {
            Text(date, format: .dateTime.hour().minute())
                .font(font)
                .foregroundStyle(ink.opacity(0.85))
        }
    }

    private var wide: some View {
        HStack(spacing: Space.xl) {
            ArtworkView(url: spotify.track?.artworkURL, image: spotify.artwork, night: night, cornerRadius: 24)
                .matchedGeometryEffect(id: "artwork", in: layout)
                .frame(maxHeight: .infinity)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 8)

            VStack(alignment: .leading, spacing: Space.s) {
                clock(font: .system(.title2, design: .rounded).weight(.light).monospacedDigit())

                if let track = spotify.track {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(track.title)
                            .font(.title.weight(.semibold))
                            .foregroundStyle(ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        Text(track.artists)
                            .font(.title3)
                            .foregroundStyle(ink.opacity(0.65))
                            .lineLimit(1)
                    }
                    TrackProgress(position: spotify.position(at: date), duration: track.duration, tint: tint, ink: ink)
                    PlaybackControls(tint: tint, ink: ink, large: true)
                        .matchedGeometryEffect(id: "controls", in: layout)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(spotify.isConnected ? "Nada sonando en Spotify" : "Conecta Spotify en Ajustes › Música")
                        .font(.title3)
                        .foregroundStyle(ink.opacity(0.65))
                    if spotify.isConnected {
                        Button("Poner música", systemImage: "play.fill") { spotify.wakeSpotify() }
                            .buttonStyle(.glass)
                            .tint(tint)
                    }
                }
                if let error = spotify.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.55))
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Space.s)
    }
}

/// Lo que suena con el proveedor elegido, siempre con la misma forma: carátula (o su hueco),
/// proveedor, canción y, a la derecha o debajo, sus controles o lo único que falta por hacer
/// (conectar Spotify, poner la lista, abrir su app o elegir dónde suena).
struct NowPlayingCard: View {
    let phase: PhaseKind
    var compact = false
    var tint: Color = Theme.orange
    var ink: Color = .white
    var night = false
    /// Spotify solo se sigue desde aquí donde nadie más lo hace (el modo escritorio).
    var watchesSpotify = false
    /// Abre «Música» (elegir proveedor o conectar la cuenta).
    var onChoose: (() -> Void)?
    @AppStorage(AudioHub.key) private var providerRaw = ""

    private enum Action {
        case controls(isPlaying: Bool)
        case button(String, () -> Void)
        case nothing
    }

    var body: some View {
        let provider = AudioHub.provider(providerRaw)
        let now = AudioHub.nowPlaying(provider)
        let action = action(provider, now: now)
        HStack(spacing: Space.m) {
            ArtworkView(url: now?.artworkURL, image: now?.artwork, night: night, cornerRadius: compact ? 10 : 14)
                .frame(width: compact ? 56 : 84, height: compact ? 56 : 84)
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(text: provider == .off ? "Música" : provider.title, color: tint)
                Text(now?.title ?? (provider == .off ? "Sin música" : "Nada sonando"))
                    .font(.headline)
                    .foregroundStyle(ink)
                Text(now?.artist ?? status(provider))
                    .font(.subheadline)
                    .foregroundStyle(ink.opacity(0.6))
                if !compact { actionView(action, provider: provider).padding(.top, Space.xs) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if compact { actionView(action, provider: provider) }
        }
        .padding(compact ? Space.s + 4 : Space.m)
        .background(ink.opacity(0.07), in: .rect(cornerRadius: Theme.cardRadius))
        .task(id: provider) {
            if provider == .appleMusic { AppleMusicController.shared.watch() }
            guard provider == .spotify, watchesSpotify, SpotifyController.shared.isConnected else { return }
            await SpotifyController.shared.connectRemote()
            await SpotifyController.shared.watch()
        }
    }

    /// La línea de debajo cuando no suena nada: por qué y qué falta.
    private func status(_ provider: AudioProvider) -> String {
        let spotify = SpotifyController.shared
        switch provider {
        case .off: return "Elige dónde suena"
        case .spotify where !spotify.isConnected: return MusicLinks.hasLink(for: phase) ? "Suena en su app" : "Sin conectar"
        case .spotify where !spotify.isRemoteConnected && !spotify.isWebLinked:
            return spotify.lastError ?? "Conecta con la app de Spotify"
        case .appleMusic where !AppleMusicController.shared.isAuthorized: return "Falta el permiso a tu música"
        case .youtubeMusic, .youtube, .soundcloud: return "Suena en su app"
        default: return "Pulsa para empezar"
        }
    }

    private func action(_ provider: AudioProvider, now: AudioHub.NowPlaying?) -> Action {
        if let now { return .controls(isPlaying: now.isPlaying) }
        let spotify = SpotifyController.shared
        let choose = onChoose.map { Action.button("Elegir", $0) } ?? .nothing
        switch provider {
        case .off:
            return choose
        case .spotify where !spotify.isConnected && MusicLinks.hasLink(for: phase):
            return .button("Abrir", { MusicLinks.open(for: phase) })
        case .spotify where !spotify.isConnected:
            return onChoose.map { Action.button("Conectar", $0) } ?? .nothing
        case .spotify where !spotify.isRemoteConnected && !spotify.isWebLinked:
            // Abre Spotify un instante y vuelve solo, conectado (también con una app de Spotify propia).
            return .button("Conectar", { spotify.wakeSpotify() })
        case .appleMusic where !AppleMusicController.shared.isAuthorized:
            return .button("Permitir", { Task { await AppleMusicController.shared.requestAccess() } })
        case .spotify, .appleMusic:
            return .button("Poner", {
                if MusicLinks.hasLink(for: phase) { MusicLinks.open(for: phase) } else { Task { await AudioHub.togglePlay(provider) } }
            })
        case .youtubeMusic, .youtube, .soundcloud:
            return MusicLinks.hasLink(for: phase) ? .button("Abrir", { MusicLinks.open(for: phase) }) : choose
        }
    }

    @ViewBuilder
    private func actionView(_ action: Action, provider: AudioProvider) -> some View {
        switch action {
        case .controls(let isPlaying):
            HStack(spacing: Space.xs) {
                if !compact {
                    Button { Task { await AudioHub.previous(provider) } } label: {
                        Image(systemName: "backward.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Canción anterior")
                }
                Button { Task { await AudioHub.togglePlay(provider) } } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(ink, in: .circle)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(isPlaying ? "Pausar música" : "Reproducir música")
                .sensoryFeedback(.selection, trigger: isPlaying)
                if !compact {
                    Button { Task { await AudioHub.next(provider) } } label: {
                        Image(systemName: "forward.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Canción siguiente")
                }
            }
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(ink)
            .buttonStyle(.plain)
            .padding(.leading, compact ? 0 : -Space.s)
        case .button(let title, let run):
            Button(action: run) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, Space.m)
                    .frame(minHeight: 36)
                    .background(tint, in: .capsule)
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(IsolationController.shared.isDeep && provider != .appleMusic)
        case .nothing:
            EmptyView()
        }
    }
}

/// Reproductor completo en vertical (hoja desde Enfoque).
struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(MusicLinks.Keys.focus) private var focusMusic = ""
    @AppStorage(MusicLinks.Keys.rest) private var restMusic = ""
    private let spotify = SpotifyController.shared

    var body: some View {
        // La barra de la canción avanza cada segundo solo mientras suena.
        let tick = RefreshPolicy.tickInterval(sessionRunning: false, musicPlaying: spotify.isPlaying)
        TimelineView(.periodic(from: RefreshPolicy.tickStart(interval: tick), by: tick)) { context in
            VStack(spacing: Space.l) {
                ArtworkView(url: spotify.track?.artworkURL, image: spotify.artwork, cornerRadius: 24)
                    .padding(.horizontal, Space.m)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
                    .animation(Motion.standard, value: spotify.track?.artworkURL)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(spotify.track?.title ?? "Nada sonando")
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                    Text(spotify.track?.artists ?? (spotify.deviceName.map { "En \($0)" } ?? "Spotify"))
                        .font(.body)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let track = spotify.track {
                    TrackProgress(position: spotify.position(at: context.date), duration: track.duration, tint: Theme.orange, ink: .white)
                }

                PlaybackControls(tint: Theme.orange, ink: .white, large: true)

                VolumeSlider(tint: Theme.orange, ink: .white)

                HStack(spacing: Space.s) {
                    if MusicLinks.url(from: focusMusic) != nil {
                        Button("Concentración", systemImage: "headphones") { MusicLinks.open(for: .focus) }
                    }
                    if MusicLinks.url(from: restMusic) != nil {
                        Button("Descanso", systemImage: "cup.and.saucer") { MusicLinks.open(for: .shortBreak) }
                    }
                    Button("Shuffle", systemImage: "shuffle") { Task { await spotify.toggleShuffle() } }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(spotify.shuffle ? Theme.orange : Color.white)
                        .accessibilityLabel(spotify.shuffle ? "Desactivar aleatorio" : "Activar aleatorio")
                }
                .buttonStyle(.glass)
                .font(.subheadline.weight(.medium))

                if let error = spotify.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.l)
        }
        .background(Color.black)
        .navigationTitle(spotify.deviceName.map { "Spotify · \($0)" } ?? "Spotify")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar", systemImage: "xmark") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Abrir Spotify", systemImage: "arrow.up.forward.app") {
                    LeaveGuard.shared.excuse(for: 60)
                    if let url = URL(string: spotify.track?.uri ?? "spotify:") { UIApplication.shared.open(url) }
                }
                .disabled(IsolationController.shared.isDeep)
            }
        }
        .task { await spotify.watch() }
    }
}
