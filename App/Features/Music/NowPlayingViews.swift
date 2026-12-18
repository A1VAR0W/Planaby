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

/// Lo que suena con el proveedor elegido. Con Spotify o Apple Music: carátula, canción y
/// controles; con los demás, su nombre y un botón para abrir la lista. Sin música, nada (o
/// «Elegir», si se pasa `onChoose`).
struct NowPlayingCard: View {
    let phase: PhaseKind
    var compact = false
    var tint: Color = Theme.orange
    var ink: Color = .white
    var night = false
    /// Spotify solo se sigue desde aquí donde nadie más lo hace (el modo escritorio).
    var watchesSpotify = false
    var onChoose: (() -> Void)?
    @AppStorage(AudioHub.key) private var providerRaw = ""

    var body: some View {
        let provider = AudioHub.provider(providerRaw)
        if provider != .none || onChoose != nil {
            HStack(spacing: Space.m) {
                if let now = AudioHub.nowPlaying(provider) {
                    ArtworkView(url: now.artworkURL, image: now.artwork, night: night, cornerRadius: 12)
                        .frame(width: compact ? 52 : 84, height: compact ? 52 : 84)
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: provider.title, color: tint)
                        Text(now.title)
                            .font(.headline)
                            .foregroundStyle(ink)
                        Text(now.artist)
                            .font(.subheadline)
                            .foregroundStyle(ink.opacity(0.6))
                        if !compact { controls(provider, isPlaying: now.isPlaying) }
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if compact { playButton(provider, isPlaying: now.isPlaying) }
                } else {
                    Image(systemName: provider == .none ? "speaker.slash" : "music.note")
                        .font(.title3)
                        .foregroundStyle(tint)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.title)
                            .font(.headline)
                            .foregroundStyle(ink)
                        Text(provider == .none ? "Elige dónde suena" : provider.isControlled ? "Nada sonando" : "Suena en su app")
                            .font(.subheadline)
                            .foregroundStyle(ink.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                    if provider != .none, MusicLinks.hasLink(for: phase) {
                        Button(provider.isControlled ? "Poner" : "Abrir") { MusicLinks.open(for: phase) }
                            .buttonStyle(.glass)
                            .disabled(!provider.isControlled && IsolationController.shared.isDeep)
                    } else if let onChoose {
                        Button("Elegir", action: onChoose).buttonStyle(.glass)
                    }
                }
            }
            .padding(Space.m)
            .background(ink.opacity(0.07), in: .rect(cornerRadius: Theme.cardRadius))
            .task(id: provider) {
                if provider == .appleMusic { AppleMusicController.shared.watch() }
                guard provider == .spotify, watchesSpotify, SpotifyController.shared.isConnected else { return }
                await SpotifyController.shared.connectRemote()
                await SpotifyController.shared.watch()
            }
        }
    }

    private func controls(_ provider: AudioProvider, isPlaying: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Button { Task { await AudioHub.previous(provider) } } label: {
                Image(systemName: "backward.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Canción anterior")
            playButton(provider, isPlaying: isPlaying)
            Button { Task { await AudioHub.next(provider) } } label: {
                Image(systemName: "forward.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Canción siguiente")
        }
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(ink)
        .buttonStyle(.plain)
        .padding(.leading, -Space.s)
    }

    private func playButton(_ provider: AudioProvider, isPlaying: Bool) -> some View {
        Button { Task { await AudioHub.togglePlay(provider) } } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(ink, in: .circle)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pausar música" : "Reproducir música")
        .sensoryFeedback(.selection, trigger: isPlaying)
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
